--!strict
--[[
	FogField (client)
	The fog itself: which puffs exist, where their home is, and how they move.

	Puffs live on a fixed grid in the world, not on the character. Walking moves
	the character through fog that stays where it is; cells that enter the
	radius get a puff and cells that leave it fade out. The grid and its jitter
	depend only on world coordinates, so every client builds the same fog, and
	characters that stand close together share puffs instead of doubling them.
]]

local FogCharacters = require(script.Parent.FogCharacters)
local FogConfig = require(script.Parent.FogConfig)
local FogInteraction = require(script.Parent.FogInteraction)
local FogRenderer = require(script.Parent.FogRenderer)

-- How far a puff may move along each axis before it reaches a wall.
type Room = { MinX: number, MaxX: number, MinZ: number, MaxZ: number }

type Puff = {
	Handle: FogRenderer.Handle,
	Slots: { [number]: Puff }, -- the column's puff list this puff is in
	Layer: number,
	Column: Column,
	Home: Vector3,
	Motion: FogInteraction.Motion,
	Side: number, -- -1 or 1
	Phase: number, -- 0..2 pi, desynchronises the idle drift
	Turn: number, -- spreads low-rate updates over several ticks
	Every: number,
	Scale: number, -- size relative to the near tier
	Fade: number,
	Target: number, -- fade target; 0 = retiring
	Pending: number, -- seconds since the last simulation
	Asleep: boolean,
	Shown: boolean, -- false: emits nothing, so it costs no drawing
}

type Column = {
	X: number,
	Z: number,
	GroundY: number?, -- nil: no ground found here
	FootY: number, -- height the ground search started from
	Stamp: number, -- plan in which the column was chosen to have fog
	Seen: number, -- plan in which any character asked for it
	Open: boolean?, -- false: behind a wall; nil: not checked yet
	CheckedBy: FogCharacters.Source?,
	CheckedFrom: Vector3,
	CheckedAt: number,
	Room: Room?, -- free space to the sides, when a wall is near
	Puffs: { [number]: Puff }, -- by layer
}

type Candidate = {
	Source: FogCharacters.Source,
	IX: number,
	IZ: number,
	X: number,
	Z: number,
	Stride: number,
	SizeScale: number,
	Brightness: number,
	Edge: number, -- opacity of the lowest layer here
	Upper: number, -- opacity of the layers above it
	Priority: number,
}

type FieldData = {
	_config: FogConfig.Config,
	_layout: FogConfig.ModeLayout,
	_renderer: FogRenderer.Renderer,
	_grids: { [number]: { [number]: { Column } } }, -- [stride, size, brightness][cell key]
	_puffs: { Puff },
	_stamp: number,
	_clock: number,
	_tick: number,
	_turns: number,
	_updated: number,
	_params: RaycastParams,
	_wallParams: RaycastParams,
}

local FogField = {}
FogField.__index = FogField

export type Field = typeof(setmetatable({} :: FieldData, FogField))

local JITTER = 0.32 -- part of a cell
local FLOOR_TOLERANCE = 10 -- studs; larger height differences are separate floors
local RAY_UP = 4
local RAY_DOWN = FLOOR_TOLERANCE -- covers a normal jump, so fog stays while a character is in the air
local MIN_OPACITY = 0.02
local FADE_SPEED = 1.5 -- 1/s
local EDGE_START = 0.45 -- part of the radius where the fog starts to thin out
local EDGE_MINIMUM = 0.1
local EDGE_NOISE = 0.7
local NOISE_SIZE = 9 -- studs
local MAX_NEW_COLUMNS = 24 -- per planning pass, bounds raycasts and emitter creation
local IDLE_EVERY = 4
local DRIFT = 0.25 -- studs
local THINNING = 0.95 -- how much a fully disturbed puff thins out
local CAMERA_CLEAR = 3.5
local CAMERA_FULL = 8
-- Fog at the feet is mostly below the screen, and it is where players see their
-- own body part the fog, so it may come closer.
local CAMERA_BELOW = 2 -- studs under the camera
local CAMERA_CLEAR_BELOW = 2.5
local CAMERA_FULL_BELOW = 5
local WALL_HEIGHT = 4.5 -- studs above the ground; lower obstacles do not stop fog
local WALL_MARGIN = 2.4 -- distance puffs keep from a wall behind them
local WALL_DETOUR = 4 -- fog flows around obstacles narrower than about twice this
local WALL_RECHECK_DISTANCE = 4 -- studs a character walks before a cell is checked again
local WALL_RECHECK_TIME = 3 -- seconds, for cells behind a wall (a door may open)
local MAX_WALL_CHECKS = 24 -- per planning pass
local LIMB_STRENGTH = 0.7 -- a hand or foot moves less air than the body
local TAU = math.pi * 2
local ZERO = Vector3.new(0, 0, 0)

