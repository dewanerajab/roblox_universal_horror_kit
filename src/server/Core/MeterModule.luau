--!strict
--[[
	MeterModule
	Builds a Kernel module around a PlayerMeter, so meter-style systems (Fear,
	Sanity, and later stamina, battery, oxygen) share one implementation of:
	  - tracking players on Player.Joined / Player.Leaving
	  - a tick loop (AutoTick) calling the module's OnTick for every player
	  - replication of each player's own value to that player through
	    RemoteManager ("<Name>.Update"(value, level)) when it changes by at
	    least 1 or changes level
	  - common settings: Max, Initial, Levels, TickInterval, AutoTick, Replicate

	Usage:
		return MeterModule.create({
			Name = "Fear",
			Defaults = { Max = 100, Initial = 0, Levels = { ... } },
			ExtraSettings = { DecayPerSecond = Schema.Number({ Optional = true, Min = 0 }) },
			OnTick = function(module, player, dt) module.Meter:Add(player, -dt) end,
		})

	The returned module exposes: Get, Set, Add, GetLevel, GetAverage,
	GetPlayers, Tick(dt), and module.Meter (the PlayerMeter).
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local PlayerMeter = require(script.Parent.PlayerMeter)
local Schema = require(HorrorKit.Utilities.Schema)

export type Spec = {
	Name: string,
	Dependencies: { string }?,
	OptionalDependencies: { string }?,
	Defaults: { Max: number, Initial: number, Levels: { PlayerMeter.Level } },
	ExtraSettings: { [string]: Schema.SchemaNode }?,
	OnInit: ((module: any, context: CoreTypes.ModuleContext) -> ())?,
	OnTick: ((module: any, player: Player, dt: number) -> ())?,
}

local MeterModule = {}

local LEVEL_SCHEMA = Schema.Array(Schema.Record({
	Name = Schema.String({ MinLength = 1 }),
	Min = Schema.Number(),
}))

function MeterModule.create(spec: Spec): any
	local fields: { [string]: Schema.SchemaNode } = {
		Max = Schema.Number({ Optional = true, Min = 1, Max = 100000 }),
		Initial = Schema.Number({ Optional = true, Min = 0 }),
		Levels = Schema.Array(LEVEL_SCHEMA.Item :: Schema.SchemaNode, { Optional = true }),
		TickInterval = Schema.Number({ Optional = true, Min = 0.05, Max = 10 }),
		AutoTick = Schema.Boolean({ Optional = true }),
		Replicate = Schema.Boolean({ Optional = true }),
	}
	local extra: { [string]: Schema.SchemaNode } = spec.ExtraSettings or {}
	for key, schema in extra do
		fields[key] = schema
	end

	local optional: { string } = table.clone(spec.OptionalDependencies or {})
	local dependencies: { string } = table.clone(spec.Dependencies or {})
	if not table.find(dependencies, "PlayerManager") then
		table.insert(dependencies, "PlayerManager")
	end
	if not table.find(optional, "RemoteManager") and not table.find(dependencies, "RemoteManager") then
		table.insert(optional, "RemoteManager")
	end

	local module: any = {
		Name = spec.Name,
		Dependencies = dependencies,
		OptionalDependencies = optional,
		SettingsSchema = Schema.Record(fields),
		Meter = nil,
		Context = nil,
	}

	local lastSent: { [Player]: { value: number, level: string? } } = {}
	local replicate = true
	local tickInterval = 0.5
	local autoTick = true
	local updateRemote = spec.Name .. ".Update"

	local function send(player: Player, value: number, level: string?)
		local context = module.Context :: CoreTypes.ModuleContext?
		if not replicate or not context or not context.HasModule("RemoteManager") then
			return
		end
		local previous = lastSent[player]
		if previous and math.abs(previous.value - value) < 1 and previous.level == level then
			return
		end
		lastSent[player] = { value = value, level = level }
		context.GetModule("RemoteManager"):FireClient(updateRemote, player, value, level)
	end

	function module.Init(self: any, context: CoreTypes.ModuleContext)
		self.Context = context
		lastSent = {}
		local settings = context.Settings
		replicate = settings.Replicate ~= false
		tickInterval = settings.TickInterval or 0.5
		autoTick = settings.AutoTick ~= false
		local max = settings.Max or spec.Defaults.Max
		self.Meter = PlayerMeter.new({
			Name = spec.Name,
			Min = 0,
			Max = max,
			Initial = settings.Initial or math.min(spec.Defaults.Initial, max),
			Levels = settings.Levels or spec.Defaults.Levels,
			Events = context.Events,
			OnChanged = send,
		})
		if replicate and context.HasModule("RemoteManager") then
			context.GetModule("RemoteManager"):DeclareEvent(updateRemote)
		end
		context.Trove:Add(context.Events:Subscribe("Player.Joined", function(player: Player)
			self.Meter:Track(player)
			local value = self.Meter:Get(player) :: number
			send(player, value, self.Meter:LevelFor(value))
		end))
		context.Trove:Add(context.Events:Subscribe("Player.Leaving", function(player: Player)
			self.Meter:Untrack(player)
			lastSent[player] = nil
		end))
		if spec.OnInit then
			spec.OnInit(self, context)
		end
	end

	function module.Start(self: any, context: CoreTypes.ModuleContext)
		if autoTick and spec.OnTick then
			context.Trove:Add(task.spawn(function()
				while true do
					local dt = task.wait(tickInterval)
					self:Tick(dt)
				end
			end))
		end
	end

	function module.Destroy(self: any)
		if self.Meter then
			self.Meter:Clear()
		end
		self.Context = nil
	end

	-- Advances the meter by dt seconds for every tracked player.
	function module.Tick(self: any, dt: number)
		local onTick = spec.OnTick
		if not onTick or not self.Meter then
			return
		end
		for _, player in self.Meter:GetPlayers() do
			onTick(self, player, dt)
		end
	end

	function module.Get(self: any, player: Player): number?
		return self.Meter:Get(player)
	end

	function module.Set(self: any, player: Player, value: number, source: string?): number?
		return self.Meter:Set(player, value, source)
	end

	function module.Add(self: any, player: Player, delta: number, source: string?): number?
		return self.Meter:Add(player, delta, source)
	end

	function module.GetLevel(self: any, player: Player): string?
		return self.Meter:GetLevel(player)
	end

	function module.GetAverage(self: any): number
		return self.Meter:GetAverage()
	end

	function module.GetPlayers(self: any): { Player }
		return self.Meter:GetPlayers()
	end

	return module
end

return table.freeze(MeterModule)
