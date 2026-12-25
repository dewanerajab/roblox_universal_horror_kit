--!strict
--[[
	FogRenderer (client)
	The only file that creates or changes Instances for the fog.

	One invisible anchored part at the world origin holds a pool of Attachments,
	each with one ParticleEmitter. Emitters are created on demand up to the
	limit, reused, and destroyed only by Destroy.

	Puff emitters use LockedToPart: their living particles move with the
	Attachment. That is what lets the simulation really push fog aside; Roblox
	has no API to move single particles.
]]

local FogConfig = require(script.Parent.FogConfig)

export type Handle = {
	Attachment: Attachment,
	Emitter: ParticleEmitter,
	Style: string,
	Revision: number,
	Level: number, -- quantised opacity currently on the emitter
	Rate: number,
	Pooled: boolean,
	ReadyAt: number, -- time when the last particle of the previous use is gone
}

type RendererData = {
	_config: FogConfig.Config,
	_layout: FogConfig.ModeLayout,
	_revision: number,
	_host: Part,
	_free: { Handle },
	_active: number,
	_created: number,
	_maximum: number,
	_clock: number,
}

local FogRenderer = {}
FogRenderer.__index = FogRenderer

export type Renderer = typeof(setmetatable({} :: RendererData, FogRenderer))

local OPACITY_LEVELS = 48
local SURFACE_OFFSET = 1 -- studs
local WAKE_LIFETIME = NumberRange.new(0.8, 1.5)
FogRenderer.HOST_NAME = "HorrorKitFog"

-- Opacity curves are shared by all emitters, so changing opacity never allocates.
local opacityCurves: { [number]: NumberSequence } = {}
for level = 0, OPACITY_LEVELS do
	local peak = 1 - level / OPACITY_LEVELS
	opacityCurves[level] = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.18, peak),
		NumberSequenceKeypoint.new(0.6, peak),
		NumberSequenceKeypoint.new(1, 1),
	})
end

local function createHost(): Part
	local host = Instance.new("Part")
	host.Name = FogRenderer.HOST_NAME
	host.Anchored = true
	host.CanCollide = false
	host.CanTouch = false
	host.CanQuery = false
	host.CastShadow = false
	host.Transparency = 1
	host.Size = Vector3.new(1, 1, 1)
	host.CFrame = CFrame.new()
	host.Parent = workspace
	return host
end

function FogRenderer.new(config: FogConfig.Config, maximum: number): Renderer
	return setmetatable(
		{
			_config = config,
			_layout = FogConfig.GetLayout(config),
			_revision = 1,
			_host = createHost(),
			_free = {},
			_active = 0,
			_created = 0,
			_maximum = maximum,
			_clock = 0,
		} :: RendererData,
		FogRenderer
	)
end

-- With restyle, emitters take the new look the next time they are acquired.
function FogRenderer.Configure(self: Renderer, config: FogConfig.Config, maximum: number, restyle: boolean)
	self._config = config
	self._layout = FogConfig.GetLayout(config)
	self._maximum = maximum
	if restyle then
		self._revision += 1
	end
end

function FogRenderer.Advance(self: Renderer, dt: number)
	self._clock += dt
end

local function applyStyle(self: Renderer, handle: Handle, style: string, scale: number, brightness: number)
	local config, layout, emitter = self._config, self._layout, handle.Emitter
	emitter.Texture = config.Texture
	emitter.Color = ColorSequence.new(
		Color3.fromRGB(config.Color[1] * brightness, config.Color[2] * brightness, config.Color[3] * brightness)
	)
	emitter.LightInfluence = config.LightInfluence
	emitter.LightEmission = 0
	emitter.Rotation = NumberRange.new(0, 360)
	if style == "Wake" then
		local size = layout.Wake.Size
		emitter.LockedToPart = false
		emitter.Lifetime = WAKE_LIFETIME
		emitter.Speed = NumberRange.new(1.5, 3.5)
		emitter.SpreadAngle = Vector2.new(35, 25)
		emitter.Drag = 2
		emitter.RotSpeed = NumberRange.new(-70, 70)
		emitter.Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, size * 0.5),
			NumberSequenceKeypoint.new(1, size * 1.6),
		})
	else
		emitter.LockedToPart = true
		emitter.Lifetime = NumberRange.new(config.ParticleLifetime * 0.6, config.ParticleLifetime)
		emitter.Speed = NumberRange.new(config.ParticleSpeed * 0.5, config.ParticleSpeed)
		emitter.SpreadAngle = Vector2.new(180, 180)
		emitter.Drag = 0
		emitter.RotSpeed = NumberRange.new(-12, 12)
		emitter.Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, layout.SizeMin * scale),
			NumberSequenceKeypoint.new(1, layout.SizeMax * scale),
		})
	end
	-- Drawn slightly towards the camera, so the straight line where a particle
	-- meets the floor or a wall falls on its soft edge.
	emitter.ZOffset = SURFACE_OFFSET
	handle.Style = style .. scale .. ":" .. brightness
	handle.Revision = self._revision