function FogField.new(config: FogConfig.Config, renderer: FogRenderer.Renderer): Field
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.RespectCanCollide = true
	params.IgnoreWater = false
	local wallParams = RaycastParams.new()
	wallParams.FilterType = Enum.RaycastFilterType.Exclude
	wallParams.RespectCanCollide = true
	wallParams.IgnoreWater = true
	return setmetatable(
		{
			_config = config,
			_layout = FogConfig.GetLayout(config),
			_renderer = renderer,
			_grids = {},
			_puffs = {},
			_stamp = 0,
			_clock = 0,
			_tick = 0,
			_turns = 0,
			_updated = 0,
			_params = params,
			_wallParams = wallParams,
		} :: FieldData,
		FogField
	)
end

-- Repeatable pseudo-random number in [0, 1) for a cell.
local function hash(ix: number, iz: number, salt: number): number
	local value = math.sin(ix * 127.1 + iz * 311.7 + salt * 74.7) * 43758.5453
	return value - math.floor(value)
end

local function cellKey(ix: number, iz: number): number
	return (ix + 0x100000) * 0x200000 + (iz + 0x100000)
end

--[[
	Applies new settings. With rebuild, all current puffs fade out and new ones
	take their place; without it only values read every update change.
]]
function FogField.Configure(self: Field, config: FogConfig.Config, rebuild: boolean)
	self._config = config
	self._layout = FogConfig.GetLayout(config)
	if rebuild then
		for _, puff in self._puffs do
			puff.Target = 0
		end
		self._grids = {}
	end
end

local function byPriority(a: Candidate, b: Candidate): boolean
	return a.Priority < b.Priority
end

local function gather(self: Field, sources: { FogCharacters.Source }): { Candidate }
	local config, layout = self._config, self._layout
	local candidates: { Candidate } = {}
	for _, source in sources do
		local tier = config.DistanceQuality[source.TierIndex]
		if not tier then
			continue
		end
		local radius = config.FogRadius * tier.RadiusScale
		local cell = layout.Spacing * tier.Stride
		local px, pz = source.Position.X, source.Position.Z
		-- Fewer puffs (Stride) are larger. Larger puffs overlap more, so each is
		-- fainter and the fog as a whole keeps its density.
		local sizeScale = tier.SizeScale * tier.Stride ^ 0.75
		local opacity = source.OpacityScale / (tier.SizeScale * tier.SizeScale)
		local own: { Candidate } = {}
		for ix = math.floor((px - radius) / cell), math.floor((px + radius) / cell) do
			for iz = math.floor((pz - radius) / cell), math.floor((pz + radius) / cell) do
				local x = (ix + 0.5 + (hash(ix, iz, 1) - 0.5) * 2 * JITTER) * cell
				local z = (iz + 0.5 + (hash(ix, iz, 2) - 0.5) * 2 * JITTER) * cell
				local ratio = math.sqrt((x - px) ^ 2 + (z - pz) ^ 2) / radius
				if ratio <= 1 then
					-- Large soft patches in the world bend the outline, so the fog
					-- does not end in a circle that marks where a player is.
					local shape = ratio * (1 - EDGE_NOISE * math.noise(x / NOISE_SIZE, z / NOISE_SIZE, 0.5))
					local edge = math.clamp((1 - shape) / (1 - EDGE_START), 0, 1)
					edge = edge * edge * (3 - 2 * edge)
					table.insert(own, {
						Source = source,
						IX = ix,
						IZ = iz,
						X = x,
						Z = z,
						Stride = tier.Stride,
						SizeScale = sizeScale,
						Brightness = tier.Brightness,
						Edge = (EDGE_MINIMUM + (1 - EDGE_MINIMUM) * edge) * opacity,
						-- Tall fog hugs the body and slopes down outwards; from afar a
						-- high wall of fog would read as a clump.
						Upper = edge * opacity * source.OpacityScale,
						Priority = ratio,
					})
				end
			end
		end
		-- Characters take turns, closest cell first. When the emitter limit is
		-- reached everyone keeps the fog around the body and loses the outer
		-- rings; near characters and the local player get more turns.
		table.sort(own, byPriority)
		local share = source.TierIndex * (if source.IsLocal then 0.7 else 1)
		for rank, candidate in own do
			candidate.Priority = rank * share
			table.insert(candidates, candidate)
		end
	end
	table.sort(candidates, byPriority)
	return candidates
