--!strict
--[[
	MapRegistry (server, built-in, enabled by default)
	Gives modules a map-independent view of the world. Adapters feed it
	instances; MapRegistry validates them against MapTags (class + attributes)
	and stores them as MapObjects by kind (PlayerSpawn, Interactable, ...).

	The default adapter is TagMapAdapter (CollectionService tags). A module
	can add its own adapter during Init for maps that cannot be tagged:

		local map = context.GetModule("MapRegistry")
		map:AddAdapter({
			Name = "LegacyDoors",
			Start = function(self, registry) registry:Track("Interactable", someDoor) end,
			Stop = function(self) end,
		})

	Events published:
		Map.ObjectAdded(object)     a valid object became available
		Map.ObjectRemoved(object)   it was untagged, removed or destroyed
		Map.ObjectInvalid(instance, kind, errors)

	Queries:
		map:GetAll("PlayerSpawn")              --> { MapObject }
		map:GetById("Exit", "MainGate")        --> MapObject?
		map:GetGroup("PathNode", "Basement")   --> { MapObject }
		map:Find(instance)                     --> MapObject?

	Settings (ModuleSettings.MapRegistry):
		UseTagAdapter          boolean (default true)
		TrackOutsideWorkspace  boolean (default false): templates in storage are ignored
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local MapTags = require(HorrorKit.Config.MapTags)
local Schema = require(HorrorKit.Utilities.Schema)
local Signal = require(HorrorKit.Utilities.Signal)

export type MapObject = {
	Kind: string,
	Instance: Instance,
	Id: string,
	Group: string?,
	Source: string,
}

export type Adapter = {
	Name: string,
	Start: (self: any, registry: any) -> (),
	Stop: ((self: any) -> ())?,
}

export type InvalidEntry = {
	Instance: Instance,
	Kind: string,
	Errors: { string },
}

local context: CoreTypes.ModuleContext? = nil
local objects: { [string]: { MapObject } } = {}
local byInstance: { [Instance]: { [string]: MapObject } } = {}
local invalid: { [Instance]: { [string]: InvalidEntry } } = {}
local adapters: { Adapter } = {}
local started = false
local trackOutsideWorkspace = false
local generatedIds = 0

local MapRegistry = {
	Name = "MapRegistry",
	EnabledByDefault = true,
	SettingsSchema = Schema.Record({
		UseTagAdapter = Schema.Boolean({ Optional = true }),
		TrackOutsideWorkspace = Schema.Boolean({ Optional = true }),
	}),
	-- Fired with (object) / (object); same as the Map.* events.
	ObjectAdded = Signal.new(),
	ObjectRemoved = Signal.new(),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

-- Reads a world position for BaseParts, Models and Attachments.
function MapRegistry.GetPosition(_self: any, object: MapObject): Vector3?
	local instance = object.Instance
	if instance:IsA("BasePart") then
		return (instance :: BasePart).Position
	elseif instance:IsA("Model") then
		return (instance :: Model):GetPivot().Position
	elseif instance:IsA("Attachment") then
		return (instance :: Attachment).WorldPosition
	end
	return nil
end

-- A CFrame to place things at, or nil if the instance has no position.
function MapRegistry.GetCFrame(_self: any, object: MapObject): CFrame?
	local instance = object.Instance
	if instance:IsA("BasePart") then
		return (instance :: BasePart).CFrame
	elseif instance:IsA("Model") then
		return (instance :: Model):GetPivot()
	elseif instance:IsA("Attachment") then
		return (instance :: Attachment).WorldCFrame
	end
	return nil
end

-- HK_Enabled is read live, so designers can toggle objects at runtime.
function MapRegistry.IsEnabled(_self: any, object: MapObject): boolean
	return object.Instance:GetAttribute("HK_Enabled") ~= false
end

-- One part often carries several tags (a pickup is HK_Interactable and
-- HK_ItemSpawn), so an attribute is only suspicious when none of them uses it.
local function usedByOtherTag(instance: Instance, attribute: string): boolean
	for _, definition in MapTags.ByKind do
		if definition.Attributes[attribute] ~= nil and instance:HasTag(definition.Tag) then
			return true
		end
	end
	return false
end

--[[
	Validates an instance for a kind without tracking it.
	Returns (true, {}, warnings) or (false, errors, warnings).
	Warnings list unknown HK_ attributes (likely typos).
]]
function MapRegistry.Validate(_self: any, kind: string, instance: Instance): (boolean, { string }, { string })
	local definition = MapTags.ByKind[kind]
	if not definition then
		return false, { "unknown map kind '" .. tostring(kind) .. "'" }, {}
	end
	local errors: { string } = {}
	local warnings: { string } = {}
	local classOk = false
	for _, className in definition.Classes do
		if instance:IsA(className) then
			classOk = true
			break
		end
	end
	if not classOk then
		table.insert(
			errors,
			string.format(
				"%s must be one of [%s], got %s",
				definition.Tag,
				table.concat(definition.Classes, ", "),
				instance.ClassName
			)
		)
	end
	local attributes = instance:GetAttributes()
	for name, schema in definition.Attributes do
		local _, attributeErrors = Schema.Validate(schema, attributes[name], name)
		for _, message in attributeErrors do
			table.insert(errors, message)
		end
	end
	for name in attributes do
		local unused = definition.Attributes[name] == nil and not usedByOtherTag(instance, name)
		if string.sub(name, 1, 3) == "HK_" and unused then
			table.insert(warnings, string.format("attribute %s is not used by %s", name, definition.Tag))
		end
	end
	return #errors == 0, errors, warnings
end

local function isTrackable(instance: Instance): boolean
	return trackOutsideWorkspace or instance:IsDescendantOf(workspace)
end

--[[
	Adds an instance under a kind. Called by adapters. Returns the MapObject,
	or nil when the instance is invalid, outside Workspace or already tracked.
]]
function MapRegistry.Track(_self: any, kind: string, instance: Instance, source: string?): MapObject?
	assert(context, "MapRegistry is not running")
	if not isTrackable(instance) then
		return nil
	end
	local existing = byInstance[instance]
	if existing and existing[kind] then
		return existing[kind]
	end
	local ok, errors, warnings = MapRegistry.Validate(MapRegistry, kind, instance)
	local moduleContext = ctx()
	for _, warning in warnings do
		moduleContext.Logger:Warn("%s: %s", instance:GetFullName(), warning)
	end
	if not ok then
		local entries = invalid[instance] or {}
		entries[kind] = { Instance = instance, Kind = kind, Errors = errors }
		invalid[instance] = entries
		moduleContext.Logger:Warn(
			"Ignoring invalid %s %s: %s",
			kind,
			instance:GetFullName(),
			table.concat(errors, "; ")
		)
		moduleContext.Events:Publish("Map.ObjectInvalid", instance, kind, errors)
		return nil
	end
	local id = instance:GetAttribute("HK_Id")
	if type(id) ~= "string" then
		generatedIds += 1
		id = string.format("%s_%d", kind, generatedIds)
	end
	local group = instance:GetAttribute("HK_Group")
	local object: MapObject = {
		Kind = kind,
		Instance = instance,
		Id = id :: string,
		Group = if type(group) == "string" then group else nil,
		Source = source or "Manual",
	}
	objects[kind] = objects[kind] or {}
	table.insert(objects[kind], object)
	local perInstance = byInstance[instance] or {}
	perInstance[kind] = object
	byInstance[instance] = perInstance
	if invalid[instance] then
		invalid[instance][kind] = nil
	end
	MapRegistry.ObjectAdded:Fire(object)
	moduleContext.Events:Publish("Map.ObjectAdded", object)
	return object
end

-- Removes an instance from a kind. Returns true if it was tracked.
function MapRegistry.Untrack(_self: any, kind: string, instance: Instance): boolean
	if invalid[instance] then
		invalid[instance][kind] = nil
	end
	local perInstance = byInstance[instance]
	local object = perInstance and perInstance[kind]
	if not object or not perInstance then
		return false
	end
	perInstance[kind] = nil
	if next(perInstance) == nil then
		byInstance[instance] = nil
	end
	local list = objects[kind]
	local index = table.find(list, object)
	if index then
		table.remove(list, index)
	end
	MapRegistry.ObjectRemoved:Fire(object)
	if context then
		ctx().Events:Publish("Map.ObjectRemoved", object)
	end
	return true
end

function MapRegistry.GetAll(_self: any, kind: string): { MapObject }
	return table.clone(objects[kind] or {})
end

function MapRegistry.GetById(_self: any, kind: string, id: string): MapObject?
	local list: { MapObject } = objects[kind] or {}
	for _, object in list do
		if object.Id == id then
			return object
		end
	end
	return nil
end

function MapRegistry.GetGroup(_self: any, kind: string, group: string): { MapObject }
	local result = {}
	local list: { MapObject } = objects[kind] or {}
	for _, object in list do
		if object.Group == group then
			table.insert(result, object)
		end
	end
	return result
end

-- The MapObject for an instance. With no kind, returns the first kind found.
function MapRegistry.Find(_self: any, instance: Instance, kind: string?): MapObject?
	local perInstance = byInstance[instance]
	if not perInstance then
		return nil
	end
	if kind then
		return perInstance[kind]
	end
	local _, object = next(perInstance)
	return object
end

function MapRegistry.GetInvalid(_self: any): { InvalidEntry }
	local result = {}
	for _, entries in invalid do
		for _, entry in entries do
			table.insert(result, entry)
		end
	end
	return result
end

function MapRegistry.AddAdapter(_self: any, adapter: Adapter)
	assert(context, "MapRegistry is not running")
	assert(not started, "Adapters must be added during Init")
	assert(type(adapter) == "table" and type(adapter.Name) == "string", "Adapter needs a Name")
	assert(type(adapter.Start) == "function", "Adapter needs a Start function")
	table.insert(adapters, adapter)
end

function MapRegistry.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	objects = {}
	byInstance = {}
	invalid = {}
	adapters = {}
	started = false
	generatedIds = 0
	trackOutsideWorkspace = moduleContext.Settings.TrackOutsideWorkspace == true
	if moduleContext.Settings.UseTagAdapter ~= false then
		local TagMapAdapter = require(script.Parent.Parent.Parent.Adapters.TagMapAdapter)
		table.insert(adapters, TagMapAdapter.new() :: any)
	end
end

function MapRegistry.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	started = true
	for _, adapter in adapters do
		adapter:Start(MapRegistry)
		local stop = adapter.Stop
		if stop then
			moduleContext.Trove:Add(function()
				stop(adapter)
			end)
		end
		moduleContext.Logger:Debug("Map adapter '%s' started", adapter.Name)
	end
	local total = 0
	for _, list in objects do
		total += #list
	end
	moduleContext.Logger:Info("Map ready: %d objects, %d invalid", total, #MapRegistry.GetInvalid(MapRegistry))
end

function MapRegistry.Destroy(_self: any)
	objects = {}
	byInstance = {}
	invalid = {}
	adapters = {}
	context = nil
end

return MapRegistry
