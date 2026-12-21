--!strict
--[[
	Rounds (server, opt-in: Modules = { Rounds = true })
	The round loop for multiplayer games:

		Waiting --(enough players, and everyone Ready if RequireReady)--> Intermission
		Intermission --(countdown)--> Playing --(win condition / time up)--> Results --> Waiting
		(after MaxRounds rounds: Finished)

	Each round is one SessionManager session (keep SessionManager AutoStart =
	"Manual"). At the start, Round.Starting(players) lets Roles assign roles
	and Objectives reset; then Round.Started(round, session).

	Win conditions while Playing (first one wins):
	  - EndOnObjectives: Objectives.AllCompleted --> ObjectivesWinner ("Survivors")
	  - EndWhenNoSurvivors: no participant of SurvivorTeam (all participants
	    when Roles is off) is alive and up (Combat death, Coop downed) -->
	    NoSurvivorsWinner ("Monsters")
	  - custom: rounds:AddCondition(fn(state) -> winner?, reason?)
	  - RoundTime runs out --> TimeUpWinner (nil = no winner), reason "TimeUp"
	  - the session ends some other way (e.g. "Empty") --> no winner

	Settings: MinPlayers 1, IntermissionTime 10, RoundTime 300 (0 = no limit),
	ResultsTime 8, MaxRounds 0 (unlimited), RequireReady false (PlayerSync key
	"Ready"), AutoTick true, SurvivorTeam "Survivors", NoSurvivorsWinner
	"Monsters", ObjectivesWinner "Survivors", TimeUpWinner (none),
	EndWhenNoSurvivors true, EndOnObjectives true

	API: GetState() --> { Phase, TimeLeft, Round, Winner, Reason },
	     ForceStart(), EndRound(winner?, reason?) --> ok, AddCondition(fn) --> remove, Tick(dt)
	Events: Round.PhaseChanged(phase, previous), Round.Starting(players),
	        Round.Started(round, session), Round.Ended(winner, reason, round), Round.AllFinished()
	Remote to every client: Round.Update(state) on phase changes and once per second
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)

export type RoundState = {
	Phase: string,
	TimeLeft: number,
	Round: number,
	Winner: string?,
	Reason: string?,
}
export type Condition = (state: RoundState) -> (string?, string?)

local context: CoreTypes.ModuleContext? = nil
local state: RoundState = { Phase = "Waiting", TimeLeft = 0, Round = 0 }
local conditions: { Condition } = {}
local lastSentSecond = -1
local cfg: { [string]: any } = {}

local DEFAULTS: { [string]: any } = {
	MinPlayers = 1,
	IntermissionTime = 10,
	RoundTime = 300,
	ResultsTime = 8,
	MaxRounds = 0,
	RequireReady = false,
	AutoTick = true,
	SurvivorTeam = "Survivors",
	NoSurvivorsWinner = "Monsters",
	ObjectivesWinner = "Survivors",
	EndWhenNoSurvivors = true,
	EndOnObjectives = true,
}

local Rounds = {
	Name = "Rounds",
	Dependencies = { "PlayerManager", "SessionManager", "RemoteManager" },
	OptionalDependencies = { "Roles", "PlayerSync", "Combat", "Coop", "Objectives" },
	SettingsSchema = Schema.Record({
		MinPlayers = Schema.Number({ Optional = true, Integer = true, Min = 1, Max = 100 }),
		IntermissionTime = Schema.Number({ Optional = true, Min = 0, Max = 3600 }),
		RoundTime = Schema.Number({ Optional = true, Min = 0, Max = 86400 }),
		ResultsTime = Schema.Number({ Optional = true, Min = 0, Max = 3600 }),
		MaxRounds = Schema.Number({ Optional = true, Integer = true, Min = 0 }),
		RequireReady = Schema.Boolean({ Optional = true }),
		AutoTick = Schema.Boolean({ Optional = true }),
		SurvivorTeam = Schema.String({ Optional = true, MinLength = 1 }),
		NoSurvivorsWinner = Schema.String({ Optional = true, MinLength = 1 }),
		ObjectivesWinner = Schema.String({ Optional = true, MinLength = 1 }),
		TimeUpWinner = Schema.String({ Optional = true, MinLength = 1 }),
		EndWhenNoSurvivors = Schema.Boolean({ Optional = true }),
		EndOnObjectives = Schema.Boolean({ Optional = true }),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

local function snapshot(): RoundState
	return {
		Phase = state.Phase,
		TimeLeft = math.max(0, math.ceil(state.TimeLeft)),
		Round = state.Round,
		Winner = state.Winner,
		Reason = state.Reason,
	}
end

local function broadcast()
	lastSentSecond = math.ceil(state.TimeLeft)
	ctx().GetModule("RemoteManager"):FireAllClients("Round.Update", snapshot())
end

local function setPhase(phase: string, time: number)
	local previous = state.Phase
	state.Phase = phase
	state.TimeLeft = time
	ctx().Events:Publish("Round.PhaseChanged", phase, previous)
	broadcast()
end

local function canStart(): boolean
	local moduleContext = ctx()
	local players = moduleContext.GetModule("PlayerManager"):GetPlayers()
	if #players < cfg.MinPlayers then
		return false
	end
	if cfg.RequireReady and moduleContext.HasModule("PlayerSync") then
		return moduleContext.GetModule("PlayerSync"):AllEqual("Ready", true, players)
	end
	return true
end

local function isUp(player: Player): boolean
	local moduleContext = ctx()
	if moduleContext.HasModule("Combat") and moduleContext.GetModule("Combat"):IsDead(player) then
		return false
	end
	if moduleContext.HasModule("Coop") and moduleContext.GetModule("Coop"):IsDowned(player) then
		return false
	end
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	return humanoid ~= nil and humanoid.Health > 0
end

-- Survivor participants of the current session.
local function survivors(): { Player }
	local moduleContext = ctx()
	local session = moduleContext.GetModule("SessionManager"):GetActiveSession()
	if not session then
		return {}
	end
	local roles = if moduleContext.HasModule("Roles") then moduleContext.GetModule("Roles") else nil
	local result = {}
	for _, player in session.Participants do
		if not roles or roles:GetTeam(player) == cfg.SurvivorTeam then
			table.insert(result, player)
		end
	end
	return result
end

function Rounds.GetState(_self: any): RoundState
	return snapshot()
end

function Rounds.AddCondition(_self: any, condition: Condition): () -> ()
	table.insert(conditions, condition)
	return function()
		local index = table.find(conditions, condition)
		if index then
			table.remove(conditions, index)
		end
	end
end

local function startRound()
	local moduleContext = ctx()
	local sessions = moduleContext.GetModule("SessionManager")
	if sessions:GetActiveSession() then
		sessions:EndSession("NewRound")
	end
	local players = moduleContext.GetModule("PlayerManager"):GetPlayers()
	state.Round += 1
	state.Winner = nil
	state.Reason = nil
	moduleContext.Events:Publish("Round.Starting", players)
	if moduleContext.HasModule("Objectives") then
		moduleContext.GetModule("Objectives"):Reset()
	end
	local session = sessions:StartSession(players)
	setPhase("Playing", cfg.RoundTime)
	moduleContext.Events:Publish("Round.Started", state.Round, session)
end

function Rounds.ForceStart(_self: any): boolean
	if state.Phase ~= "Waiting" and state.Phase ~= "Intermission" then
		return false
	end
	startRound()
	return true
end

function Rounds.EndRound(_self: any, winner: string?, reason: string?): boolean
	if state.Phase ~= "Playing" then
		return false
	end
	local moduleContext = ctx()
	state.Winner = winner
	state.Reason = reason or "Ended"
	setPhase("Results", cfg.ResultsTime)
	local sessions = moduleContext.GetModule("SessionManager")
	if sessions:GetActiveSession() then
		sessions:EndSession(state.Reason)
	end
	if moduleContext.HasModule("PlayerSync") and cfg.RequireReady then
		for _, player in moduleContext.GetModule("PlayerManager"):GetPlayers() do
			moduleContext.GetModule("PlayerSync"):Set(player, "Ready", false)
		end
	end
	moduleContext.Events:Publish("Round.Ended", winner, state.Reason, state.Round)
	return true
end

local function checkConditions()
	if cfg.EndWhenNoSurvivors then
		local list = survivors()
		if #list > 0 then
			local anyUp = false
			for _, player in list do
				if isUp(player) then
					anyUp = true
					break
				end
			end
			if not anyUp then
				Rounds.EndRound(Rounds, cfg.NoSurvivorsWinner, "NoSurvivors")
				return
			end
		end
	end
	for _, condition in table.clone(conditions) do
		local ok, winner, reason = pcall(condition, snapshot())
		if not ok then
			ctx().Logger:Error("Round condition failed: %s", tostring(winner))
		elseif winner ~= nil or reason ~= nil then
			Rounds.EndRound(Rounds, winner, reason or "Condition")
			return
		end
	end
end

function Rounds.Tick(_self: any, dt: number)
	assert(context, "Rounds is not running")
	local phase = state.Phase
	if phase == "Waiting" then
		if canStart() then
			if cfg.IntermissionTime <= 0 then
				startRound()
			else
				setPhase("Intermission", cfg.IntermissionTime)
			end
		end
		return
	elseif phase == "Intermission" then
		if not canStart() then
			setPhase("Waiting", 0)
			return
		end
		state.TimeLeft -= dt
		if state.TimeLeft <= 0 then
			startRound()
			return
		end
	elseif phase == "Playing" then
		checkConditions()
		if state.Phase ~= "Playing" then
			return
		end
		if cfg.RoundTime > 0 then
			state.TimeLeft -= dt
			if state.TimeLeft <= 0 then
				Rounds.EndRound(Rounds, cfg.TimeUpWinner, "TimeUp")
				return
			end
		end
	elseif phase == "Results" then
		state.TimeLeft -= dt
		if state.TimeLeft <= 0 then
			if cfg.MaxRounds > 0 and state.Round >= cfg.MaxRounds then
				setPhase("Finished", 0)
				ctx().Events:Publish("Round.AllFinished")
			else
				setPhase("Waiting", 0)
			end
			return
		end
	else
		return
	end
	if math.ceil(state.TimeLeft) ~= lastSentSecond then
		broadcast()
	end
end

function Rounds.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	cfg = {}
	for key, default in DEFAULTS do
		local value = moduleContext.Settings[key]
		cfg[key] = if value == nil then default else value
	end
	cfg.TimeUpWinner = moduleContext.Settings.TimeUpWinner
	state = { Phase = "Waiting", TimeLeft = 0, Round = 0 }
	conditions = {}
	lastSentSecond = -1
	if moduleContext.Config then
		local autoStart = moduleContext.Config:Get("ModuleSettings.SessionManager.AutoStart")
		if autoStart ~= nil and autoStart ~= "Manual" then
			moduleContext.Logger:Warn('Rounds starts sessions itself; set SessionManager AutoStart to "Manual"')
		end
	end

	local remotes = moduleContext.GetModule("RemoteManager")
	remotes:DeclareEvent("Round.Update")
	local events = moduleContext.Events
	moduleContext.Trove:Add(events:Subscribe("Player.Joined", function(player: Player)
		remotes:FireClient("Round.Update", player, snapshot())
	end))
	moduleContext.Trove:Add(events:Subscribe("Objectives.AllCompleted", function()
		if cfg.EndOnObjectives then
			Rounds.EndRound(Rounds, cfg.ObjectivesWinner, "ObjectivesCompleted")
		end
	end))
	moduleContext.Trove:Add(events:Subscribe("Session.Ended", function(_session: any, reason: string)
		-- Ended by someone else (e.g. everyone left): close the round without a winner.
		if state.Phase == "Playing" and reason ~= "NewRound" then
			Rounds.EndRound(Rounds, nil, reason)
		end
	end))
end

function Rounds.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	if cfg.RequireReady and not moduleContext.HasModule("PlayerSync") then
		moduleContext.Logger:Warn('RequireReady needs PlayerSync with a boolean "Ready" key; ignoring it')
	end
	if cfg.AutoTick then
		moduleContext.Trove:Add(task.spawn(function()
			while true do
				Rounds.Tick(Rounds, task.wait(0.25))
			end
		end))
	end
end

function Rounds.Destroy(_self: any)
	conditions = {}
	context = nil
end

return Rounds
