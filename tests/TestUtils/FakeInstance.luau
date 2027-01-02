--[[
	FakeInstance
	A small stand-in for Roblox Instances so HorrorKit source can run under
	Lune without Roblox Studio. It implements only what the framework uses:

	  Name, ClassName, Parent, child access by name (errors like Roblox when
	  missing), FindFirstChild, WaitForChild (with timeout), GetChildren,
	  GetDescendants, IsA, GetFullName, Destroy, Get/Set/GetAttributes,
	  GetAttributeChangedSignal.

	Anything not listed errors, so tests fail loudly if source code starts
	using an API this fake does not model.
]]

local task = require("@lune/task")

local FakeInstance = {}

local states = setmetatable({}, { __mode = "k" })

-- Minimal class hierarchy for IsA.
local SUPERCLASSES = {
	ModuleScript = { "LuaSourceContainer" },
	Script = { "BaseScript", "LuaSourceContainer" },
	LocalScript = { "Script", "BaseScript", "LuaSourceContainer" },
	Part = { "BasePart", "PVInstance" },
	MeshPart = { "BasePart", "PVInstance" },
	Model = { "PVInstance" },
	PlayerGui = { "BasePlayerGui" },
	Workspace = { "Model", "PVInstance" },
	RemoteEvent = { "BaseRemoteEvent" },
	PointLight = { "Light" },
	SpotLight = { "Light" },
}

-- Called as hook(instance, oldParent, newParent) whenever Parent changes.
local parentHooks = {}

local function stateOf(instance)
	local state = states[instance]
	if not state then
		error("not a FakeInstance", 3)
	end
	return state
end

local function makeSignal()
	local listeners = {}
	local signal = {}
	function signal:Connect(callback)
		local connection = { Connected = true }
		function connection.Disconnect()
			connection.Connected = false
			local index = table.find(listeners, callback)
			if index then
				table.remove(listeners, index)
			end
		end
		table.insert(listeners, callback)
		return connection
	end
	function signal:Once(callback)
		local connection
		connection = signal:Connect(function(...)
			connection.Disconnect()
			callback(...)
		end)
		return connection
	end
	function signal:Fire(...)
		for _, callback in table.clone(listeners) do
			callback(...)
		end
	end
	function signal:Wait()
		local thread = coroutine.running()
		local connection
		connection = signal:Connect(function(...)
			connection:Disconnect()
			task.spawn(thread, ...)
		end)
		return coroutine.yield()
	end
	return signal
end

local methods = {}

function methods:GetChildren()
	return table.clone(stateOf(self).children)
end

function methods:GetDescendants()
	local result = {}
	local function walk(instance)
		for _, child in stateOf(instance).children do
			table.insert(result, child)
			walk(child)
		end
	end
	walk(self)
	return result
end

function methods:FindFirstChild(name, recursive)
	for _, child in if recursive then self:GetDescendants() else stateOf(self).children do
		if stateOf(child).props.Name == name then
			return child
		end
	end
	return nil
end

function methods:FindFirstChildOfClass(className)
	for _, child in stateOf(self).children do
		if stateOf(child).props.ClassName == className then
			return child
		end
	end
	return nil
end

function methods:FindFirstChildWhichIsA(className)
	for _, child in stateOf(self).children do
		if child:IsA(className) then
			return child
		end
	end
	return nil
end

function methods:WaitForChild(name, timeout)
	local found = self:FindFirstChild(name)
	if found then
		return found
	end
	local deadline = os.clock() + (timeout or 5)
	while os.clock() < deadline do
		task.wait(0.01)
		found = self:FindFirstChild(name)
		if found then
			return found
		end
	end
	return nil
end

function methods:IsA(className)
	local own = stateOf(self).props.ClassName
	if own == className or className == "Instance" then
		return true
	end
	local supers = SUPERCLASSES[own]
	return supers ~= nil and table.find(supers, className) ~= nil
end

function methods:GetFullName()
	local parts = {}
	local current = self
	while current do
		local state = stateOf(current)
		if state.props.ClassName == "DataModel" then
			break
		end
		table.insert(parts, 1, state.props.Name)
		current = state.parent
	end
	return table.concat(parts, ".")
end

function methods:SetAttribute(name, value)
	local state = stateOf(self)
	local kind = typeof(value)
	if value ~= nil and kind ~= "string" and kind ~= "number" and kind ~= "boolean" and kind ~= "CFrame" then
		error("SetAttribute: unsupported value type " .. kind, 2)
	end
	if state.attributes[name] == value then
		return
	end
	state.attributes[name] = value
	local signal = state.attributeSignals[name]
	if signal then
		signal:Fire()
	end
end

function methods:GetAttribute(name)
	return stateOf(self).attributes[name]
end

function methods:GetAttributes()
	return table.clone(stateOf(self).attributes)
end

function methods:GetAttributeChangedSignal(name)
	local state = stateOf(self)
	local signal = state.attributeSignals[name]
	if not signal then
		signal = makeSignal()
		state.attributeSignals[name] = signal
	end
	return signal
end

function methods:GetPropertyChangedSignal(name)
	local state = stateOf(self)
	state.propertySignals = state.propertySignals or {}
	state.propertySignals[name] = state.propertySignals[name] or makeSignal()
	return state.propertySignals[name]
end

function methods:Destroy()
	local state = stateOf(self)
	for _, child in table.clone(state.children) do
		child:Destroy()
	end
	self.Parent = nil
	state.destroyed = true
end

function methods:AddTag(tag)
	local state = stateOf(self)
	if state.tags[tag] then
		return
	end
	state.tags[tag] = true
	for _, hook in parentHooks do
		hook(self, nil, nil, tag, true)
	end
