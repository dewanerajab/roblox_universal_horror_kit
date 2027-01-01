--!strict
--[[
	DynamicEvents (server, opt-in: Modules = { DynamicEvents = true })
	A library of ready-made horror events that plug into EventDirector. Each
	key under Events enables one built-in and registers it with the director
	under that name; the director's own Events settings decide when it runs
	(weight, cooldown, tension).

		ModuleSettings = {
			DynamicEvents = {
				Events = {
					LightsFlicker = { Duration = 3, Interval = 0.15 },          -- HK_Light objects (optional Group)
					PowerOutage = { Duration = 20, Preset = "Blackout" },        -- lights off (+ Atmosphere preset)
					DistantSound = { Sound = "Scream", MinDistance = 25, MaxDistance = 60 }, -- Audio, near a player
					Whisper = { Sound = "Whisper", SanityLoss = 5 },             -- Audio:PlayFor + Sanity
					Ambush = { EntityType = "Stalker", MaxDistance = 60, Lifetime = 30 }, -- Entities at a spawn near a player
				},
			},
			EventDirector = { Events = { LightsFlicker = { Weight = 3, Cooldown = 30 }, PowerOutage = { MinTension = 50 } } },
		}

	The player the event is about is the director's info.Player (map
	triggers) or a random tracked player with a character.

	Each Events entry may set Kind to reuse a built-in under another name,
	e.g. BasementFlicker = { Kind = "LightsFlicker", Group = "Basement" }.

	API: Flicker(duration, interval, group?), Outage(duration, preset?), RestoreLights(),
	     IsOutage(), SetLight(light, enabled) (a lasting change that an outage
	     or flicker in progress will not undo), GetLight(light), Run(name, info?) (runs one configured event now), Tick(dt), SetSeed(seed)
	Events: Dynamic.Started(name, info), Dynamic.Ended(name)
	Settings: Events, AutoTick (true), Seed
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)
local Rng = require(HorrorKit.Utilities.Rng)

local KINDS = { "LightsFlicker", "PowerOutage", "DistantSound", "Whisper", "Ambush" }

type Timer = { at: number, fn: () -> ...any }

local context: CoreTypes.ModuleContext? = nil
local events: { [string]: { [string]: any } } = {}
local timers: { Timer } = {}
local now = 0
local rng = Rng.new(1)
local saved: { [Light]: boolean } = {}
local outage = false
local autoTick = true

