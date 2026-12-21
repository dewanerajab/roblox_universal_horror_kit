--!strict
--[[
	Sanity (server, opt-in: Modules = { Sanity = true })
	Long-term mental state per player, Max (default 100) down to 0. Drains
	slowly over time and faster while the player is afraid (when Fear is
	enabled); regenerates while calm. Reaching 0 publishes Sanity.Depleted so
	hallucination, death or "insanity" rules can react.

	API: sanity:Add/Set/Get/GetLevel/GetAverage (see MeterModule)
	Events: Sanity.Changed, Sanity.LevelChanged, Sanity.ReachedMin,
	        Sanity.Depleted(player), Sanity.ReachedMax
	Remote to the owning client: Sanity.Update(value, level)

	Settings (ModuleSettings.Sanity), plus the MeterModule ones:
		BaseDrainPerSecond  number (default 0)
		FearDrainPerSecond  drain at maximum fear, scaled by fear (default 1)
		RegenPerSecond      regeneration while fear is 0 (default 0.5)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local MeterModule = require(script.Parent.Parent.Parent.Core.MeterModule)
local Schema = require(ReplicatedStorage.HorrorKit.Utilities.Schema)

local baseDrain = 0
local fearDrain = 1
local regen = 0.5

local Sanity = MeterModule.create({
	Name = "Sanity",
	OptionalDependencies = { "Fear" },
	Defaults = {
		Max = 100,
		Initial = 100,
		Levels = {
			{ Name = "Broken", Min = 0 },
			{ Name = "Fractured", Min = 25 },
			{ Name = "Shaken", Min = 50 },
			{ Name = "Stable", Min = 75 },
		},
	},
	ExtraSettings = {
		BaseDrainPerSecond = Schema.Number({ Optional = true, Min = 0, Max = 1000 }),
		FearDrainPerSecond = Schema.Number({ Optional = true, Min = 0, Max = 1000 }),
		RegenPerSecond = Schema.Number({ Optional = true, Min = 0, Max = 1000 }),
	},
	OnInit = function(_module, context)
		baseDrain = context.Settings.BaseDrainPerSecond or 0
		fearDrain = context.Settings.FearDrainPerSecond or 1
		regen = context.Settings.RegenPerSecond or 0.5
		context.Trove:Add(context.Events:Subscribe("Sanity.ReachedMin", function(player)
			context.Events:Publish("Sanity.Depleted", player)
		end))
	end,
	OnTick = function(module, player, dt)
		local context = module.Context
		local fearRatio = 0
		if context and context.HasModule("Fear") then
			local fear = context.GetModule("Fear")
			local value = fear:Get(player)
			if value then
				fearRatio = value / fear.Meter.Max
			end
		end
		local delta = -(baseDrain + fearDrain * fearRatio) * dt
		if fearRatio == 0 then
			delta += regen * dt
		end
		if delta ~= 0 then
			module.Meter:Add(player, delta, "Tick")
		end
	end,
})

return Sanity
