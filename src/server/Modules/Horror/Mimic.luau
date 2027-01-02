--!strict
--[[
	Mimic (server, opt-in: Modules = { Mimic = true })
	Shows one player something nobody else sees:
	  - a figure with a teammate's look, that walks into view from behind
	    cover, says one line and walks off again
	  - a walker, somebody crossing the distance between two hiding places who
	    never comes out again
	  - a watcher, somebody standing still behind the player, in plain sight
	    once they turn around, who walks off when they look away again
	  - a glimpse, a dark silhouette at the edge of the screen that is gone
	    when the player turns towards it
	  - a double, a teammate's look that comes closer, follows or just stands
	    there, and is not quite right (shared/Utilities/Quirks)

	A double does what Behavior says:
	  "Interact"  (default) only its observer sees it, and it can never harm.
	              It is gone when found out: the player stayed close to it
	  "Attack"    an impostor everybody sees, run by the server. Found out, or
	              when its time is up, it stops pretending and hunts
	              (server/Core/Impostor). Needs Entities and AI, and Combat
	              for damage
	Every double has at least one quirk, so a careful player can tell.

	The server decides who sees what and picks the place of a figure. Only the
	client knows where its camera points, so it ends both and reports whether
	the player saw anything (client/Controllers/Horror/MimicController). That
	report changes nothing but the encounter budget. None of them can touch,
	chase or harm anyone, and no other client is told. Only an impostor can.

	A figure is refused unless the observer cannot see the real player, and is
	sent off as soon as the real player comes near or into view. It leaves on
	foot if the observer can see it: nothing but a glimpse vanishes in view.

	Settings (ModuleSettings.Mimic):
		MinDistance, MaxDistance  studs from observer to start point (15, 25)
		RevealDistance  real player closer than this ends the figure (default 45)
		Duration        seconds it stands before leaving (default 12)
		WalkerNear, WalkerFar  studs from observer to a walker (35, 70)
		WalkerWindow    seconds the client may wait until the player looks the
		                right way (default 20)
		WatcherNear, WatcherFar  studs from observer to a watcher (16, 30)
		WatcherWindow   seconds a watcher waits for the player to turn (default 15)
		GlimpseWindow   seconds the client may wait for the right moment (default 60)
		GlimpseRange    studs around the player to offer HK_GlimpseSpot (default 70)
		GlimpseAnywhere also let the client find a place from its camera (default
		                false). Prepared spots in range keep the first half of the window.
		Behavior        "Interact" (default) or "Attack"
		Actions         what a double may do: "Stand", "Approach", "Follow" (all)
		Quirks          names it may use (default all)
		Level           0 subtle to 1 obvious, at the start (default 0)
		LevelGrowth     added for every double a player saw (default 0.15).
		                The level starts over when a session ends
		DoubleDuration  seconds a double stays (default 30)
		CloseTime       seconds close to it until it is found out (default 4)
		StopDistance, FollowDistance  studs (5.5, 12)
		Attack          see server/Core/Impostor
		Seed, AutoTick

	API:
		ShowFigure(observer, subject, { Line?, OnEnded?, Acts?, Items?, Held?, Duration? }) --> (ok, reason?)
			Acts is what it does once it is there, instead of standing and saying Line;
			then it leaves. It keeps looking about a little, like somebody at a mouse.
			  { Do = "Walk", At, Stop?, Time? }  to a point, or Stop studs short of it
			  { Do = "Follow", Time }            keeps up with the player
			  { Do = "Wait", Time, At? | Player? }  looks at a point, the player, or about
			  { Do = "Say", Line, Time? }        stands still for Time, as if typing
			  { Do = "Take", Item? }             another of Items in the hand, or nothing
			  { Do = "Flash" }                   the Light named "Flash" in that item
			  { Do = "Jump" }
			Items are Tools to copy, by name; Held is the one in its hand at first. R6 only.
			Duration is the longest all that may take
		ShowWalker(observer, subject, { Dress?, OnEnded? }) --> (ok, reason?)
			subject may be the observer, for solo play: then Dress(rig) should
			change the look, or the player meets themselves
		ShowWatcher(observer, subject, { Dress?, OnEnded?, At?, Ahead? }) --> (ok, reason?, at?)
			Of a teammate without Dress it is a double, with the rules of a
			figure. Dressed up, or of the observer, it is nobody's, and
			teammates may be near or in view. at is the ground CFrame that was used;
			pass it as At to show teammates the same one. Ahead looks for a
			place in front of the observer: it still never pops up in view,
			so cover the screen for a moment (client State "View.Covered")
			Manner, for a walker or watcher: how it behaves, so that it is not always
			the same. "Walk" (default); "Backward", it leaves without turning its
			back; "Turn", a walker stops halfway and looks, a watcher stands with its
			back to the player and turns round before it leaves; "Mirror", a watcher
			moves aside when the player does and stops when they stop
		ShowGlimpse(observer, { OnEnded? }) --> (ok, reason?)
		ShowDouble(observer, subject, { Line?, OnEnded?, Dress?, Behavior?,
			Action?, Quirks?, Level? }) --> (ok, reason?, quirks?)
			Behavior, Action, Quirks and Level replace the settings this once.
			subject may be the observer, with Dress. Line is for "Interact".
			quirks says what is wrong with it, for the server only
		SetLevel(level), GetLevel()
		Expose(observer) --> ok  makes their impostor drop its disguise now
		GetImpostor(observer) --> entity?
			OnEnded(seen) is called exactly once after a successful start. A
			figure or glimpse in view for less than a quarter second is not seen
		CanShowFigure(observer, subject) --> (ok, reason?)  (no place check)
		Hide(observer), IsActive(observer), SetClock(fn), Tick()
	Reasons: Busy, SamePlayer, NoCharacter, SubjectVisible, NoPlace, NoSpot,
	         NoQuirk, NoAttack (Entities and AI are off)
	Events: Mimic.Exposed(entity, player, cause), cause: Close, Together, Time,
	        Hurt or Called
	        Mimic.Shown(kind, observer, subject?), Mimic.Ended(kind, observer, seen)
	Remotes: Mimic.Show(data), Mimic.Hide(token), Mimic.Finished(token, seen) from the client
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Rng = require(HorrorKit.Utilities.Rng)
local Quirks = require(HorrorKit.Utilities.Quirks)
local Schema = require(HorrorKit.Utilities.Schema)
local Impostor = require(script.Parent.Parent.Parent.Core.Impostor)

export type Options = {
	Line: string?,
	OnEnded: ((seen: boolean) -> ())?,
	Dress: ((rig: Model) -> ())?,
	At: CFrame?,
	Ahead: boolean?,
	Manner: string?,
	Acts: { Act }?,
	Items: { Tool }?,
	Held: string?,
	Duration: number?,
}
export type Act = {
	Do: string,
	At: Vector3?,
	Stop: number?,
	Player: boolean?,
	Time: number?,
	Line: string?,
	Item: string?,
}
export type DoubleOptions = {
	Line: string?,
	OnEnded: ((seen: boolean) -> ())?,
	Dress: ((rig: Model) -> ())?,
	Behavior: string?,
	Action: string?,
	Quirks: { string }?,
	Level: number?,
}

type Active = {
	Token: number,
	Kind: string,
	Subject: Player?,
	Rig: Instance?,
	Entity: any?, -- an impostor; then it ends when the entity does
	Deadline: number,
	OnEnded: ((seen: boolean) -> ())?,
}

local RIG_FOLDER = "HorrorKitMimicRigs"
local ANSWER_TIME = 25 -- extra seconds for walking in and out, and latency
local MAX_SPOTS = 12
local CHEST, SHOULDER = Vector3.new(0, 3.5, 0), 1.3
local HEAD, KNEE = Vector3.new(0, 4.5, 0), Vector3.new(0, 1.5, 0)
local EYE = Vector3.new(0, 1.5, 0) -- from the root part
local MAX_STEP = 6 -- highest ground difference between observer and figure
local WALK_MIN, WALK_MAX = 20, 36 -- studs a walker crosses
local STRIDE = 4 -- studs between two points of its path
local MAX_CROSSINGS = 16 -- tried per call, so that a search stays cheap
local WATCHER_ROOM = 12 -- studs between a watcher and any player
local MAX_CLIMB = 1.5 -- between two of those points

local context: CoreTypes.ModuleContext? = nil
local active: { [Player]: Active } = {}
local nextToken = 0
local folder: Folder? = nil
local rng = Rng.new(1)
local clock: () -> number = os.clock
local level = 0
local doubles: { [string]: any } = {} -- settings of doubles
local settings = {
	MinDistance = 15,
	MaxDistance = 25,
	RevealDistance = 45,
	Duration = 12,
	WalkerNear = 35,
	WalkerFar = 70,
	WalkerWindow = 20,
	WatcherNear = 16,
	WatcherFar = 30,
	WatcherWindow = 15,
	GlimpseWindow = 60,
	GlimpseRange = 70,
	GlimpseAnywhere = false,
}

local Mimic = {
	Name = "Mimic",
	Dependencies = { "PlayerManager", "RemoteManager", "MapRegistry", "Proximity" },
	OptionalDependencies = { "Entities", "AI", "Combat" },
	SettingsSchema = Schema.Record({
		MinDistance = Schema.Number({ Optional = true, Min = 1, Max = 500 }),
		MaxDistance = Schema.Number({ Optional = true, Min = 1, Max = 500 }),
		RevealDistance = Schema.Number({ Optional = true, Min = 0, Max = 1000 }),
		Duration = Schema.Number({ Optional = true, Min = 0.5, Max = 120 }),
		WalkerNear = Schema.Number({ Optional = true, Min = 1, Max = 1000 }),
		WalkerFar = Schema.Number({ Optional = true, Min = 1, Max = 1000 }),
		WalkerWindow = Schema.Number({ Optional = true, Min = 1, Max = 600 }),
		WatcherNear = Schema.Number({ Optional = true, Min = 1, Max = 500 }),
		WatcherFar = Schema.Number({ Optional = true, Min = 1, Max = 500 }),
		WatcherWindow = Schema.Number({ Optional = true, Min = 1, Max = 600 }),
		GlimpseWindow = Schema.Number({ Optional = true, Min = 1, Max = 600 }),
		GlimpseRange = Schema.Number({ Optional = true, Min = 1, Max = 1000 }),
		GlimpseAnywhere = Schema.Boolean({ Optional = true }),
		Behavior = Schema.Enum({ "Interact", "Attack" }, { Optional = true }),
		Actions = Schema.Array(Schema.Enum(Quirks.Actions), { Optional = true }),
		Quirks = Schema.Array(Schema.Enum(Quirks.Names), { Optional = true }),
		Level = Schema.Number({ Optional = true, Min = 0, Max = 1 }),
		LevelGrowth = Schema.Number({ Optional = true, Min = 0, Max = 1 }),
		DoubleDuration = Schema.Number({ Optional = true, Min = 1, Max = 600 }),
		CloseTime = Schema.Number({ Optional = true, Min = 0, Max = 60 }),
		StopDistance = Schema.Number({ Optional = true, Min = 2, Max = 50 }),
		FollowDistance = Schema.Number({ Optional = true, Min = 2, Max = 100 }),
		Attack = Impostor.SettingsSchema,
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
	if seen and (item.Kind == "Double" or item.Kind == "Impostor") then
		level = math.min(1, level + doubles.LevelGrowth)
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
		Entity = extra.Entity,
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

-- Head, knees and both shoulders; the client does not let anybody appear who shows.
local function isHidden(eye: Vector3, feet: Vector3): boolean
	local near = proximity()
	local flat = (feet - eye) * Vector3.new(1, 0, 1)
	local side = Vector3.new(-flat.Z, 0, flat.X).Unit * SHOULDER
	return not near:IsClear(eye, feet + HEAD)
		and not near:IsClear(eye, feet + KNEE)
		and not near:IsClear(eye, feet + CHEST + side)
		and not near:IsClear(eye, feet + CHEST - side)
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
		if start and isHidden(eye, start) then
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

-- Ground points from start in a straight line, or nil when something is in the way.
local function crossing(start: Vector3, direction: Vector3, length: number, floor: number): { Vector3 }?
	local near = proximity()
	local path = { start }
	for index = 1, math.floor(length / STRIDE) do
		local from = start + direction * index * STRIDE
		local hit = near:Raycast(Vector3.new(from.X, floor + MAX_STEP, from.Z), Vector3.new(0, -2 * MAX_STEP, 0))
		local last = path[#path]
		if
			not hit
			or not hit.Instance.CanCollide
			or hit.Material == Enum.Material.Water
			or math.abs(hit.Position.Y - last.Y) > MAX_CLIMB
			or not walkable(last, hit.Position)
		then
			return nil
		end
		table.insert(path, hit.Position)
	end
	return path
end

--[[
	A straight walk roughly ahead that starts out of the observer's sight,
	crosses it, and ends out of sight again or at the far limit.
]]
local function findCrossing(root: BasePart): { Vector3 }?
	local near = proximity()
	local eye = root.Position + EYE
	local under = near:Raycast(root.Position, Vector3.new(0, -12, 0))
	local floor = if under then under.Position.Y else root.Position.Y - 3
	local look = root.CFrame.LookVector
	local facing = math.atan2(look.X, look.Z)
	local function hidden(feet: Vector3): boolean
		return not near:IsClear(eye, feet + HEAD) and not near:IsClear(eye, feet + KNEE)
	end
	local angles: { number } = {}
	for degrees = -70, 70, 7 do
		table.insert(angles, math.rad(degrees))
	end
	rng:Shuffle(angles)
	local tried = 0
	for _, angle in angles do
		local distance = settings.WalkerNear + rng:NextNumber() * (settings.WalkerFar - settings.WalkerNear)
		local start = groundAt(
			root.Position + Vector3.new(math.sin(facing + angle), 0, math.cos(facing + angle)) * distance,
			floor
		)
		if not start or not isHidden(eye, start) then
			continue
		end
		local first = rng:NextInteger(0, 7)
		for step = 0, 3 do
			if tried >= MAX_CROSSINGS then
				return nil
			end
			tried += 1
			local turn = math.pi / 4 * (first + step * 3)
			local length = WALK_MIN + rng:NextNumber() * (WALK_MAX - WALK_MIN)
			local path = crossing(start, Vector3.new(math.sin(turn), 0, math.cos(turn)), length, floor)
			if not path then
				continue
			end
			local open, tooNear = 0, false
			for _, feet in path do
				local offset = feet - eye
				tooNear = tooNear or offset.Magnitude < settings.WalkerNear * 0.8
				if
					offset.Unit:Dot(look) > 0.3
					and near:IsClear(eye, feet + HEAD)
					and near:IsClear(eye, feet + KNEE)
				then
					open += 1
				end
			end
			local last = path[#path]
			local gone = hidden(last) or (last - eye).Magnitude >= settings.WalkerFar
			if open >= 2 and gone and not tooNear then
				return path
			end
		end
	end
	return nil
end

--[[
	Open ground behind (or ahead of) the observer with a clear view of it and
	room to stand, nobody close to it. The middle is tried first, then further
	aside; ahead it stays within what a phone in landscape shows.
]]
local function findStanding(root: BasePart, ahead: boolean?): CFrame?
	local near = proximity()
	local eye = root.Position + EYE
	local under = near:Raycast(root.Position, Vector3.new(0, -12, 0))
	local floor = if under then under.Position.Y else root.Position.Y - 3
	local way = if ahead then root.CFrame.LookVector else -root.CFrame.LookVector
	local middle = math.atan2(way.X, way.Z)
	for try = 0, 35 do
		local spread = math.rad(if ahead then 12 + try * 0.7 else 30 + try * 2)
		local angle = middle + (rng:NextNumber() * 2 - 1) * spread
		local distance = settings.WatcherNear + rng:NextNumber() * (settings.WatcherFar - settings.WatcherNear)
		local direction = Vector3.new(math.sin(angle), 0, math.cos(angle))
		local feet = groundAt(root.Position + direction * distance, floor)
		if not feet or not near:IsClear(eye, feet + HEAD) or not near:IsClear(eye, feet + KNEE) then
			continue
		end
		local side = Vector3.new(direction.Z, 0, -direction.X) * 1.5
		local crowded = not walkable(feet - side, feet + side)
		for _, player in ctx().GetModule("PlayerManager"):GetPlayers() do
			local at = near:GetPosition(player)
			crowded = crowded or (at ~= nil and (at - feet).Magnitude < WATCHER_ROOM)
		end
		if not crowded then
			local eyes = Vector3.new(eye.X, feet.Y, eye.Z)
			return CFrame.lookAt(feet, eyes)
		end
	end
	return nil
end

local function animationId(character: Instance, state: string): string?
	local animate = character:FindFirstChild("Animate")
	local values = animate and animate:FindFirstChild(state)
	local animation = values and values:FindFirstChildOfClass("Animation")
	return if animation then animation.AnimationId else nil
end

--[[
	A copy of the character as it looks now: a lifeless one for the client to
	place, or a living one that can walk, for an impostor.
]]
local function buildRig(character: Model, living: boolean?): Model?
	local wasArchivable = character.Archivable
	character.Archivable = true
	local rig = character:Clone()
	character.Archivable = wasArchivable
	if not rig then
		return nil
	end
	-- R6 pivots on the head: the copy would stand waist-deep and lean with its neck.
	rig.PrimaryPart = rig:FindFirstChild("HumanoidRootPart") :: BasePart?
	for _, item in rig:GetDescendants() do
		if item:IsA("BaseScript") or item:IsA("ForceField") or item:IsA("BillboardGui") or item:IsA("Sound") then
			item:Destroy()
		elseif living and item:IsA("Humanoid") then
			item.Health = item.MaxHealth
		elseif not living and item:IsA("BasePart") then
			item.CanCollide = false
			item.CanTouch = false
			item.CanQuery = false
			item.Anchored = item.Name == "HumanoidRootPart"
		end
	end
	for _, state in { "walk", "idle", "toolnone", "jump" } do
		local id = animationId(character, state)
		if id then
			rig:SetAttribute("HK_Animation_" .. state, id)
		end
	end
	return rig
end

-- What it carries lies in a folder until the client puts it in the hand. What the real
-- one holds goes, and the light of that with it.
local function pack(rig: Model, items: { Tool }, held: string?)
	for _, item in rig:GetDescendants() do
		if item:IsA("Tool") or item:IsA("Light") or item.Name == "RightGrip" then
			item:Destroy()
		end
	end
	local pocket = Instance.new("Folder")
	pocket.Name = "HK_Items"
	for _, tool in items do
		local copy = tool:Clone()
		for _, item in copy:GetDescendants() do
			if item:IsA("BaseScript") or item:IsA("Sound") then
				item:Destroy()
			elseif item:IsA("BasePart") then
				-- A player who touches a loose Tool would pick it up.
				item.CanTouch, item.CanCollide, item.CanQuery = false, false, false
				item.Massless, item.Anchored = true, false
			end
		end
		copy.Parent = pocket
	end
	pocket.Parent = rig
	rig:SetAttribute("HK_Held", held)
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
	if opts.Acts then
		pack(rig, opts.Items or {}, opts.Held)
	end
	local duration = opts.Duration or settings.Duration
	local token = begin(observer, "Figure", duration, opts, { Subject = subject, Rig = rig })
	rig.Name = "Rig" .. token
	rig.Parent = folder
	ctx().GetModule("RemoteManager"):FireClient("Mimic.Show", observer, {
		Token = token,
		Kind = "Figure",
		Rig = rig.Name,
		From = start,
		To = target,
		Height = hipOffset(humanoid, character:FindFirstChild("HumanoidRootPart") :: BasePart),
		Speed = humanoid.WalkSpeed,
		Line = opts.Line,
		Acts = opts.Acts,
		Duration = duration,
	})
	ctx().Events:Publish("Mimic.Shown", "Figure", observer, subject)
	return true, nil
end

function Mimic.ShowWalker(_self: any, observer: Player, subject: Player, options: Options?): (boolean, string?)
	local alone = observer == subject
	if alone then
		if active[observer] then
			return false, "Busy"
		end
	else
		local ok, reason = Mimic.CanShowFigure(Mimic, observer, subject)
		if not ok then
			return false, reason
		end
	end
	local character = subject.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if
		not proximity():GetPosition(observer)
		or not character
		or not humanoid
		or not root
		or not root:IsA("BasePart")
	then
		return false, "NoCharacter"
	end
	local path = findCrossing((observer.Character :: Model):FindFirstChild("HumanoidRootPart") :: BasePart)
	if not path then
		return false, "NoPlace"
	end
	local rig = buildRig(character)
	if not rig then
		return false, "NoCharacter"
	end
	local opts: Options = options or {}
	if opts.Dress then
		opts.Dress(rig)
	end
	local token = begin(observer, "Walker", settings.WalkerWindow, opts, {
		Subject = if alone then nil else subject,
		Rig = rig,
	})
	rig.Name = "Rig" .. token
	rig.Parent = folder
	ctx().GetModule("RemoteManager"):FireClient("Mimic.Show", observer, {
		Token = token,
		Kind = "Walker",
		Rig = rig.Name,
		Path = path,
		Height = hipOffset(humanoid, root),
		Speed = if opts.Dress then nil else humanoid.WalkSpeed,
		Window = settings.WalkerWindow,
		Manner = opts.Manner,
	})
	ctx().Events:Publish("Mimic.Shown", "Walker", observer, subject)
	return true, nil
end

function Mimic.ShowWatcher(
	_self: any,
	observer: Player,
	subject: Player,
	options: Options?
): (boolean, string?, CFrame?)
	if active[observer] then
		return false, "Busy", nil
	end
	local opts: Options = options or {}
	local double = observer ~= subject and not opts.Dress
	if double then
		local ok, reason = Mimic.CanShowFigure(Mimic, observer, subject)
		if not ok then
			return false, reason, nil
		end
	end
	local character = subject.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if
		not proximity():GetPosition(observer)
		or not character
		or not humanoid
		or not root
		or not root:IsA("BasePart")
	then
		return false, "NoCharacter", nil
	end
	local observerRoot = (observer.Character :: Model):FindFirstChild("HumanoidRootPart") :: BasePart
	local at = opts.At or findStanding(observerRoot, opts.Ahead)
	if not at then
		return false, "NoPlace", nil
	end
	local rig = buildRig(character)
	if not rig then
		return false, "NoCharacter", nil
	end
	if opts.Dress then
		opts.Dress(rig)
	end
	-- Without a subject no real teammate ends it.
	local token = begin(observer, "Watcher", settings.WatcherWindow, opts, {
		Subject = if double then subject else nil,
		Rig = rig,
	})
	rig.Name = "Rig" .. token
	rig.Parent = folder
	ctx().GetModule("RemoteManager"):FireClient("Mimic.Show", observer, {
		Token = token,
		Kind = "Watcher",
		Rig = rig.Name,
		At = at,
		Height = hipOffset(humanoid, root),
		Speed = if opts.Dress then nil else humanoid.WalkSpeed,
		Window = settings.WatcherWindow,
		Manner = opts.Manner,
	})
	ctx().Events:Publish("Mimic.Shown", "Watcher", observer, subject)
	return true, nil, at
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

-- What a double may do now: a random allowed action that suits one of its quirks.
local function pickAction(allowed: { string }?): string?
	local actions = {}
	for _, action in doubles.Actions or Quirks.Actions do
		if Quirks.CanPick(action, allowed) then
			table.insert(actions, action)
		end
	end
	return rng:Pick(actions)
end

function Mimic.ShowDouble(
	_self: any,
	observer: Player,
	subject: Player,
	options: DoubleOptions?
): (boolean, string?, Quirks.Set?)
	if active[observer] then
		return false, "Busy", nil
	end
	local opts: DoubleOptions = options or {}
	local attack = (opts.Behavior or doubles.Behavior) == "Attack"
	if attack and not Impostor.IsReady() then
		return false, "NoAttack", nil
	end
	-- Somebody in another look, or the observer's own, has no real one to meet.
	local nobody = opts.Dress ~= nil
	if not nobody then
		local ok, reason = Mimic.CanShowFigure(Mimic, observer, subject)
		if not ok then
			return false, reason, nil
		end
	end
	local character = subject.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if
		not proximity():GetPosition(observer)
		or not character
		or not humanoid
		or not root
		or not root:IsA("BasePart")
	then
		return false, "NoCharacter", nil
	end
	local allowed = opts.Quirks or doubles.Quirks
	local action = opts.Action or pickAction(allowed)
	if not action or not Quirks.CanPick(action, allowed) then
		return false, "NoQuirk", nil
	end
	local observerRoot = (observer.Character :: Model):FindFirstChild("HumanoidRootPart") :: BasePart
	local start, target = findPath(observerRoot)
	if not start or not target or (attack and not Impostor.IsHiddenAt(start)) then
		return false, "NoPlace", nil
	end
	local rig = buildRig(character, attack)
	if not rig then
		return false, "NoCharacter", nil
	end
	local body = rig:FindFirstChildOfClass("Humanoid")
	if body then
		body.DisplayName = subject.DisplayName -- the name above its head
	end
	if opts.Dress then
		opts.Dress(rig)
	end
	local quirks = Quirks.Pick(rng, opts.Level or level, action, allowed)
	local height = hipOffset(humanoid, root)

	if attack then
		local entity = Impostor.Spawn({
			Observer = observer,
			Subject = if nobody then nil else subject,
			Rig = rig,
			From = start,
			To = target,
			Height = height,
			Action = action,
			Quirks = quirks,
			StopDistance = doubles.StopDistance,
			FollowDistance = doubles.FollowDistance,
			CloseTime = doubles.CloseTime,
		})
		if not entity then
			rig:Destroy()
			return false, "NoAttack", nil
		end
		begin(observer, "Impostor", math.huge, opts :: any, { Entity = entity })
		ctx().Events:Publish("Mimic.Shown", "Impostor", observer, subject)
		return true, nil, quirks
	end

	local token = begin(observer, "Double", doubles.Duration + 15, opts :: any, {
		Subject = if nobody then nil else subject,
		Rig = rig,
	})
	rig.Name = "Rig" .. token
	rig.Parent = folder
	ctx().GetModule("RemoteManager"):FireClient("Mimic.Show", observer, {
		Token = token,
		Kind = "Double",
		Rig = rig.Name,
		From = start,
		To = target,
		Height = height,
		Action = action,
		Quirks = quirks,
		Line = opts.Line,
		Duration = doubles.Duration,
		CloseTime = doubles.CloseTime,
		StopDistance = doubles.StopDistance,
		FollowDistance = doubles.FollowDistance,
	})
	ctx().Events:Publish("Mimic.Shown", "Double", observer, subject)
	return true, nil, quirks
end

function Mimic.SetLevel(_self: any, newLevel: number)
	level = math.clamp(newLevel, 0, 1)
end

function Mimic.GetLevel(_self: any): number
	return level
end

function Mimic.GetImpostor(_self: any, observer: Player): any?
	local item = active[observer]
	return if item then item.Entity else nil
end

function Mimic.Expose(_self: any, observer: Player): boolean
	local item = active[observer]
	return item ~= nil and item.Entity ~= nil and Impostor.Expose(item.Entity, observer, "Called")
end

-- Sends off whatever the client shows, or the impostor; it answers with Mimic.Finished.
function Mimic.Hide(_self: any, observer: Player)
	local item = active[observer]
	if item and item.Entity then
		Impostor.Leave(item.Entity)
	elseif item then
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
		WalkerNear = s.WalkerNear or 35,
		WalkerFar = s.WalkerFar or 70,
		WalkerWindow = s.WalkerWindow or 20,
		WatcherNear = s.WatcherNear or 16,
		WatcherFar = s.WatcherFar or 30,
		WatcherWindow = s.WatcherWindow or 15,
		GlimpseWindow = s.GlimpseWindow or 60,
		GlimpseRange = s.GlimpseRange or 70,
		GlimpseAnywhere = s.GlimpseAnywhere == true,
	}
	level = s.Level or 0
	doubles = {
		Behavior = s.Behavior or "Interact",
		Actions = s.Actions,
		Quirks = s.Quirks,
		Duration = s.DoubleDuration or 30,
		CloseTime = s.CloseTime or 4,
		StopDistance = s.StopDistance or 5.5,
		FollowDistance = s.FollowDistance or 12,
		LevelGrowth = s.LevelGrowth or 0.15,
	}
	assert(pickAction(s.Quirks), "Mimic: none of Quirks suits any of Actions")
	Impostor.Init(moduleContext, s.Attack)
	assert(
		doubles.Behavior ~= "Attack" or Impostor.IsReady(),
		'Mimic: Behavior = "Attack" needs the Entities and AI modules'
	)
	assert(settings.MaxDistance >= settings.MinDistance, "Mimic: MaxDistance must be at least MinDistance")
	assert(settings.WalkerFar >= settings.WalkerNear, "Mimic: WalkerFar must be at least WalkerNear")
	assert(settings.WatcherFar >= settings.WatcherNear, "Mimic: WatcherFar must be at least WatcherNear")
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
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Entity.Despawned", function(entity: any)
		for observer, item in table.clone(active) do
			if item.Entity == entity then
				finish(observer, Impostor.WasSeen(entity))
			end
		end
	end))
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Session.Ended", function()
		level = s.Level or 0
		for observer, item in active do
			if item.Entity then
				Mimic.Hide(Mimic, observer)
			end
		end
	end))
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Leaving", function(player: Player)
		if active[player] and active[player].Entity then
			Mimic.Hide(Mimic, player)
		end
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
