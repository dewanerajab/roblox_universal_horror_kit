--!strict
--[[
	FogWake (client)
	Small wisps torn off at both sides of a moving body. They use the same
	emitter pool and limit as the fog and stop when the character stops.
]]

local FogCharacters = require(script.Parent.FogCharacters)
local FogConfig = require(script.Parent.FogConfig)
local FogRenderer = require(script.Parent.FogRenderer)

type Pair = { Left: FogRenderer.Handle, Right: FogRenderer.Handle }

type WakeData = {
	_config: FogConfig.Config,
	_layout: FogConfig.ModeLayout,
	_renderer: FogRenderer.Renderer,
	_pairs: { [FogCharacters.Source]: Pair },
}

local FogWake = {}
FogWake.__index = FogWake

export type Wake = typeof(setmetatable({} :: WakeData, FogWake))

FogWake.EMITTERS_PER_CHARACTER = 2

local START_SPEED = 3
local STOP_SPEED = 1.5
local REFERENCE_SPEED = 16
local UP = Vector3.new(0, 1, 0)

function FogWake.new(config: FogConfig.Config, renderer: FogRenderer.Renderer): Wake
	return setmetatable(
		{
			_config = config,
			_layout = FogConfig.GetLayout(config),
			_renderer = renderer,
			_pairs = {},
		} :: WakeData,
		FogWake
	)
end

local function release(self: Wake, source: FogCharacters.Source)
	local pair = self._pairs[source]
	if pair then
		self._renderer:Release(pair.Left)
		self._renderer:Release(pair.Right)
		self._pairs[source] = nil
	end
end

local function acquire(self: Wake, source: FogCharacters.Source): Pair?
	local left = self._renderer:Acquire("Wake", 1, 1, source.Position)
	if not left then
		return nil
	end
	local right = self._renderer:Acquire("Wake", 1, 1, source.Position)
	if not right then
		self._renderer:Release(left)
		return nil
	end
	local pair = { Left = left, Right = right }
	self._pairs[source] = pair
	return pair
end

function FogWake.Configure(self: Wake, config: FogConfig.Config, rebuild: boolean)
	self._config = config
	self._layout = FogConfig.GetLayout(config)
	if rebuild then
		self:Clear()
	end
end

function FogWake.Step(self: Wake, sources: { FogCharacters.Source })
	local config, renderer = self._config, self._renderer
	local wake = self._layout.Wake
	local baseOpacity = math.min(config.Density * wake.Opacity * config.InteractionSensitivity, 1)

	for _, source in sources do
		local tier = config.DistanceQuality[source.TierIndex]
		local opacity = baseOpacity * source.OpacityScale
		local pair: Pair? = self._pairs[source]
		local threshold = if pair then STOP_SPEED else START_SPEED
		if not config.Enabled or not tier or not tier.Wake or source.Speed < threshold or opacity <= 0 then
			release(self, source)
			continue
		end
		pair = pair or acquire(self, source)
		if pair then
			local velocity = source.Velocity
			local forward = Vector3.new(velocity.X, 0, velocity.Z) / source.Speed
			local right = forward:Cross(UP)
			local center = Vector3.new(source.Position.X, source.FootY + wake.Height, source.Position.Z) + forward * 0.4
			local rate = wake.Rate * math.min(source.Speed / REFERENCE_SPEED, 1.6)
			for side, handle in { [-1] = pair.Left, [1] = pair.Right } do
				renderer:Aim(handle, center + right * (0.9 * side), right * side + forward * 0.35 + UP * 0.2)
				renderer:SetOpacity(handle, opacity)
				renderer:SetRate(handle, rate)
			end
		end
	end

	-- Characters that left or streamed out.
	for source in self._pairs do
		if table.find(sources, source) == nil then
			release(self, source)
		end
	end
end

function FogWake.Clear(self: Wake)
	for source in self._pairs do
		release(self, source)
	end
end

return FogWake
