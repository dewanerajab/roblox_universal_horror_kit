--!strict
--[[
	FogInteraction
	The physics of the fog, as pure functions (no Instances, no services).

	Bodies are treated as moving obstacles in air. Sample returns the air flow a
	body creates at a point:
	  - in front of the body the air is pushed outwards (the body parts the fog),
	    starting a little ahead of it, so players see it open from their own eyes,
	  - beside and behind it the air is dragged along the direction of movement,
	  - behind it the air curls back inwards (the fog closes again),
	  - a body that stands still only keeps its own volume clear.
	Integrate moves one puff with that flow and lets it drift back to its home.
]]

export type Collider = {
	Position: Vector3,
	Velocity: Vector3,
	Radius: number,
	Reach: number, -- influence distance measured from the surface
	Bottom: number, -- world Y range of the collider
	Top: number,
	Lead: number, -- seconds of movement ahead in which the fog already opens
}

export type Motion = {
	Offset: Vector3, -- displacement from the home position
	Velocity: Vector3,
	Disturbance: number, -- 0 calm .. 1 torn apart
}

local FogInteraction = {}

local PUSH = 0.85
local FOLLOW = 0.55
local CURL = 0.4
local LIFT = 0.12
local CLEARING_SPEED = 3 -- outward flow of a body that stands still, studs/s
local COUPLING = 14 -- how quickly a puff takes over the flow, 1/s
local FULL_DISTURBANCE_SPEED = 12 -- studs/s
local MIN_DAMPING = 1.6
local MAX_LEAD = 11 -- studs
local LEAD_FALLOFF = 0.35 -- how much weaker the reaction is at the far end of the lead

local ZERO = Vector3.new(0, 0, 0)

--[[
	Flow at `point` caused by `collider`, which moved from `from` to
	collider.Position since the point was last updated. The whole path is used,
	so fast characters and low update rates do not skip over puffs.
	`side` (-1 or 1) picks a direction for points exactly on the path.
	Returns the flow velocity and its weight (0 = out of reach .. 1).
]]
function FogInteraction.Sample(
	point: Vector3,
	collider: Collider,
	from: Vector3,
	sensitivity: number,
	side: number
): (Vector3, number)
	local to = collider.Position
	local range = collider.Radius + collider.Reach

	-- Vertical falloff outside the collider's height.
	local gap = math.max(collider.Bottom - point.Y, point.Y - collider.Top, 0)
	if gap >= collider.Reach then
		return ZERO, 0
	end

	local velocity = collider.Velocity
	local speed = math.sqrt(velocity.X * velocity.X + velocity.Z * velocity.Z)
	local dirX, dirZ = 0, 0
	if speed > 0.01 then
		dirX, dirZ = velocity.X / speed, velocity.Z / speed
	end

	-- Closest point of the horizontal path: from -> to, plus the lead ahead.
	local lead = math.min(speed * collider.Lead, MAX_LEAD)
	local pathX, pathZ = to.X + dirX * lead - from.X, to.Z + dirZ * lead - from.Z
	local lengthSquared = pathX * pathX + pathZ * pathZ
	local t = 1
	if lengthSquared > 1e-6 then
		t = math.clamp(((point.X - from.X) * pathX + (point.Z - from.Z) * pathZ) / lengthSquared, 0, 1)
	end
	local awayX = point.X - (from.X + pathX * t)
	local awayZ = point.Z - (from.Z + pathZ * t)
	local distance = math.sqrt(awayX * awayX + awayZ * awayZ)
	if distance >= range then
		return ZERO, 0
	end

	if distance > 0.05 then
		awayX /= distance
		awayZ /= distance
	elseif speed > 0.01 then
		awayX, awayZ = -dirZ * side, dirX * side
	else
		awayX, awayZ = side, 0
	end

	local falloff = math.clamp(1 - math.max(distance - collider.Radius, 0) / collider.Reach, 0, 1)
	local weight = falloff * falloff * (3 - 2 * falloff) * (1 - gap / collider.Reach)

	if lead > 0 then
		local ahead = (from.X + pathX * t - to.X) * dirX + (from.Z + pathZ * t - to.Z) * dirZ
		weight *= 1 - LEAD_FALLOFF * math.clamp(ahead / lead, 0, 1)
	end

	-- 1 straight ahead, 0.5 beside, 0 straight behind (relative to where the body is now).
	local toPointX, toPointZ = point.X - to.X, point.Z - to.Z
	local toPoint = math.sqrt(toPointX * toPointX + toPointZ * toPointZ)
	local front = 0.5
	if toPoint > 0.05 then
		front = 0.5 + 0.5 * (toPointX * dirX + toPointZ * dirZ) / toPoint
	end
	local behind = 1 - front

	-- Unit vector across the path, pointing to the side the puff is on.
	local acrossX, acrossZ = -dirZ, dirX
	if acrossX * awayX + acrossZ * awayZ < 0 then
		acrossX, acrossZ = -acrossX, -acrossZ
	end

	local strength = speed * weight * sensitivity
	local push = strength * PUSH * (0.35 + 0.65 * front)
	local follow = strength * FOLLOW * (0.35 + 0.65 * behind)
	local curl = -strength * CURL * behind * behind

	-- Inside the body's own volume the fog always gives way.
	if distance < collider.Radius then
		push += CLEARING_SPEED * sensitivity * (1 - distance / collider.Radius)
	end

	return Vector3.new(
		awayX * push + dirX * follow + acrossX * curl,
		strength * LIFT * front,
		awayZ * push + dirZ * follow + acrossZ * curl
	),
		math.min(weight, 1)
end

--[[
	Advances one puff by dt seconds.
	flow, weight  result of Sample (summed over colliders, largest weight)
	recovery      1 / seconds the fog needs to flow back (RecoverySpeed)
	The damping is always above critical, so the fog settles without bouncing,
	and the step is implicit, so it is stable for any dt.
]]
function FogInteraction.Integrate(
	motion: Motion,
	flow: Vector3,
	weight: number,
	dt: number,
	recovery: number,
	maxDisplacement: number
)
	local velocity = motion.Velocity
	if weight > 0 then
		velocity += (flow - velocity) * (1 - math.exp(-COUPLING * weight * dt))
	end

	local damping = math.max(MIN_DAMPING, 4 * recovery)
	local stiffness = recovery * damping
	velocity = (velocity - motion.Offset * (stiffness * dt)) / (1 + damping * dt + stiffness * dt * dt)

	local offset = motion.Offset + velocity * dt
	local length = offset.Magnitude
	if length > maxDisplacement then
		offset *= maxDisplacement / length
		-- Remove the outward part of the velocity so the puff slides along the limit.
		local normal = offset / maxDisplacement
		local outward = velocity:Dot(normal)
		if outward > 0 then
			velocity -= normal * outward
		end
	end
	motion.Offset = offset
	motion.Velocity = velocity

	local target = weight * math.min(flow.Magnitude / FULL_DISTURBANCE_SPEED, 1)
	motion.Disturbance = math.max(motion.Disturbance * math.exp(-recovery * 1.2 * dt), target)
end

function FogInteraction.IsSettled(motion: Motion): boolean
	return motion.Disturbance < 0.02 and motion.Offset.Magnitude < 0.05 and motion.Velocity.Magnitude < 0.05
end

return table.freeze(FogInteraction)
