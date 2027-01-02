--!strict
--[[
	MimicController (client)
	Presents what the server's Mimic module sends to this player only.
	Everything it creates is local; no other player ever sees it.

	Figures, walkers and watchers must pass for a person, so none of them ever
	appears or disappears in front of the player. They start where the player
	cannot see them, move at the pace of a player, and leave on foot: they look
	for a place out of sight, walk there around what stands in the way
	(PathfindingService), and are removed only once all of the body is hidden
	for HIDDEN_TIME, or has been off the screen for AWAY_TIME. Who keeps
	looking, or comes along, sees them walk on; only FAR off do they fade.
	The server is told as soon as somebody starts to leave.

	Figure: a teammate's look walks from behind cover into view, stops, faces
	the player and says its line. After Duration, or when the player comes
	close, it leaves. Unseen for UNSEEN_TIME, it is dropped.

	Walker: waits up to Window until the player looks at its path, then crosses
	it at a distance. It leaves when its path ends in the open or the player
	comes close.

	Watcher: waits up to Window until the player can turn to find it standing
	there. It leaves once they look away again, come close, or have watched it
	for WATCHER_TIME.

	A walker or watcher may have a Manner (see the server's Mimic): "Backward",
	"Turn" or "Mirror".

	Glimpse: waits up to Window for a prepared spot to fall near the edge of
	the screen, in clear view, and stands a dark silhouette there. It is gone
	when the player turns towards it, turns away, or after GLIMPSE_TIME. It
	never makes a sound and publishes nothing.
	With Anywhere, places are also worked out from the camera: solid ground near
	the edge of the screen, with room to stand, in clear view and away from
	other players. Prepared spots, if any, keep the first half of Window.

	A double (Mimic:ShowDouble) is shown by DoubleController, which hands it over
	with MimicController.SendOff once it only has to get out of sight.

	Screen position is measured from the centre: 0 is the centre, 1 the edge.

	The server is told once per token whether the player saw anything.

	Client event: Mimic.Line(text, model) when a figure speaks. The game shows
	it, for instance as a chat bubble above the model.
	Optional silhouette model: ReplicatedStorage.HorrorKitMimics.Silhouette
	(pivot at its feet, facing -Z); otherwise a plain one is built from parts.
	controller:Tick(dt) runs automatically unless controller.AutoRun = false.
]]

local PathfindingService = game:GetService("PathfindingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local CoreTypes = require(ReplicatedStorage.HorrorKit.Types.CoreTypes)
local Figures = require(ReplicatedStorage.HorrorKit.Utilities.Figures)
local Rng = require(ReplicatedStorage.HorrorKit.Utilities.Rng)

-- Somebody on foot: the model and where it is.
type Body = {
	Model: Model,
	Lift: Vector3, -- from the feet to the pivot
	Feet: Vector3,
	Heading: Vector3, -- flat
	Speed: number,
	Walk: AnimationTrack?,
	Moving: boolean,
	Reverse: boolean, -- walks with its back first
	Drift: number?, -- radians its look is off the way it walks
	Hop: number?, -- seconds since it jumped
}
-- What a figure does once it is there, one after the other. See the server's Mimic.
type Act = {
	Do: string,
	At: Vector3?,
	Stop: number?,
	Player: boolean?,
	Time: number?,
	Line: string?,
	Item: string?,
}
type Errand = {
	Acts: { Act },
	Index: number,
	Time: number, -- seconds in this act
	Front: Vector3, -- where it faced when the act began
	Route: { Vector3 }?,
	Next: number,
	Searching: boolean,
	Turn: number, -- of its look, which never rests for long
	TurnIn: number,
	Near: number, -- seconds the player stood right at it
	Tools: { [string]: Tool },
	Held: Tool?,
	Hold: AnimationTrack?,
	Jump: AnimationTrack?,
	Lamp: Light?,
	Retry: number, -- seconds until it looks for the way to the player again
}
type Figure = {
	Token: number,
	Body: Body,
	To: Vector3,
	Line: string?,
	Duration: number,
	Arrived: boolean,
	Standing: number,
	Turning: boolean,
	SeenTime: number,
	Age: number,
	Errand: Errand?,
}
type Walker = {
	Token: number,
	Body: Body,
	Path: { Vector3 },
	Next: number, -- point of the path it walks to
	Remaining: number, -- seconds left to wait for the player's look
	Walking: boolean,
	SeenTime: number,
	Look: number, -- seconds it still wants to stop and look
}
type Watcher = {
	Token: number,
	Body: Body,
	Remaining: number, -- seconds left to wait for the player to turn
	Standing: boolean,
	SeenTime: number,
	Manner: string?,
	Turned: number?, -- seconds since it began to turn round
	Player: Vector3?, -- where they were, for Mirror
}
type Leaver = {
	Body: Body,
	Pace: number, -- its own; faster while the player is at its heels
	Route: { Vector3 },
	Next: number,
	Searching: boolean,
	SearchIn: number,
	HiddenTime: number,
	AwayTime: number,
	Age: number,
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

local WALK_SPEED = 9 -- when the server names no pace
local TRACK_SPEED = 14.5 -- at which the walk animation fits, as in Animate
local TURN_SPEED = math.rad(540)
local TURN_FROM, TURN_TO = math.cos(math.rad(40)), math.cos(math.rad(4))
local SEEN_TIME = 0.25
local UNSEEN_TIME = 12
local PERSONAL_SPACE = 8
local TOUCH, TOUCH_TIME, NEAR_TIME = 2.5, 4.5, 2.5 -- studs, studs and seconds: nobody may find that it is air
local QUICK_TURN = math.rad(260) -- of somebody who looks about with a mouse or a thumb
local WALK_LIMIT, FOLLOW_GAP, FOLLOW_EVERY = 12, 8, 0.5
local HOP_TIME, HOP_SPEED = 0.51, 50 -- a jump as Roblox makes it
local FLASH_TIME = 0.15
local GRIP = CFrame.new(0, -1, 0) * CFrame.Angles(-math.pi / 2, 0, 0) -- as Roblox holds a tool in an R6 hand
local LINE_DELAY = 0.7 -- a person stops first, then speaks
local WALKER_NEAR = 20
local WATCHER_SEEN = 0.6 -- seconds in view before it counts and may go
local WATCHER_TIME = 3.5 -- and the longest it lets itself be watched
local WATCHER_NEAR = 9
local LOOK_TIME = 2.2 -- seconds a walker stops to look
local SLOW_TURN = math.rad(75)
local TURN_TIME = 3.6 -- seconds from the first move to walking off
local MIRROR_TIME = 9
local HIDDEN_TIME = 1.2 -- whoever passes behind a post comes out again
local AWAY_TIME = 5
local HEELS, HURRY = 14, 18 -- studs to the player, and the least speed then
local FAR, LONG, FADE = 70, 20, 1.5 -- studs and seconds of leaving, then the fade
local HIDE_DISTANCES = { 10, 18, 28, 42 }
local HIDE_ANGLES = 12
local HIDE_TRIES = 4 -- routes computed per search
local BODY_SIDE, HIDE_SIDE = 1.3, 3 -- half the width that has to be hidden: a body, a place to hide
local KEEP_OFF = 7 -- studs a route stays away from the player
local STRIDE, MAX_CLIMB = 4, 1.5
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
local leavers: { Leaver } = {}
local running = false
local rng = Rng.new()

local onScreen, isClear, facing, loadTrack = Figures.OnScreen, Figures.IsClear, Figures.Facing, Figures.LoadTrack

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

-- Somebody with their feet here: is any of them on the screen, and is all of
-- them behind something? A shoulder past a corner is not hidden.
local function sightOf(feet: Vector3, model: Instance?, half: number?): (boolean, boolean)
	local eye = Workspace.CurrentCamera.CFrame.Position
	local flat = Vector3.new(feet.X - eye.X, 0, feet.Z - eye.Z)
	local side = if flat.Magnitude > 0.01 then Vector3.new(-flat.Z, 0, flat.X).Unit else Vector3.xAxis
	side *= half or BODY_SIDE
	local on, hidden = false, true
	for _, offset in { CHEST + side, CHEST - side, Vector3.new(0, 5, 0), CHEST, Vector3.new(0, 1, 0) } do
		local point = feet + offset
		local _, visible = onScreen(point)
		on = on or visible
		hidden = hidden and not isClear(point, model)
	end
	return on, hidden
end

local function inView(feet: Vector3, model: Instance?): boolean
	local on, hidden = sightOf(feet, model)
	return on and not hidden
end

-- Where the player stands; the camera may be well behind them.
local function playerAt(): Vector3
	local character = Players.LocalPlayer and Players.LocalPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root.Position else Workspace.CurrentCamera.CFrame.Position
end

local function forgetFigure(seen: boolean)
	local current = figure
	if current then
		figure = nil
		report(current.Token, seen)
	end
end

local function forgetWalker()
	local current = walker
	if current then
		walker = nil
		report(current.Token, current.SeenTime >= SEEN_TIME)
	end
end

local function forgetWatcher()
	local current = watcher
	if current then
		watcher = nil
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

local function flatUnit(offset: Vector3): Vector3?
	local flat = Vector3.new(offset.X, 0, offset.Z)
	return if flat.Magnitude > 0.01 then flat.Unit else nil
end

local function placeBody(body: Body)
	local at = body.Feet + body.Lift
	local hop = body.Hop
	if hop then
		at += Vector3.new(0, math.max(HOP_SPEED * hop * (1 - hop / HOP_TIME), 0), 0)
	end
	body.Model:PivotTo(facing(at, at + body.Heading))
end

-- Turns like a person, not at once. Returns how well it faces that way now.
local function turnBody(body: Body, towards: Vector3, dt: number, speed: number?): number
	local wanted = flatUnit(towards - body.Feet)
	if not wanted then
		return 1
	end
	local now, goal = math.atan2(body.Heading.X, body.Heading.Z), math.atan2(wanted.X, wanted.Z)
	local off = (goal - now + math.pi) % (2 * math.pi) - math.pi
	local angle = now + math.clamp(off, -(speed or TURN_SPEED) * dt, (speed or TURN_SPEED) * dt)
	body.Heading = Vector3.new(math.sin(angle), 0, math.cos(angle))
	return body.Heading:Dot(wanted)
end

local function setMoving(body: Body, moving: boolean)
	if body.Moving ~= moving then
		body.Moving = moving
		local track = body.Walk
		if track and moving then
			track:Play()
		elseif track then
			track:Stop()
		end
	end
	if moving and body.Walk then
		body.Walk:AdjustSpeed((if body.Reverse then -1 else 1) * body.Speed / TRACK_SPEED)
	end
end

-- One step towards a point; true once it is there.
local function stepBody(body: Body, target: Vector3, dt: number): boolean
	local offset = target - body.Feet
	local reach = body.Speed * dt
	setMoving(body, true)
	local ahead = if body.Reverse then -offset else offset
	turnBody(body, body.Feet + CFrame.Angles(0, body.Drift or 0, 0):VectorToWorldSpace(ahead), dt)
	local there = offset.Magnitude <= reach
	body.Feet = if there then target else body.Feet + offset.Unit * reach
	placeBody(body)
	return there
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

-- Puts the body into the world, where the player cannot see it.
local function enter(body: Body)
	placeBody(body)
	body.Model.Parent = Workspace
	local idle = loadTrack(body.Model, "idle")
	if idle then
		idle:Play()
	end
	if body.Model:FindFirstChildWhichIsA("Tool") then
		local hold = loadTrack(body.Model, "toolnone")
		if hold then
			hold.Priority = Enum.AnimationPriority.Action
			hold:Play()
		end
	end
	body.Walk = loadTrack(body.Model, "walk")
end

local function newBody(model: Model, data: any, name: string, feet: Vector3, towards: Vector3): Body
	model.Name = name
	return {
		Model = model,
		Lift = Vector3.new(0, data.Height, 0),
		Feet = feet,
		Heading = flatUnit(towards - feet) or Vector3.zAxis,
		Speed = data.Speed or WALK_SPEED,
		Walk = nil,
		Moving = false,
		Reverse = data.Manner == "Backward",
	}
end

-- From here on it only has to get out of sight.
local function leave(body: Body)
	if body.Model.Parent == nil then
		body.Model:Destroy()
		return
	end
	table.insert(leavers, {
		Body = body,
		Pace = body.Speed,
		Route = {},
		Next = 1,
		Searching = false,
		SearchIn = 0,
		HiddenTime = 0,
		AwayTime = 0,
		Age = 0,
		Fade = nil,
	})
end

local function leaveFigure()
	local current = figure
	if current then
		forgetFigure(current.SeenTime >= SEEN_TIME)
		leave(current.Body)
	end
end

local function leaveWalker()
	local current = walker
	if current then
		forgetWalker()
		leave(current.Body)
	end
end

local function leaveWatcher()
	local current = watcher
	if current then
		forgetWatcher()
		leave(current.Body)
	end
end

local function startWalker(data: any)
	local model = takeRig(data)
	if model then
		walker = {
			Token = data.Token,
			Body = newBody(model, data, "Walker", data.Path[1], data.Path[2]),
			Path = data.Path,
			Next = 2,
			Remaining = data.Window,
			Walking = false,
			SeenTime = 0,
			Look = if data.Manner == "Turn" then LOOK_TIME else 0,
		}
	end
end

local function startWatcher(data: any)
	local model = takeRig(data)
	if model then
		local feet = data.At.Position
		local front = if data.Manner == "Turn" then -data.At.LookVector else data.At.LookVector
		watcher = {
			Token = data.Token,
			Body = newBody(model, data, "Watcher", feet, feet + front),
			Remaining = data.Window,
			Standing = false,
			SeenTime = 0,
			Manner = data.Manner,
			Turned = nil,
			Player = nil,
		}
	end
end

-- Before the model enters the world: what lies loose in it would fall.
local function newErrand(body: Body, acts: { Act }): Errand
	local tools: { [string]: Tool } = {}
	local pocket = body.Model:FindFirstChild("HK_Items")
	if pocket then
		for _, item in pocket:GetChildren() do
			if item:IsA("Tool") then
				item.Parent = nil
				tools[item.Name] = item
			end
		end
		pocket:Destroy()
	end
	return {
		Acts = acts,
		Index = 0,
		Time = 0,
		Front = body.Heading,
		Route = nil,
		Next = 1,
		Searching = false,
		Turn = 0,
		TurnIn = 0,
		Near = 0,
		Tools = tools,
		Held = nil,
		Hold = nil,
		Jump = nil,
		Lamp = nil,
		Retry = 0,
	}
end

local function startFigure(data: any)
	local model = takeRig(data)
	if model then
		local body = newBody(model, data, "Figure", data.From, data.To)
		figure = {
			Token = data.Token,
			Body = body,
			To = data.To,
			Line = data.Line,
			Duration = data.Duration,
			Arrived = false,
			Standing = 0,
			Turning = false,
			SeenTime = 0,
			Age = 0,
			Errand = if data.Acts then newErrand(body, data.Acts) else nil,
		}
	end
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

local function solidParams(model: Instance): RaycastParams
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local excluded: { Instance } = { model }
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(excluded, player.Character)
		end
	end
	params.FilterDescendantsInstances = excluded
	params.RespectCanCollide = true -- an invisible wall is in the way, a leaf is not
	return params
end

local function groundNear(position: Vector3, params: RaycastParams): Vector3?
	local hit = Workspace:Raycast(position + Vector3.new(0, 4, 0), Vector3.new(0, -9, 0), params)
	return if hit and hit.Material ~= Enum.Material.Water then hit.Position else nil
end

-- Points on the ground in a straight line, as far as somebody can walk.
local function straight(from: Vector3, to: Vector3, params: RaycastParams): ({ Vector3 }, boolean)
	local points: { Vector3 } = {}
	local offset = to - from
	local count = math.max(math.ceil(offset.Magnitude / STRIDE), 1)
	local last = from
	for index = 1, count do
		local feet = groundNear(from + offset * (index / count), params)
		if not feet or math.abs(feet.Y - last.Y) > MAX_CLIMB then
			return points, false
		end
		for _, height in { 2, 4.5 } do
			local up = Vector3.new(0, height, 0)
			if
				Workspace:Raycast(last + up, feet - last, params) or Workspace:Raycast(feet + up, last - feet, params)
			then
				return points, false
			end
		end
		table.insert(points, feet)
		last = feet
	end
	return points, true
end

-- Whether a route from here runs into the player; walking away from them is fine.
local function meetsPlayer(from: Vector3, route: { Vector3 }, player: Vector3): boolean
	local limit = math.min(KEEP_OFF, ((from - player) * Vector3.new(1, 0, 1)).Magnitude - 1)
	local last = from
	for _, point in route do
		for share = 0.25, 1, 0.25 do
			if ((last:Lerp(point, share) - player) * Vector3.new(1, 0, 1)).Magnitude < limit then
				return true
			end
		end
		last = point
	end
	return false
end

local function around(from: Vector3, to: Vector3, params: RaycastParams): { Vector3 }?
	local ok, points = pcall(function(): { Vector3 }?
		local path = PathfindingService:CreatePath({ AgentRadius = 1.5, AgentHeight = 5, AgentCanJump = false })
		path:ComputeAsync(from, to)
		if path.Status ~= Enum.PathStatus.Success then
			return nil
		end
		local found: { Vector3 } = {}
		for _, waypoint in path:GetWaypoints() do
			table.insert(found, groundNear(waypoint.Position, params) or waypoint.Position)
		end
		return found
	end)
	return if ok and points and #points > 0 then points else nil
end

-- Errands -------------------------------------------------------------------

-- Another thing in the hand, or nothing. The tools are kept out of the world meanwhile.
local function take(body: Body, errand: Errand, name: string?)
	if errand.Held then
		errand.Held.Parent = nil
		errand.Held = nil
	end
	local tool = if name then errand.Tools[name] else nil
	local arm = body.Model:FindFirstChild("Right Arm")
	local handle = tool and tool:FindFirstChild("Handle")
	if not tool or not arm or not arm:IsA("BasePart") or not handle or not handle:IsA("BasePart") then
		if errand.Hold then
			errand.Hold:Stop()
		end
		return
	end
	local old = arm:FindFirstChild("RightGrip")
	if old then
		old:Destroy()
	end
	local grip = Instance.new("Weld")
	grip.Name = "RightGrip"
	grip.Part0, grip.Part1 = arm, handle
	grip.C0, grip.C1 = GRIP, tool.Grip
	grip.Parent = arm
	tool.Parent = body.Model
	errand.Held = tool
	if errand.Hold and not errand.Hold.IsPlaying then
		errand.Hold:Play()
	end
end

-- A look that drifts and jerks like one steered by hand.
local function fidget(errand: Errand, dt: number, most: number): number
	errand.TurnIn -= dt
	if errand.TurnIn <= 0 then
		errand.TurnIn = 0.4 + rng:NextNumber() * 1.8
		errand.Turn = (rng:NextNumber() * 2 - 1) * most
	end
	return errand.Turn
end

local function lookAt(body: Body, errand: Errand, at: Vector3?, dt: number)
	local way = (if at then flatUnit(at - body.Feet) else nil) or errand.Front
	local turn = fidget(errand, dt, math.rad(if at then 9 else 65))
	turnBody(body, body.Feet + CFrame.Angles(0, turn, 0):VectorToWorldSpace(way), dt, QUICK_TURN)
end

-- Towards a point, or near it; true once it is there or cannot get there.
local function walkTo(body: Body, errand: Errand, act: Act, dt: number): boolean
	local route = errand.Route
	if not route then
		if not errand.Searching then
			local params = solidParams(body.Model)
			local offset = ((act.At or body.Feet) - body.Feet) * Vector3.new(1, 0, 1)
			local length = offset.Magnitude - (act.Stop or 0)
			if length < 1 then
				return true
			end
			local to = groundNear(body.Feet + offset.Unit * length, params)
			if not to then
				return true
			end
			local points, whole = straight(body.Feet, to, params)
			if whole then
				errand.Route, errand.Next = points, 1
				return false
			end
			errand.Searching = true
			local index = errand.Index
			task.spawn(function()
				local found = around(body.Feet, to, params)
				if errand.Index == index then
					errand.Route, errand.Next = found or {}, 1
				end
				errand.Searching = false
			end)
		end
		setMoving(body, false)
		return false
	end
	local target = route[errand.Next]
	if not target or meetsPlayer(body.Feet, { target }, playerAt()) then
		return true
	end
	body.Drift = fidget(errand, dt, math.rad(14))
	if stepBody(body, target, dt) then
		errand.Next += 1
	end
	return false
end

-- Keeps up with the player, a few steps behind, where the way is free.
local function keepUp(body: Body, errand: Errand, dt: number)
	local player = playerAt()
	local offset = (player - body.Feet) * Vector3.new(1, 0, 1)
	errand.Retry -= dt
	if offset.Magnitude <= FOLLOW_GAP then
		errand.Route = nil
	elseif errand.Retry <= 0 and (errand.Route or offset.Magnitude > FOLLOW_GAP + 3) then
		errand.Retry = FOLLOW_EVERY
		local to = body.Feet + offset.Unit * (offset.Magnitude - FOLLOW_GAP + 1)
		errand.Route, errand.Next = (straight(body.Feet, to, solidParams(body.Model))), 1
	end
	local target = errand.Route and errand.Route[errand.Next]
	if target then
		body.Drift = fidget(errand, dt, math.rad(10))
		if stepBody(body, target, dt) then
			errand.Next += 1
		end
	else
		setMoving(body, false)
		lookAt(body, errand, player, dt)
	end
end

-- One act for dt seconds; true once it is over.
local function perform(body: Body, errand: Errand, act: Act, dt: number): boolean
	local first = errand.Time == 0
	errand.Time += dt
	if act.Do == "Walk" then
		return walkTo(body, errand, act, dt) or errand.Time >= (act.Time or WALK_LIMIT)
	elseif act.Do == "Follow" then
		keepUp(body, errand, dt)
		return errand.Time >= (act.Time or 6)
	end
	setMoving(body, false)
	if act.Do == "Take" then
		take(body, errand, act.Item)
		return true
	elseif act.Do == "Say" then
		-- Whoever types stands still, and the words come all at once.
		if errand.Time < (act.Time or 0) then
			return false
		end
		if act.Line and context then
			context.Events:Publish("Mimic.Line", act.Line, body.Model)
		end
		return true
	elseif act.Do == "Flash" then
		if first then
			local lamp = errand.Held and errand.Held:FindFirstChild("Flash", true)
			if lamp and lamp:IsA("Light") then
				lamp.Enabled = true
				errand.Lamp = lamp
			end
		end
		if errand.Time >= FLASH_TIME then
			if errand.Lamp then
				errand.Lamp.Enabled = false
				errand.Lamp = nil
			end
			return true
		end
		return false
	elseif act.Do == "Jump" then
		if first then
			body.Hop = 0
			if errand.Jump then
				errand.Jump:Play(0.1)
			end
		end
		if errand.Time >= HOP_TIME then
			body.Hop = nil
			if errand.Jump then
				errand.Jump:Stop(0.1)
			end
			return true
		end
		body.Hop = errand.Time
		return false
	end
	-- "Wait"
	lookAt(body, errand, if act.Player then playerAt() else act.At, dt)
	return errand.Time >= (act.Time or 1)
end

-- True once it has done everything, or the player is about to walk through it.
local function tickErrand(body: Body, errand: Errand, dt: number): boolean
	local gap = ((body.Feet - playerAt()) * Vector3.new(1, 0, 1)).Magnitude
	errand.Near = if gap < TOUCH_TIME then errand.Near + dt else 0
	local act = errand.Acts[errand.Index]
	local touched = gap < TOUCH or errand.Near >= NEAR_TIME
	if act and (perform(body, errand, act, dt) or touched) or errand.Index == 0 then
		errand.Index += 1
		errand.Time, errand.Route, errand.Front = 0, nil, body.Heading
		errand.Retry, errand.TurnIn = 0, 0
	end
	local over = touched or errand.Acts[errand.Index] == nil
	if over then
		body.Hop, body.Drift = nil, nil
		if errand.Lamp then
			errand.Lamp.Enabled = false
		end
		if errand.Jump then
			errand.Jump:Stop(0.1)
		end
	end
	placeBody(body)
	return over
end

local function enterFigure(current: Figure)
	local body, errand = current.Body, current.Errand
	enter(body)
	if errand then
		errand.Hold = loadTrack(body.Model, "toolnone")
		if errand.Hold then
			errand.Hold.Priority = Enum.AnimationPriority.Action
		end
		errand.Jump = loadTrack(body.Model, "jump")
		if errand.Jump then
			errand.Jump.Looped = false
		end
		local start = body.Model:GetAttribute("HK_Held")
		take(body, errand, if type(start) == "string" then start else nil)
	end
end

local function tickFigure(current: Figure, dt: number)
	local body = current.Body
	current.Age += dt
	local visible = inView(body.Feet, body.Model)
	if body.Model.Parent == nil then
		-- The server judged from where the player stands; the camera may see more.
		if not visible then
			enterFigure(current)
		elseif current.Age >= UNSEEN_TIME then
			leaveFigure()
			return
		else
			return
		end
	end
	if visible then
		current.SeenTime += dt
	elseif current.SeenTime < SEEN_TIME and current.Age >= UNSEEN_TIME then
		forgetFigure(false)
		body.Model:Destroy()
		return
	end

	local observer = playerAt()
	local errand = current.Errand
	if not errand and (body.Feet + CHEST - observer).Magnitude < PERSONAL_SPACE then
		leaveFigure()
		return
	end
	if not current.Arrived then
		current.Arrived = stepBody(body, current.To, dt)
		return
	end
	if errand then
		if tickErrand(body, errand, dt) then
			leaveFigure()
		end
		return
	end
	setMoving(body, false)
	-- People turn to you when you have moved, they do not follow you like a turret.
	local towards = flatUnit(observer - body.Feet)
	if towards and body.Heading:Dot(towards) < TURN_FROM then
		current.Turning = true
	end
	if current.Turning then
		current.Turning = turnBody(body, observer, dt) < TURN_TO
		placeBody(body)
	end
	current.Standing += dt
	local line = current.Line
	if line and current.Standing >= LINE_DELAY and context then
		current.Line = nil
		context.Events:Publish("Mimic.Line", line, body.Model)
	end
	if current.Standing >= current.Duration then
		leaveFigure()
	end
end

-- The way to the nearest place out of the player's sight, or else simply away.
-- Yields while a path is computed.
local function findWayOut(body: Body): { Vector3 }
	local params = solidParams(body.Model)
	local from, player = body.Feet, playerAt()
	local away = flatUnit(from - player) or body.Heading
	type Option = { At: Vector3, Cost: number }
	local options: { Option } = {}
	local turned = rng:NextNumber()
	for _, distance in HIDE_DISTANCES do
		for index = 1, HIDE_ANGLES do
			local angle = (index + turned) / HIDE_ANGLES * 2 * math.pi
			local direction = Vector3.new(math.sin(angle), 0, math.cos(angle))
			local feet = groundNear(from + direction * distance, params)
			if feet then
				local _, hidden = sightOf(feet, body.Model, HIDE_SIDE)
				if hidden then
					table.insert(options, { At = feet, Cost = distance * (1.6 - direction:Dot(away)) })
				end
			end
		end
	end
	table.sort(options, function(a: Option, b: Option): boolean
		return a.Cost < b.Cost
	end)
	for index = 1, math.min(#options, HIDE_TRIES) do
		local at = options[index].At
		local points, whole = straight(from, at, params)
		local route = if whole then points else around(from, at, params)
		if route and not meetsPlayer(from, route, player) then
			return route
		end
	end
	local best: { Vector3 } = {}
	local bestReach = 6 -- shorter is not worth walking
	for index = -4, 4 do
		local direction = CFrame.Angles(0, index * math.rad(20), 0):VectorToWorldSpace(away)
		local points = straight(from, from + direction * 32, params)
		local reach = if #points > 0 then (points[#points] - from):Dot(away) else 0
		if reach > bestReach then
			best, bestReach = points, reach
		end
	end
	return best
end

-- Returns whether it is gone.
local function tickLeaver(current: Leaver, dt: number): boolean
	local body = current.Body
	local on, hidden = sightOf(body.Feet, body.Model)
	current.Age += dt
	current.HiddenTime = if hidden then current.HiddenTime + dt else 0
	current.AwayTime = if on then 0 else current.AwayTime + dt
	if current.HiddenTime >= HIDDEN_TIME or current.AwayTime >= AWAY_TIME then
		return true
	end
	local distance = (body.Feet + CHEST - playerAt()).Magnitude
	if current.Fade or (distance >= FAR and current.Age >= LONG) then
		local fade = (current.Fade or 0) + dt
		current.Fade = fade
		Figures.Fade(body.Model, fade / FADE)
		if fade >= FADE then
			return true
		end
	end
	body.Speed = if distance < HEELS then math.max(current.Pace, HURRY) else current.Pace
	local target = current.Route[current.Next]
	if target then
		if stepBody(body, target, dt) then
			current.Next += 1
		end
		return false
	end
	setMoving(body, false)
	current.SearchIn -= dt
	if not hidden and not current.Searching and current.SearchIn <= 0 then
		current.Searching = true
		task.spawn(function()
			local route = findWayOut(body)
			current.Route, current.Next = route, 1
			current.SearchIn = if #route > 0 then 0 else 1
			current.Searching = false
		end)
	end
	return false
end

local function tickWalker(current: Walker, dt: number)
	local body, path = current.Body, current.Path
	if not current.Walking then
		current.Remaining -= dt
		if current.Remaining <= 0 then
			leaveWalker()
			return
		end
		-- It must not pop up in view, and the player must be looking its way.
		local x, visible = onScreen(path[math.ceil(#path / 2)] + CHEST)
		if not visible or math.abs(x) > 0.8 or inView(path[1], body.Model) then
			return
		end
		current.Walking = true
		enter(body)
	end
	if current.Look > 0 and current.SeenTime >= SEEN_TIME and current.Next > #path / 2 then
		current.Look -= dt
		setMoving(body, false)
		turnBody(body, playerAt(), dt, SLOW_TURN * 2)
		placeBody(body)
	elseif stepBody(body, path[current.Next], dt) then
		current.Next += 1
	end
	if inView(body.Feet, body.Model) then
		current.SeenTime += dt
	end
	local distance = (body.Feet + CHEST - playerAt()).Magnitude
	if current.Next > #path or distance < WALKER_NEAR then
		leaveWalker()
	end
end

-- Moves aside with the player, as far as the ground allows.
local function mirror(current: Watcher, dt: number)
	local body = current.Body
	local player = playerAt()
	local before = current.Player or player
	current.Player = player
	local towards = flatUnit(player - body.Feet)
	if not towards then
		return
	end
	local side = Vector3.new(-towards.Z, 0, towards.X)
	local moved = math.clamp((player - before):Dot(side), -20 * dt, 20 * dt)
	local moving = math.abs(moved) > 2 * dt
	if moving then
		local params = solidParams(body.Model)
		local step = side * moved
		local ahead = step.Unit * 1.5
		local points, whole = straight(body.Feet, body.Feet + ahead, params)
		local feet = if whole and #points > 0 then groundNear(body.Feet + step, params) else nil
		if feet then
			body.Feet = feet
		else
			moving = false
		end
	end
	setMoving(body, moving)
	turnBody(body, player, dt)
	placeBody(body)
end

local function tickWatcher(current: Watcher, dt: number)
	local body = current.Body
	local x = onScreen(body.Feet + CHEST)
	local on, hidden = sightOf(body.Feet, body.Model)
	if not current.Standing then
		current.Remaining -= dt
		if current.Remaining <= 0 then
			leaveWatcher()
			return
		end
		-- Never pops up in view: it is simply there when the player turns, or
		-- when the game has just covered the screen.
		local covered = context and context.State:Get("View.Covered")
		if math.abs(x) < 1.2 and not hidden and not covered then
			return
		end
		current.Standing = true
		enter(body)
	end
	local visible = on and not hidden
	if visible then
		current.SeenTime += dt
	else
		current.Remaining -= dt
	end
	local near = (body.Feet + CHEST - playerAt()).Magnitude < WATCHER_NEAR
	local manner = current.Manner
	if manner == "Mirror" then
		mirror(current, dt)
	end
	if not visible and (current.SeenTime >= WATCHER_SEEN or current.Remaining <= 0) then
		-- One that plays along is not put off by a short look aside.
		if manner ~= "Mirror" or current.Remaining <= 0 or current.SeenTime >= MIRROR_TIME / 2 then
			leaveWatcher()
		end
		return
	end
	if manner == "Turn" and (current.Turned or near or current.SeenTime >= WATCHER_TIME / 2) then
		local turned = (current.Turned or 0) + dt
		current.Turned = turned
		turnBody(body, playerAt(), dt, SLOW_TURN)
		placeBody(body)
		if turned >= TURN_TIME then
			leaveWatcher()
		end
	elseif near or current.SeenTime >= (if manner == "Mirror" then MIRROR_TIME else WATCHER_TIME) then
		leaveWatcher()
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

-- Runs only while there is something to show.
local function run()
	if MimicController.AutoRun and not running then
		running = true
		task.spawn(function()
			while running and (figure or walker or watcher or glimpse or #leavers > 0) do
				MimicController.Tick(MimicController, task.wait())
			end
			running = false
		end)
	end
end

-- Whether any of somebody with their feet here can be seen now.
function MimicController.InView(_self: any, feet: Vector3, model: Instance?): boolean
	return inView(feet, model)
end

--[[
	For a figure another controller has shown: it walks out of the player's sight and
	is destroyed there, like all of them. The model must stand in the world.
]]
function MimicController.SendOff(
	_self: any,
	model: Model,
	feet: Vector3,
	heading: Vector3,
	lift: Vector3,
	walk: AnimationTrack?
)
	if walk then
		walk:Stop() -- or setMoving would not know that it plays
	end
	leave({
		Model = model,
		Lift = lift,
		Feet = feet,
		Heading = heading,
		Speed = WALK_SPEED,
		Walk = walk,
		Moving = false,
		Reverse = false,
	})
	run()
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
	for index = #leavers, 1, -1 do
		local current = leavers[index]
		if tickLeaver(current, dt) then
			table.remove(leavers, index)
			current.Body.Model:Destroy()
		end
	end
end

function MimicController.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	figure = nil
	walker = nil
	watcher = nil
	glimpse = nil
	leavers = {}
	running = false
	local client = moduleContext.GetModule("RemoteClient")
	if not client:Has("Mimic.Show") then
		return
	end
	moduleContext.Trove:Add(client:On("Mimic.Show", function(data: any)
		if data.Kind == "Figure" then
			leaveFigure()
			startFigure(data)
			if figure then
				tickFigure(figure, 0) -- it starts out of sight
			end
		elseif data.Kind == "Walker" then
			leaveWalker()
			startWalker(data)
		elseif data.Kind == "Watcher" then
			leaveWatcher()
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
		run()
	end))
	moduleContext.Trove:Add(client:On("Mimic.Hide", function(token: any)
		if figure and figure.Token == token then
			leaveFigure()
		elseif walker and walker.Token == token then
			leaveWalker()
		elseif watcher and watcher.Token == token then
			leaveWatcher()
		elseif glimpse and glimpse.Token == token then
			endGlimpse()
		end
	end))
end

function MimicController.Destroy(_self: any)
	running = false
	if figure then
		figure.Body.Model:Destroy()
		figure = nil
	end
	if walker then
		walker.Body.Model:Destroy()
		walker = nil
	end
	if watcher then
		watcher.Body.Model:Destroy()
		watcher = nil
	end
	if glimpse and glimpse.Model then
		glimpse.Model:Destroy()
	end
	glimpse = nil
	for _, current in leavers do
		current.Body.Model:Destroy()
	end
	leavers = {}
	context = nil
end

return MimicController
