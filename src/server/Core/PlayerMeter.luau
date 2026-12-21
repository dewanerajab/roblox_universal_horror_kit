--!strict
--[[
	PlayerMeter
	A clamped per-player number with named levels. Fear and Sanity are both
	PlayerMeters; future meters (stamina, battery, oxygen) can reuse it.

	Events published on the EventManager, using the meter's Name as domain:
		<Name>.Changed(player, newValue, oldValue, source)
		<Name>.LevelChanged(player, newLevel, oldLevel)
		<Name>.ReachedMin(player)  /  <Name>.ReachedMax(player)

	Usage:
		local fear = PlayerMeter.new({
			Name = "Fear", Min = 0, Max = 100, Initial = 0,
			Levels = { { Name = "Calm", Min = 0 }, { Name = "Scared", Min = 50 } },
			Events = context.Events,
		})
		fear:Track(player)
		fear:Add(player, 20, "Jumpscare")
		fear:GetLevel(player) --> "Calm"
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local EventManager = require(ReplicatedStorage.HorrorKit.Core.EventManager)

export type Level = { Name: string, Min: number }

export type Options = {
	Name: string,
	Min: number?,
	Max: number?,
	Initial: number?,
	Levels: { Level }?,
	Events: EventManager.EventManager,
	OnChanged: ((player: Player, value: number, level: string?) -> ())?,
}

local PlayerMeter = {}
PlayerMeter.__index = PlayerMeter

type PlayerMeterData = {
	Name: string,
	Min: number,
	Max: number,
	Initial: number,
	_levels: { Level },
	_values: { [Player]: number },
	_events: EventManager.EventManager,
	_onChanged: ((player: Player, value: number, level: string?) -> ())?,
}

export type PlayerMeter = typeof(setmetatable({} :: PlayerMeterData, PlayerMeter))

function PlayerMeter.new(options: Options): PlayerMeter
	local min = options.Min or 0
	local max = options.Max or 100
	assert(max > min, options.Name .. ": Max must be greater than Min")
	local levels: { Level } = table.clone(options.Levels or {})
	table.sort(levels, function(a, b)
		return a.Min < b.Min
	end)
	return setmetatable(
		{
			Name = options.Name,
			Min = min,
			Max = max,
			Initial = math.clamp(options.Initial or min, min, max),
			_levels = levels,
			_values = {},
			_events = options.Events,
			_onChanged = options.OnChanged,
		} :: PlayerMeterData,
		PlayerMeter
	)
end

-- Level name for a value: the highest level whose Min <= value.
function PlayerMeter.LevelFor(self: PlayerMeter, value: number): string?
	local result: string? = nil
	for _, level in self._levels do
		if value >= level.Min then
			result = level.Name
		end
	end
	return result
end

function PlayerMeter.Track(self: PlayerMeter, player: Player)
	if self._values[player] == nil then
		self._values[player] = self.Initial
	end
end

function PlayerMeter.Untrack(self: PlayerMeter, player: Player)
	self._values[player] = nil
end

function PlayerMeter.IsTracked(self: PlayerMeter, player: Player): boolean
	return self._values[player] ~= nil
end

function PlayerMeter.Get(self: PlayerMeter, player: Player): number?
	return self._values[player]
end

function PlayerMeter.GetLevel(self: PlayerMeter, player: Player): string?
	local value = self._values[player]
	return if value then self:LevelFor(value) else nil
end

--[[
	Sets the value (clamped). Untracked players are ignored. Returns the new
	value, or nil for untracked players.
]]
function PlayerMeter.Set(self: PlayerMeter, player: Player, value: number, source: string?): number?
	local old = self._values[player]
	if old == nil or value ~= value then
		return nil
	end
	local new = math.clamp(value, self.Min, self.Max)
	if new == old then
		return new
	end
	self._values[player] = new
	local events = self._events
	events:Publish(self.Name .. ".Changed", player, new, old, source)
	local oldLevel = self:LevelFor(old)
	local newLevel = self:LevelFor(new)
	if oldLevel ~= newLevel then
		events:Publish(self.Name .. ".LevelChanged", player, newLevel, oldLevel)
	end
	if new == self.Min and old ~= self.Min then
		events:Publish(self.Name .. ".ReachedMin", player)
	elseif new == self.Max and old ~= self.Max then
		events:Publish(self.Name .. ".ReachedMax", player)
	end
	local onChanged = self._onChanged
	if onChanged then
		onChanged(player, new, newLevel)
	end
	return new
end

function PlayerMeter.Add(self: PlayerMeter, player: Player, delta: number, source: string?): number?
	local current = self._values[player]
	if current == nil then
		return nil
	end
	return self:Set(player, current + delta, source)
end

function PlayerMeter.GetPlayers(self: PlayerMeter): { Player }
	local result = {}
	for player in self._values do
		table.insert(result, player)
	end
	return result
end

-- Average over tracked players (Min when nobody is tracked).
function PlayerMeter.GetAverage(self: PlayerMeter): number
	local total, count = 0, 0
	for _, value in self._values do
		total += value
		count += 1
	end
	return if count == 0 then self.Min else total / count
end

function PlayerMeter.Clear(self: PlayerMeter)
	table.clear(self._values)
end

return PlayerMeter
