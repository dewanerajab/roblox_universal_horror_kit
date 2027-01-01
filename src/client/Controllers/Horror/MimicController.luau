--!strict
--[[
	MimicController (client)
	Presents what the server's Mimic module sends to this player only.
	Everything it creates is local; no other player ever sees it.

	Figure: a teammate's look walks from behind cover into view, stops, faces
	the player and says its line. Once seen, it is gone when it leaves the
	screen. If the player keeps watching for Duration, or walks up to it, it
	walks back behind cover. Unseen for UNSEEN_TIME, it is dropped.

	Walker: waits up to Window until the player looks at its path, then crosses
	it at a distance. Once seen for WALKER_SEEN it is gone for good the moment
	something hides it or it leaves the screen, and fades when the player comes
	close or its path ends in the open.

	Glimpse: waits up to Window for a prepared spot to fall near the edge of
	the screen, in clear view, and stands a dark silhouette there. It is gone
	when the player turns towards it, turns away, or after GLIMPSE_TIME. It
	never makes a sound and publishes nothing.
	With Anywhere, places are also worked out from the camera: solid ground near
	the edge of the screen, with room to stand, in clear view and away from
	other players. Prepared spots, if any, keep the first half of Window.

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
local Rng = require(ReplicatedStorage.HorrorKit.Utilities.Rng)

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
type Walker = {
	Token: number,
	Model: Model,
	Path: { Vector3 },
	Lift: Vector3,
	Remaining: number, -- seconds left to wait for the player's look
	Walking: boolean,
	Progress: number, -- studs
	SeenTime: number,
	Fade: number?, -- seconds since it began to fade
	Walk: AnimationTrack?,
}
type Watcher = {
	Token: number,
	Model: Model,
	At: CFrame, -- on the ground, facing the player
	Lift: Vector3,
	Remaining: number, -- seconds left to wait for the player to turn
	Standing: boolean,
	SeenTime: number,
	Fade: number?,
}
type Glimpse = {
	Token: number,
	Spots: { CFrame },
	Remaining: number,
	AnywhereBelow: number, -- camera places are allowed once Remaining is this low
	NextSearch: number, -- seconds
	Model: Instance?,
	Spot: CFrame?,
	Shown: number,
}

local WALK_SPEED = 8
local SEEN_TIME = 0.25
local UNSEEN_TIME = 12
local PERSONAL_SPACE = 6
local WALKER_SPEED = 9
local WALKER_SEEN = 0.8
local WALKER_NEAR = 20
local WALKER_FADE = 0.5
local WATCHER_SEEN = 0.6 -- seconds in view before it counts and may go
local WATCHER_TIME = 3.5 -- and the longest it lets itself be watched
local WATCHER_NEAR = 9
local WATCHER_FADE = 0.3
local EDGE_MIN, EDGE_MAX, EDGE_GONE = 0.7, 0.95, 0.5
local GLIMPSE_NEAR, GLIMPSE_FAR = 12, 35
local GLIMPSE_TIME = 1
local SEARCH_INTERVAL = 0.2
local MAX_STEP = 3 -- highest ground difference between player and glimpse
local BODY = Vector3.new(3, 5.6, 3) -- room a silhouette needs
local PLAYER_GAP = 10
local CHEST = Vector3.new(0, 3.5, 0)

local context: CoreTypes.ModuleContext? = nil
local figure: Figure? = nil
local walker: Walker? = nil
local watcher: Watcher? = nil
local glimpse: Glimpse? = nil
local running = false
local rng = Rng.new()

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

local function endWalker()
	local current = walker
	if current then
		walker = nil
		current.Model:Destroy()
		report(current.Token, current.SeenTime >= SEEN_TIME)
	end
end

local function endWatcher()
	local current = watcher
	if current then
		watcher = nil
		current.Model:Destroy()
		report(current.Token, current.SeenTime >= WATCHER_SEEN)
	end
end

local function endGlimpse()
	local current = glimpse
	if current then
		glimpse = nil
		if current.Model then
			current.Model:Destroy()
		end
		-- A turning camera can cut it to a frame or two; that one was not seen.
		report(current.Token, current.Model ~= nil and current.Shown >= SEEN_TIME)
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

-- The rig the server prepared, or nil after telling it that nothing was shown.
local function takeRig(data: any): (Model?, BasePart?)
	local folder = ReplicatedStorage:FindFirstChild("HorrorKitMimicRigs")
	local source = folder and folder:WaitForChild(data.Rig, 5)
	local model = if source then source:Clone() :: Model else nil
	local root = model and model:FindFirstChild("HumanoidRootPart")
	if not model or not root or not root:IsA("BasePart") then
		report(data.Token, false)
		return nil, nil
	end
	return model, root
end

local function startWalker(data: any)
	local model = takeRig(data)
	if not model then
		return
	end
	model.Name = "Walker"
	walker = {
		Token = data.Token,
		Model = model,
		Path = data.Path,
		Lift = Vector3.new(0, data.Height, 0),
		Remaining = data.Window,
		Walking = false,
		Progress = 0,
		SeenTime = 0,
		Fade = nil,
		Walk = nil,
	}
end

local function startWatcher(data: any)
	local model = takeRig(data)
	if not model then
		return
	end
	model.Name = "Watcher"
	watcher = {
		Token = data.Token,
		Model = model,
		At = data.At,
		Lift = Vector3.new(0, data.Height, 0),
		Remaining = data.Window,
		Standing = false,
		SeenTime = 0,
		Fade = nil,
	}
end

local function startFigure(data: any)
	local model, root = takeRig(data)
	if not model or not root then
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

-- Feet on the path after `progress` studs, the point ahead, and whether it ends there.
local function along(path: { Vector3 }, progress: number): (Vector3, Vector3, boolean)
	for index = 1, #path - 1 do
		local from, to = path[index], path[index + 1]
		local length = (to - from).Magnitude
		if progress < length then
			return from:Lerp(to, progress / length), to, false
		end
		progress -= length
	end
	return path[#path], path[#path] + (path[#path] - path[1]), true
end

local function hiddenAt(feet: Vector3, model: Instance): boolean
	return not isClear(feet + CHEST, model) and not isClear(feet + Vector3.new(0, 5, 0), model)
end

local function fadeModel(model: Model, share: number)
	for _, item in model:GetDescendants() do
		if item:IsA("BasePart") or item:IsA("Decal") then
			(item :: any).LocalTransparencyModifier = math.min(share, 1)
		end
	end
end

local function tickWalker(current: Walker, dt: number)
	local path, model = current.Path, current.Model
	if not current.Walking then
		current.Remaining -= dt
		if current.Remaining <= 0 then
			endWalker()
			return
		end
		-- It must not pop up in view, and the player must be looking its way.
		local middle = path[math.ceil(#path / 2)] + CHEST
		local x, visible = onScreen(middle)
		local _, startOnScreen = onScreen(path[1] + CHEST)
		if not visible or math.abs(x) > 0.8 or (startOnScreen and not hiddenAt(path[1], model)) then
			return
		end
		current.Walking = true
		model:PivotTo(facing(path[1] + current.Lift, path[2]))
		model.Parent = Workspace
		current.Walk = loadTrack(model, "walk")
		if current.Walk then
			current.Walk:Play()
		end
	end
	current.Progress += WALKER_SPEED * dt
	local feet, ahead, arrived = along(path, current.Progress)
	model:PivotTo(facing(feet + current.Lift, ahead))

	local _, visible = onScreen(feet + CHEST)
	local hidden = hiddenAt(feet, model)
	if visible and not hidden then
		current.SeenTime += dt
	end
	if (current.SeenTime >= WALKER_SEEN and (hidden or not visible)) or (arrived and (hidden or not visible)) then
		endWalker()
		return
	end
	local distance = (feet - Workspace.CurrentCamera.CFrame.Position).Magnitude
	if arrived or distance < WALKER_NEAR or current.Fade then
		local fade = (current.Fade or 0) + dt
		current.Fade = fade
		fadeModel(model, fade / WALKER_FADE)
		if fade >= WALKER_FADE then
			endWalker()
		end
	end
end

local function tickWatcher(current: Watcher, dt: number)
	local model, feet = current.Model, current.At.Position
	local x, onIt = onScreen(feet + CHEST)
	local hidden = hiddenAt(feet, model)
	if not current.Standing then
		current.Remaining -= dt
		if current.Remaining <= 0 then
			endWatcher()
			return
		end
		-- Never pops up in view: it is simply there when the player turns, or
		-- when the game has just covered the screen.
		local covered = context and context.State:Get("View.Covered")
		if math.abs(x) < 1.2 and not hidden and not covered then
			return
		end
		current.Standing = true
		model:PivotTo(current.At + current.Lift)
		model.Parent = Workspace
		local idle = loadTrack(model, "idle")
		if idle then
			idle:Play()
		end
	end
	local visible = onIt and not hidden
	if visible then
		current.SeenTime += dt
	else
		current.Remaining -= dt
	end
	if not visible and (current.SeenTime >= WATCHER_SEEN or current.Remaining <= 0) then
		endWatcher()
		return
	end
	local distance = (feet - Workspace.CurrentCamera.CFrame.Position).Magnitude
	if current.SeenTime >= WATCHER_TIME or distance < WATCHER_NEAR or current.Fade then
		local fade = (current.Fade or 0) + dt
		current.Fade = fade
		fadeModel(model, fade / WATCHER_FADE)
		if fade >= WATCHER_FADE then
			endWatcher()
		end
	end
end

local function nearPlayer(position: Vector3): boolean
	for _, player in Players:GetPlayers() do
		local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") and (root.Position - position).Magnitude < PLAYER_GAP then
			return true
		end
	end
	return false
end

-- One try: a place to stand near a random edge of the screen, or nil.
local function placeFromCamera(): CFrame?
	local character = Players.LocalPlayer and Players.LocalPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not character or not root or not root:IsA("BasePart") then
		return nil
	end
	local camera = Workspace.CurrentCamera
	local aspect = camera.ViewportSize.X / math.max(camera.ViewportSize.Y, 1)
	local side = if rng:NextNumber() < 0.5 then -1 else 1
	local x = side * (EDGE_MIN + rng:NextNumber() * (EDGE_MAX - EDGE_MIN))
	local sideways = x * math.tan(math.rad(camera.FieldOfView) / 2) * aspect
	local direction = camera.CFrame:VectorToWorldSpace(Vector3.new(sideways, 0, -1))
	local flat = Vector3.new(direction.X, 0, direction.Z)
	if flat.Magnitude < 0.01 then
		return nil
	end
	local distance = GLIMPSE_NEAR + rng:NextNumber() * (GLIMPSE_FAR - GLIMPSE_NEAR)
	local eye = camera.CFrame.Position
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character :: Instance }
	local under = Workspace:Raycast(root.Position, Vector3.new(0, -12, 0), params)
	if not under then
		return nil
	end
	local above = eye + flat.Unit * distance
	local floor = under.Position.Y
	local hit =
		Workspace:Raycast(Vector3.new(above.X, floor + MAX_STEP, above.Z), Vector3.new(0, -2 * MAX_STEP, 0), params)
	-- CanCollide false: something like a water surface, not a place to stand.
	if not hit or not (hit.Instance :: BasePart).CanCollide or hit.Material == Enum.Material.Water then
		return nil
	end
	local feet = hit.Position
	if
		nearPlayer(feet)
		or not isClear(feet + Vector3.new(0, 5.2, 0))
		or not isClear(feet + Vector3.new(0, 1, 0))
		or #Workspace:GetPartBoundsInBox(CFrame.new(feet + Vector3.new(0, 0.3 + BODY.Y / 2, 0)), BODY) > 0
	then
		return nil
	end
	return CFrame.new(feet)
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
	local spots = current.Spots
	current.NextSearch -= dt
	if current.Remaining <= current.AnywhereBelow and current.NextSearch <= 0 then
		current.NextSearch = SEARCH_INTERVAL
		local place = placeFromCamera()
		if place then
			spots = table.clone(spots)
			table.insert(spots, place)
		end
	end
	for _, spot in spots do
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
	if walker then
		tickWalker(walker, dt)
	end
	if watcher then
		tickWatcher(watcher, dt)
	end
	if glimpse then
		tickGlimpse(glimpse, dt)
	end
end

function MimicController.Init(self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	figure = nil
	walker = nil
	watcher = nil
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
		elseif data.Kind == "Walker" then
			endWalker()
			startWalker(data)
		elseif data.Kind == "Watcher" then
			endWatcher()
			startWatcher(data)
		elseif data.Kind == "Glimpse" then
			endGlimpse()
			glimpse = {
				Token = data.Token,
				Spots = data.Spots,
				Remaining = data.Window,
				AnywhereBelow = if not data.Anywhere
					then -math.huge
					elseif #data.Spots > 0 then data.Window / 2
					else data.Window,
				NextSearch = 0,
				Model = nil,
				Spot = nil,
				Shown = 0,
			}
		end
		if self.AutoRun and not running then
			running = true
			task.spawn(function()
				while running and (figure or walker or watcher or glimpse) do
					MimicController.Tick(MimicController, task.wait())
				end
				running = false
			end)
		end
	end))
	moduleContext.Trove:Add(client:On("Mimic.Hide", function(token: any)
		if figure and figure.Token == token then
			endFigure()
		elseif walker and walker.Token == token then
			endWalker()
		elseif watcher and watcher.Token == token then
			endWatcher()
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
	if walker then
		walker.Model:Destroy()
		walker = nil
	end
	if watcher then
		watcher.Model:Destroy()
		watcher = nil
	end
	if glimpse and glimpse.Model then
		glimpse.Model:Destroy()
	end
	glimpse = nil
	context = nil
end

return MimicController
