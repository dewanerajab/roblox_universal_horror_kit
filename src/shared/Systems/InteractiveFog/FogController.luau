--!strict
--[[
	FogController (client)
	Runs the fog on this client with a single Heartbeat connection:
	characters -> plan (only when needed) -> wake -> puffs.
	One controller draws the fog of every player, not just the local one.
]]

local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local FogCharacters = require(script.Parent.FogCharacters)
local FogConfig = require(script.Parent.FogConfig)
local FogField = require(script.Parent.FogField)
local FogRenderer = require(script.Parent.FogRenderer)
local FogWake = require(script.Parent.FogWake)

export type SourceStats = {
	Name: string,
	Distance: number,
	Tier: number, -- 0 = no fog at this distance
	Speed: number,
	Puffs: number,
	DisturbedPuffs: number,
	LargestDisplacement: number,
}

export type Stats = {
	ActiveEmitters: number,
	CreatedEmitters: number,
	MaximumEmitters: number,
	Puffs: number,
	UpdatedPuffs: number, -- simulated in the last update
	UpdateMs: number, -- smoothed script time per update
	Sources: { SourceStats },
}

type ControllerData = {
	_config: FogConfig.Config,
	_maximum: number,
	_renderer: FogRenderer.Renderer,
	_characters: FogCharacters.Characters,
	_field: FogField.Field,
	_wake: FogWake.Wake,
	_connection: RBXScriptConnection?,
	_accumulated: number,
	_planAge: number,
	_dirty: boolean,
	_plannedAt: { [FogCharacters.Source]: Vector3 },
	_updateMs: number,
}

local FogController = {}
FogController.__index = FogController

export type Controller = typeof(setmetatable({} :: ControllerData, FogController))

local MAX_STEP = 0.1
local PLAN_INTERVAL = 0.1 -- at most ten plans per second
local PLAN_REFRESH = 2 -- seconds; picks up map changes while everyone stands still
local PLAN_DISTANCE = 0.4 -- part of a cell a character walks before planning again

-- Changing one of these replaces the puffs; all others apply to living fog.
local REBUILD_FIELDS = {
	"FogMode",
	"ParticleLifetime",
	"ParticleSpeed",
	"Color",
	"LightInfluence",
	"Texture",
	"Modes",
}

local function isMobile(): boolean
	return UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
end

-- The settings this device really uses. On touch devices MobileQuality lowers
-- the emitter limit and the fog area, so fewer particles are drawn as well.
local function forDevice(config: FogConfig.Config): FogConfig.Config
	if not isMobile() or config.MobileQuality >= 1 then
		return config
	end
	local result = table.clone(config)
	result.MaximumActiveEmitters = math.max(math.floor(config.MaximumActiveEmitters * config.MobileQuality), 4)
	result.FogRadius = config.FogRadius * math.sqrt(config.MobileQuality)
	return result
end

local function same(a: any, b: any): boolean
	if type(a) ~= "table" or type(b) ~= "table" then
		return a == b
	end
	for key, value in a do
		if not same(value, b[key]) then
			return false
		end
	end
	for key in b do
		if a[key] == nil then
			return false
		end
	end
	return true
end

-- connect = false leaves out the Heartbeat connection (tests call Update).
function FogController.new(settings: FogConfig.Config, connect: boolean?): Controller
	local config = forDevice(settings)
	local maximum = config.MaximumActiveEmitters
	local renderer = FogRenderer.new(config, maximum)
	local self = setmetatable(
		{
			_config = config,
			_maximum = maximum,
			_renderer = renderer,
			_characters = FogCharacters.new(config),
			_field = FogField.new(config, renderer),
			_wake = FogWake.new(config, renderer),
			_connection = nil,
			_accumulated = 0,
			_planAge = math.huge,
			_dirty = true,
			_plannedAt = {},
			_updateMs = 0,
		} :: ControllerData,
		FogController
	)
	if connect ~= false then
		self._connection = RunService.Heartbeat:Connect(function(dt: number)
			self._accumulated += dt
			-- The tolerance keeps 1/30 s at 60 fps on every second frame.
			if self._accumulated + 0.002 >= self._config.UpdateInterval then
				local step = self._accumulated
				self._accumulated = 0
				self:Update(step)
			end
		end)
	end
	return self
