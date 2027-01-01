--!strict
--[[
	Impostor (server, used by Mimic)
	A double that everybody sees and that turns on the players. It is an entity
	of the type "Mimic" with a copy of a teammate's character, and goes through

		Disguised  walks in from behind cover and stands, comes closer or
		           follows, with its quirks (shared/Utilities/Quirks)
		Revealing  found out: stands still and stares for RevealTime, so that
		           players get a head start
		Hunting    the AI behaviour "Stalker": Chase, Attack, Search
		Leaving    lost its prey, or HuntTime is over: walks off and is gone
		           once nobody sees it, at the latest after LeaveTime

	It drops its disguise when
		Close     somebody stays within CloseDistance for Mimic's CloseTime
		Together  somebody sees it and the real teammate at once, or the
		          teammate meets it
		Time      DisguiseTime is over
		Hurt      it was damaged or stunned
		Called    the game called Mimic:Expose

	Settings (ModuleSettings.Mimic.Attack):
		DisguiseTime 40, RevealTime 1.5, HuntTime 25, LeaveTime 15,
		CloseDistance 7, WalkSpeed 9, ChaseSpeed 17, DetectionRange 60,
		AttackRange 5, AttackCooldown 1.5, SearchTime 6, Damage 25,
		Health (none: it can only be stunned)

	The body turns on the server. Clients add the head and the lean
	(DoubleController) from attributes on the model: HK_Quirk_<name>,
	HK_Target (UserId), HK_Exposed, HK_Vanish.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local Constants = require(HorrorKit.Constants.Constants)
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Quirks = require(HorrorKit.Utilities.Quirks)
local Schema = require(HorrorKit.Utilities.Schema)

export type SpawnOptions = {
	Observer: Player,
	Subject: Player?, -- the real one; nil when it looks like nobody in the game
	Rig: Model,
	From: Vector3,
	To: Vector3,
	Height: number, -- of the root part above the ground
	Action: string,
	Quirks: Quirks.Set,
	StopDistance: number,
	FollowDistance: number,
	CloseTime: number,
}
type Body = {
	Stage: string, -- Disguised, Revealing, Hunting, Leaving, Gone
	Time: number, -- seconds in this stage
	Close: number,
	Seen: boolean,
	Options: SpawnOptions,
	Brain: Quirks.Brain,
	Align: AlignOrientation,
	Walk: AnimationTrack?,
	Walking: boolean,
	Target: Player?,
}

local TYPE, BEHAVIOR = "Mimic", "Impostor"
local EYE, CHEST = Vector3.new(0, 1.5, 0), Vector3.new(0, 1, 0) -- from the root part
local SIGHT = 60 -- studs at which a person is recognised
local MEET = 20 -- studs at which the real one sees what it is
local FADE = 0.7 -- seconds; the client fades a little faster

local context: CoreTypes.ModuleContext? = nil
local bodies: { [any]: Body } = {}
local seen: { [any]: boolean } = setmetatable({}, { __mode = "k" }) :: any
local cfg: { [string]: any } = {}

local Impostor = {}

local function seconds(min: number, max: number): Schema.SchemaNode
	return Schema.Number({ Optional = true, Min = min, Max = max })
end

Impostor.SettingsSchema = Schema.Record({
	DisguiseTime = seconds(1, 3600),
	RevealTime = seconds(0, 60),
	HuntTime = seconds(1, 3600),
	LeaveTime = seconds(0, 600),
	CloseDistance = seconds(1, 100),
	WalkSpeed = seconds(1, 100),
	ChaseSpeed = seconds(1, 200),
	DetectionRange = seconds(1, 1000),
	AttackRange = seconds(1, 100),
	AttackCooldown = seconds(0.1, 60),
	SearchTime = seconds(0, 600),
	Damage = seconds(0, 10000),
	Health = seconds(1, 1000000),
}, { Optional = true })

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

local function near(): any
	return ctx().GetModule("Proximity")
end

local function rootOf(player: Player?): BasePart?
	if not player or not near():GetPosition(player) then
		return nil
	end
	return (player.Character :: Model):FindFirstChild("HumanoidRootPart") :: BasePart
end

function Impostor.IsReady(): boolean
	return context ~= nil and ctx().HasModule("Entities") and ctx().HasModule("AI")
end

function Impostor.WasSeen(entity: any): boolean
	return seen[entity] == true
end

-- Nobody would see somebody appear at this ground point.
function Impostor.IsHiddenAt(feet: Vector3): boolean
	for _, player in ctx().GetModule("PlayerManager"):GetPlayers() do
		local at = near():GetPosition(player)
		if at and (near():IsClear(at + EYE, feet + EYE) or near():IsClear(at + EYE, feet + EYE * 3)) then
			return false
		end
	end
	return true
end

-- The line from the player's eyes ends at the impostor, or nothing is in the way.
local function sees(player: Player, entity: any, root: BasePart): boolean
	local at = near():GetPosition(player)
	if not at then
		return false
	end
	local eye = at + EYE
	local hit = near():Raycast(eye, root.Position + CHEST - eye)
	return hit == nil or hit.Instance:IsDescendantOf(entity.Model)
end

local function walk(entity: any, body: Body, goal: Vector3?, look: Vector3?)
	local ai = ctx().GetModule("AI")
	local root = ai:GetRoot(entity) :: BasePart
	local walking = goal ~= nil
	if walking ~= body.Walking then
		body.Walking = walking
		if body.Walk then
			if walking then
				body.Walk:Play()
			else
				body.Walk:Stop()
			end
		end
		if not walking then
			ai:MoveTo(entity, root.Position)
		end
	end
	if goal then
		ai:MoveTo(entity, goal, cfg.WalkSpeed)
	elseif look then
		body.Align.CFrame = CFrame.lookAt(Vector3.zero, look)
	end
	-- Walking, the humanoid turns itself.
	body.Align.Enabled = not walking and look ~= nil
	local humanoid = entity.Model:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.AutoRotate = walking
	end
end

local function enter(body: Body, stage: string)
	body.Stage = stage
	body.Time = 0
end

function Impostor.Expose(entity: any, player: Player?, cause: string): boolean
	local body = bodies[entity]
	if not body or body.Stage ~= "Disguised" then
		return false
	end
	enter(body, "Revealing")
	local target = player or body.Options.Observer
	body.Target = target
	entity.Model:SetAttribute("HK_Target", target.UserId)
	entity.Model:SetAttribute("HK_Exposed", true)
	ctx().Events:Publish("Mimic.Exposed", entity, target, cause)
	return true
end

function Impostor.Leave(entity: any)
	local body = bodies[entity]
	if body and body.Stage ~= "Leaving" and body.Stage ~= "Gone" then
		enter(body, "Leaving")
	end
end

-- Who finds it out now, and why; or nil.
local function foundBy(entity: any, body: Body, root: BasePart, dt: number): (Player?, string?)
	local subject = body.Options.Subject
	local closest: Player? = nil
	local best = cfg.CloseDistance
	for _, player in ctx().GetModule("PlayerManager"):GetPlayers() do
		local at = near():GetPosition(player)
		local distance = if at then (at - root.Position).Magnitude else math.huge
		if distance > SIGHT or not sees(player, entity, root) then
			continue
		end
		if player == subject then
			if distance <= MEET then
				return player, "Together"
			end
			continue
		end
		body.Seen = true
		if subject then
			local real = near():GetDistance(player, subject)
			if real and real <= SIGHT and near():CanSee(player, subject) then
				return player, "Together"
			end
		end
		if distance <= best then
			closest, best = player, distance
		end
	end
	body.Close = if closest then body.Close + dt else 0
	if closest and body.Close >= body.Options.CloseTime then
		return closest, "Close"
	end
	return nil, nil
end

local function pretend(entity: any, body: Body, root: BasePart, dt: number)
	local options = body.Options
	local observer = rootOf(options.Observer)
	if not observer then
		enter(body, "Leaving") -- died or left: nobody to fool
		return
	end
	local player, cause = foundBy(entity, body, root, dt)
	if not cause and body.Time >= cfg.DisguiseTime then
		player, cause = options.Observer, "Time"
	end
	if cause then
		Impostor.Expose(entity, player, cause)
		return
	end
	local step = body.Brain:Step(dt, root.Position - Vector3.new(0, options.Height, 0), observer.CFrame)
	walk(entity, body, step.Goal, step.Look)
end

local function leave(entity: any, body: Body, root: BasePart)
	walk(entity, body, body.Options.From, nil)
	local watched = false
	for _, player in ctx().GetModule("PlayerManager"):GetPlayers() do
		watched = watched or sees(player, entity, root)
	end
	if not watched then
		ctx().GetModule("Entities"):Despawn(entity)
	elseif body.Time >= cfg.LeaveTime then
		enter(body, "Gone")
		entity.Model:SetAttribute("HK_Vanish", true)
	end
end

local Behavior = {
	Update = function(brain: any, dt: number, ai: any)
		local entity = brain.Entity
		local body = bodies[entity]
		local root = ai:GetRoot(entity)
		if not body or not root then
			return
		end
		body.Time += dt
		if body.Stage == "Disguised" then
			pretend(entity, body, root, dt)
		elseif body.Stage == "Revealing" then
			local target = rootOf(body.Target)
			local offset = if target then target.Position - root.Position else Vector3.zero
			local flat = Vector3.new(offset.X, 0, offset.Z)
			walk(entity, body, nil, if flat.Magnitude > 0.01 then flat.Unit else nil)
			if body.Time >= cfg.RevealTime then
				enter(body, "Hunting")
				body.Seen = true
				walk(entity, body, if target then target.Position else root.Position, nil)
				brain.Data.Target = body.Target
				ctx().GetModule("Entities"):SetState(entity, "Chase")
			end
		elseif body.Stage == "Hunting" then
			ai:GetBehavior("Stalker").Update(brain, dt, ai)
			if not entity.Alive then
				return
			end
			local target: Player? = brain.Data.Target
			entity.Model:SetAttribute("HK_Target", if target then target.UserId else nil)
			local state = entity.State:GetState()
			if body.Time >= cfg.HuntTime or state == "Patrol" or state == "Idle" then
				enter(body, "Leaving")
				ctx().GetModule("Entities"):SetState(entity, "Idle")
			end
		elseif body.Stage == "Leaving" then
			leave(entity, body, root)
		elseif body.Time >= FADE then
			ctx().GetModule("Entities"):Despawn(entity)
		end
		if body.Seen then
			seen[entity] = true
		end
	end,
}

local function loadTrack(rig: Model, state: string): AnimationTrack?
	local id = rig:GetAttribute("HK_Animation_" .. state)
	local humanoid = rig:FindFirstChildOfClass("Humanoid")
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

function Impostor.Spawn(options: SpawnOptions): any?
	local rig = options.Rig
	local root = rig:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return nil
	end
	local attachment = Instance.new("Attachment")
	attachment.Name = "HorrorKitAim"
	attachment.Parent = root
	local align = Instance.new("AlignOrientation")
	align.Mode = Enum.OrientationAlignmentMode.OneAttachment
	align.Attachment0 = attachment
	align.MaxTorque = math.huge
	align.Responsiveness = 15
	align.Enabled = false
	align.Parent = root
	for name, amount in options.Quirks do
		rig:SetAttribute("HK_Quirk_" .. name, amount)
	end
	rig:SetAttribute("HK_Target", options.Observer.UserId)
	rig:AddTag(Constants.Runtime.ImpostorTag)

	local lift = Vector3.new(0, options.Height, 0)
	local ahead = Vector3.new(options.To.X, options.From.Y, options.To.Z)
	local at = CFrame.lookAt(options.From + lift, ahead + lift)
	local entity = ctx().GetModule("Entities"):Spawn(TYPE, at, rig)
	if not entity then
		return nil
	end
	bodies[entity] = {
		Stage = "Disguised",
		Time = 0,
		Close = 0,
		Seen = false,
		Options = options,
		Brain = Quirks.NewBrain({
			Action = options.Action,
			Quirks = options.Quirks,
			To = options.To,
			StopDistance = options.StopDistance,
			FollowDistance = options.FollowDistance,
			Seed = entity.Id,
		}),
		Align = align,
		Walk = loadTrack(rig, "walk"),
		Walking = false,
		Target = nil,
	}
	local idle = if options.Quirks.Still then nil else loadTrack(rig, "idle")
	if idle then
		idle:Play()
	end
	return entity
end

function Impostor.Init(moduleContext: CoreTypes.ModuleContext, settings: { [string]: any }?)
	context = moduleContext
	bodies = {}
	local s: { [string]: any } = settings or {}
	cfg = {
		DisguiseTime = s.DisguiseTime or 40,
		RevealTime = s.RevealTime or 1.5,
		HuntTime = s.HuntTime or 25,
		LeaveTime = s.LeaveTime or 15,
		CloseDistance = s.CloseDistance or 7,
		WalkSpeed = s.WalkSpeed or 9,
	}
	moduleContext.Trove:Add(function()
		bodies = {}
		context = nil
	end)
	if not Impostor.IsReady() then
		return
	end
	moduleContext.GetModule("Entities"):DefineType(TYPE, {
		Behavior = BEHAVIOR,
		WalkSpeed = cfg.WalkSpeed,
		ChaseSpeed = s.ChaseSpeed or 17,
		DetectionRange = s.DetectionRange or 60,
		AttackRange = s.AttackRange or 5,
		AttackCooldown = s.AttackCooldown or 1.5,
		SearchTime = s.SearchTime or 6,
		Damage = s.Damage or 25,
		Health = s.Health,
	})
	moduleContext.GetModule("AI"):RegisterBehavior(BEHAVIOR, Behavior)
	local function hurt(entity: any, _amount: any, source: any)
		if bodies[entity] then
			local by = if typeof(source) == "Instance" and source:IsA("Player") then source else nil
			Impostor.Expose(entity, by, "Hurt")
		end
	end
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Combat.Damaged", hurt))
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("AI.Stunned", function(entity: any)
		hurt(entity, nil, nil)
	end))
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Entity.Despawned", function(entity: any)
		bodies[entity] = nil
	end))
end

return Impostor