end

local function findGround(self: Field, x: number, z: number, footY: number): number?
	local origin = Vector3.new(x, footY + RAY_UP, z)
	local hit = workspace:Raycast(origin, Vector3.new(0, -(RAY_UP + RAY_DOWN), 0), self._params)
	if not hit then
		return nil
	end
	-- A monster or NPC is not ground.
	local model = hit.Instance:FindFirstAncestorOfClass("Model")
	if model and model:FindFirstChildOfClass("Humanoid") then
		return footY
	end
	return hit.Position.Y
end

-- Distance to the first wall between two points, or nil when the way is free.
local function wallBetween(self: Field, from: Vector3, to: Vector3, extra: number): number?
	local way = to - from
	local length = way.Magnitude
	if length < 0.1 then
		return nil
	end
	local hit = workspace:Raycast(from, way * ((length + extra) / length), self._wallParams)
	return if hit then (hit.Position - from).Magnitude else nil
end

--[[
	Is the column on the same side of the walls as the character? A blocked
	straight line still counts as open when the way around one side is free, so
	pillars and trees do not cut holes into the fog.
	For new columns, puffs close to a wall are moved away from it.
]]
local function checkWalls(self: Field, column: Column, source: FogCharacters.Source): boolean
	local from = Vector3.new(source.Position.X, source.FootY + WALL_HEIGHT, source.Position.Z)
	local to = Vector3.new(column.X, column.GroundY :: number + WALL_HEIGHT, column.Z)
	local length = (to - from).Magnitude
	local wall = wallBetween(self, from, to, WALL_MARGIN)
	if not wall then
		return true
	end
	if wall >= length then
		if next(column.Puffs) == nil then
			local back = math.min(length + WALL_MARGIN - wall, length) / length
			column.X += (from.X - to.X) * back
			column.Z += (from.Z - to.Z) * back
		end
		return true
	end
	local middle = (from + to) / 2
	local across = Vector3.new(to.Z - from.Z, 0, from.X - to.X).Unit * WALL_DETOUR
	for side = -1, 1, 2 do
		local corner = middle + across * side
		-- Both rays run away from the character: a ray that starts inside a wall
		-- would not notice it, and the cell itself may lie in one.
		if not wallBetween(self, from, corner, 0) and not wallBetween(self, corner, to, 0) then
			return true
		end
	end
	return false
end

--[[
	Looks for walls beside a new column: puffs start away from them, and Room
	keeps a body from pushing fog into them, where it would be cut off in a line.
]]
local function measureRoom(self: Field, column: Column)
	local reach = WALL_MARGIN + self._layout.MaxDisplacement
	local origin = Vector3.new(column.X, column.GroundY :: number + WALL_HEIGHT, column.Z)
	local function free(x: number, z: number): number
		return wallBetween(self, origin, origin + Vector3.new(x * reach, 0, z * reach), 0) or math.huge
	end
	local left, right, back, front = free(-1, 0), free(1, 0), free(0, -1), free(0, 1)
	if math.min(left, right, back, front) == math.huge then
		return
	end
	-- In a gap narrower than both margins the puff ends up in the middle.
	local function shift(low: number, high: number): number
		local fromLow = math.max(WALL_MARGIN - low, 0)
		local fromHigh = math.max(WALL_MARGIN - high, 0)
		return if fromLow > 0 and fromHigh > 0
			then (high - low) / 2
			else math.min(fromLow, high) - math.min(fromHigh, low)
	end
	local moveX, moveZ = shift(left, right), shift(back, front)
	column.X += moveX
	column.Z += moveZ
	column.Room = {
		MinX = -math.max(left + moveX - WALL_MARGIN, 0),
		MaxX = math.max(right - moveX - WALL_MARGIN, 0),
		MinZ = -math.max(back + moveZ - WALL_MARGIN, 0),
		MaxZ = math.max(front - moveZ - WALL_MARGIN, 0),
	}