end

function FogController.Configure(self: Controller, settings: FogConfig.Config)
	local config = forDevice(settings)
	local previous = self._config
	local rebuild = false
	for _, field in REBUILD_FIELDS do
		if not same((previous :: any)[field], (config :: any)[field]) then
			rebuild = true
			break
		end
	end
	self._config = config
	self._maximum = config.MaximumActiveEmitters
	self._renderer:Configure(config, self._maximum, rebuild)
	self._characters:Configure(config)
	self._field:Configure(config, rebuild)
	self._wake:Configure(config, rebuild)
	self._dirty = true
end

-- True when a character walked far enough that other cells need fog.
local function hasTravelled(self: Controller, sources: { FogCharacters.Source }): boolean
	local limit = FogConfig.GetLayout(self._config).Spacing * PLAN_DISTANCE
	for _, source in sources do
		local planned = self._plannedAt[source]
		if source.TierIndex > 0 and (not planned or (source.Position - planned).Magnitude > limit) then
			return true
		end
	end
	return false
end

local function plan(self: Controller, sources: { FogCharacters.Source })
	self._planAge = 0
	table.clear(self._plannedAt)
	if not self._config.Enabled then
		self._dirty = self._field:Plan({}, 0)
		return
	end
	local wakeReserve = 0
	for _, source in sources do
		self._plannedAt[source] = source.Position
		local tier = self._config.DistanceQuality[source.TierIndex]
		if tier and tier.Wake then
			wakeReserve += FogWake.EMITTERS_PER_CHARACTER
		end
	end
	-- With many players the wakes never take more than a quarter of the limit.
	wakeReserve = math.min(wakeReserve, math.floor(self._maximum / 4))
	self._dirty = self._field:Plan(sources, self._maximum - wakeReserve)
end

function FogController.Update(self: Controller, dt: number)
	if dt <= 0 then
		return
	end
	-- Switched off and fully faded out: nothing to do.
	if not self._config.Enabled and not self._dirty and self._renderer:GetCounts() == 0 then
		self._field:Rest()
		self._updateMs = 0
		return
	end
	local started = os.clock()
	dt = math.min(dt, MAX_STEP)

	local camera = workspace.CurrentCamera
	local cameraPosition = if camera then camera.CFrame.Position else Vector3.new(0, 0, 0)

	self._renderer:Advance(dt)
	if self._characters:Update(dt, cameraPosition) then
		self._dirty = true
	end
	local sources = self._characters:GetSources()

	self._planAge += dt
	if
		self._planAge >= PLAN_INTERVAL
		and (self._dirty or self._planAge >= PLAN_REFRESH or hasTravelled(self, sources))
	then
		plan(self, sources)
	end
	self._wake:Step(sources)
	self._field:Step(dt, sources, cameraPosition)

	self._updateMs += ((os.clock() - started) * 1000 - self._updateMs) * 0.05
end

-- Calms all fog immediately.
function FogController.Reset(self: Controller)
	self._field:Calm()
	self._wake:Clear()
	self._dirty = true
end

function FogController.GetStats(self: Controller): Stats
	local active, created = self._renderer:GetCounts()
	local puffs, updated = self._field:GetCounts()
	local sources: { SourceStats } = {}
	for _, source in self._characters:GetSources() do
		local count, disturbed, displacement =
			self._field:Measure(source.Position, math.min(self._config.FogRadius, 10))
		table.insert(sources, {
			Name = source.Player.Name,
			Distance = source.Distance,
			Tier = source.TierIndex,
			Speed = source.Speed,
			Puffs = count,
			DisturbedPuffs = disturbed,
			LargestDisplacement = displacement,
		})
	end
	return {
		ActiveEmitters = active,
		CreatedEmitters = created,
		MaximumEmitters = self._maximum,
		Puffs = puffs,
		UpdatedPuffs = updated,
		UpdateMs = self._updateMs,
		Sources = sources,
	}
end

function FogController.Destroy(self: Controller)
	if self._connection then
		self._connection:Disconnect()
		self._connection = nil
	end
	self._wake:Clear()
	self._field:Clear()
	self._characters:Clear()
	self._renderer:Destroy()
end

return FogController
