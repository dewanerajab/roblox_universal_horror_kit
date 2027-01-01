--!strict
--[[
	Chapter1 (server, game module of YANG MEMANGGIL)
	The story layer on top of HorrorKit. For the first playtest it covers
	Area 2 only:
	  - true radio messages about what players really did, sent to the others
	  - an honest hint from Posko after HintTime without a new finding,
	    always starting with "Regu Riam"
	  - the encounters DelayedMessage, FamiliarStranger and Glimpse

	The sender of a message never sees it on their own radio, true or not, so
	nobody can check a message by looking at their own screen.

	DelayedMessage tells one separated player where a teammate was 2 to 5
	minutes ago and no longer is. FamiliarStranger comes only after the team
	has had a DelayedMessage. In solo play the late message comes from
	Pak Idar at the boat, and there is no figure yet.

	For both, the forest falls silent for that player HushTime seconds before.
	If the moment has passed by then, nothing comes and it costs nothing.

	Settings (ModuleSettings.Chapter1):
		HintTime     seconds (default 240)
		ReportGap    seconds between two true messages of one player (default 25)
		ArriveTime   seconds in a zone before it is reported (default 4)
		HushTime     seconds of silence before a personal encounter (default 4, 0 = none)
		Seed, AutoTick

	API: SetClock(fn), Tick()
	Event: Chapter1.AreaCompleted("Area2")
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Rng = require(HorrorKit.Utilities.Rng)
local Schema = require(HorrorKit.Utilities.Schema)

local Area2 = require(script.Parent.Parent.Area2)
local RadioLines = require(script.Parent.Parent.RadioLines)

type Queued = { At: number, From: Player, Pool: string, Place: string? }
type Hushed = { At: number, Player: Player, Act: () -> boolean | string, Resolve: (boolean) -> () }
type Arrival = { Zone: string, At: number }

-- The forest returns this long after the encounter began.
local HUSH_TAIL = 5
local DELAYED_MIN, DELAYED_MAX = 120, 300
-- How often each kind of true message is worth sending.
local CHANCE: { [string]: number } = {
	Arrived = 0.7,
	RowDone = 0.9,
	Plates = 1,
	Separated = 0.6,
	Reunited = 0.6,
	Left = 0.3,
}

local context: CoreTypes.ModuleContext? = nil
local queue: { Queued } = {}
local hushed: { Hushed } = {}
local arrivals: { [Player]: Arrival } = {}
local reported: { [Player]: string } = {} -- last zone reported as reached
local lastReport: { [Player]: number } = {}
local lastBody: { [string]: string } = {}
local lastFinding = 0
local completed = false
local rng = Rng.new(1)
local clock: () -> number = os.clock
local settings = { HintTime = 240, ReportGap = 25, ArriveTime = 4, HushTime = 4 }

local Chapter1 = {
	Name = "Chapter1",
	Dependencies = {
		"PlayerManager",
		"MapRegistry",
		"Proximity",
		"Radio",
		"Encounters",
		"Mimic",
		"Journal",
		"Objectives",
		"Audio",
	},
	SettingsSchema = Schema.Record({
		HintTime = Schema.Number({ Optional = true, Min = 1, Max = 3600 }),
		ReportGap = Schema.Number({ Optional = true, Min = 0, Max = 3600 }),
		ArriveTime = Schema.Number({ Optional = true, Min = 0, Max = 600 }),
		HushTime = Schema.Number({ Optional = true, Min = 0, Max = 60 }),
		Seed = Schema.Number({ Optional = true, Integer = true }),
		AutoTick = Schema.Boolean({ Optional = true }),
	}),
}

local function get(name: string): any
	assert(context, "Chapter1 is not running")
	return context.GetModule(name)
end

-- For tests: replace the clock.
function Chapter1.SetClock(_self: any, newClock: () -> number)
	clock = newClock
	lastFinding = newClock()
end

local function pickLine(pool: string): string
	local text, body = RadioLines.Pick(rng, pool, lastBody[pool])
	lastBody[pool] = body
	return text
end

local function others(player: Player): { Player }
	local result: { Player } = {}
	for _, other in get("PlayerManager"):GetPlayers() do
		if other ~= player then
			table.insert(result, other)
		end
	end
	return result
end

-- Queues a true message, a moment after the fact like someone picking up a radio.
local function report(player: Player, pool: string, place: string?)
	local now = clock()
	if now - (lastReport[player] or -math.huge) < settings.ReportGap or rng:NextNumber() >= CHANCE[pool] then
		return
	end
	lastReport[player] = now
	table.insert(queue, { At = now + 1 + rng:NextNumber() * 3, From = player, Pool = pool, Place = place })
end

local function flush(now: number)
	for index = #queue, 1, -1 do
		local item = queue[index]
		if now >= item.At then
			table.remove(queue, index)
			get("Radio"):Send({
				To = others(item.From),
				From = item.From,
				Text = pickLine(item.Pool),
				Values = { place = item.Place or "" },
				Kind = item.Pool,
			})
		end
	end
end

-- Teammates the player cannot see who were somewhere else 2 to 5 minutes ago.
local function delayedOptions(player: Player): { { From: Player, Zone: string } }
	local near = get("Proximity")
	local options = {}
	for _, other in others(player) do
		if near:GetPosition(other) and not near:CanSee(player, other) then
			local zone = near:GetZonesBetween(other, DELAYED_MIN, DELAYED_MAX)[1]
			if zone then
				table.insert(options, { From = other, Zone = zone })
			end
		end
	end
	return options
end

local function strangerOptions(player: Player): { Player }
	local options: { Player } = {}
	for _, other in others(player) do
		if get("Mimic"):CanShowFigure(player, other) then
			table.insert(options, other)
		end
	end
	return options
end

-- Silence first, then act. act answers like an encounter's Run.
local function afterHush(player: Player, resolve: (boolean) -> (), act: () -> boolean | string): boolean | string
	if settings.HushTime == 0 then
		return act()
	end
	get("Audio"):Hush(player, settings.HushTime + HUSH_TAIL)
	table.insert(hushed, { At = clock() + settings.HushTime, Player = player, Act = act, Resolve = resolve })
	return "Pending"
end

local function flushHushed(now: number)
	for index = #hushed, 1, -1 do
		local item = hushed[index]
		if now >= item.At then
			table.remove(hushed, index)
			local result = item.Act()
			if result ~= "Pending" then
				item.Resolve(result == true)
			end
		end
	end
end

local function sendDelayed(player: Player): boolean
	if get("PlayerManager"):GetCount() == 1 then
		return get("Radio"):Send({
			To = { player },
			From = "Pak Idar",
			Text = pickLine("SoloBoat"),
			Mimic = true,
			Kind = "Delayed",
		})
	end
	local near = get("Proximity")
	local option = if near:IsSeparated(player) then rng:Pick(delayedOptions(player)) else nil
	if not option then
		return false
	end
	return get("Radio"):Send({
		To = { player },
		From = option.From,
		Text = pickLine("Delayed"),
		Values = { place = near:GetZoneLabel(option.Zone) },
		Mimic = true,
		Kind = "Delayed",
	})
end

local function showStranger(player: Player, resolve: (boolean) -> ()): boolean | string
	local subject = if get("Proximity"):IsSeparated(player) then rng:Pick(strangerOptions(player)) else nil
	if not subject then
		return false
	end
	local shown = get("Mimic"):ShowFigure(player, subject, {
		Line = rng:Pick(table.clone(RadioLines.Stranger)),
		OnEnded = resolve,
	})
	return if shown then "Pending" else false
end

local function registerEncounters()
	local encounters, near = get("Encounters"), get("Proximity")

	encounters:Register("DelayedMessage", {
		CanRun = function(player: Player): boolean
			if get("PlayerManager"):GetCount() == 1 then
				return true
			end
			return near:IsSeparated(player) and #delayedOptions(player) > 0
		end,
		Run = function(player: Player, resolve: (boolean) -> ()): boolean | string
			return afterHush(player, resolve, function()
				return sendDelayed(player)
			end)
		end,
	})

	encounters:Register("FamiliarStranger", {
		CanRun = function(player: Player): boolean
			return encounters:GetTeamCount("DelayedMessage") > 0
				and near:IsSeparated(player)
				and #strangerOptions(player) > 0
		end,
		Run = function(player: Player, resolve: (boolean) -> ()): boolean | string
			return afterHush(player, resolve, function()
				return showStranger(player, resolve)
			end)
		end,
	})

	encounters:Register("Glimpse", {
		Ambient = true,
		Run = function(player: Player, resolve: (boolean) -> ()): boolean | string
			return if get("Mimic"):ShowGlimpse(player, { OnEnded = resolve }) then "Pending" else false
		end,
	})
end

local function onEntryAdded(id: string, player: Player?)
	lastFinding = clock()
	-- Windows of a row become glimpse spots once the row has been checked.
	for _, spot in get("MapRegistry"):GetGroup("GlimpseSpot", id) do
		spot.Instance:SetAttribute("HK_Enabled", true)
	end
	if not player then
		return
	end
	local row = string.match(id, "^Row(%d)$")
	if row then
		report(player, "RowDone", "deret " .. row)
	elseif id == "Plates" then
		report(player, "Plates")
	end
end

local function onZoneChanged(player: Player, zone: string?, _previous: string?)
	if zone then
		arrivals[player] = { Zone = zone, At = clock() }
		return
	end
	arrivals[player] = nil
	if reported[player] then
		reported[player] = nil
		report(player, "Left")
	end
end

function Chapter1.Tick(_self: any)
	local now = clock()
	flush(now)
	flushHushed(now)
	for player, arrival in table.clone(arrivals) do
		if now - arrival.At >= settings.ArriveTime then
			arrivals[player] = nil
			if reported[player] ~= arrival.Zone then
				reported[player] = arrival.Zone
				report(player, "Arrived", get("Proximity"):GetZoneLabel(arrival.Zone))
			end
		end
	end
	local players = get("PlayerManager"):GetPlayers()
	if #players == 0 then
		lastFinding = now
	elseif not completed and now - lastFinding >= settings.HintTime then
		lastFinding = now
		get("Radio"):Send({ To = players, From = "Posko", Text = Area2.Hint, Kind = "Hint" })
	end
end

function Chapter1.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	queue = {}
	hushed = {}
	arrivals = {}
	reported = {}
	lastReport = {}
	lastBody = {}
	completed = false
	lastFinding = clock()
	local s = moduleContext.Settings
	settings = {
		HintTime = s.HintTime or 240,
		ReportGap = s.ReportGap or 25,
		ArriveTime = s.ArriveTime or 4,
		HushTime = s.HushTime or 4,
	}
	rng = Rng.new(s.Seed)
	registerEncounters()

	local function on(event: string, handler: (...any) -> ())
		moduleContext.Trove:Add(moduleContext.Events:Subscribe(event, handler))
	end
	on("Journal.EntryAdded", onEntryAdded)
	on("Proximity.ZoneChanged", onZoneChanged)
	on("Proximity.Separated", function(player: Player)
		report(player, "Separated")
	end)
	on("Proximity.Reunited", function(player: Player)
		report(player, "Reunited")
	end)
	on("Objectives.Completed", function(id: string)
		if id == "ChalkRows" then
			completed = true
			moduleContext.Events:Publish("Chapter1.AreaCompleted", "Area2")
		end
	end)
	on("Encounters.Started", function(name: string, player: Player)
		moduleContext.Logger:Info("Playtest: %s reached %s", name, player.Name)
	end)
	on("Player.Leaving", function(player: Player)
		arrivals[player], reported[player], lastReport[player] = nil, nil, nil
		for index = #hushed, 1, -1 do
			if hushed[index].Player == player then
				table.remove(hushed, index)
			end
		end
		for index = #queue, 1, -1 do
			if queue[index].From == player then
				table.remove(queue, index)
			end
		end
	end)
end

function Chapter1.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	if moduleContext.Settings.AutoTick ~= false then
		moduleContext.Trove:Add(task.spawn(function()
			while true do
				task.wait(0.5)
				Chapter1.Tick(Chapter1)
			end
		end))
	end
end

function Chapter1.Destroy(_self: any)
	queue = {}
	hushed = {}
	arrivals = {}
	context = nil
end

return Chapter1