end

local function create(self: Renderer): Handle
	local attachment = Instance.new("Attachment")
	attachment.Name = "Fog"
	local emitter = Instance.new("ParticleEmitter")
	emitter.Enabled = false
	emitter.Rate = 0
	emitter.EmissionDirection = Enum.NormalId.Front
	emitter.Parent = attachment
	attachment.Parent = self._host
	self._created += 1
	return {
		Attachment = attachment,
		Emitter = emitter,
		Style = "",
		Revision = 0,
		Level = -1,
		Rate = 0,
		Pooled = true,
		ReadyAt = 0,
	}
end

--[[
	Takes an emitter from the pool, or returns nil when the limit is reached.
	style: "Puff" or "Wake"; scale and brightness: of the puffs. The emitter is placed but does not emit yet.
]]
function FogRenderer.Acquire(
	self: Renderer,
	style: string,
	scale: number,
	brightness: number,
	position: Vector3
): Handle?
	if self._active >= self._maximum then
		return nil
	end
	-- Prefer a free emitter that already has this style; released first, reused first.
	local key = style .. scale .. ":" .. brightness
	local index: number? = nil
	for candidate, handle in self._free do
		if handle.ReadyAt <= self._clock then
			if handle.Style == key and handle.Revision == self._revision then
				index = candidate
				break
			end
			index = index or candidate
		end
	end
	local handle: Handle
	if index then
		handle = table.remove(self._free, index) :: Handle
	elseif self._created < self._maximum then
		handle = create(self)
	else
		return nil -- every pooled emitter is still fading out
	end
	handle.Emitter:Clear()
	if handle.Style ~= key or handle.Revision ~= self._revision then
		applyStyle(self, handle, style, scale, brightness)
	end
	handle.Pooled = false
	handle.Attachment.Position = position
	self._active += 1
	return handle
end

-- Stops emission and returns the emitter to the pool. Living wake wisps finish on their own.
function FogRenderer.Release(self: Renderer, handle: Handle)
	if handle.Pooled then
		return
	end
	handle.Pooled = true
	handle.Emitter.Enabled = false
	if handle.Emitter.LockedToPart then
		handle.Emitter:Clear() -- puffs are only released once they are invisible
		handle.ReadyAt = 0
	else
		handle.ReadyAt = self._clock + WAKE_LIFETIME.Max
	end
	self._active -= 1
	table.insert(self._free, handle)
	-- The limit was lowered: drop surplus emitters instead of keeping them.
	if self._created > self._maximum then
		table.remove(self._free)
		handle.Attachment:Destroy()
		self._created -= 1
	end
end

-- The host sits at the world origin, so Position is a world position.
function FogRenderer.Move(_self: Renderer, handle: Handle, position: Vector3)
	handle.Attachment.Position = position
end

function FogRenderer.Aim(_self: Renderer, handle: Handle, position: Vector3, direction: Vector3)
	handle.Attachment.CFrame = CFrame.lookAt(position, position + direction)
end

-- opacity 0..1, applied to living particles too. Returns the quantised level.
function FogRenderer.SetOpacity(_self: Renderer, handle: Handle, opacity: number): number
	local level = math.clamp(math.round(opacity * OPACITY_LEVELS), 0, OPACITY_LEVELS)
	if level ~= handle.Level then
		handle.Level = level
		handle.Emitter.Transparency = opacityCurves[level]
	end
	return level
end

function FogRenderer.SetRate(_self: Renderer, handle: Handle, rate: number)
	-- Small changes are not worth a property write.
	if rate == 0 or math.abs(rate - handle.Rate) > 0.1 * math.max(rate, 0.5) then
		handle.Rate = rate
		handle.Emitter.Rate = rate
	end
	local enabled = rate > 0
	if handle.Emitter.Enabled ~= enabled then
		handle.Emitter.Enabled = enabled
	end
end

-- Stops emission and removes living particles, so nothing is drawn.
function FogRenderer.Hide(self: Renderer, handle: Handle)
	self:SetRate(handle, 0)
	handle.Emitter:Clear()
end

function FogRenderer.Burst(_self: Renderer, handle: Handle, count: number)
	handle.Emitter:Emit(count)
end

function FogRenderer.GetCounts(self: Renderer): (number, number)
	return self._active, self._created
end

function FogRenderer.Destroy(self: Renderer)
	self._host:Destroy()
	table.clear(self._free)
	self._active = 0
	self._created = 0
	self._maximum = 0
end

return FogRenderer
