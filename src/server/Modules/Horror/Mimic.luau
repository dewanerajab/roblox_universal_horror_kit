--!strict
--[[
	Mimic (server, opt-in: Modules = { Mimic = true })
	Shows one player something nobody else sees:
	  - a figure with a teammate's look, that walks into view from behind
	    cover, says one line and is gone when the player looks away
	  - a glimpse, a dark silhouette at the edge of the screen that is gone
	    when the player turns towards it

	The server decides who sees what and picks the place of a figure. Only the
	client knows where its camera points, so it ends both and reports whether
	the player saw anything (client/Controllers/Horror/MimicController). That
	report changes nothing but the encounter budget. Neither can touch, chase
	or harm anyone; no other client is told.

	A figure is refused unless the observer cannot see the real player, and is
	removed as soon as the real player comes near or into view.

	Settings (ModuleSettings.Mimic):
		MinDistance, MaxDistance  studs from observer to start point (15, 25)
		RevealDistance  real player closer than this ends the figure (default 45)
		Duration        seconds it stands before leaving (default 12)
		GlimpseWindow   seconds the client may wait for the right moment (default 60)
		GlimpseRange    studs around the player to offer HK_GlimpseSpot (default 70)
		GlimpseAnywhere also let the client find a place from its camera (default
		                false). Prepared spots in range keep the first half of the window.
		Seed, AutoTick

	API:
		ShowFigure(observer, subject, { Line?, OnEnded? }) --> (ok, reason?)
		ShowGlimpse(observer, { OnEnded? }) --> (ok, reason?)
			OnEnded(seen) is called exactly once after a successful start
		CanShowFigure(observer, subject) --> (ok, reason?)  (no place check)
		Hide(observer), IsActive(observer), SetClock(fn), Tick()
	Reasons: Busy, SamePlayer, NoCharacter, SubjectVisible, NoPlace, NoSpot
	Events: Mimic.Shown(kind, observer, subject?), Mimic.Ended(kind, observer, seen)
	Remotes: Mimic.Show(data), Mimic.Hide(token), Mimic.Finished(token, seen) from the client
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Rng = require(HorrorKit.Utilities.Rng)
local Schema = require(HorrorKit.Utilities.Schema)

export type Options = { Line: string?, OnEnded: ((seen: boolean) -> ())? }

type Active = {
	Token: number,
	Kind: string,
	Subject: Player?,
	Rig: Instance?,
	Deadline: number,
	OnEnded: ((seen: boolean) -> ())?,
}

local RIG_FOLDER = "HorrorKitMimicRigs"
local ANSWER_TIME = 25 -- extra seconds for walking in and out, and latency
local MAX_SPOTS = 12
local HEAD, KNEE = Vector3.new(0, 4.5, 0), Vector3.new(0, 1.5, 0)
local EYE = Vector3.new(0, 1.5, 0) -- from the root part
local MAX_STEP = 6 -- highest ground difference between observer and figure

local context: CoreTypes.ModuleContext? = nil
local active: { [Player]: Active } = {}
local nextToken = 0
local folder: Folder? = nil
local rng = Rng.new(1)
local clock: () -> number = os.clock
local settings = {
	MinDistance = 15,
	MaxDistance = 25,
	RevealDistance = 45,
	Duration = 12,
	GlimpseWindow = 60,
	GlimpseRange = 70,
	GlimpseAnywhere = false,
}

local Mimic = {
	Name = "Mimic",
	Dependencies = { "PlayerManager", "RemoteManager", "MapRegistry", "Proximity" },
	SettingsSchema = Schema.Record({
		MinDistance = Schema.Number({ Optional = true, Min = 1, Max = 500 }),
		MaxDistance = Schema.Number({ Optional = true, Min = 1, Max = 500 }),
		RevealDistance = Schema.Number({ Optional = true, Min = 0, Max = 1000 }),
		Duration = Schema.Number({ Optional = true, Min = 0.5, Max = 120 }),
		GlimpseWindow = Schema.Number({ Optional = true, Min = 1, Max = 600 }),
		GlimpseRange = Schema.Number({ Optional = true, Min = 1, Max = 1000 }),
		GlimpseAnywhere = Schema.Boolean({ Optional = true }),
		Seed = Schema.Number({ Optional = true, Integer = true }),
		AutoTick = Schema.Boolean({ Optional = true }),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	assert(context, "Mimic is not running")
	return context
end

local function proximity(): any
	return ctx().GetModule("Proximity")
end

-- For tests: replace the clock.
function Mimic.SetClock(_self: any, newClock: () -> number)
	clock = newClock
end

function Mimic.IsActive(_self: any, observer: Player): boolean
	return active[observer] ~= nil
end

local function finish(observer: Player, seen: boolean)
	local item = active[observer]
	if not item then
		return
	end
	active[observer] = nil
	if item.Rig then
		item.Rig:Destroy()
	end
	ctx().Events:Publish("Mimic.Ended", item.Kind, observer, seen)
	if item.OnEnded then
		item.OnEnded(seen)
	end
end

local function begin(observer: Player, kind: string, lifetime: number, options: Options, extra: any): number
	nextToken += 1
	active[observer] = {
		Token = nextToken,
		Kind = kind,
		Subject = extra.Subject,
		Rig = extra.Rig,
		Deadline = clock() + lifetime + ANSWER_TIME,
		OnEnded = options.OnEnded,
	}
	return nextToken
end

-- Ground below a point near the observer's floor, or nil.
local function groundAt(position: Vector3, floor: number): Vector3?
	local from = Vector3.new(position.X, floor + MAX_STEP, position.Z)
	local hit = proximity():Raycast(from, Vector3.new(0, -2 * MAX_STEP, 0))
	return if hit then hit.Position else nil
end

local function walkable(from: Vector3, to: Vector3): boolean
	local near = proximity()
	-- Both ways: a ray that starts inside a wall does not hit that wall.
	return near:IsClear(from + HEAD, to + HEAD)
		and near:IsClear(from + KNEE, to + KNEE)
		and near:IsClear(to + HEAD, from + HEAD)
		and near:IsClear(to + KNEE, from + KNEE)
end

--[[
	Finds a start point hidden from the observer and a nearby point in view
	the figure can walk to in a straight line, both roughly ahead.
]]
local function findPath(root: BasePart): (Vector3?, Vector3?)
	local near = proximity()
	local eye = root.Position + EYE
	local under = near:Raycast(root.Position, Vector3.new(0, -12, 0))
	local floor = if under then under.Position.Y else root.Position.Y - 3
	local look = root.CFrame.LookVector
	local facing = math.atan2(look.X, look.Z)
	local angles: { number } = {}
	for degrees = -75, 75, 10 do
		table.insert(angles, math.rad(degrees))
	end
	rng:Shuffle(angles)
	for _, angle in angles do
		local distance = settings.MinDistance + rng:NextNumber() * (settings.MaxDistance - settings.MinDistance)
		local direction = Vector3.new(math.sin(facing + angle), 0, math.cos(facing + angle))
		local start = groundAt(root.Position + direction * distance, floor)
		if start and not near:IsClear(eye, start + HEAD) and not near:IsClear(eye, start + KNEE) then
			for step = 0, 7 do
				local turn = facing + angle + math.pi / 4 * step
				local reach = 5 + rng:NextNumber() * 4
				local target = groundAt(start + Vector3.new(math.sin(turn), 0, math.cos(turn)) * reach, floor)
				if
					target
					and (target - eye).Magnitude >= 10
					and (target - eye).Unit:Dot(look) > 0.2
					and near:IsClear(eye, target + HEAD)
					and near:IsClear(eye, target + KNEE)
					and walkable(start, target)
				then
					return start, target
				end
			end
		end
	end
	return nil, nil
end

local function animationId(character: Instance, state: string): string?
	local animate = character:FindFirstChild("Animate")
	local values = animate and animate:FindFirstChild(state)
	local animation = values and values:FindFirstChildOfClass("Animation")
	return if animation then animation.AnimationId else nil
end

-- A lifeless copy of the character as it looks now, for the client to place.
local function buildRig(character: Model): Model?
	local wasArchivable = character.Archivable
	character.Archivable = true
	local rig = character:Clone()
	character.Archivable = wasArchivable
	if not rig then
		return nil
	end
	for _, item in rig:GetDescendants() do
		if item:IsA("BaseScript") or item:IsA("ForceField") or item:IsA("BillboardGui") or item:IsA("Sound") then
			item:Destroy()
		elseif item:IsA("BasePart") then
			item.CanCollide = false
			item.CanTouch = false
			item.CanQuery = false
			item.Anchored = item.Name == "HumanoidRootPart"
		end
	end
	for _, state in { "walk", "idle" } do
		local id = animationId(character, state)
		if id then
			rig:SetAttribute("HK_Animation_" .. state, id)
		end
	end
	return rig
end

local function hipOffset(humanoid: Humanoid, root: BasePart): number
	local legs = if humanoid.RigType == Enum.HumanoidRigType.R6 then 2 else 0
	return legs + humanoid.HipHeight + root.Size.Y / 2
end

function Mimic.CanShowFigure(_self: any, observer: Player, subject: Player): (boolean, string?)
	local near = proximity()
	if active[observer] then
		return false, "Busy"
	end
	if observer == subject then
		return false, "SamePlayer"
	end
	local distance = near:GetDistance(observer, subject)
	if not distance then
		return false, "NoCharacter"
	end
	if distance < settings.RevealDistance or near:CanSee(observer, subject) then
		return false, "SubjectVisible"
	end
	return true, nil
end

function Mimic.ShowFigure(_self: any, observer: Player, subject: Player, options: Options?): (boolean, string?)
	local ok, reason = Mimic.CanShowFigure(Mimic, observer, subject)
	if not ok then
		return false, reason
	end
	local observerRoot = (observer.Character :: Model):FindFirstChild("HumanoidRootPart") :: BasePart
	local start, target = findPath(observerRoot)
	if not start or not target then
		return false, "NoPlace"
	end
	local character = subject.Character :: Model
	local rig = buildRig(character)
	local humanoid = character:FindFirstChildOfClass("Humanoid") :: Humanoid
	if not rig then
		return false, "NoCharacter"
	end
	local opts: Options = options or {}
	local token = begin(observer, "Figure", settings.Duration, opts, { Subject = subject, Rig = rig })
	rig.Name = "Rig" .. token
	rig.Parent = folder
	ctx().GetModule("RemoteManager"):FireClient("Mimic.Show", observer, {
		Token = token,
		Kind = "Figure",
		Rig = rig.Name,
		From = start,
		To = target,
		Height = hipOffset(humanoid, character:FindFirstChild("HumanoidRootPart") :: BasePart),
		Line = opts.Line,
		Duration = settings.Duration,
	})
	ctx().Events:Publish("Mimic.Shown", "Figure", observer, subject)
	return true, nil
end

function Mimic.ShowGlimpse(_self: any, observer: Player, options: Options?): (boolean, string?)
	if active[observer] then
		return false, "Busy"
	end
	local position = proximity():GetPosition(observer)
	if not position then
		return false, "NoCharacter"
	end
	local map = ctx().GetModule("MapRegistry")
	local spots: { CFrame } = {}
	for _, object in map:GetAll("GlimpseSpot") do
		local cframe = if map:IsEnabled(object) then map:GetCFrame(object) else nil
		if cframe and (cframe.Position - position).Magnitude <= settings.GlimpseRange then
			table.insert(spots, cframe)
		end
	end
	if #spots == 0 and not settings.GlimpseAnywhere then
		return false, "NoSpot"
	end
	rng:Shuffle(spots)
	while #spots > MAX_SPOTS do
		table.remove(spots)
	end
	local token = begin(observer, "Glimpse", settings.GlimpseWindow, options or {}, {})
	ctx().GetModule("RemoteManager"):FireClient("Mimic.Show", observer, {
		Token = token,
		Kind = "Glimpse",
		Spots = spots,
		Window = settings.GlimpseWindow,
		Anywhere = settings.GlimpseAnywhere,
	})
	ctx().Events:Publish("Mimic.Shown", "Glimpse", observer, nil)
	return true, nil
end

-- Asks the client to remove whatever it shows; it answers with Mimic.Finished.
function Mimic.Hide(_self: any, observer: Player)
	local item = active[observer]
	if item then
		ctx().GetModule("RemoteManager"):FireClient("Mimic.Hide", observer, item.Token)
	end
end

function Mimic.Tick(_self: any)
	local near = proximity()
	local now = clock()
	for observer, item in table.clone(active) do
		local subject = item.Subject
		if now >= item.Deadline then
			finish(observer, true) -- no answer: assume it was seen, never exceed the budget
		elseif subject then
			local distance = near:GetDistance(observer, subject)
			if not distance or distance < settings.RevealDistance or near:CanSee(observer, subject) then
				Mimic.Hide(Mimic, observer)
			end
		end
	end
end

function Mimic.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	active = {}
	nextToken = 0
	local s = moduleContext.Settings
	settings = {
		MinDistance = s.MinDistance or 15,
		MaxDistance = s.MaxDistance or 25,
		RevealDistance = s.RevealDistance or 45,
		Duration = s.Duration or 12,
		GlimpseWindow = s.GlimpseWindow or 60,
		GlimpseRange = s.GlimpseRange or 70,
		GlimpseAnywhere = s.GlimpseAnywhere == true,
	}
	assert(settings.MaxDistance >= settings.MinDistance, "Mimic: MaxDistance must be at least MinDistance")
	rng = Rng.new(s.Seed)

	local rigs = Instance.new("Folder")
	rigs.Name = RIG_FOLDER
	rigs.Parent = ReplicatedStorage
	folder = rigs
	moduleContext.Trove:Add(rigs)

	local remotes = moduleContext.GetModule("RemoteManager")
	remotes:DeclareEvent("Mimic.Show")
	remotes:DeclareEvent("Mimic.Hide")
	remotes:DeclareEvent("Mimic.Finished", {
		ClientCanFire = true,
		Args = { Schema.Number({ Integer = true }), Schema.Boolean() },
		RateLimit = { Rate = 2, Burst = 5 },
	})
	remotes:OnServerEvent("Mimic.Finished", function(player: Player, token: number, seen: boolean)
		local item = active[player]
		if item and item.Token == token then
			finish(player, seen)
		end
	end)
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Leaving", function(player: Player)
		finish(player, false)
		for observer, item in table.clone(active) do
			if item.Subject == player then
				Mimic.Hide(Mimic, observer)
				item.Subject = nil
			end
		end
	end))
end

function Mimic.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	if moduleContext.Settings.AutoTick ~= false then
		moduleContext.Trove:Add(task.spawn(function()
			while true do
				task.wait(0.25)
				Mimic.Tick(Mimic)
			end
		end))
	end
end

function Mimic.Destroy(_self: any)
	active = {}
	folder = nil
	context = nil
end

return Mimic
