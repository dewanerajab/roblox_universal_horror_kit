--!strict
--[[
	Anticipation (server, opt-in: Modules = { Anticipation = true })
	A sign comes first, then a wait, and then something happens, or nothing.
	Players learn what the sign means, but never when, or whether, it is true.

	  1. Cue     a sound from a place, a line on the radio, or an event
	  2. Reacts  a sound falls silent when a player comes close to its source
	  3. Waits   a random time in which nothing happens
	  4. Result  picked by weight: an event, a small change nobody sees
	             happen, or nothing at all

	A sign that is false too often is ignored, so after MaxFalse empty results
	in a row the next one is real.

		ModuleSettings = {
			Anticipation = {
				MaxFalse = 2,
				Cues = {
					Bell = {
						Cue = { Kind = "Sound", Sound = "Bell", Group = "Well", StopsAt = 25 },
						MinWait = 20, MaxWait = 60,
						Results = {
							Chase = { Weight = 1, Event = "Ambush" },
							Door = { Weight = 2, Changes = {
								{ Kind = "Move", Object = "Door", To = "DoorOpen" },
							} },
							Nothing = { Weight = 3 },
						},
					},
				},
			},
			EventDirector = { Events = { Bell = { Weight = 2, Cooldown = 180 } } },
		}

	Every cue is an EventDirector event of the same name, so the director, a map
	trigger (HK_EventTrigger) or Run(name) can start it. Keep the events of a
	result at Weight = 0 there, or they also come without a sign.

	Cue kinds:
		Sound  Sound (Audio key), Group?, MinDistance 40, MaxDistance 120,
		       StopsAt 25 (0: never), Duration 30 (the longest it is heard).
		       It comes from a random HK_CuePoint of the group at that distance
		       from the player, or without a Group from any direction
		Radio  Text, From (needs Radio; everybody hears it)
		Event  Event (an EventDirector event such as a flicker)
	Result: Weight 1, and Event (an EventDirector event), Changes (as in
	EnvironmentalMemory; needs Unseen), both, or neither. If a result cannot
	happen, another one is picked.

	Settings: Cues, MaxFalse (2; also per cue), MaxActive (1, signs at once),
	Interval (0.25), Seed, AutoTick, ResetOnSessionEnd (true)

	API: Run(name, player?) --> (ok, reason?), Cancel(name), IsRunning(name),
	     GetFalseCount(name), Reset(), SetClock(fn), Tick()
	Reasons: Unknown, Busy, NoPlayer, NoPlace, CueFailed
	Events: Anticipation.Started(name, player, position?)
	        Anticipation.Reacted(name, player)     someone came close to the source
	        Anticipation.Waiting(name, seconds)    for the server only
	        Anticipation.Resolved(name, result, player?, happened)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Rng = require(HorrorKit.Utilities.Rng)
local Schema = require(HorrorKit.Utilities.Schema)
local Scenery = require(script.Parent.Parent.Parent.Core.Scenery)

type Cue = {
	Kind: string,
	Sound: string?,
	Group: string?,
	MinDistance: number?,
	MaxDistance: number?,
	StopsAt: number?,
	Duration: number?,
	Text: string?,
	From: string?,
	Event: string?,
}
type Result = { Weight: number?, Event: string?, Changes: { Scenery.Change }? }
type Config = { Cue: Cue, MinWait: number?, MaxWait: number?, MaxFalse: number?, Results: { [string]: Result } }
type Running = {
	Player: Player,
	Until: number, -- end of the cue, then of the wait
	Waiting: boolean,
	Sound: Sound?,
	Position: Vector3?,
}

local OWNER = "Anticipation"
local PLACE_TRIES = 12
local REACT_MARGIN = 5 -- studs: a sound must not start so close that it stops at once

local context: CoreTypes.ModuleContext? = nil
local configs: { [string]: Config } = {}
local running: { [string]: Running } = {}
local falseCounts: { [string]: number } = {}
local clock: () -> number = os.clock
local rng = Rng.new(1)

local distance = Schema.Number({ Optional = true, Min = 0, Max = 5000 })
local seconds = Schema.Number({ Optional = true, Min = 0, Max = 3600 })
local name = Schema.String({ MinLength = 1, MaxLength = 64 })
local optionalName = Schema.String({ Optional = true, MinLength = 1, MaxLength = 64 })
local NEEDS: { [string]: { string } } = { Sound = { "Sound" }, Radio = { "Text", "From" }, Event = { "Event" } }

local Anticipation = {
	Name = "Anticipation",
	Dependencies = { "EventDirector", "PlayerManager", "MapRegistry", "Proximity" },
	OptionalDependencies = { "Audio", "Radio", "Unseen", "DynamicEvents", "SessionManager" },
	SettingsSchema = Schema.Record({
		MaxFalse = Schema.Number({ Optional = true, Integer = true, Min = 0, Max = 100 }),
		MaxActive = Schema.Number({ Optional = true, Integer = true, Min = 1, Max = 100 }),
		Interval = Schema.Number({ Optional = true, Min = 0.05, Max = 10 }),
		Seed = Schema.Number({ Optional = true, Integer = true }),
		AutoTick = Schema.Boolean({ Optional = true }),
		ResetOnSessionEnd = Schema.Boolean({ Optional = true }),
		Cues = Schema.Map(
			name,
			Schema.Record({
				Cue = Schema.Record({
					Kind = Schema.Enum({ "Sound", "Radio", "Event" }),
					Sound = optionalName,
					Group = optionalName,
					MinDistance = distance,
					MaxDistance = distance,
					StopsAt = distance,
					Duration = seconds,
					Text = Schema.String({ Optional = true, MinLength = 1, MaxLength = 500 }),
					From = optionalName,
					Event = optionalName,
				}, {
					Check = function(cue)
						for _, field in NEEDS[cue.Kind] or {} :: { string } do
							if cue[field] == nil then
								return string.format("a %s cue needs %s", cue.Kind, field)
							end
						end
						return if (cue.MinDistance or 40) <= (cue.MaxDistance or 120)
							then nil
							else "MinDistance must not exceed MaxDistance"
					end,
				}),
				MinWait = seconds,
				MaxWait = seconds,
				MaxFalse = Schema.Number({ Optional = true, Integer = true, Min = 0, Max = 100 }),
				Results = Schema.Map(
					name,
					Schema.Record({
						Weight = Schema.Number({ Optional = true, Min = 0, Max = 1000 }),
						Event = optionalName,
						Changes = Scenery.ChangesSchema,
					})
				),
			}, {
				Check = function(config)
					local min = config.MinWait or 15
					return if min <= (config.MaxWait or math.max(min, 60))
						then nil
						else "MinWait must not exceed MaxWait"
				end,
			}),
			{ Optional = true }
		),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	assert(context, "Anticipation is not running")
	return context
end

local function get(module: string): any
	return ctx().GetModule(module)
end

-- For tests: replace the clock.
function Anticipation.SetClock(_self: any, newClock: () -> number)
	clock = newClock
end

local function isEmpty(result: Result): boolean
	return result.Event == nil and #(result.Changes or {} :: { Scenery.Change }) == 0
end

-- Distance from a place to the nearest living player.
local function nearest(position: Vector3): (number, Player?)
	local best, who = math.huge, nil :: Player?
	for _, player in get("PlayerManager"):GetPlayers() do
		local at = get("Proximity"):GetPosition(player)
		local away = if at then (at - position).Magnitude else math.huge
		if away < best then
			best, who = away, player
		end
	end
	return best, who
end

local function pickPlace(cue: Cue, player: Player): Vector3?
	local at: Vector3? = get("Proximity"):GetPosition(player)
	if not at then
		return nil
	end
	local min, max = cue.MinDistance or 40, cue.MaxDistance or 120
	local stops = cue.StopsAt or 25
	local function fits(position: Vector3): boolean
		return stops == 0 or nearest(position) > stops + REACT_MARGIN
	end
	local group = cue.Group
	if group then
		local map = get("MapRegistry")
		local places: { Vector3 } = {}
		for _, point in map:GetGroup("CuePoint", group) do
			local position: Vector3? = if map:IsEnabled(point) then map:GetPosition(point) else nil
			if position then
				local away = (position - at).Magnitude
				if away >= min and away <= max and fits(position) then
					table.insert(places, position)
				end
			end
		end
		return rng:Pick(places)
	end
	for _ = 1, PLACE_TRIES do
		local angle = rng:NextNumber() * 2 * math.pi
		local away = min + rng:NextNumber() * (max - min)
		local position = at + Vector3.new(math.sin(angle), 0, math.cos(angle)) * away
		if fits(position) then
			return position
		end
	end
	return nil
end

local function silence(item: Running)
	local sound = item.Sound
	if sound then
		item.Sound = nil
		get("Audio"):Release(sound)
	end
end

-- Starts the sign. Returns what is running, or nil and a reason.
local function begin(config: Config, player: Player): (Running?, string?)
	local cue = config.Cue
	local item: Running = { Player = player, Until = clock(), Waiting = false, Sound = nil, Position = nil }
	if cue.Kind == "Sound" then
		if not ctx().HasModule("Audio") then
			return nil, "CueFailed"
		end
		local position = pickPlace(cue, player)
		if not position then
			return nil, "NoPlace"
		end
		local sound: Sound? = get("Audio"):PlayAt(cue.Sound, position)
		if not sound then
			return nil, "CueFailed"
		end
		item.Sound = sound
		item.Position = position
		item.Until += cue.Duration or 30
		if not sound.Looped then
			sound.Ended:Once(function()
				if item.Sound == sound then
					item.Sound = nil -- Audio releases it
					item.Until = clock()
				end
			end)
		end
	elseif cue.Kind == "Radio" then
		if not ctx().HasModule("Radio") then
			return nil, "CueFailed"
		end
		local sent = get("Radio"):Send({
			To = get("PlayerManager"):GetPlayers(),
			From = cue.From,
			Text = cue.Text,
			Kind = OWNER,
		})
		if not sent then
			return nil, "CueFailed"
		end
	elseif not get("EventDirector"):Trigger(cue.Event, { Player = player, Source = OWNER }) then
		return nil, "CueFailed"
	end
	return item, nil
end

local function count(): number
	local n = 0
	for _ in running do
		n += 1
	end
	return n
end

local function somebody(): Player?
	local players: { Player } = {}
	for _, player in get("PlayerManager"):GetPlayers() do
		if get("Proximity"):GetPosition(player) then
			table.insert(players, player)
		end
	end
	return rng:Pick(players)
end

function Anticipation.Run(_self: any, cueName: string, player: Player?): (boolean, string?)
	local config = configs[cueName]
	if not config then
		return false, "Unknown"
	end
	if running[cueName] or count() >= (ctx().Settings.MaxActive or 1) then
		return false, "Busy"
	end
	local target = player or somebody()
	if not target or not get("Proximity"):GetPosition(target) then
		return false, "NoPlayer"
	end
	local item, reason = begin(config, target)
	if not item then
		return false, reason
	end
	running[cueName] = item
	ctx().Events:Publish("Anticipation.Started", cueName, target, item.Position)
	return true, nil
end

-- Makes a result happen. False when it cannot.
local function happen(result: Result, player: Player?): boolean
	local happened = isEmpty(result)
	if result.Event then
		happened = get("EventDirector"):Trigger(result.Event, { Player = player, Source = OWNER })
	end
	if result.Changes and ctx().HasModule("Unseen") then
		for _, change in result.Changes do
			happened = Scenery.Prepare(ctx(), OWNER, change) or happened
		end
	end
	return happened
end

local function resolve(cueName: string, player: Player?)
	local config = configs[cueName]
	local falseCount = falseCounts[cueName] or 0
	local mustBeReal = falseCount >= (config.MaxFalse or ctx().Settings.MaxFalse or 2)
	local weights: { [string]: number } = {}
	for resultName, result in config.Results do
		if not (mustBeReal and isEmpty(result)) then
			weights[resultName] = result.Weight or 1
		end
	end
	local picked = rng:Weighted(weights)
	while picked do
		if happen(config.Results[picked], player) then
			local real = not isEmpty(config.Results[picked])
			falseCounts[cueName] = if real then 0 else falseCount + 1
			ctx().Events:Publish("Anticipation.Resolved", cueName, picked, player, real)
			return
		end
		ctx().Logger:Debug("Cue '%s': result '%s' could not happen", cueName, picked)
		weights[picked] = nil
		picked = rng:Weighted(weights)
	end
	falseCounts[cueName] = falseCount + 1
	ctx().Events:Publish("Anticipation.Resolved", cueName, nil, player, false)
end

local function update(cueName: string, item: Running, now: number)
	local config = configs[cueName]
	if not item.Waiting then
		local stops = config.Cue.StopsAt or 25
		if item.Sound and item.Position and stops > 0 then
			local away, player = nearest(item.Position)
			if away <= stops then
				item.Until = now
				ctx().Events:Publish("Anticipation.Reacted", cueName, player)
			end
		end
		if now >= item.Until then
			silence(item)
			local min = config.MinWait or 15
			local max = config.MaxWait or math.max(min, 60)
			local wait = min + rng:NextNumber() * (max - min)
			item.Waiting = true
			item.Until = now + wait
			ctx().Events:Publish("Anticipation.Waiting", cueName, wait)
		end
		return
	end
	if now < item.Until then
		return
	end
	running[cueName] = nil
	-- Whoever it was meant for may have died or left.
	local stays = get("PlayerManager"):IsActive(item.Player) and get("Proximity"):GetPosition(item.Player) ~= nil
	local player: Player? = if stays then item.Player else somebody()
	if player then
		resolve(cueName, player)
	end
end

-- One check of every sign. Called automatically unless AutoTick is false.
function Anticipation.Tick(_self: any)
	local now = clock()
	for cueName, item in table.clone(running) do
		update(cueName, item, now)
	end
end

-- Ends a sign without a result.
function Anticipation.Cancel(_self: any, cueName: string)
	local item = running[cueName]
	if item then
		running[cueName] = nil
		silence(item)
	end
end

function Anticipation.IsRunning(_self: any, cueName: string): boolean
	return running[cueName] ~= nil
end

function Anticipation.GetFalseCount(_self: any, cueName: string): number
	return falseCounts[cueName] or 0
end

-- Ends every sign, forgets the false ones and takes back what results changed.
function Anticipation.Reset(_self: any)
	for cueName in table.clone(running) do
		Anticipation.Cancel(Anticipation, cueName)
	end
	falseCounts = {}
	if ctx().HasModule("Unseen") then
		Scenery.Reset(ctx(), OWNER)
	end
end

-- Mistakes a designer would otherwise only notice as "nothing happens".
local function check(cueName: string, config: Config)
	local logger = ctx().Logger
	local director, map = get("EventDirector"), get("MapRegistry")
	local cue = config.Cue
	local function needs(module: string, what: string)
		if not ctx().HasModule(module) then
			logger:Warn("Cue '%s': %s needs the %s module", cueName, what, module)
		end
	end
	local function event(eventName: string?)
		if eventName and not director:HasEvent(eventName) then
			logger:Warn("Cue '%s': no module registered the event '%s'", cueName, eventName)
		end
	end
	if cue.Kind == "Sound" then
		needs("Audio", "a Sound cue")
		if ctx().HasModule("Audio") and not get("Audio"):Has(cue.Sound) then
			logger:Warn("Cue '%s': unknown sound '%s'", cueName, cue.Sound :: string)
		end
		if cue.Group and #map:GetGroup("CuePoint", cue.Group) == 0 then
			logger:Warn("Cue '%s': no HK_CuePoint in the group '%s'", cueName, cue.Group)
		end
	elseif cue.Kind == "Radio" then
		needs("Radio", "a Radio cue")
	else
		event(cue.Event)
	end
	local real = false
	for _, result in config.Results do
		event(result.Event)
		real = real or not isEmpty(result)
		if result.Changes then
			needs("Unseen", "Changes")
			Scenery.Check(ctx(), string.format("Cue '%s'", cueName), result.Changes)
		end
	end
	if not real then
		logger:Warn("Cue '%s': nothing ever comes of it, so players will learn to ignore it", cueName)
	end
end

function Anticipation.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	local s = moduleContext.Settings
	configs = s.Cues or {}
	running, falseCounts = {}, {}
	rng = Rng.new(s.Seed)
	local director = moduleContext.GetModule("EventDirector")
	for cueName, config in configs do
		for resultName, result in config.Results do
			if result.Event == cueName then
				error(string.format("Cue '%s': result '%s' would start the same cue again", cueName, resultName))
			end
		end
		director:RegisterEvent(cueName, function(info: any)
			local ok, reason = Anticipation.Run(Anticipation, cueName, info.Player)
			if not ok then
				moduleContext.Logger:Debug("Cue '%s' did not start (%s)", cueName, tostring(reason))
			end
		end)
	end
	if s.ResetOnSessionEnd ~= false then
		moduleContext.Trove:Add(moduleContext.Events:Subscribe("Session.Ended", function()
			Anticipation.Reset(Anticipation)
		end))
	end
end

function Anticipation.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	Scenery.Start(moduleContext)
	for cueName, config in configs do
		check(cueName, config)
	end
	if moduleContext.Settings.AutoTick ~= false then
		moduleContext.Trove:Add(task.spawn(function()
			while true do
				task.wait(moduleContext.Settings.Interval or 0.25)
				Anticipation.Tick(Anticipation)
			end
		end))
	end
end

function Anticipation.Destroy(_self: any)
	running = {}
	context = nil
end

return Anticipation
