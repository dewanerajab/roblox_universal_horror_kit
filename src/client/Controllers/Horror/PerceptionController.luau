--!strict
--[[
	PerceptionController (client)
	Shows this player their own version of objects on the map, as told by the
	server's Perception module. Everything is changed locally; no other player
	sees it.

	A change waits until the object, at its old and its new place, is off the
	screen or behind something, and not right next to the character. What the
	player finds on joining is applied at once. Objects that stream in later
	arrive in the player's version.

	If the server changes a property that is overridden here, the override stays
	and the server's value is what comes back when the version ends.

	controller:Tick() runs automatically unless controller.AutoRun = false.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local HorrorKit = ReplicatedStorage.HorrorKit
local Constants = require(HorrorKit.Constants.Constants)
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Looks = require(HorrorKit.Utilities.Looks)

type Change = { Kind: string, Object: string, Shift: CFrame?, Value: string?, Points: { Vector3 }? }
type Override = { Base: any, Value: any, Connection: RBXScriptConnection }
type Shown = {
	Overrides: { [Instance]: { [string]: Override } },
	Changes: { Change },
	Connection: RBXScriptConnection,
}

local TAG = Constants.Tags.ChangeObject
local INTERVAL = 0.2
local MIN_DISTANCE = 8
local SCREEN_MARGIN = 1.1
local SIGHT_RANGE = 300
local SEE_THROUGH = 0.7
local MAX_SEE_THROUGH = 8

local wanted: { [string]: { Change } } = {} -- HK_Id -> changes
local pending: { [Instance]: boolean } = {}
local shown: { [Instance]: Shown } = {}
local running = false

local PerceptionController = {
	Name = "PerceptionController",
	Dependencies = { "RemoteClient" },
	AutoRun = true,
}

-- Overrides ---------------------------------------------------------------------------

-- CFrames are rebuilt by the engine, so equal ones may differ by a hair.
local function same(a: any, b: any): boolean
	if typeof(a) == "CFrame" and typeof(b) == "CFrame" then
		return (a.Position - b.Position).Magnitude < 0.001
			and a.LookVector:Dot(b.LookVector) > 0.99999
			and a.UpVector:Dot(b.UpVector) > 0.99999
	end
	return a == b
end

local function override(item: Instance, name: string, base: any, value: any): Override
	local target = item :: any
	target[name] = value
	local entry: Override = { Base = base, Value = target[name] } :: any
	entry.Connection = item:GetPropertyChangedSignal(name):Connect(function()
		local now = target[name]
		if not same(now, entry.Value) then
			entry.Base = now -- the server changed it
			target[name] = entry.Value
		end
	end)
	return entry
end

local function shiftedParts(object: Instance): { BasePart }
	if object:IsA("BasePart") then
		return { object }
	end
	local parts: { BasePart } = {}
	for _, item in object:GetDescendants() do
		if item:IsA("BasePart") then
			table.insert(parts, item)
		end
	end
	return parts
end

-- The value without our override.
local function baseOf(record: Shown?, item: Instance, name: string): any
	local entry = record and record.Overrides[item] and record.Overrides[item][name]
	return if entry then entry.Base else (item :: any)[name]
end

local function valuesFor(object: Instance, changes: { Change }, record: Shown?): Looks.Look
	local values: Looks.Look = {}
	local function set(item: Instance, name: string, value: any)
		values[item] = values[item] or {}
		values[item][name] = value
	end
	local function merge(look: Looks.Look)
		for item, properties in look do
			for name, value in properties do
				set(item, name, value)
			end
		end
	end
	local hidden = false
	for _, change in changes do
		if change.Kind == "Show" then
			merge(Looks.Remembered(object))
		elseif change.Kind == "Hide" then
			hidden = true
		end
	end
	for _, change in changes do
		if change.Kind == "Move" then
			for _, part in shiftedParts(object) do
				set(part, "CFrame", change.Shift :: CFrame * baseOf(record, part, "CFrame"))
			end
		elseif change.Kind ~= "Show" and change.Kind ~= "Hide" then
			for _, item in object:GetDescendants() do
				if change.Kind == "Text" and item:IsA("TextLabel") then
					set(item, "Text", change.Value)
				elseif change.Kind == "Texture" and item:IsA("Decal") then
					set(item, "Texture", change.Value)
				elseif (change.Kind == "LightOn" or change.Kind == "LightOff") and item:IsA("Light") then
					set(item, "Enabled", change.Kind == "LightOn")
				end
			end
		end
	end
	if hidden then
		merge(Looks.Hidden(object))
	end
	return values
end

-- Takes the overrides off and stops watching the object.
local function forget(object: Instance)
	local record = shown[object]
	shown[object] = nil
	pending[object] = nil
	if record then
		record.Connection:Disconnect()
		for item, properties in record.Overrides do
			for name, entry in properties do
				entry.Connection:Disconnect();
				(item :: any)[name] = entry.Base
			end
		end
	end
end

local function apply(object: Instance)
	pending[object] = nil
	local id = object:GetAttribute("HK_Id")
	local changes = wanted[id :: string] or {}
	if #changes == 0 then
		forget(object)
		return
	end
	local record = shown[object]
	local values = valuesFor(object, changes, record)
	if record then
		for item, properties in record.Overrides do
			for name, entry in properties do
				entry.Connection:Disconnect()
				if not (values[item] and values[item][name] ~= nil) then
					(item :: any)[name] = entry.Base
				end
			end
		end
	end
	local overrides: { [Instance]: { [string]: Override } } = {}
	for item, properties in values do
		overrides[item] = {}
		for name, value in properties do
			overrides[item][name] = override(item, name, baseOf(record, item, name), value)
		end
	end
	if record then
		record.Overrides = overrides
		record.Changes = changes
	else
		shown[object] = {
			Overrides = overrides,
			Changes = changes,
			-- Parts of a model may stream in after the model itself.
			Connection = object.DescendantAdded:Connect(function()
				if not pending[object] then
					apply(object)
				end
			end),
		}
	end
end

-- Out of sight --------------------------------------------------------------------------

local function onScreen(camera: Camera, position: Vector3): boolean
	local offset = camera.CFrame:PointToObjectSpace(position)
	local depth = -offset.Z
	if depth <= 0.1 then
		return false
	end
	local halfHeight = math.tan(math.rad(camera.FieldOfView) / 2)
	local aspect = camera.ViewportSize.X / math.max(camera.ViewportSize.Y, 1)
	return math.abs(offset.X) <= depth * halfHeight * aspect * SCREEN_MARGIN
		and math.abs(offset.Y) <= depth * halfHeight * SCREEN_MARGIN
end

local function isClear(from: Vector3, to: Vector3, object: Instance, character: Model?): boolean
	local excluded: { Instance } = { object }
	if character then
		table.insert(excluded, character)
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	for _ = 1, MAX_SEE_THROUGH do
		params.FilterDescendantsInstances = excluded
		local hit = Workspace:Raycast(from, to - from, params)
		if not hit then
			return true
		end
		local part = hit.Instance
		if part:IsA("Terrain") or not part:IsA("BasePart") or part.Transparency < SEE_THROUGH then
			return false
		end
		table.insert(excluded, part)
	end
	return true
end

local function pointsOf(object: Instance, changes: { Change }, points: { Vector3 })
	local box: CFrame, size: Vector3
	if object:IsA("Model") then
		box, size = object:GetBoundingBox()
	else
		box, size = (object :: BasePart).CFrame, (object :: BasePart).Size
	end
	local corner = CFrame.new(size * 0.45)
	local places = { box }
	local record = shown[object]
	local before: CFrame? = nil
	local current: { Change } = if record then record.Changes else {}
	for _, change in current do
		before = change.Shift or before
	end
	local real = if before then before:Inverse() * box else box
	local after = real
	for _, change in changes do
		if change.Shift then
			after = change.Shift * real
		end
		local extra: { Vector3 } = change.Points or {}
		for _, point in extra do
			table.insert(points, point)
		end
	end
	table.insert(places, after)
	for _, place in places do
		table.insert(points, place.Position)
		table.insert(points, (place * corner).Position)
		table.insert(points, (place * corner:Inverse()).Position)
	end
end

local function isSeen(object: Instance): boolean
	local camera = Workspace.CurrentCamera
	if not camera then
		return false
	end
	local player = Players.LocalPlayer
	local character = player and player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local eye = camera.CFrame.Position
	local points: { Vector3 } = {}
	pointsOf(object, wanted[object:GetAttribute("HK_Id") :: string] or {}, points)
	for _, point in points do
		if root and root:IsA("BasePart") and (point - root.Position).Magnitude < MIN_DISTANCE then
			return true
		end
		if
			(point - eye).Magnitude <= SIGHT_RANGE
			and onScreen(camera, point)
			and isClear(eye, point, object, character)
		then
			return true
		end
	end
	return false
end

-- View ------------------------------------------------------------------------------------

function PerceptionController.Tick(_self: any)
	for object in table.clone(pending) do
		if not isSeen(object) then
			apply(object)
		end
	end
end

local function isSame(a: { Change }, b: { Change }): boolean
	if #a ~= #b then
		return false
	end
	for index, change in a do
		local other = b[index]
		if
			change.Kind ~= other.Kind
			or change.Value ~= other.Value
			or (change.Shift == nil) ~= (other.Shift == nil)
			or (change.Shift ~= nil and not same(change.Shift, other.Shift))
		then
			return false
		end
	end
	return true
end

local function setView(changes: { Change }, instant: boolean)
	wanted = {}
	for _, change in changes do
		local list = wanted[change.Object] or {}
		table.insert(list, change)
		wanted[change.Object] = list
	end
	for _, object in CollectionService:GetTagged(TAG) do
		local record = shown[object]
		local id = object:GetAttribute("HK_Id")
		if type(id) ~= "string" or not object:IsDescendantOf(Workspace) then
			continue
		end
		if isSame(if record then record.Changes else {}, wanted[id] or {}) then
			pending[object] = nil
		elseif instant then
			apply(object)
		else
			pending[object] = true
		end
	end
end

function PerceptionController.Init(self: any, moduleContext: CoreTypes.ModuleContext)
	wanted, pending, shown = {}, {}, {}
	running = false
	local client = moduleContext.GetModule("RemoteClient")
	if not client:Has("Perception.View") then
		return
	end
	local trove = moduleContext.Trove
	trove:Add(client:On("Perception.View", function(changes: any, instant: any)
		setView(changes, instant == true)
		if self.AutoRun and not running and next(pending) then
			running = true
			task.spawn(function()
				while running and next(pending) do
					PerceptionController.Tick(PerceptionController)
					task.wait(INTERVAL)
				end
				running = false
			end)
		end
	end))
	trove:Add(CollectionService:GetInstanceAddedSignal(TAG):Connect(function(object: Instance)
		local id = object:GetAttribute("HK_Id")
		if type(id) == "string" and wanted[id] and not shown[object] and object:IsDescendantOf(Workspace) then
			apply(object)
		end
	end))
	trove:Add(CollectionService:GetInstanceRemovedSignal(TAG):Connect(forget))
end

function PerceptionController.Destroy(_self: any)
	running = false
	wanted = {}
	for object in table.clone(shown) do
		forget(object)
	end
	pending, shown = {}, {}
end

return PerceptionController
