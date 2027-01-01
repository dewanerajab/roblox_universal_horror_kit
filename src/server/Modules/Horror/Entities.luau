--!strict
--[[
	Entities (server, opt-in: Modules = { Entities = true })
	Entity foundation: spawns monsters/ghosts/NPCs from templates and keeps
	them server-owned. AI (and later Combat, Stealth, Director) act on Entity
	objects, never on raw models.

	Templates are Models inside ServerStorage[TemplateFolder] (default
	"HorrorKitEntities"), so clients cannot read or copy them before spawn.

		ModuleSettings = {
			Entities = {
				TemplateFolder = "HorrorKitEntities",
				Types = {
					Stalker = { Template = "Stalker", MaxCount = 1, Behavior = "Stalker",
					            WalkSpeed = 12, ChaseSpeed = 20 },
				},
			},
		}

	Spawning: entities:Spawn(type, at?) where `at` is a CFrame, a MapObject,
	or nil to pick an enabled HK_EntitySpawn whose HK_EntityType matches the
	type (or has none). The model's parts are given server network ownership
	so exploiters cannot move them.

	Entity object:
		{ Id, Type, Model, Config (frozen type settings), Data = {},
		  State (StateMachine: Idle, Patrol, Chase, Search, Attack, Stunned) }

	A module can add a type of its own with DefineType(name, config), and pass
	the model to Spawn instead of a template (Mimic does, for impostors).

	API: Spawn, DefineType, Despawn(entity), DespawnAll(type?), Get(id), GetAll(type?),
	     GetByModel(model), SetState(entity, state)
	Events: Entity.Spawned(entity), Entity.Despawned(entity),
	        Entity.StateChanged(entity, new, old)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)
local StateMachine = require(HorrorKit.Utilities.StateMachine)
local TableUtil = require(HorrorKit.Utilities.TableUtil)

export type Entity = {
	Id: number,
	Type: string,
	Model: Model,
	Config: { [string]: any },
	Data: { [string]: any },
	State: StateMachine.StateMachine,
	Alive: boolean,
}

local ENTITY_STATES: StateMachine.Definition = {
	Initial = "Idle",
	Transitions = {
		Idle = { "Patrol", "Chase", "Search", "Attack", "Stunned" },
		Patrol = { "Idle", "Chase", "Search", "Stunned" },
		Chase = { "Idle", "Search", "Attack", "Patrol", "Stunned" },
		Search = { "Idle", "Patrol", "Chase", "Stunned" },
		Attack = { "Chase", "Search", "Idle", "Stunned" },
		Stunned = { "Idle", "Patrol", "Search", "Chase" },
	},
}

local context: CoreTypes.ModuleContext? = nil
local types: { [string]: { [string]: any } } = {}
local templateFolderName = "HorrorKitEntities"
local entities: { [number]: Entity } = {}
local byModel: { [Model]: Entity } = {}
local nextId = 1

local Entities = {
	Name = "Entities",
	Dependencies = { "MapRegistry" },
	States = TableUtil.DeepFreeze(TableUtil.DeepCopy(ENTITY_STATES)),
	SettingsSchema = Schema.Record({
		TemplateFolder = Schema.String({ Optional = true, MinLength = 1 }),
		Types = Schema.Map(
			Schema.String({ MinLength = 1, MaxLength = 64 }),
			Schema.Record({
				Template = Schema.String({ MinLength = 1 }),
				MaxCount = Schema.Number({ Optional = true, Integer = true, Min = 1, Max = 100 }),
				Behavior = Schema.String({ Optional = true }),
			}, { AllowExtra = true }),
			{ Optional = true }
		),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

local function template(typeName: string): Model?
	local folder = ServerStorage:FindFirstChild(templateFolderName)
	local config = types[typeName]
	if not folder or not config then
		return nil
	end
	local found = if config.Template then folder:FindFirstChild(config.Template) else nil
	if found and found:IsA("Model") then
		return found
	end
	return nil
end

local function countOf(typeName: string): number
	local n = 0
	for _, entity in entities do
		if entity.Type == typeName then
			n += 1
		end
	end
	return n
end

local function pickSpawn(typeName: string): CFrame?
	local map = ctx().GetModule("MapRegistry")
	local candidates = {}
	for _, object in map:GetAll("EntitySpawn") do
		local wanted = object.Instance:GetAttribute("HK_EntityType")
		if map:IsEnabled(object) and (wanted == nil or wanted == typeName) then
			table.insert(candidates, object)
		end
	end
	if #candidates == 0 then
		return nil
	end
	return map:GetCFrame(candidates[math.random(1, #candidates)])
end

local function claimNetworkOwnership(model: Model)
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("BasePart") then
			local part = descendant :: BasePart
			-- Anchored parts cannot have an owner; everything else stays on the server.
			if not part.Anchored then
				part:SetNetworkOwner(nil)
			end
		end
	end
end

-- Checks every configured type has a template. Returns a list of problems.
function Entities.ValidateTemplates(_self: any): { string }
	local problems = {}
	for typeName, config in types do
		if config.Template and not template(typeName) then
			table.insert(
				problems,
				string.format(
					"Entity type '%s': template '%s' not found in ServerStorage.%s",
					typeName,
					config.Template,
					templateFolderName
				)
			)
		end
	end
	table.sort(problems)
	return problems
end

--[[
	Adds an entity type from code. Without config.Template every Spawn needs a
	model. Call it in Init; the name must be free.
]]
function Entities.DefineType(_self: any, typeName: string, config: { [string]: any })
	assert(type(typeName) == "string" and #typeName > 0, "Entity type name must be a non-empty string")
	assert(types[typeName] == nil, "Entity type '" .. typeName .. "' already exists")
	types[typeName] = TableUtil.DeepFreeze(TableUtil.DeepCopy(config))
end

--[[
	Spawns an entity, from its template or from `model`, which the entity then
	owns. Returns (entity) or (nil, reason).
	Reasons: UnknownType, NoTemplate, MaxCount, NoSpawnPoint.
]]
function Entities.Spawn(_self: any, typeName: string, at: any?, model: Model?): (Entity?, string?)
	assert(context, "Entities is not running")
	local config = types[typeName]
	if not config then
		return nil, "UnknownType"
	end
	local source = if model then nil else template(typeName)
	if not model and not source then
		return nil, "NoTemplate"
	end
	if config.MaxCount and countOf(typeName) >= config.MaxCount then
		return nil, "MaxCount"
	end
	local cframe: CFrame?
	if typeof(at) == "CFrame" then
		cframe = at
	elseif type(at) == "table" and at.Instance then
		cframe = ctx().GetModule("MapRegistry"):GetCFrame(at)
	else
		cframe = pickSpawn(typeName)
	end
	if not cframe then
		return nil, "NoSpawnPoint"
	end

	local body: Model = model or (source :: Model):Clone()
	body.Name = typeName
	body:SetAttribute("HK_EntityId", nextId)
	body:SetAttribute("HK_EntityType", typeName)
	body:PivotTo(cframe)
	body.Parent = workspace
	claimNetworkOwnership(body)

	local entity: Entity = {
		Id = nextId,
		Type = typeName,
		Model = body,
		Config = config,
		Data = {},
		State = StateMachine.new(ENTITY_STATES),
		Alive = true,
	}
	nextId += 1
	entities[entity.Id] = entity
	byModel[body] = entity
	entity.State.Changed:Connect(function(new, old)
		body:SetAttribute("HK_EntityState", new)
		ctx().Events:Publish("Entity.StateChanged", entity, new, old)
	end)
	body:SetAttribute("HK_EntityState", entity.State:GetState())
	ctx().Logger:Debug("Spawned %s #%d", typeName, entity.Id)
	ctx().Events:Publish("Entity.Spawned", entity)
	return entity
end

function Entities.Despawn(_self: any, entity: Entity): boolean
	if not entity.Alive or entities[entity.Id] == nil then
		return false
	end
	entity.Alive = false
	entities[entity.Id] = nil
	byModel[entity.Model] = nil
	if context then
		ctx().Events:Publish("Entity.Despawned", entity)
	end
	entity.State:Destroy()
	entity.Model:Destroy()
	return true
end

function Entities.DespawnAll(_self: any, typeName: string?): number
	local count = 0
	for _, entity in entities do
		if typeName == nil or entity.Type == typeName then
			if Entities.Despawn(Entities, entity) then
				count += 1
			end
		end
	end
	return count
end

function Entities.Get(_self: any, id: number): Entity?
	return entities[id]
end

function Entities.GetByModel(_self: any, model: Instance): Entity?
	return byModel[model :: any]
end

function Entities.GetAll(_self: any, typeName: string?): { Entity }
	local result = {}
	for _, entity in entities do
		if typeName == nil or entity.Type == typeName then
			table.insert(result, entity)
		end
	end
	table.sort(result, function(a, b)
		return a.Id < b.Id
	end)
	return result
end

-- Moves an entity's state machine. Returns (ok, reason?).
function Entities.SetState(_self: any, entity: Entity, state: string): (boolean, string?)
	if not entity.Alive then
		return false, "Despawned"
	end
	if entity.State:GetState() == state then
		return true
	end
	return entity.State:Transition(state)
end

function Entities.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	types = table.clone(moduleContext.Settings.Types or {})
	templateFolderName = moduleContext.Settings.TemplateFolder or "HorrorKitEntities"
	entities = {}
	byModel = {}
	nextId = 1
end

function Entities.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	for _, problem in Entities.ValidateTemplates(Entities) do
		moduleContext.Logger:Warn(problem)
	end
end

function Entities.Stop(_self: any)
	Entities.DespawnAll(Entities)
end

function Entities.Destroy(_self: any)
	entities = {}
	byModel = {}
	context = nil
end

return Entities
