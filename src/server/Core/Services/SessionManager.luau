--!strict
--[[
	SessionManager (server, built-in, enabled by default)
	A session is one play-through: a match, a round, a night, a run. One
	session can be active at a time; round-based games start a new one after
	each ends. SessionManager drives the game phase in StateManager when the
	phase machine allows it (Lobby -> InProgress -> Ending -> Lobby/Ended).

	Events published:
		Session.Started(session)
		Session.ParticipantAdded(session, player)
		Session.ParticipantRemoved(session, player)
		Session.Ended(session, reason)

	Settings (ModuleSettings.SessionManager):
		AutoStart      "Manual" | "OnMinPlayers"  (default "Manual")
		MinPlayers     integer >= 1 for OnMinPlayers (default 1)
		AllowLateJoin  boolean, players joining mid-session become participants (default true)
		EndWhenEmpty   boolean, end the session when the last participant leaves (default true)
		ReturnToLobby  boolean, phase goes back to Lobby after Ending (default true; else Ended)

	Usage:
		local sessions = context.GetModule("SessionManager")
		local session = sessions:StartSession()
		sessions:EndSession("Escaped")
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)

export type Session = {
	Id: number,
	Active: boolean,
	StartedAt: number,
	EndedAt: number?,
	EndReason: string?,
	Participants: { Player },
	Data: { [string]: any },
}

local context: CoreTypes.ModuleContext? = nil
local active: Session? = nil
local nextId = 1
local settings = {
	AutoStart = "Manual",
	MinPlayers = 1,
	AllowLateJoin = true,
	EndWhenEmpty = true,
	ReturnToLobby = true,
}

local SessionManager = {
	Name = "SessionManager",
	EnabledByDefault = true,
	Dependencies = { "PlayerManager" },
	SettingsSchema = Schema.Record({
		AutoStart = Schema.Enum({ "Manual", "OnMinPlayers" }, { Optional = true }),
		MinPlayers = Schema.Number({ Optional = true, Integer = true, Min = 1 }),
		AllowLateJoin = Schema.Boolean({ Optional = true }),
		EndWhenEmpty = Schema.Boolean({ Optional = true }),
		ReturnToLobby = Schema.Boolean({ Optional = true }),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

-- Moves the phase if the phase machine allows it; custom machines may not.
local function tryPhase(phase: string)
	local state = ctx().State
	if state:GetPhase() ~= phase and state:CanSetPhase(phase) then
		state:SetPhase(phase)
	end
end

local function playerManager(): any
	return ctx().GetModule("PlayerManager")
end

local function maybeAutoStart()
	if active or settings.AutoStart ~= "OnMinPlayers" then
		return
	end
	if playerManager():GetCount() >= settings.MinPlayers then
		SessionManager.StartSession(SessionManager)
	end
end

function SessionManager.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	active = nil
	nextId = 1
	local s = moduleContext.Settings
	settings = {
		AutoStart = s.AutoStart or "Manual",
		MinPlayers = s.MinPlayers or 1,
		AllowLateJoin = s.AllowLateJoin ~= false,
		EndWhenEmpty = s.EndWhenEmpty ~= false,
		ReturnToLobby = s.ReturnToLobby ~= false,
	}

	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Joined", function(player: Player)
		local session = active
		if session and settings.AllowLateJoin then
			SessionManager.AddParticipant(SessionManager, player)
		elseif not session then
			maybeAutoStart()
		end
	end))
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Leaving", function(player: Player)
		local session = active
		if session then
			SessionManager.RemoveParticipant(SessionManager, player)
			if settings.EndWhenEmpty and #session.Participants == 0 then
				SessionManager.EndSession(SessionManager, "Empty")
			end
		end
	end))
end

function SessionManager.Start(_self: any, _moduleContext: CoreTypes.ModuleContext)
	tryPhase("Lobby")
	maybeAutoStart()
end

function SessionManager.Stop(_self: any)
	if active then
		SessionManager.EndSession(SessionManager, "Shutdown")
	end
end

function SessionManager.Destroy(_self: any)
	active = nil
	context = nil
end

function SessionManager.GetActiveSession(_self: any): Session?
	return active
end

--[[
	Starts a session. Participants default to every tracked player.
	Errors if a session is already active.
]]
function SessionManager.StartSession(_self: any, participants: { Player }?): Session
	assert(context, "SessionManager is not running")
	assert(active == nil, "A session is already active; end it first")
	local session: Session = {
		Id = nextId,
		Active = true,
		StartedAt = os.clock(),
		Participants = {},
		Data = {},
	}
	nextId += 1
	active = session
	for _, player in participants or playerManager():GetPlayers() do
		if playerManager():IsActive(player) and not table.find(session.Participants, player) then
			table.insert(session.Participants, player)
		end
	end
	tryPhase("InProgress")
	ctx().Logger:Info("Session %d started with %d participants", session.Id, #session.Participants)
	ctx().Events:Publish("Session.Started", session)
	return session
end

-- Ends the active session. Returns false if none is active.
function SessionManager.EndSession(_self: any, reason: string?): boolean
	local session = active
	if not session or context == nil then
		return false
	end
	active = nil
	session.Active = false
	session.EndedAt = os.clock()
	session.EndReason = reason or "Ended"
	tryPhase("Ending")
	ctx().Logger:Info("Session %d ended: %s", session.Id, session.EndReason)
	ctx().Events:Publish("Session.Ended", session, session.EndReason)
	if reason ~= "Shutdown" then
		tryPhase(if settings.ReturnToLobby then "Lobby" else "Ended")
	end
	return true
end

function SessionManager.AddParticipant(_self: any, player: Player): boolean
	local session = active
	if not session or not playerManager():IsActive(player) or table.find(session.Participants, player) then
		return false
	end
	table.insert(session.Participants, player)
	ctx().Events:Publish("Session.ParticipantAdded", session, player)
	return true
end

function SessionManager.RemoveParticipant(_self: any, player: Player): boolean
	local session = active
	if not session then
		return false
	end
	local index = table.find(session.Participants, player)
	if not index then
		return false
	end
	table.remove(session.Participants, index)
	ctx().Events:Publish("Session.ParticipantRemoved", session, player)
	return true
end

function SessionManager.IsParticipant(_self: any, player: Player): boolean
	local session = active
	return session ~= nil and table.find(session.Participants, player) ~= nil
end

return SessionManager
