--!strict
--[[
	FogCharacters (client)
	Follows every player's character on this client and turns its movement into
	colliders for FogInteraction.

	Roblox already replicates characters and their animations, so position,
	speed and foot movement are measured from the replicated parts. Nothing is
	sent over the network. Characters are looked up again on every update, which
	covers respawning, leaving and StreamingEnabled (a character that streams
	out simply stops being a source until it returns).
]]

local Players = game:GetService("Players")

local FogConfig = require(script.Parent.FogConfig)
local FogInteraction = require(script.Parent.FogInteraction)

export type Limb = {
	Part: BasePart,
	Collider: FogInteraction.Collider,
	Last: Vector3,
}

export type Source = {
	Player: Player,
	Character: Model,
	Root: BasePart,
	Humanoid: Humanoid?,
	IsLocal: boolean,
	Position: Vector3,
	Velocity: Vector3, -- smoothed
	Speed: number, -- horizontal, studs/s
	FootY: number,
	Distance: number, -- to the camera
	TierIndex: number, -- 0 = too far away for fog
	OpacityScale: number, -- fades smoothly with distance
	Moving: boolean,
	Body: FogInteraction.Collider,
	History: { Vector3 }, -- [1] = previous update, [2] = the one before, ...
	Limbs: { Limb },
	LimbsReady: boolean,
	NextLimbSearch: number,
}

type CharactersData = {
	_config: FogConfig.Config,
	_layout: FogConfig.ModeLayout,
	_sources: { [Player]: Source },
	_list: { Source },
	_clock: number,
}

local FogCharacters = {}
FogCharacters.__index = FogCharacters

export type Characters = typeof(setmetatable({} :: CharactersData, FogCharacters))

local BODY_RADIUS = 1.1
local BODY_LEAD = 0.3 -- seconds
-- In first person the ground only comes into view about six studs ahead, so
-- your own fog has to open further away for you to see it.
local FIRST_PERSON_LEAD = 0.65
local FIRST_PERSON_DISTANCE = 4 -- camera to HumanoidRootPart
local LIMB_RADIUS = 0.6
local MOVING_SPEED = 0.6
local TELEPORT_DISTANCE = 20
local VELOCITY_SMOOTHING = 12 -- 1/s
local TIER_HYSTERESIS = 1.08
local ZERO = Vector3.new(0, 0, 0)

function FogCharacters.new(config: FogConfig.Config): Characters
	return setmetatable(
		{
			_config = config,
			_layout = FogConfig.GetLayout(config),
			_sources = {},
			_list = {},
			_clock = 0,
		} :: CharactersData,
		FogCharacters
	)
end

function FogCharacters.Configure(self: Characters, config: FogConfig.Config)
	self._config = config
	self._layout = FogConfig.GetLayout(config)
	for _, source in self._sources do
		source.Limbs = {}
		source.LimbsReady = false
		source.Body.Reach = self._layout.BodyReach
	end
end

local function resetMotion(source: Source, position: Vector3)
	source.Position = position
	source.Velocity = ZERO
	source.Speed = 0
	for index = 1, FogConfig.MAX_UPDATE_EVERY do
		source.History[index] = position
	end
	for _, limb in source.Limbs do
		limb.Last = limb.Part.Position
		limb.Collider.Position = limb.Last
		limb.Collider.Velocity = ZERO
	end
end

-- Distance from the root's centre to the soles.
local function footOffset(root: BasePart, humanoid: Humanoid?): number
	if humanoid and humanoid.RigType == Enum.HumanoidRigType.R15 then
		return humanoid.HipHeight + root.Size.Y / 2
	end
	return root.Size.Y / 2 + 2 + (if humanoid then humanoid.HipHeight else 0)
end

local function newSource(self: Characters, player: Player, character: Model, root: BasePart): Source
	local position = root.Position
	local source: Source = {
		Player = player,
		Character = character,
		Root = root,
		Humanoid = character:FindFirstChildOfClass("Humanoid"),
		IsLocal = player == Players.LocalPlayer,
		Position = position,
		Velocity = ZERO,
		Speed = 0,
		FootY = position.Y - 3,
		Distance = math.huge,
		TierIndex = 0,
		OpacityScale = 1,
		Moving = false,
		Body = {
			Position = position,
			Velocity = ZERO,
			Radius = BODY_RADIUS,
			Reach = self._layout.BodyReach,
			Bottom = position.Y - 3,
			Top = position.Y + 2.5,
			Lead = BODY_LEAD,
		},
		History = {},
		Limbs = {},
		LimbsReady = false,
		NextLimbSearch = 0,
	}
	resetMotion(source, position)
	return source
end

-- Limb parts can arrive after the root, so the search repeats until one is found.
local function findLimbs(self: Characters, source: Source)
	if source.LimbsReady or self._clock < source.NextLimbSearch then
		return
	end
	source.NextLimbSearch = self._clock + 1
	for _, name in self._layout.Limbs do
		local part = source.Character:FindFirstChild(name)
		if part and part:IsA("BasePart") then
			local position = part.Position
			table.insert(source.Limbs, {
				Part = part,
				Last = position,
				Collider = {
					Position = position,
					Velocity = ZERO,
					Radius = LIMB_RADIUS,
					Reach = self._layout.LimbReach,
					Bottom = position.Y,
					Top = position.Y,
					Lead = 0,
				},
			})
		end
	end
	source.LimbsReady = #source.Limbs > 0
