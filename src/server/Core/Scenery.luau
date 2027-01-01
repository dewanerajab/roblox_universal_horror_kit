--!strict
--[[
	Scenery
	Shared by the modules that change objects on the map (EnvironmentalMemory,
	Anticipation, Traces, Perception): hides and shows an HK_ChangeObject with its collision, lights
	and effects, switches its lights, and remembers how everything began.
	Prepare makes one change while nobody looks, Reset takes an owner's back.

	Lights go through DynamicEvents when it is enabled, because an outage or
	flicker puts lights back afterwards.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local Constants = require(HorrorKit.Constants.Constants)
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Looks = require(HorrorKit.Utilities.Looks)
local Schema = require(HorrorKit.Utilities.Schema)

type Context = CoreTypes.ModuleContext
export type Change = { Kind: string, Object: string, To: string? }
export type PrepareOptions = {
	When: (() -> boolean)?,
	Points: { Vector3 }?, -- must be out of sight too, when a light changes
	Delay: number?,
	OnApplied: (() -> ())?,
}

-- Moving or hiding one of these could leave the players stuck.
local NEEDED = { "Exit", "Objective", "Puzzle", "ItemSpawn", "EvidenceSpot", "Checkpoint", "PlayerSpawn" }

local looks: { [Instance]: Looks.Look } = {} -- hidden objects, and how they looked
local lights: { [Light]: boolean } = {} -- lights that were switched, and how they began

local homes: { [PVInstance]: CFrame } = {} -- moved objects, and where they began
local touched: { [string]: { [PVInstance]: boolean } } = {} -- by owner
local waiting: { [string]: { [string]: boolean } } = {} -- ids in Unseen, by owner

local Scenery = {}

-- A list of changes in the settings of a module.
Scenery.ChangesSchema = Schema.Array(
	Schema.Record({
		Kind = Schema.Enum({ "Move", "Show", "Hide", "LightOn", "LightOff" }),
		Object = Schema.String({ MinLength = 1, MaxLength = 64 }),
		To = Schema.String({ Optional = true, MinLength = 1, MaxLength = 64 }),
	}, {
		Check = function(change)
			return if (change.Kind == "Move") == (change.To ~= nil)
				then nil
				else "Move needs To, other kinds must not have it"
		end,
	}),
	{ Optional = true }
)

-- Which changes replace each other on one object.
Scenery.Aspect = table.freeze({
	Move = "Place",
	Show = "Look",
	Hide = "Look",
	LightOn = "Light",
	LightOff = "Light",
	Text = "Text",
	Texture = "Texture",
}) :: { [string]: string }

local function setLight(context: Context, light: Light, enabled: boolean)
	if context.HasModule("DynamicEvents") then
		context.GetModule("DynamicEvents"):SetLight(light, enabled)
	else
		light.Enabled = enabled
	end
end

local function isOn(context: Context, light: Light): boolean
	if context.HasModule("DynamicEvents") then
		return context.GetModule("DynamicEvents"):GetLight(light)
	end
	return light.Enabled
end

-- How something looked before it was hidden, or nil while it is not hidden.
local function hiddenLook(item: Instance): { [string]: any }?
	for _, look in looks do
		if look[item] then
			return look[item]
		end
	end
	return nil
end

local function changeLight(context: Context, light: Light, enabled: boolean)
	local look = hiddenLook(light)
	if look then
		look.Enabled = enabled -- seen once the object is shown again
		Looks.Remember(light, look)
	else
		setLight(context, light, enabled)
	end
end

function Scenery.SwitchLights(context: Context, object: Instance, enabled: boolean)
	for _, item in object:GetDescendants() do
		if item:IsA("Light") then
			if lights[item] == nil then
				local look = hiddenLook(item)
				lights[item] = if look then look.Enabled else isOn(context, item)
			end
			changeLight(context, item, enabled)
		end
	end
end

local function resetLights(context: Context, object: Instance)
	for light, enabled in table.clone(lights) do
		if light:IsDescendantOf(object) then
			changeLight(context, light, enabled)
			lights[light] = nil
		end
	end
end

function Scenery.Hide(context: Context, object: Instance)
	if looks[object] then
		return
	end
	local look: Looks.Look = {}
	looks[object] = look
	for item, hidden in Looks.Hidden(object) do
		local before: { [string]: any } = {}
		for name, value in hidden do
			before[name] = (item :: any)[name]
			if item:IsA("Light") then
				before.Enabled = isOn(context, item)
				setLight(context, item, false)
			else
				(item :: any)[name] = value
			end
		end
		look[item] = before
		Looks.Remember(item, before)
	end
end

function Scenery.Show(context: Context, object: Instance)
	local look = looks[object]
	if not look then
		return
	end
	looks[object] = nil
	for item, properties in look do
		Looks.Forget(item)
		if item:IsA("Light") then
			setLight(context, item, properties.Enabled)
		else
			for name, value in properties do
				(item :: any)[name] = value
			end
		end
	end
end

-- Switches the lights of an object at once, also in plain sight.
function Scenery.Light(context: Context, owner: string, object: PVInstance, enabled: boolean)
	local objects = touched[owner] or {}
	touched[owner] = objects
	objects[object] = true
	Scenery.SwitchLights(context, object, enabled)
end

--[[
	Makes one change as soon as nobody can see it (needs the Unseen module). A
	later change of the same kind to the same object replaces a waiting one,
	whoever asked for it. Returns false when the object or target is missing.
]]
function Scenery.Prepare(context: Context, owner: string, change: Change, options: PrepareOptions?): boolean
	local map = context.GetModule("MapRegistry")
	local found = map:GetById("ChangeObject", change.Object)
	local target = change.To and map:GetById("ChangeTarget", change.To)
	if not found or (change.To and not target) then
		context.Logger:Warn(
			"No %s named '%s' on the map",
			if found then Constants.Tags.ChangeTarget else Constants.Tags.ChangeObject,
			if found then change.To :: string else change.Object
		)
		return false
	end
	local opts: PrepareOptions = options or {}
	local object: PVInstance = found.Instance
	local to: CFrame? = if target then map:GetCFrame(target) else nil
	local id = string.format("Scenery/%s/%s", change.Object, Scenery.Aspect[change.Kind])
	local ids = waiting[owner] or {}
	waiting[owner] = ids
	local unseen = context.GetModule("Unseen")
	unseen:Cancel(id)
	for _, other in waiting do
		other[id] = nil
	end
	ids[id] = true
	unseen:Change(id, object, function()
		local objects = touched[owner] or {}
		touched[owner] = objects
		objects[object] = true
		if change.Kind == "Move" then
			if not homes[object] then
				homes[object] = object:GetPivot()
			end
			object:PivotTo(to :: CFrame)
		elseif change.Kind == "Show" then
			Scenery.Show(context, object)
		elseif change.Kind == "Hide" then
			Scenery.Hide(context, object)
		else
			Scenery.SwitchLights(context, object, change.Kind == "LightOn")
		end
	end, {
		To = to,
		Points = if Scenery.Aspect[change.Kind] == "Light" then opts.Points else nil,
		When = opts.When,
		Delay = opts.Delay,
		OnApplied = function()
			ids[id] = nil
			if opts.OnApplied then
				opts.OnApplied()
			end
		end,
	})
	return true
end

-- Puts back everything this owner changed, in plain sight, and drops what it still waits for.
function Scenery.Reset(context: Context, owner: string)
	for id in waiting[owner] or {} :: any do
		context.GetModule("Unseen"):Cancel(id)
	end
	waiting[owner] = nil
	for object in touched[owner] or {} :: any do
		resetLights(context, object)
		local home = homes[object]
		if home then
			object:PivotTo(home)
			homes[object] = nil
		end
		if object:GetAttribute("HK_Hidden") == true then
			Scenery.Hide(context, object)
		else
			Scenery.Show(context, object)
		end
	end
	touched[owner] = nil
end

-- Hides targets and objects with HK_Hidden. Safe to call twice for one object.
local function hideAtStart(context: Context, object: any)
	local isTarget = object.Kind == "ChangeTarget"
	if isTarget or (object.Kind == "ChangeObject" and object.Instance:GetAttribute("HK_Hidden") == true) then
		Scenery.Hide(context, object.Instance)
	end
end

-- Call in Start of a module that depends on MapRegistry.
function Scenery.Start(context: Context)
	local map = context.GetModule("MapRegistry")
	for _, kind in { "ChangeObject", "ChangeTarget" } do
		for _, object in map:GetAll(kind) do
			hideAtStart(context, object)
		end
	end
	context.Trove:Add(context.Events:Subscribe("Map.ObjectAdded", function(object: any)
		hideAtStart(context, object)
	end))
	context.Trove:Add(context.Events:Subscribe("Map.ObjectRemoved", function(object: any)
		if not object.Instance:IsDescendantOf(workspace) then
			looks[object.Instance] = nil
			homes[object.Instance] = nil
			for _, objects in touched do
				objects[object.Instance] = nil
			end
		end
	end))
end

-- Logs mistakes a designer would otherwise only notice as "nothing happens".
function Scenery.Check(context: Context, label: string, changes: { Change })
	local map = context.GetModule("MapRegistry")
	local logger = context.Logger
	for _, change in changes do
		local object = map:GetById("ChangeObject", change.Object)
		if not object then
			logger:Warn("%s: no %s named '%s'", label, Constants.Tags.ChangeObject, change.Object)
			continue
		end
		if change.To and not map:GetById("ChangeTarget", change.To) then
			logger:Warn("%s: no %s named '%s'", label, Constants.Tags.ChangeTarget, change.To)
		end
		if change.Kind ~= "Move" and change.Kind ~= "Hide" then
			continue
		end
		local items = object.Instance:GetDescendants()
		table.insert(items, object.Instance)
		for _, kind in NEEDED do
			for _, item in items do
				if map:Find(item, kind) then
					logger:Warn(
						"%s: %s of '%s' also affects an %s; players could get stuck",
						label,
						change.Kind,
						change.Object,
						(Constants.Tags :: any)[kind]
					)
					break
				end
			end
		end
	end
end

return Scenery
