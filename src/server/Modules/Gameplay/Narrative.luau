--!strict
--[[
	Narrative (server, opt-in: Modules = { Narrative = true, Journal = true })
	A story whose clues fit more than one explanation. The game lists the
	theories and what each clue speaks for and against; the players only ever
	see the clues, in the Journal. What they make of them is up to them.

		ModuleSettings = {
			Journal = { Entries = {
				Letter = { Title = "A letter", Text = "..." }, Photo = { ... },
				Tape = { ... }, LastPage = { ... },
			} },
			Narrative = {
				Theories = {
					Haunted = { Title = "The house did it" },
					Crime = { Title = "Somebody did it" },
					Dream = { Title = "It never happened" },
				},
				Clues = { -- by the id of the Journal entry
					Letter = { Supports = { "Haunted", "Crime" } },
					Photo = { Supports = { "Crime", "Dream" }, Contradicts = { "Haunted" } },
					Tape = { Supports = { "Haunted", "Dream" }, Conflicts = { "Letter" } },
				},
				Collections = {
					Family = { Clues = { "Letter", "Photo", "Tape" }, Needed = 2,
						Entry = "LastPage", Event = "Knock" },
				},
				Ending = "Team",
			},
		}

	A clue is found when its entry is written into the Journal: with an object on
	the map (HK_Interactable, HK_Action = "Document", HK_Entry), or with
	Journal:Add. Different players can read different versions of one clue (see
	Journal); mark it with everything that any of its versions speaks for.

	Conflicts: two clues that cannot both be true. Neither the players nor the log
	are told which one is wrong, because the kit does not know.
	Collections: once Needed of the clues (default all) are found, Entry is
	written into the Journal and the EventDirector event Event is run.

	Ending, which theory is true:
		Open    (default) none. The team says what it believes, and nobody corrects it
		Team    whatever the team chooses becomes the truth
		Fixed   the theory in Truth
		Random  one is drawn for every session
	OpenChoice() shows the titles to the players and lets each choose one. It ends
	when everybody has chosen, after ChoiceTime (60 seconds, 0: no limit), or with
	Conclude(). Most votes win; a tie is drawn among the leaders.

	At the start the log warns about clues that fit only one theory, because those
	end the doubt. Set Decisive = true on a clue that is meant to.

	Settings: Theories, Clues, Collections, Ending, Truth, ChoiceTime (60),
	ShowConflicts (false: clients are not told about conflicts), Seed, AutoTick

	API: GetClues() (ids found), GetConflicts() ({ {a, b} } found), GetScores()
	     ({ [theory] = { For, Against } } from the clues found), GetTruth(),
	     SetTruth(theory) (not with Open), OpenChoice() --> (ok, reason?),
	     Choose(player, theory) --> (ok, reason?), Conclude() --> (ok, reason?),
	     IsChoiceOpen(), GetResult(), Reset() (also empties the Journal), Tick(dt)
	Reasons: AlreadyOpen, NotOpen, Ended, UnknownTheory, NotAPlayer
	Events (server only): Narrative.ClueFound(id, player?), Narrative.Conflict(a, b),
	     Narrative.Collected(collection, player?), Narrative.ChoiceOpened(),
	     Narrative.Chosen(player, theory), Narrative.Concluded(theory?, truth?)
	     (theory is nil when nobody chose; truth is nil with Open)
	Remotes: Narrative.Update(state) to all, Narrative.Choose(theory) from clients
	A new session (Session.Started) begins with Reset.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Rng = require(HorrorKit.Utilities.Rng)
local Schema = require(HorrorKit.Utilities.Schema)

type Clue = { Supports: { string }?, Contradicts: { string }?, Conflicts: { string }?, Decisive: boolean? }
type Collection = { Clues: { string }, Needed: number?, Entry: string?, Event: string? }
type Score = { For: number, Against: number }

local context: CoreTypes.ModuleContext? = nil
local theories: { [string]: { Title: string } } = {}
local theoryIds: { string } = {}
local clues: { [string]: Clue } = {}
local collections: { [string]: Collection } = {}
local foundClues: { string } = {}
local conflicts: { { string } } = {}
local collected: { [string]: boolean } = {}
local votes: { [Player]: string } = {}
local ending = "Open"
local truth: string? = nil
local choiceOpen = false
local ended = false
local result: string? = nil
local choiceTime = 60
local timeLeft = 0
local rng = Rng.new(1)

local id = Schema.String({ MinLength = 1, MaxLength = 64 })
local optionalId = Schema.String({ Optional = true, MinLength = 1, MaxLength = 64 })
local ids = Schema.Array(id, { Optional = true })

local Narrative = {
	Name = "Narrative",
	Dependencies = { "PlayerManager", "RemoteManager", "Journal" },
	OptionalDependencies = { "EventDirector", "SessionManager" },
	SettingsSchema = Schema.Record({
		Theories = Schema.Map(
			id,
			Schema.Record({ Title = Schema.String({ MinLength = 1, MaxLength = 200 }) }),
			{ Optional = true }
		),
		Clues = Schema.Map(
			id,
			Schema.Record({
				Supports = ids,
				Contradicts = ids,
				Conflicts = ids,
				Decisive = Schema.Boolean({ Optional = true }),
			}),
			{ Optional = true }
		),
		Collections = Schema.Map(
			id,
			Schema.Record({
				Clues = Schema.Array(id),
				Needed = Schema.Number({ Optional = true, Integer = true, Min = 1, Max = 1000 }),
				Entry = optionalId,
				Event = optionalId,
			}),
			{ Optional = true }
		),
		Ending = Schema.Enum({ "Open", "Team", "Fixed", "Random" }, { Optional = true }),
		Truth = optionalId,
		ChoiceTime = Schema.Number({ Optional = true, Min = 0, Max = 3600 }),
		ShowConflicts = Schema.Boolean({ Optional = true }),
		Seed = Schema.Number({ Optional = true, Integer = true }),
		AutoTick = Schema.Boolean({ Optional = true }),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	assert(context, "Narrative is not running")
	return context
end

local function sorted(map: { [string]: any }): { string }
	local list: { string } = {}
	for key in map do
		table.insert(list, key)
	end
	table.sort(list)
	return list
end

-- What the clients are told ---------------------------------------------------------

-- Never says what a clue means, and names the theories only once there is a choice.
local function getState(): { [string]: any }
	local state: { [string]: any } = { Open = choiceOpen, Ended = ended }
	if ctx().Settings.ShowConflicts then
		state.Conflicts = Narrative.GetConflicts(Narrative)
	end
	if choiceOpen or ended then
		local list, count, voted = {}, {}, 0
		for _, theory in theoryIds do
			table.insert(list, { Id = theory, Title = theories[theory].Title })
			count[theory] = 0
		end
		for _, theory in votes do
			count[theory] += 1
			voted += 1
		end
		state.Theories = list
		state.Votes = count
		state.Voted = voted
		state.Players = #ctx().GetModule("PlayerManager"):GetPlayers()
	end
	if ended then
		state.Result = result
		if ending == "Fixed" or ending == "Random" then
			state.Truth = truth
			state.Correct = result == truth
		end
	end
	return state
end

local function send()
	ctx().GetModule("RemoteManager"):FireAllClients("Narrative.Update", getState())
end

-- Clues -----------------------------------------------------------------------------

local function listed(list: { string }?): { string }
	return list or {}
end

-- Conflicts are noted on either of the two clues, or on both.
local function conflict(a: string, b: string): boolean
	return table.find(listed(clues[a].Conflicts), b) ~= nil or table.find(listed(clues[b].Conflicts), a) ~= nil
end

local function checkCollections(player: Player?)
	for _, name in sorted(collections) do
		local collection = collections[name]
		local count = 0
		for _, clue in collection.Clues do
			count += if table.find(foundClues, clue) then 1 else 0
		end
		if not collected[name] and count >= (collection.Needed or #collection.Clues) then
			collected[name] = true
			ctx().Events:Publish("Narrative.Collected", name, player)
			if collection.Entry then
				ctx().GetModule("Journal"):Add(collection.Entry, player)
			end
			if collection.Event and ctx().HasModule("EventDirector") then
				ctx().GetModule("EventDirector"):Trigger(collection.Event, { Source = "Narrative", Player = player })
			end
		end
	end
end

local function onEntry(clue: string, player: Player?)
	if not clues[clue] or table.find(foundClues, clue) then
		return
	end
	local against: { string } = {}
	for _, other in foundClues do
		if conflict(clue, other) then
			table.insert(against, other)
			table.insert(conflicts, { other, clue })
		end
	end
	table.insert(foundClues, clue)
	ctx().Events:Publish("Narrative.ClueFound", clue, player)
	for _, other in against do
		ctx().Events:Publish("Narrative.Conflict", other, clue)
	end
	if #against > 0 and ctx().Settings.ShowConflicts then
		send()
	end
	checkCollections(player)
end

function Narrative.GetClues(_self: any): { string }
	return table.clone(foundClues)
end

function Narrative.GetConflicts(_self: any): { { string } }
	return table.clone(conflicts)
end

function Narrative.GetScores(_self: any): { [string]: Score }
	local scores: { [string]: Score } = {}
	for _, theory in theoryIds do
		local score = { For = 0, Against = 0 }
		for _, clue in foundClues do
			score.For += if table.find(listed(clues[clue].Supports), theory) then 1 else 0
			score.Against += if table.find(listed(clues[clue].Contradicts), theory) then 1 else 0
		end
		scores[theory] = score
	end
	return scores
end

-- The end ---------------------------------------------------------------------------

function Narrative.GetTruth(_self: any): string?
	return truth
end

function Narrative.SetTruth(_self: any, theory: string)
	assert(theories[theory], "Unknown theory '" .. tostring(theory) .. "'")
	assert(ending ~= "Open", "With Ending = 'Open' no theory is true")
	truth = theory
end

function Narrative.IsChoiceOpen(_self: any): boolean
	return choiceOpen
end

function Narrative.GetResult(_self: any): string?
	return result
end

function Narrative.OpenChoice(_self: any): (boolean, string?)
	if ended then
		return false, "Ended"
	elseif choiceOpen then
		return false, "AlreadyOpen"
	end
	choiceOpen = true
	timeLeft = choiceTime
	votes = {}
	ctx().Events:Publish("Narrative.ChoiceOpened")
	send()
	return true
end

function Narrative.Conclude(_self: any): (boolean, string?)
	if not choiceOpen then
		return false, if ended then "Ended" else "NotOpen"
	end
	local count: { [string]: number } = {}
	local most = 0
	for _, theory in votes do
		count[theory] = (count[theory] or 0) + 1
		most = math.max(most, count[theory])
	end
	local leaders: { string } = {}
	for _, theory in theoryIds do
		if most > 0 and count[theory] == most then
			table.insert(leaders, theory)
		end
	end
	result = rng:Pick(leaders)
	choiceOpen = false
	ended = true
	if ending == "Team" then
		truth = result
	end
	ctx().Events:Publish("Narrative.Concluded", result, truth)
	send()
	return true
end

-- Ends the choice when everybody, apart from a player who is leaving, has chosen.
local function concludeIfAllChose(leaving: Player?)
	local voters = 0
	for _, player in ctx().GetModule("PlayerManager"):GetPlayers() do
		if player ~= leaving then
			if not votes[player] then
				return
			end
			voters += 1
		end
	end
	if voters > 0 then
		Narrative.Conclude(Narrative)
	end
end

-- A player may choose again until the choice ends.
function Narrative.Choose(_self: any, player: Player, theory: string): (boolean, string?)
	if not choiceOpen then
		return false, if ended then "Ended" else "NotOpen"
	elseif not theories[theory] then
		return false, "UnknownTheory"
	elseif not ctx().GetModule("PlayerManager"):IsActive(player) then
		return false, "NotAPlayer"
	end
	votes[player] = theory
	ctx().Events:Publish("Narrative.Chosen", player, theory)
	send()
	concludeIfAllChose(nil)
	return true
end

local function clear()
	foundClues = {}
	conflicts = {}
	collected = {}
	votes = {}
	choiceOpen = false
	ended = false
	result = nil
	truth = if ending == "Fixed" then ctx().Settings.Truth elseif ending == "Random" then rng:Pick(theoryIds) else nil
end

function Narrative.Reset(_self: any)
	clear()
	ctx().GetModule("Journal"):Reset()
	send()
end

function Narrative.Tick(_self: any, dt: number)
	if choiceOpen and choiceTime > 0 then
		timeLeft -= dt
		if timeLeft <= 0 then
			Narrative.Conclude(Narrative)
		end
	end
end

-- Lifecycle -------------------------------------------------------------------------

-- Names that do not exist, and clues that leave nothing to doubt.
local function check(moduleContext: CoreTypes.ModuleContext)
	local logger = moduleContext.Logger
	local journal = moduleContext.GetModule("Journal")
	local supported: { [string]: boolean } = {}
	if #theoryIds < 2 then
		logger:Warn("Narrative needs at least two theories")
	end
	for _, name in sorted(clues) do
		local clue = clues[name]
		if not journal:HasEntry(name) then
			logger:Warn("Clue '%s' is not an entry of the Journal", name)
		end
		for _, list in { listed(clue.Supports), listed(clue.Contradicts) } do
			for _, theory in list do
				if not theories[theory] then
					logger:Warn("Clue '%s': there is no theory '%s'", name, theory)
				end
			end
		end
		for _, other in listed(clue.Conflicts) do
			if not clues[other] or other == name then
				logger:Warn("Clue '%s': there is no other clue '%s' to conflict with", name, other)
			end
		end
		local left = 0
		for _, theory in theoryIds do
			left += if table.find(listed(clue.Contradicts), theory) then 0 else 1
		end
		for _, theory in listed(clue.Supports) do
			supported[theory] = true
			if table.find(listed(clue.Contradicts), theory) then
				logger:Warn("Clue '%s' both supports and contradicts '%s'", name, theory)
			end
		end
		if not clue.Decisive and #theoryIds > 1 and (#listed(clue.Supports) == 1 or left <= 1) then
			logger:Warn("Clue '%s' fits only one theory (Decisive = true if that is meant)", name)
		end
	end
	for _, theory in theoryIds do
		if not supported[theory] then
			logger:Warn("No clue supports the theory '%s'", theory)
		end
	end
	for _, name in sorted(collections) do
		local collection = collections[name]
		for _, clue in collection.Clues do
			if not clues[clue] then
				logger:Warn("Collection '%s': there is no clue '%s'", name, clue)
			end
		end
		if (collection.Needed or 1) > #collection.Clues or #collection.Clues == 0 then
			logger:Warn("Collection '%s' can never be complete", name)
		end
		if collection.Entry and not journal:HasEntry(collection.Entry) then
			logger:Warn("Collection '%s': the Journal has no entry '%s'", name, collection.Entry)
		end
		if collection.Event then
			if not moduleContext.HasModule("EventDirector") then
				logger:Warn("Collection '%s': Event needs the EventDirector module", name)
			elseif not moduleContext.GetModule("EventDirector"):HasEvent(collection.Event) then
				logger:Warn("Collection '%s': no module registered the event '%s'", name, collection.Event)
			end
		end
	end
end

function Narrative.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	local s = moduleContext.Settings
	theories = s.Theories or {}
	theoryIds = sorted(theories)
	clues = s.Clues or {}
	collections = s.Collections or {}
	ending = s.Ending or "Open"
	choiceTime = s.ChoiceTime or 60
	rng = Rng.new(s.Seed or os.time())
	if ending == "Fixed" and not theories[s.Truth or ""] then
		error("Ending = 'Fixed' needs Truth, the id of one of the Theories")
	end
	clear()

	local remotes = moduleContext.GetModule("RemoteManager")
	remotes:DeclareEvent("Narrative.Update")
	remotes:DeclareEvent("Narrative.Choose", {
		ClientCanFire = true,
		Args = { Schema.String({ MinLength = 1, MaxLength = 64 }) },
		RateLimit = { Rate = 2, Burst = 4 },
	})
	remotes:OnServerEvent("Narrative.Choose", function(player: Player, theory: string)
		Narrative.Choose(Narrative, player, theory)
	end)
	local trove, events = moduleContext.Trove, moduleContext.Events
	trove:Add(events:Subscribe("Journal.EntryAdded", onEntry))
	trove:Add(events:Subscribe("Player.Joined", function(player: Player)
		remotes:FireClient("Narrative.Update", player, getState())
	end))
	trove:Add(events:Subscribe("Player.Leaving", function(player: Player)
		votes[player] = nil
		if choiceOpen then
			concludeIfAllChose(player)
		end
	end))
	trove:Add(events:Subscribe("Session.Started", function()
		Narrative.Reset(Narrative)
	end))
end

function Narrative.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	check(moduleContext)
	if moduleContext.Settings.AutoTick ~= false then
		moduleContext.Trove:Add(task.spawn(function()
			while true do
				Narrative.Tick(Narrative, task.wait(0.5))
			end
		end))
	end
end

function Narrative.Destroy(_self: any)
	votes = {}
	context = nil
end

return Narrative
