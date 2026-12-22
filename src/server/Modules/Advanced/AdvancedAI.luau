--!strict
--[[
	AdvancedAI (server, opt-in: Modules = { AdvancedAI = true }, extends AI)
	1. Pathfinding: replaces AI straight-line movement with PathfindingService
	   paths for every entity (unless its type sets Pathfinding = false).
	   Paths are recomputed when the goal moves more than RecomputeDistance,
	   when the path is blocked, or when it is finished. If no path exists the
	   entity walks straight (AdvancedAI.PathFailed is published).
	2. Two more behaviours (entity type Behavior = "Hunter" / "Wanderer"):

	   Hunter: roams path nodes in random order; picks the most "interesting"
	   visible player (score = Fear * FearWeight - distance); chases and
	   attacks like Stalker; when it loses the target it goes to the last
	   known position and then checks the SearchNodes nearest path nodes
	   before roaming again. Noise (Stealth) sends it searching (AI:Alert).
	   Type settings: DetectionRange 70, AttackRange 5, AttackCooldown 1.5,
	   WalkSpeed 10, ChaseSpeed 20, FearWeight 0.5, SearchNodes 3, SearchTime 10.

	   Wanderer: a presence that roams and never attacks. When it sees a
	   player it stops, stares for StareTime, adds StareFear Fear each second,
	   then keeps roaming, or vanishes (despawns) when VanishAfterStare.
	   Type settings: DetectionRange 40, WalkSpeed 6, StareTime 3, StareFear 8,
	   VanishAfterStare false.

	Settings (ModuleSettings.AdvancedAI): Pathfinding (true), AgentRadius 2,
	AgentHeight 5, AgentCanJump true, RecomputeDistance 6, WaypointReach 3,
	Costs (PathfindingModifier labels/materials to cost), Seed (roam order)

	API: GetPath(entity) --> { Waypoints, Index, Goal }?, InvalidatePath(entity)
	Events: AdvancedAI.PathComputed(entity, waypointCount), AdvancedAI.PathFailed(entity, status),
	        AI.TargetSpotted / AI.TargetLost / AI.Attack (Hunter), AdvancedAI.Stare(entity, player) (Wanderer)
	Note: ComputeAsync yields; brains are updated one after another.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local PathfindingService = game:GetService("PathfindingService")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)
local Rng = require(HorrorKit.Utilities.Rng)

type Nav = { path: any, goal: Vector3, waypoints: { any }, index: number, blocked: any? }

local context: CoreTypes.ModuleContext? = nil
local navs: { [any]: Nav } = {}
local cfg: { [string]: any } = {}

local AdvancedAI = {
	Name = "AdvancedAI",
	Dependencies = { "AI", "Entities", "MapRegistry", "PlayerManager" },
	OptionalDependencies = { "Fear", "Combat" },
	SettingsSchema = Schema.Record({
		Pathfinding = Schema.Boolean({ Optional = true }),
		AgentRadius = Schema.Number({ Optional = true, Min = 0.5, Max = 50 }),
		AgentHeight = Schema.Number({ Optional = true, Min = 1, Max = 100 }),
		AgentCanJump = Schema.Boolean({ Optional = true }),
		RecomputeDistance = Schema.Number({ Optional = true, Min = 0, Max = 1000 }),
		WaypointReach = Schema.Number({ Optional = true, Min = 0.5, Max = 50 }),
		Costs = Schema.Map(Schema.String(), Schema.Number({ Min = 0 }), { Optional = true }),
		Seed = Schema.Number({ Optional = true, Integer = true }),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

local function setting(entity: any, name: string, default: any): any
	local value = entity.Config[name]
	return if value == nil then default else value
end

local function humanoidOf(entity: any): Humanoid?
	return entity.Model:FindFirstChildOfClass("Humanoid")
end

-- Pathfinding ------------------------------------------------------------------

-- Waypoints lie on the ground while the root is at hip height, so height is
-- checked separately; a plain 3D distance never gets under WaypointReach.
local function reached(root: BasePart, humanoid: Humanoid, waypoint: Vector3): boolean
	local offset = waypoint - root.Position
	local flat = Vector3.new(offset.X, 0, offset.Z).Magnitude
	local standing = humanoid.HipHeight + root.Size.Y / 2
	return flat <= cfg.WaypointReach and math.abs(offset.Y) <= standing + cfg.WaypointReach
end

function AdvancedAI.InvalidatePath(_self: any, entity: any)
	local nav = navs[entity]
	if nav and nav.blocked then
		nav.blocked:Disconnect()
	end
	navs[entity] = nil
end

function AdvancedAI.GetPath(_self: any, entity: any): { Waypoints: { any }, Index: number, Goal: Vector3 }?
	local nav = navs[entity]
	return if nav then { Waypoints = nav.waypoints, Index = nav.index, Goal = nav.goal } else nil
end

local function compute(entity: any, from: Vector3, goal: Vector3): Nav?
	local path = PathfindingService:CreatePath({
		AgentRadius = cfg.AgentRadius,
		AgentHeight = cfg.AgentHeight,
		AgentCanJump = cfg.AgentCanJump,
		Costs = cfg.Costs,
	})
	local ok, err = pcall(function()
		path:ComputeAsync(from, goal)
	end)
	if not ok or path.Status ~= Enum.PathStatus.Success then
		ctx().Events:Publish("AdvancedAI.PathFailed", entity, if ok then tostring(path.Status) else tostring(err))
		return nil
	end
	local nav: Nav = { path = path, goal = goal, waypoints = path:GetWaypoints(), index = 2 }
	nav.blocked = path.Blocked:Connect(function(blockedIndex: number)
		if blockedIndex >= nav.index then
			AdvancedAI.InvalidatePath(AdvancedAI, entity)
		end
	end)
	ctx().Events:Publish("AdvancedAI.PathComputed", entity, #nav.waypoints)
	return nav
end

local function move(entity: any, position: Vector3, speed: number?): boolean
	if not cfg.Pathfinding or setting(entity, "Pathfinding", true) == false then
		return false
	end
	local ai = ctx().GetModule("AI")
	local root = ai:GetRoot(entity)
	local humanoid = humanoidOf(entity)
	if not root or not humanoid then
		return false
	end
	if speed then
		humanoid.WalkSpeed = speed
	end
	local existing = navs[entity]
	if
		not existing
		or (existing.goal - position).Magnitude > cfg.RecomputeDistance
		or existing.index > #existing.waypoints
	then
		AdvancedAI.InvalidatePath(AdvancedAI, entity)
		local computed = compute(entity, root.Position, position)
		if not computed then
			return false -- straight line fallback
		end
		navs[entity] = computed
	end
	local current: Nav = navs[entity] :: any
	local waypoint = current.waypoints[current.index]
	while waypoint and reached(root, humanoid, waypoint.Position) do
		current.index += 1
		waypoint = current.waypoints[current.index]
	end
	if not waypoint then
		humanoid:MoveTo(position)
		return true
	end
	if waypoint.Action == Enum.PathWaypointAction.Jump then
		humanoid.Jump = true
	end
	humanoid:MoveTo(waypoint.Position)
	return true
end

-- Shared behaviour helpers --------------------------------------------------------

local function nodes(): { any }
	local map = ctx().GetModule("MapRegistry")
	local result = {}
	for _, node in map:GetAll("PathNode") do
		if map:IsEnabled(node) then
			table.insert(result, node)
		end
	end
	table.sort(result, function(a, b)
		return a.Id < b.Id
	end)
	return result
end

local function rngFor(brain: any): any
	if not brain.Data.Rng then
		brain.Data.Rng = Rng.new((cfg.Seed or 1) * 7919 + brain.Entity.Id)
	end
	return brain.Data.Rng
end

-- Walks to a random path node; picks a new one when close.
local function roam(brain: any, ai: any, speed: number)
	local entity = brain.Entity
	local map = ctx().GetModule("MapRegistry")
	local data = brain.Data
	local goal: Vector3? = data.RoamGoal
	if not goal or ai:DistanceTo(entity, goal) <= 4 then
		local node = rngFor(brain):Pick(nodes())
		goal = if node then map:GetPosition(node) else nil
		data.RoamGoal = goal
	end
	if goal then
		ai:MoveTo(entity, goal, speed)
	end
end

local function playerRoot(player: Player): BasePart?
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not humanoid or humanoid.Health <= 0 or not root or not root:IsA("BasePart") then
		return nil
	end
	return root
end

local function bestTarget(entity: any, ai: any, range: number, fearWeight: number): Player?
	local moduleContext = ctx()
	local fear = if moduleContext.HasModule("Fear") then moduleContext.GetModule("Fear") else nil
	local best: Player? = nil
	local bestScore = -math.huge
	for _, player in moduleContext.GetModule("PlayerManager"):GetPlayers() do
		local root = playerRoot(player)
		if root then
			local distance = ai:DistanceTo(entity, root.Position)
			if distance <= range and ai:CanSee(entity, player) then
				local score = (if fear then (fear:Get(player) or 0) * fearWeight else 0) - distance
				if score > bestScore then
					best, bestScore = player, score
				end
			end
		end
	end
	return best
end

local function setState(entity: any, state: string)
	ctx().GetModule("Entities"):SetState(entity, state)
end

-- Hunter --------------------------------------------------------------------------

local Hunter = {
	Update = function(brain: any, dt: number, ai: any)
		local entity = brain.Entity
		local data = brain.Data
		local moduleContext = ctx()
		local detection = setting(entity, "DetectionRange", 70)
		data.AttackTimer = math.max(0, (data.AttackTimer or 0) - dt)
		local state = entity.State:GetState()

		if state ~= "Chase" and state ~= "Attack" then
			local target = bestTarget(entity, ai, detection, setting(entity, "FearWeight", 0.5))
			if target then
				data.Target = target
				data.SearchQueue = nil
				setState(entity, "Chase")
				moduleContext.Events:Publish("AI.TargetSpotted", entity, target)
				state = "Chase"
			end
		end

		if state == "Idle" or state == "Patrol" then
			if state == "Idle" then
				setState(entity, "Patrol")
			end
			roam(brain, ai, setting(entity, "WalkSpeed", 10))
		elseif state == "Chase" or state == "Attack" then
			local target: Player? = data.Target
			local root = target and playerRoot(target)
			if
				not target
				or not root
				or not ai:CanSee(entity, target)
				or ai:DistanceTo(entity, root.Position) > detection * 1.25
			then
				if target then
					moduleContext.Events:Publish("AI.TargetLost", entity, target)
				end
				data.Target = nil
				data.SearchTimer = setting(entity, "SearchTime", 10)
				data.SearchQueue = nil
				setState(entity, "Search")
				return
			end
			data.LastKnown = root.Position
			if ai:DistanceTo(entity, root.Position) <= setting(entity, "AttackRange", 5) then
				setState(entity, "Attack")
				if data.AttackTimer <= 0 then
					data.AttackTimer = setting(entity, "AttackCooldown", 1.5)
					moduleContext.Events:Publish("AI.Attack", entity, target)
				end
			else
				setState(entity, "Chase")
				ai:MoveTo(entity, root.Position, setting(entity, "ChaseSpeed", 20))
			end
		elseif state == "Search" then
			data.SearchTimer = (data.SearchTimer or 0) - dt
			if not data.SearchQueue then
				-- Last known position first, then the nearest path nodes around it.
				local queue = {}
				if data.LastKnown then
					table.insert(queue, data.LastKnown)
					local map = moduleContext.GetModule("MapRegistry")
					local around = {}
					for _, node in nodes() do
						local position = map:GetPosition(node)
						if position then
							table.insert(around, position)
						end
					end
					local origin: Vector3 = data.LastKnown
					table.sort(around, function(a, b)
						return (a - origin).Magnitude < (b - origin).Magnitude
					end)
					for index = 1, math.min(#around, setting(entity, "SearchNodes", 3)) do
						table.insert(queue, around[index])
					end
				end
				data.SearchQueue = queue
			end
			local goal = data.SearchQueue[1]
			if goal and ai:DistanceTo(entity, goal) <= 4 then
				table.remove(data.SearchQueue, 1)
				goal = data.SearchQueue[1]
			end
			if goal then
				ai:MoveTo(entity, goal, setting(entity, "WalkSpeed", 10))
			end
			if not goal or data.SearchTimer <= 0 then
				data.LastKnown = nil
				data.SearchQueue = nil
				setState(entity, "Patrol")
			end
		end
	end,
}

-- Wanderer ------------------------------------------------------------------------

local Wanderer = {
	Update = function(brain: any, dt: number, ai: any)
		local entity = brain.Entity
		local data = brain.Data
		local moduleContext = ctx()
		if data.Staring then
			local target: Player = data.Staring
			data.StareLeft -= dt
			if moduleContext.HasModule("Fear") then
				moduleContext.GetModule("Fear"):Add(target, setting(entity, "StareFear", 8) * dt, "Wanderer")
			end
			if data.StareLeft <= 0 then
				data.Staring = nil
				data.Cooldown = 10
				if setting(entity, "VanishAfterStare", false) then
					moduleContext.GetModule("Entities"):Despawn(entity)
					return
				end
				setState(entity, "Patrol")
			end
			return
		end
		data.Cooldown = math.max(0, (data.Cooldown or 0) - dt)
		if data.Cooldown <= 0 then
			local target = bestTarget(entity, ai, setting(entity, "DetectionRange", 40), 0)
			if target then
				data.Staring = target
				data.StareLeft = setting(entity, "StareTime", 3)
				local root = ai:GetRoot(entity)
				if root then
					ai:MoveTo(entity, root.Position) -- stand still
				end
				setState(entity, "Idle")
				moduleContext.Events:Publish("AdvancedAI.Stare", entity, target)
				return
			end
		end
		if entity.State:GetState() ~= "Patrol" then
			setState(entity, "Patrol")
		end
		roam(brain, ai, setting(entity, "WalkSpeed", 6))
	end,
}

function AdvancedAI.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	navs = {}
	local s = moduleContext.Settings
	cfg = {
		Pathfinding = s.Pathfinding ~= false,
		AgentRadius = s.AgentRadius or 2,
		AgentHeight = s.AgentHeight or 5,
		AgentCanJump = s.AgentCanJump ~= false,
		RecomputeDistance = s.RecomputeDistance or 6,
		WaypointReach = s.WaypointReach or 3,
		Costs = s.Costs,
		Seed = s.Seed,
	}
	local ai = moduleContext.GetModule("AI")
	ai:RegisterBehavior("Hunter", Hunter)
	ai:RegisterBehavior("Wanderer", Wanderer)
	ai:SetMover(move)
	moduleContext.Trove:Add(function()
		ai:SetMover(nil)
	end)
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Entity.Despawned", function(entity: any)
		AdvancedAI.InvalidatePath(AdvancedAI, entity)
	end))
end

function AdvancedAI.Destroy(_self: any)
	for entity in table.clone(navs) do
		AdvancedAI.InvalidatePath(AdvancedAI, entity)
	end
	context = nil
end

return AdvancedAI
