--!strict
--[[
	DoubleController (client)
	Shows somebody who looks like a teammate but is not quite right (Mimic,
	shared/Utilities/Quirks).

	A double (Mimic:ShowDouble, Behavior "Interact") exists only here. It walks
	in from behind cover, then stands, comes closer or follows. It walks in
	straight lines and stops at walls and ledges. Nobody can touch it and it
	harms nobody. It leaves
	  - when the player stayed close to it for CloseTime
	  - once Duration is over
	  - when it only stood somewhere and nobody saw it for UNSEEN_TIME
	It never pops up or vanishes in view: it starts only out of sight, and leaves on
	foot (MimicController.SendOff). The server is told once, when it starts to leave,
	whether the player saw it.

	An impostor (Behavior "Attack") is an entity on the server. This adds its
	head and lean, from the attributes the server sets on the model.

	Client event: Mimic.Line(text, model) when a double speaks.
	Runs in RunService.PreSimulation, after animations and before physics.
	controller:Tick(dt) runs automatically unless controller.AutoRun = false.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local HorrorKit = ReplicatedStorage.HorrorKit
local Constants = require(HorrorKit.Constants.Constants)
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Figures = require(HorrorKit.Utilities.Figures)
local Quirks = require(HorrorKit.Utilities.Quirks)

type Head = {
	Neck: Instance?,
	Root: Instance?,
	Pose: Figures.Pose,
	Yaw: number,
	Pitch: number,
	Lean: number,
	Time: number,
	Samples: { { Time: number, At: Vector3 } },
}
type Double = {
	Token: number,
	Model: Model,
	Quirks: Quirks.Set,
	Action: string,
	Brain: Quirks.Brain,
	Feet: Vector3,
	Look: Vector3,
	Lift: Vector3,
	Line: string?,
	Duration: number,
	CloseTime: number,
	Age: number,
	Seen: number,
	Close: number,
	Head: Head,
	Walk: AnimationTrack?,
	Walking: boolean,
}
type Leaving = { Model: Model, Head: Head }
type Impostor = { Model: Model, Head: Head, Fade: number? }

local IMPOSTOR_TAG = Constants.Runtime.ImpostorTag
local WALK_SPEED, HURRY_SPEED, HURRY_DISTANCE = 8, 14, 22
local SEEN_TIME = 0.25
local UNSEEN_TIME = 15
local FADE_TIME = 0.6
local CLOSE = 7 -- studs
local MAX_STEP = 1.6 -- studs it can climb or drop per step
local ROOM = 1.5 -- studs kept free in front of it
local TURN_SPEED = 360 -- degrees per second
local HEAD_LIMIT, PITCH_LIMIT = 70, 35 -- degrees
local HEAD_SPEED, LATE_SPEED = 400, 120 -- degrees per second
local LEAN_SPEED = 15 -- degrees per second, back to upright
local CHEST, KNEE, EYES = Vector3.new(0, 3.5, 0), Vector3.new(0, 1.8, 0), Vector3.new(0, 1.5, 0)

local context: CoreTypes.ModuleContext? = nil
local double: Double? = nil
local leaving: { Leaving } = {}
local impostors: { [Model]: Impostor } = {}
local connection: RBXScriptConnection? = nil

local DoubleController = {
	Name = "DoubleController",
	Dependencies = { "RemoteClient", "MimicController" },
	AutoRun = true,
}

local function playerCFrame(player: Player?): CFrame?
	local character = player and player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root.CFrame else nil
end

local function newHead(model: Model): Head
	local neck, root = Figures.FindJoints(model)
	return { Neck = neck, Root = root, Pose = {}, Yaw = 0, Pitch = 0, Lean = 0, Time = 0, Samples = {} }
end

local function approach(from: number, to: number, step: number): number
	return from + math.clamp(to - from, -step, step)
end

-- Turns the head towards the target and leans the body, as its quirks have it.
local function poseHead(head: Head, quirks: Quirks.Set, body: CFrame, target: Vector3?, dt: number)
	head.Time += dt
	local yaw, pitch = 0, 0
	if target then
		local samples = head.Samples
		table.insert(samples, { Time = head.Time, At = target })
		while #samples > 1 and samples[2].Time <= head.Time - (quirks.LateHead or 0) do
			table.remove(samples, 1)
		end
		local offset = body:PointToObjectSpace(samples[1].At) - EYES
		local wanted = math.deg(math.atan2(-offset.X, -offset.Z))
		local limit = quirks.Stare or HEAD_LIMIT
		local ignores = quirks.Unresponsive or quirks.Copy or quirks.FacesAway
		if quirks.Stare or (not ignores and math.abs(wanted) <= limit) then
			yaw = math.clamp(wanted, -limit, limit)
			local level = math.max(Vector3.new(offset.X, 0, offset.Z).Magnitude, 0.1)
			pitch = math.clamp(math.deg(math.atan2(offset.Y, level)), -PITCH_LIMIT, PITCH_LIMIT)
		end
	end
	local speed = if quirks.Stare then math.huge elseif quirks.LateHead then LATE_SPEED else HEAD_SPEED
	head.Yaw = approach(head.Yaw, yaw, speed * dt)
	head.Pitch = approach(head.Pitch, pitch, speed * dt)
	if head.Neck then
		local turn = CFrame.Angles(0, math.rad(head.Yaw), 0) * CFrame.Angles(math.rad(head.Pitch), 0, 0)
		Figures.Turn(head.Neck, turn, head.Pose)
	end
	if head.Root and (quirks.Tilted or head.Lean > 0) then
		head.Lean = quirks.Tilted or approach(head.Lean, 0, LEAN_SPEED * dt)
		Figures.Turn(head.Root, CFrame.Angles(0, 0, math.rad(head.Lean)), head.Pose)
	end
end

local function endDouble(seen: boolean?)
	local current = double
	if current then
		double = nil
		if context then
			table.insert(leaving, { Model = current.Model, Head = current.Head })
			context
				.GetModule("MimicController")
				:SendOff(current.Model, current.Feet, current.Look, current.Lift, current.Walk)
			context
				.GetModule("RemoteClient")
				:Fire("Mimic.Finished", current.Token, if seen ~= nil then seen else current.Seen >= SEEN_TIME)
		end
	end
end

local function startDouble(data: any)
	local folder = ReplicatedStorage:FindFirstChild("HorrorKitMimicRigs")
	local source = folder and folder:WaitForChild(data.Rig, 5)
	local model = if source then source:Clone() :: Model else nil
	if not context then
		return
	elseif not model or context.GetModule("MimicController"):InView(data.From) then
		context.GetModule("RemoteClient"):Fire("Mimic.Finished", data.Token, false)
		return
	end
	local offset = data.To - data.From
	local look = Vector3.new(offset.X, 0, offset.Z)
	look = if look.Magnitude > 0.01 then look.Unit else Vector3.new(0, 0, -1)
	model.Name = "Double"
	local lift = Vector3.new(0, data.Height, 0)
	model:PivotTo(CFrame.lookAt(data.From + lift, data.From + lift + look))
	model.Parent = Workspace
	local idle = if data.Quirks.Still then nil else Figures.LoadTrack(model, "idle")
	if idle then
		idle:Play()
	end
	local hold = if model:FindFirstChildWhichIsA("Tool") then Figures.LoadTrack(model, "toolnone") else nil
	if hold then
		hold.Priority = Enum.AnimationPriority.Action
		hold:Play()
	end
	double = {
		Token = data.Token,
		Model = model,
		Quirks = data.Quirks,
		Action = data.Action,
		Brain = Quirks.NewBrain({
			Action = data.Action,
			Quirks = data.Quirks,
			To = data.To,
			StopDistance = data.StopDistance,
			FollowDistance = data.FollowDistance,
			Seed = data.Token,
		}),
		Feet = data.From,
		Look = look,
		Lift = lift,
		Line = data.Line,
		Duration = data.Duration,
		CloseTime = data.CloseTime,
		Age = 0,
		Seen = 0,
		Close = 0,
		Head = newHead(model),
		Walk = Figures.LoadTrack(model, "walk"),
		Walking = false,
	}
end

-- One step over the ground towards goal, or nil when something is in the way.
local function stepTo(current: Double, goal: Vector3, distance: number): Vector3?
	local offset = Vector3.new(goal.X - current.Feet.X, 0, goal.Z - current.Feet.Z)
	if offset.Magnitude < 0.01 then
		return nil
	end
	local way = offset.Unit
	local length = math.min(distance, offset.Magnitude)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local excluded: { Instance } = { current.Model }
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(excluded, player.Character)
		end
	end
	params.FilterDescendantsInstances = excluded
	params.RespectCanCollide = true
	for _, height in { KNEE, CHEST } do
		if Workspace:Raycast(current.Feet + height, way * (length + ROOM), params) then
			return nil
		end
	end
	local next = current.Feet + way * length
	local ground = Workspace:Raycast(next + Vector3.new(0, MAX_STEP, 0), Vector3.new(0, -2 * MAX_STEP, 0), params)
	if not ground or ground.Material == Enum.Material.Water then
		return nil
	end
	return ground.Position
end

local function setWalking(current: Double, walking: boolean)
	if current.Walking == walking then
		return
	end
	current.Walking = walking
	if walking then
		if current.Walk then
			current.Walk:Play()
		end
	else
		if current.Walk then
			current.Walk:Stop()
		end
	end
end

local function turnTowards(look: Vector3, wanted: Vector3, step: number): Vector3
	local from, to = math.atan2(look.X, look.Z), math.atan2(wanted.X, wanted.Z)
	local difference = (to - from + math.pi) % (2 * math.pi) - math.pi
	local angle = from + math.clamp(difference, -step, step)
	return Vector3.new(math.sin(angle), 0, math.cos(angle))
end

local function tickDouble(current: Double, dt: number)
	local model = current.Model
	local observer = playerCFrame(Players.LocalPlayer) or Workspace.CurrentCamera.CFrame
	current.Age += dt

	local step = current.Brain:Step(dt, current.Feet, observer)
	local gap = observer.Position - current.Feet
	local away = Vector3.new(gap.X, 0, gap.Z).Magnitude
	local moved: Vector3? = nil
	if step.Goal then
		moved = stepTo(current, step.Goal, dt * (if away > HURRY_DISTANCE then HURRY_SPEED else WALK_SPEED))
		current.Feet = moved or current.Feet
	end
	setWalking(current, moved ~= nil)
	if step.Look then
		current.Look = turnTowards(current.Look, step.Look, math.rad(TURN_SPEED) * dt)
	end
	local at = current.Feet + current.Lift
	local body = CFrame.lookAt(at, at + current.Look)
	model:PivotTo(body)
	poseHead(current.Head, current.Quirks, body, observer.Position + EYES, dt)

	if step.Settled and current.Line and not current.Quirks.Unresponsive then
		if context then
			context.Events:Publish("Mimic.Line", current.Line, model)
		end
		current.Line = nil
	end

	local _, visible = Figures.OnScreen(current.Feet + CHEST)
	visible = visible and Figures.IsClear(current.Feet + CHEST, model)
	if visible then
		current.Seen += dt
		if away < CLOSE then
			current.Close += dt
		end
	end
	local seen = current.Seen >= SEEN_TIME
	if not seen and current.Action == "Stand" and current.Age >= UNSEEN_TIME then
		endDouble(false)
		return
	end
	if current.Age >= current.Duration or current.Close >= current.CloseTime then
		endDouble()
	end
end

local function tickImpostor(current: Impostor, dt: number)
	local model = current.Model
	local root = model:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return
	end
	if not current.Head.Neck then
		current.Head = newHead(model) -- its parts can arrive after it, with streaming
	end
	local quirks: Quirks.Set = {}
	if model:GetAttribute("HK_Exposed") then
		quirks.Stare = 170
	else
		for _, name in Quirks.Names do
			quirks[name] = model:GetAttribute("HK_Quirk_" .. name) :: any
		end
	end
	local target: CFrame? = nil
	local userId = model:GetAttribute("HK_Target")
	for _, player in Players:GetPlayers() do
		if player.UserId == userId then
			target = playerCFrame(player)
		end
	end
	poseHead(current.Head, quirks, root.CFrame, if target then target.Position + EYES else nil, dt)
	if model:GetAttribute("HK_Vanish") then
		local fade = (current.Fade or 0) + dt
		current.Fade = fade
		Figures.Fade(model, fade / FADE_TIME)
	end
end

function DoubleController.Tick(_self: any, dt: number)
	if double then
		tickDouble(double, dt)
	end
	for index = #leaving, 1, -1 do
		local current = leaving[index]
		if current.Model.Parent then
			-- It straightens up and looks where it goes.
			poseHead(current.Head, {}, current.Model:GetPivot(), nil, dt)
		else
			table.remove(leaving, index)
		end
	end
	for _, impostor in impostors do
		tickImpostor(impostor, dt)
	end
end

local function pause()
	if connection then
		connection:Disconnect()
		connection = nil
	end
end

-- Runs only while there is something to show.
local function run()
	if DoubleController.AutoRun and not connection then
		connection = RunService.PreSimulation:Connect(function(dt: number)
			if double or #leaving > 0 or next(impostors) then
				DoubleController.Tick(DoubleController, dt)
			else
				pause()
			end
		end)
	end
end

function DoubleController.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	double = nil
	leaving = {}
	impostors = {}
	connection = nil
	local client = moduleContext.GetModule("RemoteClient")
	if not client:Has("Mimic.Show") then
		return
	end
	local trove = moduleContext.Trove
	trove:Add(client:On("Mimic.Show", function(data: any)
		if data.Kind == "Double" then
			endDouble()
			startDouble(data)
			run()
		end
	end))
	trove:Add(client:On("Mimic.Hide", function(token: any)
		if double and double.Token == token then
			endDouble()
		end
	end))

	local function add(model: Instance)
		if model:IsA("Model") and not impostors[model] then
			impostors[model] = { Model = model, Head = newHead(model), Fade = nil }
			run()
		end
	end
	trove:Add(CollectionService:GetInstanceAddedSignal(IMPOSTOR_TAG):Connect(add))
	trove:Add(CollectionService:GetInstanceRemovedSignal(IMPOSTOR_TAG):Connect(function(model: Instance)
		impostors[model :: Model] = nil
	end))
	for _, model in CollectionService:GetTagged(IMPOSTOR_TAG) do
		add(model)
	end
end

function DoubleController.Destroy(_self: any)
	pause()
	if double then
		double.Model:Destroy()
		double = nil
	end
	leaving = {}
	impostors = {}
	context = nil
end

return DoubleController
