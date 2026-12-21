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
	ReplicatedStorage = { "ServiceProvider" },
}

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

function methods:FindFirstChild(name)
	for _, child in stateOf(self).children do
		if stateOf(child).props.Name == name then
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
	if value ~= nil and kind ~= "string" and kind ~= "number" and kind ~= "boolean" then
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

function methods:Destroy()
	local state = stateOf(self)
	for _, child in table.clone(state.children) do
		child:Destroy()
	end
	self.Parent = nil
	state.destroyed = true
end

function methods:IsDestroyed()
	return stateOf(self).destroyed
end

local function setParent(instance, newParent)
	local state = stateOf(instance)
	if state.parent == newParent then
		return
	end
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
	end
end

local metatable = {}

metatable.__index = function(instance, key)
	local state = stateOf(instance)
	if key == "Parent" then
		return state.parent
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
		state.props[key] = value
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
		methods = extra or {},
		destroyed = false,
	}
	return instance
end

function FakeInstance.is(value)
	return type(value) == "table" and states[value] ~= nil
end

FakeInstance.makeSignal = makeSignal

return FakeInstance
