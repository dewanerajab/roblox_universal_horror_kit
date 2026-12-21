--!strict
--[[
	Fear (server, opt-in: Modules = { Fear = true })
	Short-term fear per player, 0..Max (default 100). Rises from scares
	(Jumpscare, AI chases, Event Director) and decays back to 0 after a calm
	delay. Other systems react to Fear.* events instead of calling Fear.

	API (Dependencies or OptionalDependencies = { "Fear" }):
		fear:Add(player, amount, source?)   fear:Set(player, value, source?)
		fear:Get(player)  fear:GetLevel(player)  fear:GetAverage()

	Events: Fear.Changed, Fear.LevelChanged, Fear.ReachedMax, Fear.ReachedMin
	Remote to the owning client: Fear.Update(value, level)

	Settings (ModuleSettings.Fear): Max, Initial, Levels, TickInterval,
	AutoTick, Replicate (see MeterModule), plus
		DecayPerSecond  number (default 4)
		DecayDelay      seconds without new fear before decay starts (default 3)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local MeterModule = require(script.Parent.Parent.Parent.Core.MeterModule)
local Schema = require(ReplicatedStorage.HorrorKit.Utilities.Schema)

local sinceIncrease: { [Player]: number } = {}
local decayPerSecond = 4
local decayDelay = 3

local Fear = MeterModule.create({
	Name = "Fear",
	Defaults = {
		Max = 100,
		Initial = 0,
		Levels = {
			{ Name = "Calm", Min = 0 },
			{ Name = "Uneasy", Min = 25 },
			{ Name = "Scared", Min = 50 },
			{ Name = "Terrified", Min = 80 },
		},
	},
	ExtraSettings = {
		DecayPerSecond = Schema.Number({ Optional = true, Min = 0, Max = 1000 }),
		DecayDelay = Schema.Number({ Optional = true, Min = 0, Max = 600 }),
	},
	OnInit = function(_module, context)
		sinceIncrease = {}
		decayPerSecond = context.Settings.DecayPerSecond or 4
		decayDelay = context.Settings.DecayDelay or 3
		context.Trove:Add(context.Events:Subscribe("Fear.Changed", function(player, new, old)
			if new > old then
				sinceIncrease[player] = 0
			end
		end))
		context.Trove:Add(context.Events:Subscribe("Player.Leaving", function(player)
			sinceIncrease[player] = nil
		end))
	end,
	OnTick = function(module, player, dt)
		local calm = (sinceIncrease[player] or math.huge) + dt
		sinceIncrease[player] = calm
		if calm >= decayDelay and decayPerSecond > 0 then
			module.Meter:Add(player, -decayPerSecond * dt, "Decay")
		end
	end,
})

return Fear
