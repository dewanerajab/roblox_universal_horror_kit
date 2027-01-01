--!strict
--[[
	EventDirector (server, opt-in: Modules = { EventDirector = true })
	Decides when scripted horror events happen. Other modules register what an
	event does; the profile decides how often and under what tension.

		ModuleSettings = {
			EventDirector = {
				Interval = 20,          -- seconds between automatic picks
				Events = {
					LightsFlicker = { Weight = 3, Cooldown = 30, MaxTension = 60 },
					DistantScream = { Weight = 1, Cooldown = 90, MinTension = 30, Phases = { "InProgress" } },
					FinalChase = { Weight = 1, Once = true, MinTension = 70 },
				},
			},
		}

		-- in a module with Dependencies = { "EventDirector" }
		director:RegisterEvent("LightsFlicker", function(info) ... end)

	Tension is 0-100: the average Fear of tracked players when Fear is
	enabled, otherwise 0, or whatever SetTensionProvider returns. Automatic
	picks are weighted-random among eligible events (registered, configured,
	off cooldown, tension inside [MinTension, MaxTension], allowed phase, not
	already used if Once).

	Map triggers: a BasePart tagged HK_EventTrigger with HK_Event = "<name>"
	triggers that event when a player touches it (HK_Once = true: only the
	first time). Touch is detected on the server.

	SetPaused(true) holds back the automatic picks; Trigger and map triggers
	still work, and cooldowns go on.

	API: RegisterEvent, HasEvent(name), SetPaused(bool), IsPaused(), Trigger(name, info?) --> (ok, reason?), GetTension,
	     SetTensionProvider(fn), SetRandom(fn(max) -> 1..max), Tick(dt)
	Reasons: UnknownEvent, Cooldown, Used, HandlerError
	Events: Director.EventTriggered(name, info)
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)

export type EventInfo = {
	Name: string,
	Tension: number,
	Player: Player?,
	Trigger: Instance?,
	Source: string,
}

type EventConfig = {
	Weight: number?,
	Cooldown: number?,
	MinTension: number?,
	MaxTension: number?,
	Phases: { string }?,
	Once: boolean?,
}

local context: CoreTypes.ModuleContext? = nil
local handlers: { [string]: (info: EventInfo) -> ...any } = {}
local configs: { [string]: EventConfig } = {}
local lastRun: { [string]: number } = {}
local used: { [string]: boolean } = {}
local usedTriggers: { [Instance]: boolean } = {}
local touchDebounce: { [Instance]: { [Player]: number } } = {}
local interval = 20
local autoTick = true
local paused = false
local elapsed = 0
local now = 0
local tensionProvider: (() -> number)? = nil
local random: (max: number) -> number = function(max)
	return math.random(1, max)
end

local EventDirector = {
	Name = "EventDirector",
	Dependencies = { "PlayerManager", "MapRegistry" },
	OptionalDependencies = { "Fear" },
	SettingsSchema = Schema.Record({
		Interval = Schema.Number({ Optional = true, Min = 1, Max = 3600 }),
		AutoTick = Schema.Boolean({ Optional = true }),
		Events = Schema.Map(
			Schema.String({ MinLength = 1, MaxLength = 64 }),
			Schema.Record({
				Weight = Schema.Number({ Optional = true, Min = 0, Max = 1000 }),
				Cooldown = Schema.Number({ Optional = true, Min = 0, Max = 86400 }),
				MinTension = Schema.Number({ Optional = true, Min = 0, Max = 100 }),
				MaxTension = Schema.Number({ Optional = true, Min = 0, Max = 100 }),
				Phases = Schema.Array(Schema.String(), { Optional = true }),
				Once = Schema.Boolean({ Optional = true }),
			}),
			{ Optional = true }
		),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

function EventDirector.SetTensionProvider(_self: any, provider: (() -> number)?)
	tensionProvider = provider
end

function EventDirector.SetRandom(_self: any, fn: (max: number) -> number)
	random = fn
end

function EventDirector.GetTension(_self: any): number
	if tensionProvider then
		return math.clamp(tensionProvider(), 0, 100)
	end
	local moduleContext = ctx()
	if moduleContext.HasModule("Fear") then
		local fear = moduleContext.GetModule("Fear")
		return math.clamp(fear:GetAverage() / fear.Meter.Max * 100, 0, 100)
	end
	return 0
end

function EventDirector.RegisterEvent(_self: any, name: string, handler: (info: EventInfo) -> ...any)
	assert(type(name) == "string" and #name > 0, "Event name must be a non-empty string")
	assert(type(handler) == "function", "RegisterEvent needs a handler function")
	assert(handlers[name] == nil, "Director event '" .. name .. "' is already registered")
	handlers[name] = handler
end

function EventDirector.SetPaused(_self: any, value: boolean)
	paused = value
end

function EventDirector.IsPaused(_self: any): boolean
	return paused
end

function EventDirector.HasEvent(_self: any, name: string): boolean
	return handlers[name] ~= nil
end

local function eligible(name: string, config: EventConfig, tension: number, phase: string): boolean
	if not handlers[name] then
		return false
	end
	if config.Once and used[name] then
		return false
	end
	local last = lastRun[name]
	if last and now - last < (config.Cooldown or 0) then
		return false
	end
	if tension < (config.MinTension or 0) or tension > (config.MaxTension or 100) then
		return false
	end
	if config.Phases and not table.find(config.Phases, phase) then
		return false
	end
	return (config.Weight or 1) > 0
end

--[[
	Runs an event now. Configured cooldown and Once still apply; tension and
	phase limits only apply to automatic picks.
]]
function EventDirector.Trigger(
	_self: any,
	name: string,
	info: { Player: Player?, Trigger: Instance?, Source: string? }?
): (boolean, string?)
	assert(context, "EventDirector is not running")
	local handler = handlers[name]
	if not handler then
		return false, "UnknownEvent"
	end
	local config: EventConfig = configs[name] or ({} :: EventConfig)
	if config.Once and used[name] then
		return false, "Used"
	end
	local last = lastRun[name]
	if last and now - last < (config.Cooldown or 0) then
		return false, "Cooldown"
	end
	lastRun[name] = now
	used[name] = true
	local eventInfo: EventInfo = {
		Name = name,
		Tension = EventDirector.GetTension(EventDirector),
		Player = info and info.Player,
		Trigger = info and info.Trigger,
		Source = (info and info.Source) or "Manual",
	}
	local ok, err = xpcall(handler, debug.traceback, eventInfo)
	if not ok then
		ctx().Logger:Error("Director event '%s' failed: %s", name, tostring(err))
		return false, "HandlerError"
	end
	ctx().Events:Publish("Director.EventTriggered", name, eventInfo)
	return true
end

-- Picks and runs one eligible event by weight. Returns its name or nil.
function EventDirector.PickAndRun(_self: any): string?
	local tension = EventDirector.GetTension(EventDirector)
	local phase = ctx().State:GetPhase()
	local candidates: { string } = {}
	local total = 0
	for name, config in configs do
		if eligible(name, config, tension, phase) then
			table.insert(candidates, name)
		end
	end
	table.sort(candidates)
	if #candidates == 0 then
		return nil
	end
	local weights: { number } = {}
	for index, name in candidates do
		-- Integer weights keep the pick deterministic with an injected random.
		weights[index] = math.max(1, math.floor((configs[name].Weight or 1) * 100))
		total += weights[index]
	end
	local roll = random(total)
	for index, name in candidates do
		roll -= weights[index]
		if roll <= 0 then
			EventDirector.Trigger(EventDirector, name, { Source = "Director" })
			return name
		end
	end
	return nil
end

-- Advances time by dt; picks an event every Interval seconds.
function EventDirector.Tick(_self: any, dt: number)
	now += dt
	if paused then
		return
	end
	elapsed += dt
	if elapsed >= interval then
		elapsed = 0
		EventDirector.PickAndRun(EventDirector)
	end
end

local function watchTrigger(object: any)
	local instance = object.Instance
	if not instance:IsA("BasePart") then
		return
	end
	local connection = (instance :: BasePart).Touched:Connect(function(hit: BasePart)
		local character = hit.Parent
		local player = character and Players:GetPlayerFromCharacter(character)
		if not player or not ctx().GetModule("PlayerManager"):IsActive(player) then
			return
		end
		if not ctx().GetModule("MapRegistry"):IsEnabled(object) or usedTriggers[instance] then
			return
		end
		local perPlayer = touchDebounce[instance] or {}
		touchDebounce[instance] = perPlayer
		if perPlayer[player] and now - perPlayer[player] < 1 then
			return
		end
		perPlayer[player] = now
		local name = instance:GetAttribute("HK_Event")
		local ok =
			EventDirector.Trigger(EventDirector, name, { Player = player, Trigger = instance, Source = "MapTrigger" })
		if ok and instance:GetAttribute("HK_Once") == true then
			usedTriggers[instance] = true
		end
	end)
	ctx().Trove:Add(connection)
end

function EventDirector.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	handlers = {}
	configs = moduleContext.Settings.Events or {}
	lastRun = {}
	used = {}
	usedTriggers = {}
	touchDebounce = {}
	interval = moduleContext.Settings.Interval or 20
	autoTick = moduleContext.Settings.AutoTick ~= false
	elapsed = 0
	now = 0
	paused = false
	tensionProvider = nil
end

function EventDirector.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	for name in configs do
		if not handlers[name] then
			moduleContext.Logger:Warn("Director event '%s' is configured but no module registered it", name)
		end
	end
	local map = moduleContext.GetModule("MapRegistry")
	for _, object in map:GetAll("EventTrigger") do
		watchTrigger(object)
	end
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Map.ObjectAdded", function(object: any)
		if object.Kind == "EventTrigger" then
			watchTrigger(object)
		end
	end))
	if autoTick then
		moduleContext.Trove:Add(task.spawn(function()
			while true do
				EventDirector.Tick(EventDirector, task.wait(1))
			end
		end))
	end
end

function EventDirector.Destroy(_self: any)
	handlers = {}
	context = nil
end

return EventDirector
