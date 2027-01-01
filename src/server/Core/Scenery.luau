--!strict
--[[
	Scenery
	Shared by the modules that change objects on the map (EnvironmentalMemory,
	Perception): hides and shows an HK_ChangeObject with its collision, lights
	and effects, switches its lights, and remembers how everything began.

	Lights go through DynamicEvents when it is enabled, because an outage or
	flicker puts lights back afterwards.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local Constants = require(HorrorKit.Constants.Constants)
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Looks = require(HorrorKit.Utilities.Looks)

type Context = CoreTypes.ModuleContext
export type Change = { Kind: string, Object: string, To: string? }

-- Moving or hiding one of these could leave the players stuck.
local NEEDED = { "Exit", "Objective", "Puzzle", "ItemSpawn", "EvidenceSpot", "Checkpoint", "PlayerSpawn" }

local looks: { [Instance]: Looks.Look } = {} -- hidden objects, and how they looked
local lights: { [Light]: boolean } = {} -- lights that were switched, and how they began

local Scenery = {}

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

function Scenery.ResetLights(context: Context)
	for light, enabled in lights do
		changeLight(context, light, enabled)
	end
	lights = {}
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