end

local function keepInRoom(motion: FogInteraction.Motion, room: Room)
	local offset, velocity = motion.Offset, motion.Velocity
	local x, z = math.clamp(offset.X, room.MinX, room.MaxX), math.clamp(offset.Z, room.MinZ, room.MaxZ)
	if x ~= offset.X or z ~= offset.Z then
		motion.Offset = Vector3.new(x, offset.Y, z)
		motion.Velocity =
			Vector3.new(if x ~= offset.X then 0 else velocity.X, velocity.Y, if z ~= offset.Z then 0 else velocity.Z)
	end
end

local function findColumn(columns: { Column }, footY: number): Column?
	for _, column in columns do
		if math.abs((column.GroundY or column.FootY) - footY) <= FLOOR_TOLERANCE then
			return column
		end
	end
	return nil
end

local function opacityFor(candidate: Candidate, layer: number): number
	return if layer == 1 then candidate.Edge else candidate.Upper
end

local function addPuff(self: Field, column: Column, layer: number, candidate: Candidate): boolean
	local layout = self._layout
	local ix, iz = candidate.IX, candidate.IZ
	local height = layout.Heights[layer] + (hash(ix, iz, 10 + layer) - 0.5) * 0.6
	local home = Vector3.new(column.X, column.GroundY :: number + height, column.Z)
	local handle = self._renderer:Acquire("Puff", candidate.SizeScale, candidate.Brightness, home)
	if not handle then
		return false
	end
	self._turns += 1
	local opacity = opacityFor(candidate, layer)
	local puff: Puff = {
		Handle = handle,
		Slots = column.Puffs,
		Layer = layer,
		Column = column,
		Home = home,
		Motion = { Offset = ZERO, Velocity = ZERO, Disturbance = 0 },
		Side = if hash(ix, iz, 20 + layer) < 0.5 then -1 else 1,
		Phase = hash(ix, iz, 30 + layer) * TAU,
		Turn = self._turns,
		Every = 1,
		Scale = candidate.SizeScale,
		Fade = opacity, -- particles already fade in on their own
		Target = opacity,
		Pending = 0,
		Asleep = false,
		Shown = false, -- Step shows it once it is visible
	}
	column.Puffs[layer] = puff
	table.insert(self._puffs, puff)
	return true
end

