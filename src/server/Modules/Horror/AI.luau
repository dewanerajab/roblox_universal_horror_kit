--!strict
--[[
	AI (server, opt-in: Modules = { AI = true })
	AI foundation for entities: a behaviour registry, a fixed-rate update
	loop, perception helpers and one built-in behaviour ("Stalker").

	Every entity whose type sets Behavior = "<name>" gets a brain when it
	spawns. Each update calls behavior.Update(brain, dt, ai). All decisions
	run on the server; clients only see the replicated model.

	Perception (usable by any behaviour):
		ai:GetRoot(entity)                          -- PrimaryPart or HumanoidRootPart
		ai:FindTarget(entity, range, requireSight)  -- nearest valid player, or nil
		ai:CanSee(entity, player)                   -- line of sight + visibility filters
		ai:AddVisibilityFilter(fn(entity, player) -> boolean)  -- e.g. Stealth hiding
		ai:MoveTo(entity, position, speed?)          -- straight line, or the mover set by AdvancedAI

	Built-in "Stalker" (entity type settings, all optional):
		DetectionRange 60, RequireLineOfSight true, AttackRange 5,
		AttackCooldown 1.5, SearchTime 8, WalkSpeed 10, ChaseSpeed 18,
		PatrolGroup (HK_Group of HK_PathNode objects; default all nodes)
	Patrol -> Chase when a target is seen -> Attack in range -> Search the
	last known position when the target is lost -> Patrol.

	Control: ai:Stun(entity, seconds), ai:Alert(entity, position, searchTime?),
	         ai:IsHidden(entity, player), ai:GetBehavior(name)

	Events: AI.TargetSpotted(entity, player), AI.TargetLost(entity, player),
	        AI.Attack(entity, player), AI.Stunned(entity, seconds),
	        AI.Alerted(entity, position)
	Damage is not applied here: Health/Combat (Phase 4) subscribe to AI.Attack.

	Settings (ModuleSettings.AI): UpdateInterval (0.2), AutoTick (true),
	FearOnSpotted (15, needs Fear).
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)

export type Brain = {
	Entity: any,
	Behavior: string,
	Data: { [string]: any },
}

export type Behavior = {
	Update: (brain: Brain, dt: number, ai: any) -> ...any,
	Start: ((brain: Brain, ai: any) -> ())?,
}

local context: CoreTypes.ModuleContext? = nil
local behaviors: { [string]: Behavior } = {}
local brains: { [any]: Brain } = {}
local filters: { (entity: any, player: Player) -> boolean } = {}
local updateInterval = 0.2
local autoTick = true
local fearOnSpotted = 15
local mover: ((entity: any, position: Vector3, speed: number?) -> boolean)? = nil

local AI = {
	Name = "AI",
	Dependencies = { "Entities", "PlayerManager", "MapRegistry" },
	OptionalDependencies = { "Fear" },
	SettingsSchema = Schema.Record({
		UpdateInterval = Schema.Number({ Optional = true, Min = 0.05, Max = 5 }),
		AutoTick = Schema.Boolean({ Optional = true }),
		FearOnSpotted = Schema.Number({ Optional = true, Min = 0, Max = 1000 }),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

local function setting(entity: any, key: string, default: any): any
	local value = entity.Config[key]
	if value == nil then
		return default
	end
	return value
end

-- Perception ----------------------------------------------------------------

function AI.GetRoot(_self: any, entity: any): BasePart?
	local model: Model = entity.Model
	local root = model.PrimaryPart or model:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root
	end
	return nil
end

local function playerRoot(player: Player): BasePart?
	local character = player.Character
	if not character then
		return nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.Health <= 0 then
		return nil
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

function AI.AddVisibilityFilter(_self: any, filter: (entity: any, player: Player) -> boolean): () -> ()
	table.insert(filters, filter)
	return function()
		local index = table.find(filters, filter)
		if index then
			table.remove(filters, index)
		end
	end
end

-- False when any visibility filter hides the player from this entity (e.g. hiding spots).
function AI.IsHidden(_self: any, entity: any, player: Player): boolean
	for _, filter in filters do
		if filter(entity, player) == false then
			return true
		end
	end
	return false
end

-- True if nothing blocks the line from the entity to the player and no filter hides the player.
function AI.CanSee(_self: any, entity: any, player: Player): boolean
	if AI.IsHidden(AI, entity, player) then
		return false
	end
	local root = AI.GetRoot(AI, entity)
	local target = playerRoot(player)
	if not root or not target then
		return false
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { entity.Model, player.Character :: Model }
	local origin = root.Position
	local hit = workspace:Raycast(origin, target.Position - origin, params)
	return hit == nil
end

-- Nearest tracked, alive, not hidden player within range (and visible when requireSight).
function AI.FindTarget(_self: any, entity: any, range: number, requireSight: boolean?): Player?
	local root = AI.GetRoot(AI, entity)
	if not root then
		return nil
	end
	local manager = ctx().GetModule("PlayerManager")
	local best: Player? = nil
	local bestDistance = range
	for _, player in manager:GetPlayers() do
		local target = playerRoot(player)
		if target then
			local distance = (target.Position - root.Position).Magnitude
			local found = if requireSight then AI.CanSee(AI, entity, player) else not AI.IsHidden(AI, entity, player)
			if distance <= bestDistance and found then
				best = player
				bestDistance = distance
			end
		end
	end
	return best
end

function AI.DistanceTo(_self: any, entity: any, position: Vector3): number
	local root = AI.GetRoot(AI, entity)
	return if root then (position - root.Position).Magnitude else math.huge
end

--[[
	Replaces how entities move (AdvancedAI uses PathfindingService). The mover
	returns true when it handled the move; otherwise MoveTo walks straight.
	Pass nil to restore straight-line movement.
]]
function AI.SetMover(_self: any, newMover: ((entity: any, position: Vector3, speed: number?) -> boolean)?)
	assert(newMover == nil or mover == nil, "A mover is already set")
	mover = newMover
end

function AI.MoveTo(_self: any, entity: any, position: Vector3, speed: number?)
	if mover and mover(entity, position, speed) then
		return
	end
	local humanoid = entity.Model:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return
	end
	if speed then
		humanoid.WalkSpeed = speed
	end
	humanoid:MoveTo(position)
end

-- Behaviours ----------------------------------------------------------------

function AI.RegisterBehavior(_self: any, name: string, behavior: Behavior)
	assert(type(name) == "string" and #name > 0, "Behavior name must be a non-empty string")
	assert(type(behavior) == "table" and type(behavior.Update) == "function", "Behavior needs an Update function")
	assert(behaviors[name] == nil, "Behavior '" .. name .. "' is already registered")
	behaviors[name] = behavior
end

-- A registered behaviour, for one that builds on another (a disguise before "Stalker").
function AI.GetBehavior(_self: any, name: string): Behavior?
	return behaviors[name]
end

function AI.GetBrain(_self: any, entity: any): Brain?
	return brains[entity]
end

--[[
	Stuns an entity for `seconds`: its behaviour does not run, it stops moving
	and its state is Stunned. Afterwards it goes to Search (last known
	position kept). Returns false if the entity has no brain.
]]
function AI.Stun(_self: any, entity: any, seconds: number): boolean
	local brain = brains[entity]
	if not brain or not entity.Alive then
		return false
	end
	brain.Data.StunTimer = math.max(brain.Data.StunTimer or 0, seconds)
	brain.Data.Target = nil
	ctx().GetModule("Entities"):SetState(entity, "Stunned")
	local root = AI.GetRoot(AI, entity)
	if root then
		AI.MoveTo(AI, entity, root.Position)
	end
	ctx().Events:Publish("AI.Stunned", entity, seconds)
	return true
end

--[[
	Tells an entity about something it heard or noticed at `position` (noise,
	a thrown object). Idle/Patrol/Search entities go to Search there; entities
	already chasing, attacking or stunned ignore it. Returns true if it reacted.
]]
function AI.Alert(_self: any, entity: any, position: Vector3, searchTime: number?): boolean
	local brain = brains[entity]
	if not brain or not entity.Alive then
		return false
	end
	local state = entity.State:GetState()
	if state == "Chase" or state == "Attack" or state == "Stunned" then
		return false
	end
	brain.Data.LastKnown = position
	brain.Data.SearchTimer = searchTime or setting(entity, "SearchTime", 8)
	ctx().GetModule("Entities"):SetState(entity, "Search")
	ctx().Events:Publish("AI.Alerted", entity, position)
	return true
end

local function patrolNodes(entity: any): { any }
	local map = ctx().GetModule("MapRegistry")
	local group = setting(entity, "PatrolGroup", nil)
	local nodes = if group then map:GetGroup("PathNode", group) else map:GetAll("PathNode")
	local enabled = {}
	for _, node in nodes do
		if map:IsEnabled(node) then
			table.insert(enabled, node)
		end
	end
	table.sort(enabled, function(a, b)
		local orderA = a.Instance:GetAttribute("HK_Order") or 0
		local orderB = b.Instance:GetAttribute("HK_Order") or 0
		if orderA ~= orderB then
			return orderA < orderB
		end
		return a.Id < b.Id
	end)
	return enabled
end

local function setState(entity: any, state: string)
	ctx().GetModule("Entities"):SetState(entity, state)
end

local function spotted(brain: Brain, player: Player)
	local entity = brain.Entity
	brain.Data.Target = player
	setState(entity, "Chase")
	ctx().Events:Publish("AI.TargetSpotted", entity, player)
	local moduleContext = ctx()
	if fearOnSpotted > 0 and moduleContext.HasModule("Fear") then
		moduleContext.GetModule("Fear"):Add(player, fearOnSpotted, "AI")
	end
end

local Stalker: Behavior = {
	Update = function(brain: Brain, dt: number, ai: any)
		local entity = brain.Entity
		local data = brain.Data
		local state = entity.State:GetState()
		local detection = setting(entity, "DetectionRange", 60)
		local requireSight = setting(entity, "RequireLineOfSight", true)
		data.AttackTimer = math.max(0, (data.AttackTimer or 0) - dt)

		if state == "Idle" or state == "Patrol" or state == "Search" then
			local target = ai:FindTarget(entity, detection, requireSight)
			if target then
				spotted(brain, target)
				state = "Chase"
			end
		end

		if state == "Idle" then
			if #patrolNodes(entity) > 0 then
				setState(entity, "Patrol")
				data.NodeIndex = 1
			end
		elseif state == "Patrol" then
			local nodes = patrolNodes(entity)
			if #nodes == 0 then
				setState(entity, "Idle")
				return
			end
			local index = ((data.NodeIndex or 1) - 1) % #nodes + 1
			local position = ctx().GetModule("MapRegistry"):GetPosition(nodes[index])
			if position and ai:DistanceTo(entity, position) <= 4 then
				index = index % #nodes + 1
				position = ctx().GetModule("MapRegistry"):GetPosition(nodes[index])
			end
			data.NodeIndex = index
			if position then
				ai:MoveTo(entity, position, setting(entity, "WalkSpeed", 10))
			end
		elseif state == "Chase" or state == "Attack" then
			local target: Player? = data.Target
			local targetRoot = target and playerRoot(target)
			local visible = target ~= nil
				and targetRoot ~= nil
				and ai:DistanceTo(entity, targetRoot.Position) <= detection * 1.25
				and (not requireSight or ai:CanSee(entity, target))
			if not visible or not target or not targetRoot then
				if target then
					ctx().Events:Publish("AI.TargetLost", entity, target)
				end
				data.Target = nil
				data.SearchTimer = setting(entity, "SearchTime", 8)
				setState(entity, "Search")
				return
			end
			data.LastKnown = targetRoot.Position
			local distance = ai:DistanceTo(entity, targetRoot.Position)
			if distance <= setting(entity, "AttackRange", 5) then
				setState(entity, "Attack")
				if data.AttackTimer <= 0 then
					data.AttackTimer = setting(entity, "AttackCooldown", 1.5)
					ctx().Events:Publish("AI.Attack", entity, target)
				end
			else
				setState(entity, "Chase")
				ai:MoveTo(entity, targetRoot.Position, setting(entity, "ChaseSpeed", 18))
			end
		elseif state == "Search" then
			data.SearchTimer = (data.SearchTimer or 0) - dt
			if data.LastKnown then
				ai:MoveTo(entity, data.LastKnown, setting(entity, "WalkSpeed", 10))
			end
			if data.SearchTimer <= 0 then
				data.LastKnown = nil
				setState(entity, "Patrol")
				data.NodeIndex = 1
			end
		end
	end,
}

-- Lifecycle -----------------------------------------------------------------

local function attach(entity: any)
	local name = entity.Config.Behavior
	if not name then
		return
	end
	local behavior = behaviors[name]
	if not behavior then
		ctx().Logger:Warn("Entity type '%s' uses unknown behavior '%s'", entity.Type, tostring(name))
		return
	end
	local brain: Brain = { Entity = entity, Behavior = name, Data = {} }
	brains[entity] = brain
	if behavior.Start then
		behavior.Start(brain, AI)
	end
end

-- Runs one AI step for every brain. Errors in a behaviour are logged, not fatal.
function AI.Tick(_self: any, dt: number)
	for entity, brain in table.clone(brains) do
		if not entity.Alive then
			brains[entity] = nil
			continue
		end
		local stun = brain.Data.StunTimer
		if stun then
			stun -= dt
			if stun > 0 then
				brain.Data.StunTimer = stun
				continue
			end
			brain.Data.StunTimer = nil
			brain.Data.SearchTimer = setting(entity, "SearchTime", 8)
			ctx().GetModule("Entities"):SetState(entity, "Search")
		end
		local behavior = behaviors[brain.Behavior]
		local ok, err = xpcall(behavior.Update, debug.traceback, brain, dt, AI)
		if not ok then
			ctx().Logger:Error("Behavior '%s' failed for entity #%d: %s", brain.Behavior, entity.Id, tostring(err))
		end
	end
end

function AI.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	behaviors = { Stalker = Stalker }
	brains = {}
	filters = {}
	mover = nil
	updateInterval = moduleContext.Settings.UpdateInterval or 0.2
	autoTick = moduleContext.Settings.AutoTick ~= false
	fearOnSpotted = moduleContext.Settings.FearOnSpotted or 15
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Entity.Spawned", attach))
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Entity.Despawned", function(entity)
		brains[entity] = nil
	end))
end

function AI.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	for _, entity in moduleContext.GetModule("Entities"):GetAll() do
		attach(entity)
	end
	if autoTick then
		moduleContext.Trove:Add(task.spawn(function()
			while true do
				AI.Tick(AI, task.wait(updateInterval))
			end
		end))
	end
end

function AI.Destroy(_self: any)
	brains = {}
	filters = {}
	context = nil
end

return AI
