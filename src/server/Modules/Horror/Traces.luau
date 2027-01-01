--!strict
--[[
	Traces (server, opt-in: Modules = { Traces = true })
	Something is here, and the players never see it. They only find what it
	leaves behind, and it is always gone when they arrive.

		ModuleSettings = {
			Traces = {
				Traces = {
					Kitchen = { Kind = "Sound", Zone = "House", Sounds = { "Plates", "Chair" } },
					Humming = { Kind = "Sound", Group = "Woods", Sounds = { "Hum" }, StopsAt = 30 },
					Window = { Kind = "Light", Object = "AtticLamp", Zone = "House", OffAt = 35 },
					Prints = { Kind = "Marks", Objects = { "Print1", "Print2", "Print3" } },
				},
			},
		}

	Kinds:
		Sound  one of Sounds (Audio keys) from a place, only while Zone is empty.
		       It stops the moment somebody enters the zone or comes within
		       StopsAt (20) of it, and next time it comes from elsewhere.
		       Places: HK_CuePoint parts of Group, otherwise the zone itself.
		       Only heard with somebody within HearDistance (90). Duration (12)
		       ends looped sounds
		Light  the lights of Object (an HK_ChangeObject) go on while everybody is
		       at least OnFrom (60) away, and go out before anybody gets there:
		       within OffAt (35), or when somebody enters Zone (optional)
		Marks  Objects (hidden HK_ChangeObject parts such as footprints) appear
		       one by one in this order, each while nobody can see it, and only
		       while Zone (optional) is empty. Needs Unseen

	Every kind: MinGap, MaxGap seconds before it happens again (30, 90), or for
	Marks between two of them (5, 15), and MaxTimes (Sound and Light: no limit).

	Settings: Traces, StartDelay (20), Enabled (true), Interval (0.25), Seed,
	AutoTick, ResetOnSessionEnd (true)

	A place where nothing lives is only empty. Let traces fit one somebody: the
	sounds of a person in the kitchen, prints that lead somewhere.

	API: SetEnabled(bool) (off: also ends what is going on, marks stay),
	     IsEnabled(), IsActive(name), GetTimes(name), Hurry(name) (next time
	     as soon as it is possible), Reset(), SetClock(fn), Tick()
	Events: Traces.Left(name, kind, detail)   detail: sound key, or object id
	        Traces.Vanished(name, player?)    it stopped because somebody came
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local Constants = require(HorrorKit.Constants.Constants)
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Rng = require(HorrorKit.Utilities.Rng)
local Schema = require(HorrorKit.Utilities.Schema)
local Scenery = require(script.Parent.Parent.Parent.Core.Scenery)

type Config = {
	Kind: string,
	Zone: string?,
	Group: string?,
	Sounds: { string }?,
	Object: string?,
	Objects: { string }?,
	StopsAt: number?,
	HearDistance: number?,
	Duration: number?,
	OnFrom: number?,
	OffAt: number?,
	MinGap: number?,
	MaxGap: number?,
	MaxTimes: number?,
}
type Trace = {
	Config: Config,
	Next: number,
	Times: number,
	Active: boolean,
	Until: number,
	Sound: Sound?,
	Position: Vector3?,
}

local OWNER = "Traces"
local RETRY = 3 -- seconds
local STOP_MARGIN = 5 -- studs: a sound must not start so close that it stops at once

local context: CoreTypes.ModuleContext? = nil
local traces: { [string]: Trace } = {}
local enabled = true
local clock: () -> number = os.clock
local rng = Rng.new(1)

local name = Schema.String({ MinLength = 1, MaxLength = 64 })
local optionalName = Schema.String({ Optional = true, MinLength = 1, MaxLength = 64 })
local distance = Schema.Number({ Optional = true, Min = 0, Max = 5000 })
local seconds = Schema.Number({ Optional = true, Min = 0, Max = 3600 })
local NEEDS: { [string]: string } = { Sound = "Sounds", Light = "Object", Marks = "Objects" }

local function gapOf(config: Config): (number, number)
	local marks = config.Kind == "Marks"
	local min = config.MinGap or (if marks then 5 else 30)
	return min, config.MaxGap or math.max(min, if marks then 15 else 90)
end

local Traces = {
	Name = "Traces",
	Dependencies = { "PlayerManager", "MapRegistry", "Proximity" },
	OptionalDependencies = { "Audio", "Unseen", "DynamicEvents", "SessionManager" },
	SettingsSchema = Schema.Record({
		StartDelay = seconds,
		Enabled = Schema.Boolean({ Optional = true }),
		Interval = Schema.Number({ Optional = true, Min = 0.05, Max = 10 }),
		Seed = Schema.Number({ Optional = true, Integer = true }),
		AutoTick = Schema.Boolean({ Optional = true }),
		ResetOnSessionEnd = Schema.Boolean({ Optional = true }),
		Traces = Schema.Map(
			name,
			Schema.Record({
				Kind = Schema.Enum({ "Sound", "Light", "Marks" }),
				Zone = optionalName,
				Group = optionalName,
				Sounds = Schema.Array(name, { Optional = true }),
				Object = optionalName,
				Objects = Schema.Array(name, { Optional = true }),
				StopsAt = distance,
				HearDistance = distance,
				Duration = seconds,
				OnFrom = distance,
				OffAt = distance,
				MinGap = seconds,
				MaxGap = seconds,
				MaxTimes = Schema.Number({ Optional = true, Integer = true, Min = 1, Max = 10000 }),
			}, {
				Check = function(config)
					local needed = config[NEEDS[config.Kind]]
					if needed == nil or (type(needed) == "table" and #needed == 0) then
						return string.format("a %s trace needs %s", config.Kind, NEEDS[config.Kind])
					elseif config.Kind == "Sound" and not config.Zone and not config.Group then
						return "a Sound trace needs Zone or Group"
					elseif config.Kind == "Light" and (config.OffAt or 35) >= (config.OnFrom or 60) then
						return "OffAt must be less than OnFrom"
					end
					local min, max = gapOf(config)
					return if min <= max then nil else "MinGap must not exceed MaxGap"
				end,
			}),
			{ Optional = true }
		),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	assert(context, "Traces is not running")
	return context
end

local function get(module: string): any
	return ctx().GetModule(module)
end

-- For tests: replace the clock.
function Traces.SetClock(_self: any, newClock: () -> number)
	clock = newClock
end

local function rest(trace: Trace, now: number)
	local min, max = gapOf(trace.Config)
	trace.Active = false
	trace.Next = now + min + rng:NextNumber() * (max - min)
end

local function silence(trace: Trace)
	local sound = trace.Sound
	if sound then
		trace.Sound = nil
		get("Audio"):Release(sound)
	end
end

local function left(traceName: string, trace: Trace, detail: string)
	trace.Times += 1
	ctx().Events:Publish("Traces.Left", traceName, trace.Config.Kind, detail)
end

-- Somebody is where the trace must not be witnessed.
local function disturbed(config: Config): boolean
	return config.Zone ~= nil and get("Proximity"):IsOccupied(config.Zone)
end

-- Sound -------------------------------------------------------------------------

local function pickPlace(config: Config): Vector3?
	local map = get("MapRegistry")
	local places: { Vector3 } = {}
	local objects: { any } = {}
	if config.Group then
		objects = map:GetGroup("CuePoint", config.Group)
	else
		for _, zone in map:GetAll("Zone") do
			if zone.Id == config.Zone then
				table.insert(objects, zone)
			end
		end
	end
	for _, object in objects do
		local position: Vector3? = if map:IsEnabled(object) then map:GetPosition(object) else nil
		if position then
			local away = get("Proximity"):GetNearestTo(position)
			if away > (config.StopsAt or 20) + STOP_MARGIN and away <= (config.HearDistance or 90) then
				table.insert(places, position)
			end
		end
	end
	return rng:Pick(places)
end

local function updateSound(traceName: string, trace: Trace, now: number)
	local config = trace.Config
	if trace.Active then
		local away, player = get("Proximity"):GetNearestTo(trace.Position :: Vector3)
		if disturbed(config) or away <= (config.StopsAt or 20) then
			silence(trace)
			rest(trace, now)
			ctx().Events:Publish("Traces.Vanished", traceName, player)
		elseif not trace.Sound or now >= trace.Until then
			silence(trace)
			rest(trace, now)
		end
		return
	end
	if disturbed(config) then
		return
	end
	local place = pickPlace(config)
	local key = rng:Pick(config.Sounds or {} :: { string })
	local sound: Sound? = if place and key and ctx().HasModule("Audio") then get("Audio"):PlayAt(key, place) else nil
	if not sound then
		trace.Next = now + RETRY
		return
	end
	trace.Active = true
	trace.Sound = sound
	trace.Position = place
	trace.Until = now + (if sound.Looped then config.Duration or 12 else math.huge)
	if not sound.Looped then
		sound.Ended:Once(function()
			if trace.Sound == sound then
				trace.Sound = nil -- Audio releases it
			end
		end)
	end
	left(traceName, trace, key :: string)
end

-- Light -------------------------------------------------------------------------

local function updateLight(traceName: string, trace: Trace, now: number)
	local config = trace.Config
	local found = get("MapRegistry"):GetById("ChangeObject", config.Object)
	if not found then
		trace.Next = now + RETRY
		return
	end
	local object: PVInstance = found.Instance
	local away, player = get("Proximity"):GetNearestTo(object:GetPivot().Position)
	if trace.Active then
		if disturbed(config) or away <= (config.OffAt or 35) then
			Scenery.Light(ctx(), OWNER, object, false)
			rest(trace, now)
			ctx().Events:Publish("Traces.Vanished", traceName, player)
		end
	elseif player and away >= (config.OnFrom or 60) and not disturbed(config) then
		Scenery.Light(ctx(), OWNER, object, true)
		trace.Active = true
		left(traceName, trace, config.Object :: string)
	end
end

-- Marks -------------------------------------------------------------------------

local function updateMarks(traceName: string, trace: Trace, now: number)
	local config = trace.Config
	local objects = config.Objects :: { string }
	local index = trace.Times + 1
	if trace.Active or not ctx().HasModule("Unseen") then
		return -- waits for Unseen
	end
	trace.Active = Scenery.Prepare(ctx(), OWNER, { Kind = "Show", Object = objects[index] }, {
		When = function()
			return enabled and not disturbed(config)
		end,
		OnApplied = function()
			rest(trace, clock())
			left(traceName, trace, objects[index])
		end,
	})
	if not trace.Active then
		trace.Next = now + RETRY
	end
end

local UPDATE: { [string]: (string, Trace, number) -> () } = {
	Sound = updateSound,
	Light = updateLight,
	Marks = updateMarks,
}

local function limit(config: Config): number
	local max = config.MaxTimes or math.huge
	return if config.Objects then math.min(max, #config.Objects) else max
end

-- One check of every trace. Called automatically unless AutoTick is false.
function Traces.Tick(_self: any)
	if not enabled then
		return
	end
	local now = clock()
	for traceName, trace in traces do
		if trace.Active or (now >= trace.Next and trace.Times < limit(trace.Config)) then
			UPDATE[trace.Config.Kind](traceName, trace, now)
		end
	end
end

local function quiet(now: number)
	for _, trace in traces do
		if trace.Active then
			silence(trace)
			if trace.Config.Kind == "Light" then
				local found = get("MapRegistry"):GetById("ChangeObject", trace.Config.Object)
				if found then
					Scenery.Light(ctx(), OWNER, found.Instance, false)
				end
			end
			if trace.Config.Kind ~= "Marks" then
				rest(trace, now)
			end
		end
	end
end

function Traces.SetEnabled(_self: any, value: boolean)
	if enabled and not value then
		quiet(clock())
	end
	enabled = value
end

function Traces.IsEnabled(_self: any): boolean
	return enabled
end

function Traces.IsActive(_self: any, traceName: string): boolean
	local trace = traces[traceName]
	return trace ~= nil and trace.Active
end

function Traces.GetTimes(_self: any, traceName: string): number
	local trace = traces[traceName]
	return if trace then trace.Times else 0
end

function Traces.Hurry(_self: any, traceName: string): boolean
	local trace = traces[traceName]
	if trace then
		trace.Next = clock()
	end
	return trace ~= nil
end

local function darken()
	for _, trace in traces do
		if trace.Config.Kind == "Light" then
			local found = get("MapRegistry"):GetById("ChangeObject", trace.Config.Object)
			if found then
				Scenery.Light(ctx(), OWNER, found.Instance, false)
			end
		end
	end
end

-- Ends and forgets every trace, and hides the marks again.
function Traces.Reset(_self: any)
	local start = clock() + (ctx().Settings.StartDelay or 20)
	Scenery.Reset(ctx(), OWNER)
	for _, trace in traces do
		silence(trace)
		trace.Active = false
		trace.Times = 0
		trace.Next = start
	end
	darken()
end

-- Mistakes a designer would otherwise only notice as "nothing happens".
local function check(traceName: string, config: Config)
	local map, logger = get("MapRegistry"), ctx().Logger
	local function object(id: string, mark: boolean)
		local found = map:GetById("ChangeObject", id)
		if not found then
			logger:Warn("Trace '%s': no %s named '%s'", traceName, Constants.Tags.ChangeObject, id)
		elseif mark and found.Instance:GetAttribute("HK_Hidden") ~= true then
			logger:Warn("Trace '%s': '%s' needs HK_Hidden = true, or it is there from the start", traceName, id)
		end
	end
	if config.Zone and not map:GetById("Zone", config.Zone) then
		logger:Warn("Trace '%s': no %s named '%s'", traceName, Constants.Tags.Zone, config.Zone)
	end
	if config.Kind == "Sound" then
		if not ctx().HasModule("Audio") then
			logger:Warn("Trace '%s': a Sound trace needs the Audio module", traceName)
		else
			for _, key in config.Sounds :: { string } do
				if not get("Audio"):Has(key) then
					logger:Warn("Trace '%s': unknown sound '%s'", traceName, key)
				end
			end
		end
		if config.Group and #map:GetGroup("CuePoint", config.Group) == 0 then
			logger:Warn("Trace '%s': no %s in the group '%s'", traceName, Constants.Tags.CuePoint, config.Group)
		end
	elseif config.Kind == "Light" then
		object(config.Object :: string, false)
	else
		if not ctx().HasModule("Unseen") then
			logger:Warn("Trace '%s': Marks need the Unseen module", traceName)
		end
		for _, id in config.Objects :: { string } do
			object(id, true)
		end
	end
end

function Traces.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	local s = moduleContext.Settings
	enabled = s.Enabled ~= false
	rng = Rng.new(s.Seed)
	traces = {}
	for traceName, config in s.Traces or {} :: { [string]: Config } do
		traces[traceName] = {
			Config = config,
			Next = clock() + (s.StartDelay or 20),
			Times = 0,
			Active = false,
			Until = 0,
			Sound = nil,
			Position = nil,
		}
	end
	if s.ResetOnSessionEnd ~= false then
		moduleContext.Trove:Add(moduleContext.Events:Subscribe("Session.Ended", function()
			Traces.Reset(Traces)
		end))
	end
end

function Traces.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	Scenery.Start(moduleContext)
	for traceName, trace in traces do
		check(traceName, trace.Config)
	end
	darken()
	if moduleContext.Settings.AutoTick ~= false then
		moduleContext.Trove:Add(task.spawn(function()
			while true do
				task.wait(moduleContext.Settings.Interval or 0.25)
				Traces.Tick(Traces)
			end
		end))
	end
end

function Traces.Destroy(_self: any)
	traces = {}
	context = nil
end

return Traces