--[[
	Decides which cells have fog. `budget` is how many emitters puffs may use.
	Returns true when work is left for the next update (new cells were limited
	or emitters are still fading out).
]]
function FogField.Plan(self: Field, sources: { FogCharacters.Source }, budget: number): boolean
	self._stamp += 1
	local stamp = self._stamp
	local layout, tiers = self._layout, self._config.DistanceQuality

	local ignored: { Instance } = {}
	for _, source in sources do
		table.insert(ignored, source.Character)
	end
	self._params.FilterDescendantsInstances = ignored
	self._wallParams.FilterDescendantsInstances = ignored

	local unfinished = false
	local newColumns, wallChecks = 0, 0
	for _, candidate in gather(self, sources) do
		local source = candidate.Source
		local tier = tiers[source.TierIndex]
		local layers = math.min(#layout.Heights, tier.MaxLayers)
		if budget < layers then
			break
		end
		-- Tiers with another cell or puff size get their own grid and crossfade.
		local gridKey = candidate.Stride * 100 + candidate.SizeScale + candidate.Brightness * 10000
		local grid = self._grids[gridKey]
		if not grid then
			grid = {}
			self._grids[gridKey] = grid
		end
		local key = cellKey(candidate.IX, candidate.IZ)
		local columns = grid[key]
		if not columns then
			columns = {}
			grid[key] = columns
		end
		local column = findColumn(columns, source.FootY)
		if not column then
			if newColumns >= MAX_NEW_COLUMNS then
				unfinished = true
				continue
			end
			newColumns += 1
			local created: Column = {
				X = candidate.X,
				Z = candidate.Z,
				GroundY = findGround(self, candidate.X, candidate.Z, source.FootY),
				FootY = source.FootY,
				Stamp = 0,
				Seen = 0,
				Open = nil,
				CheckedBy = nil,
				CheckedFrom = ZERO,
				CheckedAt = 0,
				Room = nil,
				Puffs = {},
			}
			table.insert(columns, created)
			column = created
		end
		local current = column :: Column
		current.Seen = stamp
		if current.Stamp == stamp then
			-- Already covered by a closer character; the denser edge value wins.
			for layer, puff in current.Puffs do
				if puff.Target > 0 then
					puff.Target = math.max(puff.Target, opacityFor(candidate, layer))
				end
			end
			continue
		end
		if current.GroundY then
			local stale = current.Open == nil
				or (current.CheckedFrom - source.Position).Magnitude > WALL_RECHECK_DISTANCE
				or (current.Open == false and self._clock - current.CheckedAt > WALL_RECHECK_TIME)
			-- Another character may stand on the other side of the wall.
			local otherSide = current.Open == false and current.CheckedBy ~= source
			local ownCheck = current.CheckedBy == source
				or current.Open ~= true
				or self._clock - current.CheckedAt > WALL_RECHECK_TIME
			if (stale and ownCheck) or otherSide then
				if wallChecks < MAX_WALL_CHECKS then
					wallChecks += 1
					local isNew = current.Open == nil
					current.Open = checkWalls(self, current, source)
					if isNew then
						measureRoom(self, current)
					end
					current.CheckedBy = source
					current.CheckedFrom = source.Position
					current.CheckedAt = self._clock
				elseif current.Open == nil then
					unfinished = true
				end
			end
			if not current.Open then
				continue
			end
		end
		current.Stamp = stamp
		if current.GroundY then
			for layer = 1, layers do
				local puff = current.Puffs[layer]
				if opacityFor(candidate, layer) < MIN_OPACITY then
					if puff then
						puff.Target = 0 -- not worth an emitter
					end
				elseif puff then
					puff.Target = opacityFor(candidate, layer)
					puff.Every = tier.UpdateEvery
				elseif addPuff(self, current, layer, candidate) then
					current.Puffs[layer].Every = tier.UpdateEvery
				else
					unfinished = true
				end
			end
			for layer, puff in current.Puffs do
				if layer > layers then
					puff.Target = 0
				end
			end
			budget -= layers
		end
	end

	-- Everything that was not chosen fades out; empty columns are forgotten.
	for _, grid in self._grids do
		for key, columns in grid do
			for index = #columns, 1, -1 do
				local column = columns[index]
				if column.Stamp ~= stamp then
					for _, puff in column.Puffs do
						puff.Target = 0
					end
					if column.Seen ~= stamp and next(column.Puffs) == nil then
						table.remove(columns, index)
					end
				end
			end
			if #columns == 0 then
				grid[key] = nil
			end
		end
	end
	return unfinished
end

-- Total flow at a point from every character close enough to matter.
local function sampleAll(self: Field, puff: Puff, point: Vector3, sources: { FogCharacters.Source }): (Vector3, number)
	local sensitivity = self._config.InteractionSensitivity
	local flow, strongest = ZERO, 0
	for _, source in sources do
		local tier = self._config.DistanceQuality[source.TierIndex]
		if not tier then
			continue
		end
		local body = source.Body
		local reach = body.Radius + body.Reach + 4 + source.Speed * body.Lead
		local dx, dz = point.X - body.Position.X, point.Z - body.Position.Z
		if dx * dx + dz * dz > reach * reach then
			continue
		end
		local from = source.History[puff.Every]
		local bodyFlow, bodyWeight = FogInteraction.Sample(point, body, from, sensitivity, puff.Side)
		if bodyWeight > 0 then
			flow += bodyFlow
			strongest = math.max(strongest, bodyWeight)
		end
		if tier.Limbs then
			for _, limb in source.Limbs do
				local limbFlow, limbWeight =
					FogInteraction.Sample(point, limb.Collider, limb.Last, sensitivity * LIMB_STRENGTH, puff.Side)
				if limbWeight > 0 then
					flow += limbFlow
					strongest = math.max(strongest, limbWeight)
				end
			end
		end
	end
	return flow, strongest
end

-- Moves, fades and recycles puffs.
function FogField.Step(self: Field, dt: number, sources: { FogCharacters.Source }, cameraPosition: Vector3)
	self._clock += dt
	self._tick += 1
	self._updated = 0
	local config, layout, renderer = self._config, self._layout, self._renderer
	local clock, tick = self._clock, self._tick
	local baseOpacity = config.Density * layout.Opacity
	local puffs = self._puffs

	local anyMoving = false
	for _, source in sources do
		if source.Moving and source.TierIndex > 0 then
			anyMoving = true
			break
		end
	end

	local index = 1
	while index <= #puffs do
		local puff = puffs[index]
		puff.Pending += dt

		-- Calm fog with nobody moving only needs its slow drift.
		local every = puff.Every
		if puff.Asleep and not anyMoving then
			every = math.max(every, IDLE_EVERY)
		end
		if (tick + puff.Turn) % every ~= 0 then
			index += 1
			continue
		end
		local elapsed = puff.Pending
		puff.Pending = 0
		self._updated += 1

		if puff.Fade ~= puff.Target then
			local step = FADE_SPEED * elapsed
			puff.Fade += math.clamp(puff.Target - puff.Fade, -step, step)
		end
		if puff.Target == 0 and puff.Fade <= 0.01 then
			renderer:Release(puff.Handle)
			if puff.Slots[puff.Layer] == puff then
				puff.Slots[puff.Layer] = nil -- the cell can get a new puff
			end
			puffs[index] = puffs[#puffs]
			table.remove(puffs)
			continue
		end

		local motion = puff.Motion
		local position = puff.Home + motion.Offset
		local flow, weight = sampleAll(self, puff, position, sources)
		FogInteraction.Integrate(
			motion,
			flow,
			weight,
			elapsed,
			config.RecoverySpeed,
			layout.MaxDisplacement * puff.Scale
		)
		if puff.Column.Room then
			keepInRoom(motion, puff.Column.Room)
		end
		puff.Asleep = weight == 0 and FogInteraction.IsSettled(motion)

		local drift = Vector3.new(
			math.sin(clock * 0.37 + puff.Phase),
			math.sin(clock * 0.23 + puff.Phase * 2) * 0.4,
			math.cos(clock * 0.31 + puff.Phase)
		) * DRIFT
		position = puff.Home + motion.Offset + drift
		renderer:Move(puff.Handle, position)

		-- Fog right in front of the lens would cover the whole screen, which is
		-- by far the most expensive thing to draw, so it is not drawn at all.
		local below = position.Y < cameraPosition.Y - CAMERA_BELOW
		local clear = if below then CAMERA_CLEAR_BELOW else CAMERA_CLEAR
		local full = if below then CAMERA_FULL_BELOW else CAMERA_FULL
		local lens = ((position - cameraPosition).Magnitude - clear) / (full - clear)
		local level = renderer:SetOpacity(
			puff.Handle,
			baseOpacity * puff.Fade * (1 - THINNING * motion.Disturbance) * math.clamp(lens, 0, 1)
		)
		if puff.Shown and level == 0 then
			puff.Shown = false
			renderer:Hide(puff.Handle)
		elseif not puff.Shown and level >= 2 then
			puff.Shown = true
			renderer:SetRate(puff.Handle, layout.ParticlesPerPuff / (config.ParticleLifetime * 0.8))
			renderer:Burst(puff.Handle, math.ceil(layout.ParticlesPerPuff * 0.6))
		end
		index += 1
	end
end

-- Puts every puff back to its home at once.
function FogField.Calm(self: Field)
	for _, puff in self._puffs do
		puff.Motion.Offset = ZERO
		puff.Motion.Velocity = ZERO
		puff.Motion.Disturbance = 0
	end
end

-- For statistics and tests: puffs near a point and how strongly they are disturbed.
function FogField.Measure(self: Field, center: Vector3, radius: number): (number, number, number)
	local count, disturbed, farthest = 0, 0, 0
	for _, puff in self._puffs do
		local dx, dz = puff.Home.X - center.X, puff.Home.Z - center.Z
		if puff.Target > 0 and dx * dx + dz * dz <= radius * radius and math.abs(puff.Home.Y - center.Y) < 12 then
			count += 1
			if puff.Motion.Disturbance > 0.1 then
				disturbed += 1
			end
			farthest = math.max(farthest, puff.Motion.Offset.Magnitude)
		end
	end
	return count, disturbed, farthest
end

-- The controller skipped its update; statistics must not show old work.
function FogField.Rest(self: Field)
	self._updated = 0
end

function FogField.GetCounts(self: Field): (number, number)
	return #self._puffs, self._updated
end

function FogField.Clear(self: Field)
	for _, puff in self._puffs do
		self._renderer:Release(puff.Handle)
	end
	table.clear(self._puffs)
	self._grids = {}
end

return FogField