end

function methods:RemoveTag(tag)
	local state = stateOf(self)
	if not state.tags[tag] then
		return
	end
	state.tags[tag] = nil
	for _, hook in parentHooks do
		hook(self, nil, nil, tag, false)
	end
end

function methods:HasTag(tag)
	return stateOf(self).tags[tag] == true
end

function methods:GetTags()
	local tags = {}
	for tag in stateOf(self).tags do
		table.insert(tags, tag)
	end
	table.sort(tags)
	return tags
end

function methods:IsDescendantOf(ancestor)
	local current = stateOf(self).parent
	while current do
		if current == ancestor then
			return true
		end
		current = stateOf(current).parent
	end
	return false
end

function methods:FindFirstAncestorOfClass(className)
	local current = stateOf(self).parent
	while current do
		if stateOf(current).props.ClassName == className then
			return current
		end
		current = stateOf(current).parent
	end
	return nil
end

-- Clones props, attributes, tags and children. Instances made by a Runtime
-- clone through the same factory so they keep their class behaviour.
function methods:Clone()
	local state = stateOf(self)
	local factory = state.factory or function(className)
		return FakeInstance.new(className)
	end
	local copy = factory(state.props.ClassName)
	local copyState = stateOf(copy)
	for key, value in state.props do
		if copyState.props[key] == nil or type(value) ~= "table" then
			copyState.props[key] = value
		end
	end
	for key, value in state.attributes do
		copyState.attributes[key] = value
	end
	for tag in state.tags do
		copyState.tags[tag] = true
	end
	for _, child in state.children do
		child:Clone().Parent = copy
	end
	return copy
end

function methods:IsDestroyed()
	return stateOf(self).destroyed
end

local function setParent(instance, newParent)
	local state = stateOf(instance)
	if state.parent == newParent then
		return
	end
	if state.destroyed and newParent ~= nil then
		error("The Parent property of " .. tostring(state.props.Name) .. " is locked", 3)
	end
	local oldParent = state.parent
	if state.parent then
		local siblings = stateOf(state.parent).children
		local index = table.find(siblings, instance)
		if index then
			table.remove(siblings, index)
		end
	end
	state.parent = newParent
	if newParent then
		table.insert(stateOf(newParent).children, instance)
		local ancestor = newParent
		while ancestor do
			local added = stateOf(ancestor).descendantAdded
			if added then
				added:Fire(instance)
			end
			ancestor = stateOf(ancestor).parent
		end
	end
	for _, hook in parentHooks do
		hook(instance, oldParent, newParent)
	end
end

local metatable = {}

-- Properties that are nil by default in Roblox (reading them must not error).
local NILABLE_PROPS = {
	CameraSubject = true,
	Character = true,
	LocalPlayer = true,
	OnServerInvoke = true,
	PrimaryPart = true,
	SoundId = true,
}

metatable.__index = function(instance, key)
	local state = stateOf(instance)
	if key == "Parent" then
		return state.parent
	elseif key == "DescendantAdded" then
		state.descendantAdded = state.descendantAdded or makeSignal()
		return state.descendantAdded
	end
	local prop = state.props[key]
	if prop ~= nil then
		return prop
	end
	local method = methods[key]
	if method then
		return method
	end
	local extra = state.methods[key]
	if extra then
		return extra
	end
	local child = instance:FindFirstChild(key)
	if child then
		return child
	end
	if NILABLE_PROPS[key] then
		return nil
	end
	error(
		string.format(
			'%s is not a valid member of %s "%s"',
			tostring(key),
			state.props.ClassName,
			instance:GetFullName()
		),
		2
	)
end

metatable.__newindex = function(instance, key, value)
	local state = stateOf(instance)
	if key == "Parent" then
		setParent(instance, value)
	elseif key == "ClassName" then
		error("ClassName is read-only", 2)
	else
		local before = state.props[key]
		state.props[key] = value
		-- Parts keep Position and CFrame in step, like Roblox.
		local cframe = state.props.CFrame
		if cframe and state.props.Position then
			if key == "CFrame" then
				state.props.Position = cframe.Position
			elseif key == "Position" then
				state.props.CFrame = cframe + (value - cframe.Position)
			end
		end
		local changed = state.propertySignals and state.propertySignals[key]
		if changed and before ~= value then
			changed:Fire()
		end
	end
end

metatable.__tostring = function(instance)
	return stateOf(instance).props.Name
end

--[[
	Creates a fake instance.
	@param className Roblox class name
	@param name      optional Name (defaults to className)
	@param extra     optional table of extra methods (e.g. GetService on DataModel)
]]
function FakeInstance.new(className, name, extra)
	local instance = setmetatable({}, metatable)
	states[instance] = {
		props = { ClassName = className, Name = name or className },
		parent = nil,
		children = {},
		attributes = {},
		attributeSignals = {},
		tags = {},
		methods = extra or {},
		destroyed = false,
	}
	return instance
end

-- Adds extra methods to an existing instance.
function FakeInstance.addMethods(instance, extra)
	for name, method in extra do
		stateOf(instance).methods[name] = method
	end
end

-- Sets the factory used by Clone for this instance.
function FakeInstance.setFactory(instance, factory)
	stateOf(instance).factory = factory
end

function FakeInstance.is(value)
	return type(value) == "table" and states[value] ~= nil
end

FakeInstance.makeSignal = makeSignal

-- Registers a hook(instance, oldParent, newParent, tag?, added?) for parent and tag changes.
function FakeInstance.addHook(hook)
	table.insert(parentHooks, hook)
	return function()
		local index = table.find(parentHooks, hook)
		if index then
			table.remove(parentHooks, index)
		end
	end
end

return FakeInstance