local DynamicEvents = {
	Name = "DynamicEvents",
	Dependencies = { "EventDirector", "MapRegistry", "PlayerManager" },
	OptionalDependencies = { "Audio", "Atmosphere", "Entities", "Sanity", "Fear" },
	SettingsSchema = Schema.Record({
		AutoTick = Schema.Boolean({ Optional = true }),
		Seed = Schema.Number({ Optional = true, Integer = true }),
		Events = Schema.Map(
			Schema.String({ MinLength = 1, MaxLength = 64 }),
			Schema.Record({
				Kind = Schema.Enum(KINDS, { Optional = true }),
				Duration = Schema.Number({ Optional = true, Min = 0, Max = 3600 }),
				Interval = Schema.Number({ Optional = true, Min = 0.02, Max = 10 }),
				Group = Schema.String({ Optional = true }),
				Preset = Schema.String({ Optional = true }),
				Sound = Schema.String({ Optional = true }),
				MinDistance = Schema.Number({ Optional = true, Min = 0 }),
				MaxDistance = Schema.Number({ Optional = true, Min = 0 }),
				SanityLoss = Schema.Number({ Optional = true, Min = 0 }),
				FearAmount = Schema.Number({ Optional = true, Min = 0 }),
				EntityType = Schema.String({ Optional = true }),
				Lifetime = Schema.Number({ Optional = true, Min = 0 }),
			}),
			{ Optional = true }
		),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

local function after(seconds: number, fn: () -> ...any)
	table.insert(timers, { at = now + seconds, fn = fn })
end

function DynamicEvents.SetSeed(_self: any, seed: number)
	rng = Rng.new(seed)
end

function DynamicEvents.Tick(_self: any, dt: number)
	now += dt
	local due = {}
	for index = #timers, 1, -1 do
		if timers[index].at <= now then
			local timer = timers[index]
			table.remove(timers, index)
			table.insert(due, timer)
		end
	end
	table.sort(due, function(a, b)
		return a.at < b.at
	end)
	for _, timer in due do
		local ok, err = pcall(timer.fn)
		if not ok then
			ctx().Logger:Error("Dynamic event step failed: %s", tostring(err))
		end
	end
end

-- Lights -----------------------------------------------------------------------

local function lights(group: string?): { Light }
	local map = ctx().GetModule("MapRegistry")
	local result = {}
	local objects = if group then map:GetGroup("Light", group) else map:GetAll("Light")
	for _, object in objects do
		if map:IsEnabled(object) then
			local instance = object.Instance
			if instance:IsA("Light") then
				table.insert(result, instance :: Light)
			end
			for _, descendant in instance:GetDescendants() do
				if descendant:IsA("Light") then
					table.insert(result, descendant :: Light)
				end
			end
		end
	end
	return result
end

local function remember(list: { Light })
	for _, light in list do
		if saved[light] == nil then
			saved[light] = light.Enabled
		end
	end
end

function DynamicEvents.RestoreLights(_self: any)
	for light, enabled in saved do
		light.Enabled = enabled
	end
	saved = {}
	outage = false
end

function DynamicEvents.SetLight(_self: any, light: Light, enabled: boolean)
	if saved[light] == nil then
		light.Enabled = enabled
	else
		saved[light] = enabled -- shown when the outage or flicker ends
	end
end

-- Whether a light is on, apart from an outage or flicker in progress.
function DynamicEvents.GetLight(_self: any, light: Light): boolean
	local before = saved[light]
	return if before == nil then light.Enabled else before
end

function DynamicEvents.IsOutage(_self: any): boolean
	return outage
end

function DynamicEvents.Flicker(_self: any, duration: number, interval: number, group: string?)
	local list = lights(group)
	remember(list)
	local steps = math.max(1, math.floor(duration / interval))
	for step = 1, steps do
		after(step * interval, function()
			if outage then
				return
			end
			for _, light in list do
				light.Enabled = step % 2 == 0 and saved[light] ~= false
			end
		end)
	end
	after(steps * interval + interval, function()
		if not outage then
			DynamicEvents.RestoreLights(DynamicEvents)
		end
	end)
end

function DynamicEvents.Outage(_self: any, duration: number, preset: string?)
	local moduleContext = ctx()
	local list = lights(nil)
	remember(list)
	outage = true
	for _, light in list do
		light.Enabled = false
	end
	local atmosphere = if preset and moduleContext.HasModule("Atmosphere")
		then moduleContext.GetModule("Atmosphere")
		else nil
	local previous = atmosphere and atmosphere:GetPreset()
	if atmosphere then
		atmosphere:SetPreset(preset, 1)
	end
	after(duration, function()
		DynamicEvents.RestoreLights(DynamicEvents)
		if atmosphere and previous then
			atmosphere:SetPreset(previous, 2)
		end
	end)
end

-- Player-centred events ---------------------------------------------------------

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function pickPlayer(info: any): Player?
	if info and info.Player and rootOf(info.Player) then
		return info.Player
	end
	local candidates = {}
	for _, player in ctx().GetModule("PlayerManager"):GetPlayers() do
		if rootOf(player) then
			table.insert(candidates, player)
		end
	end
	return rng:Pick(candidates)
end

local RUNNERS: { [string]: (name: string, config: { [string]: any }, info: any) -> boolean } = {
	LightsFlicker = function(_name, config, _info)
		DynamicEvents.Flicker(DynamicEvents, config.Duration or 3, config.Interval or 0.15, config.Group)
		return true
	end,
	PowerOutage = function(_name, config, _info)
		DynamicEvents.Outage(DynamicEvents, config.Duration or 20, config.Preset)
		return true
	end,
	DistantSound = function(_name, config, info)
		local moduleContext = ctx()
		local player = pickPlayer(info)
		if not player or not config.Sound or not moduleContext.HasModule("Audio") then
			return false
		end
		local root = rootOf(player) :: BasePart
		local angle = rng:NextNumber() * math.pi * 2
		local minDistance = config.MinDistance or 25
		local distance = minDistance + rng:NextNumber() * math.max(0, (config.MaxDistance or 60) - minDistance)
		local position = root.Position + Vector3.new(math.cos(angle) * distance, 0, math.sin(angle) * distance)
		moduleContext.GetModule("Audio"):PlayAt(config.Sound, position)
		if config.FearAmount and moduleContext.HasModule("Fear") then
			moduleContext.GetModule("Fear"):Add(player, config.FearAmount, "DistantSound")
		end
		return true
	end,
	Whisper = function(_name, config, info)
		local moduleContext = ctx()
		local player = pickPlayer(info)
		if not player then
			return false
		end
		if config.Sound and moduleContext.HasModule("Audio") then
			moduleContext.GetModule("Audio"):PlayFor(player, config.Sound)
		end
		if config.SanityLoss and moduleContext.HasModule("Sanity") then
			moduleContext.GetModule("Sanity"):Add(player, -config.SanityLoss, "Whisper")
		end
		return true
	end,
	Ambush = function(_name, config, info)
		local moduleContext = ctx()
		local player = pickPlayer(info)
		if not player or not config.EntityType or not moduleContext.HasModule("Entities") then
			return false
		end
		local map = moduleContext.GetModule("MapRegistry")
		local root = rootOf(player) :: BasePart
		local near = {}
		for _, spawn in map:GetAll("EntitySpawn") do
			local position = map:GetPosition(spawn)
			local wanted = spawn.Instance:GetAttribute("HK_EntityType")
			if
				position
				and map:IsEnabled(spawn)
				and (wanted == nil or wanted == config.EntityType)
				and (position - root.Position).Magnitude <= (config.MaxDistance or 60)
			then
				table.insert(near, spawn)
			end
		end
		table.sort(near, function(a, b)
			return a.Id < b.Id
		end)
		local spawn = rng:Pick(near)
		if not spawn then
			return false
		end
		local entities = moduleContext.GetModule("Entities")
		local entity = entities:Spawn(config.EntityType, spawn)
		if not entity then
			return false
		end
		if config.Lifetime and config.Lifetime > 0 then
			after(config.Lifetime, function()
				entities:Despawn(entity)
			end)
		end
		return true
	end,
}

function DynamicEvents.Run(_self: any, name: string, info: any?): boolean
	assert(context, "DynamicEvents is not running")
	local config = events[name]
	if not config then
		return false
	end
	local kind = config.Kind or name
	local ok = RUNNERS[kind](name, config, info)
	if ok then
		ctx().Events:Publish("Dynamic.Started", name, info)
		after(config.Duration or 0, function()
			ctx().Events:Publish("Dynamic.Ended", name)
		end)
	end
	return ok
end

function DynamicEvents.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	events = moduleContext.Settings.Events or {}
	autoTick = moduleContext.Settings.AutoTick ~= false
	rng = Rng.new(moduleContext.Settings.Seed or os.time())
	timers = {}
	now = 0
	saved = {}
	outage = false
	local director = moduleContext.GetModule("EventDirector")
	for name, config in events do
		local kind = config.Kind or name
		if not RUNNERS[kind] then
			error(
				"DynamicEvents." .. name .. " is not a built-in event; set Kind to one of " .. table.concat(KINDS, ", ")
			)
		end
		director:RegisterEvent(name, function(info)
			if not DynamicEvents.Run(DynamicEvents, name, info) then
				error("could not run (missing player, sound, module or spawn)")
			end
		end)
	end
	moduleContext.Trove:Add(function()
		DynamicEvents.RestoreLights(DynamicEvents)
	end)
end

function DynamicEvents.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	if autoTick then
		moduleContext.Trove:Add(task.spawn(function()
			while true do
				DynamicEvents.Tick(DynamicEvents, task.wait(0.05))
			end
		end))
	end
end

function DynamicEvents.Destroy(_self: any)
	timers = {}
	context = nil
end

return DynamicEvents
