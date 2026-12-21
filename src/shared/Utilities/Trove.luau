--!strict
--[[
	Trove
	Collects resources and releases them together. Every module receives its
	own Trove through the ModuleContext; the Kernel cleans it after Destroy, so
	connections made with context.Trove:Add(...) never leak.

	Supported resources:
		function                 -> called
		thread                   -> task.cancel
		RBXScriptConnection      -> :Disconnect()
		table with :Disconnect() -> :Disconnect()  (e.g. Signal connections)
		table with :Destroy()    -> :Destroy()
		Instance                 -> :Destroy()

	Usage:
		local trove = Trove.new()
		trove:Add(Players.PlayerAdded:Connect(onAdded))
		trove:Add(function() print("cleaned") end)
		trove:Clean()
]]

local Trove = {}
Trove.__index = Trove

type TroveData = {
	_items: { any },
	_cleaning: boolean,
}

export type Trove = typeof(setmetatable({} :: TroveData, Trove))

local function release(item: any): ...any
	local kind = typeof(item)
	if kind == "function" then
		item()
	elseif kind == "thread" then
		if coroutine.status(item) ~= "dead" then
			pcall(task.cancel, item)
		end
	elseif kind == "RBXScriptConnection" then
		item:Disconnect()
	elseif kind == "Instance" then
		item:Destroy()
	elseif kind == "table" then
		if type(item.Disconnect) == "function" then
			item:Disconnect()
		elseif type(item.Destroy) == "function" then
			item:Destroy()
		end
	end
end

local function isSupported(item: any): boolean
	local kind = typeof(item)
	if kind == "function" or kind == "thread" or kind == "RBXScriptConnection" or kind == "Instance" then
		return true
	end
	if kind == "table" then
		return type(item.Disconnect) == "function" or type(item.Destroy) == "function"
	end
	return false
end

function Trove.new(): Trove
	return setmetatable({ _items = {}, _cleaning = false } :: TroveData, Trove)
end

-- Adds a resource and returns it, so calls can be chained inline.
function Trove.Add(self: Trove, item: any): any
	assert(not self._cleaning, "Trove:Add called while cleaning")
	assert(isSupported(item), "Trove:Add got an unsupported resource: " .. typeof(item))
	table.insert(self._items, item)
	return item
end

-- Releases one resource early and forgets it.
function Trove.Remove(self: Trove, item: any): boolean
	local index = table.find(self._items, item)
	if not index then
		return false
	end
	table.remove(self._items, index)
	release(item)
	return true
end

function Trove.Count(self: Trove): number
	return #self._items
end

--[[
	Releases every resource in reverse order of addition. Errors in one release
	do not stop the rest; they are returned as a list of messages.
]]
function Trove.Clean(self: Trove): { string }
	if self._cleaning then
		return {}
	end
	self._cleaning = true
	local errors = {}
	local items = self._items
	self._items = {}
	for index = #items, 1, -1 do
		local ok, err = pcall(release, items[index])
		if not ok then
			table.insert(errors, tostring(err))
		end
	end
	self._cleaning = false
	return errors
end

Trove.Destroy = Trove.Clean

return Trove
