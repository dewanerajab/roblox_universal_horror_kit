--!strict
--[[
	MimicController (client)
	Presents what the server's Mimic module sends to this player only.
	Everything it creates is local; no other player ever sees it.

	Figure: a teammate's look walks from behind cover into view, stops, faces
	the player and says its line. Once seen, it is gone when it leaves the
	screen. If the player keeps watching for Duration, or walks up to it, it
	walks back behind cover. Unseen for UNSEEN_TIME, it is dropped.

	Glimpse: waits up to Window for a prepared spot to fall near the edge of
	the screen, in clear view, and stands a dark silhouette there. It is gone
	when the player turns towards it, turns away, or after GLIMPSE_TIME. It
	never makes a sound and publishes nothing.

	Screen position is measured from the centre: 0 is the centre, 1 the edge.

	The server is told once per token whether the player saw anything.

	Client event: Mimic.Line(text) when a figure speaks.
	Optional silhouette model: ReplicatedStorage.HorrorKitMimics.Silhouette
	(pivot at its feet, facing -Z); otherwise a plain one is built from parts.
	controller:Tick(dt) runs automatically unless controller.AutoRun = false.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local CoreTypes = require(ReplicatedStorage.HorrorKit.Types.CoreTypes)

type Phase = "Arriving" | "Standing" | "Leaving"
type Figure = {
	Token: number,
	Model: Model,
	Root: BasePart,
	From: Vector3,
	To: Vector3,
	Lift: Vector3,
	Line: string?,
	Duration: number,
	Phase: Phase,
	Progress: number, -- studs walked from From
	Standing: number,
	SeenTime: number,
	Age: number,
	Walk: AnimationTrack?,
}
type Glimpse = {
	Token: number,
	Spots: { CFrame },
	Remaining: number,
	Model: Instance?,
	Spot: CFrame?,
	Shown: number,
}

local WALK_SPEED = 8
local SEEN_TIME = 0.25
local UNSEEN_TIME = 12
local PERSONAL_SPACE = 6
local EDGE_MIN, EDGE_MAX, EDGE_GONE = 0.7, 0.95, 0.5
local GLIMPSE_NEAR, GLIMPSE_FAR = 12, 35
local GLIMPSE_TIME = 1
local CHEST = Vector3.new(0, 3.5, 0)

local context: CoreTypes.ModuleContext? = nil
local figure: Figure? = nil
local glimpse: Glimpse? = nil
local running = false

local MimicController = {
	Name = "MimicController",
	Dependencies = { "RemoteClient" },
	AutoRun = true,
}

local function report(token: number, seen: boolean)
	if context then
		context.GetModule("RemoteClient"):Fire("Mimic.Finished", token, seen)
	end
end

-- Horizontal screen position (-1..1 on screen) and whether it is on screen.
local function onScreen(position: Vector3): (number, boolean)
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

local function isClear(position: Vector3, ignore: Instance?): boolean
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local excluded: { Instance } = {}
	local character = Players.LocalPlayer and Players.LocalPlayer.Character
	if character then
		table.insert(excluded, character)
	end
	if ignore then
		table.insert(excluded, ignore)
	end
	params.FilterDescendantsInstances = excluded
	local eye = Workspace.CurrentCamera.CFrame.Position
	return Workspace:Raycast(eye, position - eye, params) == nil
end

local function endFigure(seen: boolean?)
	local current = figure
	if current then
		figure = nil
		current.Model:Destroy()
		report(current.Token, if seen ~= nil then seen else current.SeenTime >= SEEN_TIME)
	end
end

local function endGlimpse()
	local current = glimpse
	if current then
		glimpse = nil
		if current.Model then
			current.Model:Destroy()
		end
		report(current.Token, current.Model ~= nil)
	end
end

local function facing(from: Vector3, towards: Vector3): CFrame
	local flat = Vector3.new(towards.X, from.Y, towards.Z)
	if (flat - from).Magnitude < 0.01 then
		return CFrame.new(from)
	end
	return CFrame.lookAt(from, flat)
end

local function loadTrack(model: Model, state: string): AnimationTrack?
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

local function startFigure(data: any)
	local folder = ReplicatedStorage:FindFirstChild("HorrorKitMimicRigs")
	local source = folder and folder:WaitForChild(data.Rig, 5)
	if not source then
		report(data.Token, false)
		return
	end
	local model = source:Clone() :: Model
	local root = model:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		report(data.Token, false)
		return
	end
	model.Name = "Figure"
	model:PivotTo(facing(data.From + Vector3.new(0, data.Height, 0), data.To))
	model.Parent = Workspace
	local idle, walk = loadTrack(model, "idle"), loadTrack(model, "walk")
	if idle then
		idle:Play()
	end
	if walk then
		walk:Play()
	end
	figure = {
		Token = data.Token,
		Model = model,
		Root = root,
		From = data.From,
		To = data.To,
		Lift = Vector3.new(0, data.Height, 0),
		Line = data.Line,
		Duration = data.Duration,
		Phase = "Arriving",
		Progress = 0,
		Standing = 0,
		SeenTime = 0,
		Age = 0,
		Walk = walk,
	}
end

local function silhouette(): Model
	local folder = ReplicatedStorage:FindFirstChild("HorrorKitMimics")
	local template = folder and folder:FindFirstChild("Silhouette")
	if template and template:IsA("Model") then
		return template:Clone()
	end
	local model = Instance.new("Model")
	-- { size, centre above the feet }
	local shapes = {
		{ Vector3.new(1.7, 2.6, 0.9), Vector3.new(0, 1.3, 0) },
		{ Vector3.new(2.2, 2.2, 1), Vector3.new(0, 3.6, 0) },
		{ Vector3.new(1.1, 1.2, 1.1), Vector3.new(0, 5.2, 0) },
	}
	for _, shape in shapes do
		local part = Instance.new("Part")
		part.Size = shape[1]
		part.CFrame = CFrame.new(shape[2])
		part.Color = Color3.fromRGB(8, 8, 10)
		part.Material = Enum.Material.SmoothPlastic
		part.Anchored = true
		part.CanCollide = false
		part.CanTouch = false
		part.CanQuery = false
		part.CastShadow = false
		part.Parent = model
	end
	model.WorldPivot = CFrame.new()
	return model
end

local function tickFigure(current: Figure, dt: number)
	current.Age += dt
	local observer = Workspace.CurrentCamera.CFrame.Position
	local path = current.To - current.From
	local length = path.Magnitude
	local direction = if current.Phase == "Leaving" then -1 elseif current.Phase == "Arriving" then 1 else 0
	current.Progress = math.clamp(current.Progress + direction * WALK_SPEED * dt, 0, length)
	local feet = current.From + path * (if length > 0 then current.Progress / length else 1)
	local ahead = if direction == 1 then current.To elseif direction == -1 then current.From else observer
	current.Model:PivotTo(facing(feet + current.Lift, ahead))

	local _, visible = onScreen(feet + CHEST)
	if visible and isClear(feet + CHEST, current.Model) then
		current.SeenTime += dt
	end
	local seen = current.SeenTime >= SEEN_TIME
	if (seen and not visible) or (not seen and current.Age >= UNSEEN_TIME) then
		endFigure()
		return
	end

	if current.Phase == "Arriving" and current.Progress >= length then
		current.Phase = "Standing"
		if current.Walk then
			current.Walk:Stop()
		end
		if current.Line and context then
			context.Events:Publish("Mimic.Line", current.Line)
		end
	elseif current.Phase == "Standing" then
		current.Standing += dt
		if current.Standing >= current.Duration or (feet + CHEST - observer).Magnitude < PERSONAL_SPACE then
			current.Phase = "Leaving"
			if current.Walk then
				current.Walk:Play()
			end
		end
	elseif current.Phase == "Leaving" and current.Progress <= 0 then
		endFigure()
	end
end

local function tickGlimpse(current: Glimpse, dt: number)
	local eye = Workspace.CurrentCamera.CFrame.Position
	if current.Model and current.Spot then
		current.Shown += dt
		local x, visible = onScreen(current.Spot.Position + CHEST)
		if not visible or math.abs(x) < EDGE_GONE or current.Shown >= GLIMPSE_TIME then
			endGlimpse()
		end
		return
	end
	current.Remaining -= dt
	if current.Remaining <= 0 then
		endGlimpse()
		return
	end
	for _, spot in current.Spots do
		local chest = spot.Position + CHEST
		local distance = (chest - eye).Magnitude
		local x, visible = onScreen(chest)
		local edge = math.abs(x)
		if
			visible
			and edge >= EDGE_MIN
			and edge <= EDGE_MAX
			and distance >= GLIMPSE_NEAR
			and distance <= GLIMPSE_FAR
			and isClear(chest)
		then
			local model = silhouette()
			model.Name = "Glimpse"
			model:PivotTo(facing(spot.Position, eye))
			model.Parent = Workspace
			current.Model = model
			current.Spot = spot
			return
		end
	end
end

function MimicController.Tick(_self: any, dt: number)
	if figure then
		tickFigure(figure, dt)
	end
	if glimpse then
		tickGlimpse(glimpse, dt)
	end
end

function MimicController.Init(self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	figure = nil
	glimpse = nil
	running = false
	local client = moduleContext.GetModule("RemoteClient")
	if not client:Has("Mimic.Show") then
		return
	end
	moduleContext.Trove:Add(client:On("Mimic.Show", function(data: any)
		if data.Kind == "Figure" then
			endFigure()
			startFigure(data)
		elseif data.Kind == "Glimpse" then
			endGlimpse()
			glimpse = {
				Token = data.Token,
				Spots = data.Spots,
				Remaining = data.Window,
				Model = nil,
				Spot = nil,
				Shown = 0,
			}
		end
		if self.AutoRun and not running then
			running = true
			task.spawn(function()
				while running and (figure or glimpse) do
					MimicController.Tick(MimicController, task.wait())
				end
				running = false
			end)
		end
	end))
	moduleContext.Trove:Add(client:On("Mimic.Hide", function(token: any)
		if figure and figure.Token == token then
			endFigure()
		elseif glimpse and glimpse.Token == token then
			endGlimpse()
		end
	end))
end

function MimicController.Destroy(_self: any)
	running = false
	if figure then
		figure.Model:Destroy()
		figure = nil
	end
	if glimpse and glimpse.Model then
		glimpse.Model:Destroy()
	end
	glimpse = nil
	context = nil
end

return MimicController
