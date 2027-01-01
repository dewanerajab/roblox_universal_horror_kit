--!strict
--[[
	Figures (client helpers)
	What controllers need to show a character that is not a player: is it on
	screen, is the view clear, play its animations, turn its head, fade it.
]]

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local MAX_SEE_THROUGH = 8
local SEE_THROUGH = 0.5 -- Transparency, as in Proximity

local Figures = {}

export type Pose = { [Instance]: { Base: CFrame, Written: CFrame } }

-- Horizontal screen position (-1..1 on screen) and whether it is on screen.
function Figures.OnScreen(position: Vector3): (number, boolean)
	local camera = Workspace.CurrentCamera
	local offset = camera.CFrame:PointToObjectSpace(position)
	local depth = -offset.Z
	if depth <= 0.1 then
		return math.huge, false
	end
	local halfHeight = math.tan(math.rad(camera.FieldOfView) / 2)
	local aspect = camera.ViewportSize.X / math.max(camera.ViewportSize.Y, 1)
	local x = offset.X / (depth * halfHeight * aspect)
	local y = offset.Y / (depth * halfHeight)
	return x, math.abs(x) <= 1 and math.abs(y) <= 1
end

--[[
	Nothing between the camera and position, except `ignore`. Invisible walls do
	not hide anybody, and nor do players, who walk on the next moment.
]]
function Figures.IsClear(position: Vector3, ignore: Instance?): boolean
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local excluded: { Instance } = {}
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(excluded, player.Character)
		end
	end
	if ignore then
		table.insert(excluded, ignore)
	end
	local eye = Workspace.CurrentCamera.CFrame.Position
	for _ = 1, MAX_SEE_THROUGH do
		params.FilterDescendantsInstances = excluded
		local hit = Workspace:Raycast(eye, position - eye, params)
		if not hit then
			return true
		end
		local part = hit.Instance :: BasePart
		if part:IsA("Terrain") or part.Transparency < SEE_THROUGH then
			return false
		end
		table.insert(excluded, part)
	end
	return true
end

-- At from, turned towards a point, upright.
function Figures.Facing(from: Vector3, towards: Vector3): CFrame
	local flat = Vector3.new(towards.X, from.Y, towards.Z)
	if (flat - from).Magnitude < 0.01 then
		return CFrame.new(from)
	end
	return CFrame.lookAt(from, flat)
end

-- The looped animation the server stored on the rig ("walk" or "idle").
function Figures.LoadTrack(model: Model, state: string): AnimationTrack?
	local id = model:GetAttribute("HK_Animation_" .. state)
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if type(id) ~= "string" or not humanoid then
		return nil
	end
	local animator: Animator = humanoid:FindFirstChildOfClass("Animator") or Instance.new("Animator")
	animator.Parent = humanoid
	local animation = Instance.new("Animation")
	animation.AnimationId = id
	local ok, track = pcall(function()
		return animator:LoadAnimation(animation)
	end)
	if not ok then
		return nil
	end
	track.Looped = true
	return track
end

function Figures.Fade(model: Model, share: number)
	for _, item in model:GetDescendants() do
		if item:IsA("BasePart") or item:IsA("Decal") then
			(item :: any).LocalTransparencyModifier = math.min(share, 1)
		end
	end
end

-- Motor6D, or AnimationConstraint on avatars with the joint upgrade.
local function isJoint(item: Instance): boolean
	return item:IsA("Motor6D") or item:IsA("AnimationConstraint")
end

function Figures.FindJoints(model: Model): (Instance?, Instance?)
	local neck: Instance?, root: Instance? = nil, nil
	for _, item in model:GetDescendants() do
		if isJoint(item) then
			if item.Name == "Neck" then
				neck = item
			elseif item.Name == "Root" or item.Name == "RootJoint" then
				root = item
			end
		end
	end
	return neck, root
end

--[[
	Turns a joint, in the space of the part it hangs on, on top of whatever
	animation plays. Call it in RunService.PreSimulation, every frame, with the
	same pose table. Without an animation nothing resets Transform between two
	frames, so the base is remembered instead of turning further each time.
]]
function Figures.Turn(joint: Instance, turn: CFrame, pose: Pose)
	local item = joint :: any
	local known = pose[joint]
	local base: CFrame = if known and item.Transform == known.Written then known.Base else item.Transform
	local rest = item.C0.Rotation
	item.Transform = rest:Inverse() * turn * rest * base
	pose[joint] = { Base = base, Written = item.Transform }
end

return Figures