end

local function pickTier(self: Characters, source: Source): number
	local tiers = self._config.DistanceQuality
	for index, tier in tiers do
		-- Staying in the current (or a better) tier is slightly easier than leaving it.
		local limit = if index == source.TierIndex then tier.MaxDistance * TIER_HYSTERESIS else tier.MaxDistance
		if source.Distance <= limit then
			return index
		end
	end
	return 0
end

-- Each tier's OpacityScale is reached at its MaxDistance; in between it blends.
local function opacityAt(self: Characters, source: Source): number
	local tiers = self._config.DistanceQuality
	local tier = tiers[source.TierIndex]
	if not tier then
		return 0
	end
	local previous = tiers[source.TierIndex - 1]
	local nearDistance = if previous then previous.MaxDistance else 0
	local nearScale = if previous then previous.OpacityScale else 1
	local t = math.clamp((source.Distance - nearDistance) / (tier.MaxDistance - nearDistance), 0, 1)
	return nearScale + (tier.OpacityScale - nearScale) * t
end

local function updateMotion(self: Characters, source: Source, dt: number)
	local position = source.Root.Position
	local step = position - source.Position
	if step.Magnitude > TELEPORT_DISTANCE then
		resetMotion(source, position)
		step = ZERO
	end

	local history = source.History
	for index = FogConfig.MAX_UPDATE_EVERY, 2, -1 do
		history[index] = history[index - 1]
	end
	history[1] = source.Position
	source.Position = position

	local alpha = 1 - math.exp(-VELOCITY_SMOOTHING * dt)
	source.Velocity += (step / dt - source.Velocity) * alpha
	local velocity = source.Velocity
	source.Speed = math.sqrt(velocity.X * velocity.X + velocity.Z * velocity.Z)
	source.FootY = position.Y - footOffset(source.Root, source.Humanoid)

	local body = source.Body
	body.Position = position
	body.Velocity = velocity
	body.Bottom = source.FootY
	body.Top = position.Y + 2.5
	source.Moving = source.Speed > MOVING_SPEED

	local tier = self._config.DistanceQuality[source.TierIndex]
	if not tier or not tier.Limbs then
		return
	end
	findLimbs(self, source)
	for index = #source.Limbs, 1, -1 do
		local limb = source.Limbs[index]
		if limb.Part.Parent == nil then
			table.remove(source.Limbs, index)
			source.LimbsReady = false
		else
			local collider = limb.Collider
			limb.Last = collider.Position
			local limbPosition = limb.Part.Position
			local limbStep = limbPosition - limb.Last
			if limbStep.Magnitude > TELEPORT_DISTANCE then
				limb.Last = limbPosition
				limbStep = ZERO
			end
			collider.Position = limbPosition
			collider.Velocity = limbStep / dt
			collider.Bottom = limbPosition.Y - 0.3
			collider.Top = limbPosition.Y + 0.3
		end
	end
end

--[[
	Updates all sources. Returns true when the set of characters or a quality
	tier changed, which means the fog layout must be planned again.
]]
function FogCharacters.Update(self: Characters, dt: number, cameraPosition: Vector3): boolean
	self._clock += dt
	local changed = false
	local list = self._list
	table.clear(list)

	for _, player in Players:GetPlayers() do
		local character = player.Character
		local source: Source? = self._sources[player]
		local root: Instance? = nil
		if character and character:IsDescendantOf(workspace) then
			if source and source.Character == character and source.Root.Parent == character then
				root = source.Root
			else
				root = character:FindFirstChild("HumanoidRootPart")
			end
		end
		if character and root and root:IsA("BasePart") then
			if not source or source.Root ~= root then
				source = newSource(self, player, character, root)
				self._sources[player] = source :: Source
				changed = true
			end
			local current = source :: Source
			if not current.Humanoid then
				current.Humanoid = character:FindFirstChildOfClass("Humanoid")
			end
			current.Distance = (root.Position - cameraPosition).Magnitude
			local tierIndex = pickTier(self, current)
			if tierIndex ~= current.TierIndex then
				current.TierIndex = tierIndex
				changed = true
				-- Limbs are not tracked in tiers without limbs, so find them again.
				current.Limbs = {}
				current.LimbsReady = false
				current.NextLimbSearch = 0
			end
			current.Body.Lead = if current.IsLocal and current.Distance < FIRST_PERSON_DISTANCE
				then FIRST_PERSON_LEAD
				else BODY_LEAD
			current.OpacityScale = opacityAt(self, current)
			-- Larger far puffs need a larger push, or they cover the parted path.
			local tier = self._config.DistanceQuality[current.TierIndex]
			current.Body.Reach = self._layout.BodyReach * (if tier then tier.SizeScale else 1)
			updateMotion(self, current, dt)
			table.insert(list, current)
		end
	end

	-- Forget characters that died, left or streamed out.
	for player, source in self._sources do
		if table.find(list, source) == nil then
			self._sources[player] = nil
			changed = true
		end
	end
	return changed
end

-- Sources of this update. The table is reused; do not keep it.
function FogCharacters.GetSources(self: Characters): { Source }
	return self._list
end

function FogCharacters.Clear(self: Characters)
	table.clear(self._sources)
	table.clear(self._list)
end

return FogCharacters
