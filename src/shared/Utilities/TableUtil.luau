--!strict
--[[
	TableUtil
	Small table helpers used across the framework.
]]

local TableUtil = {}

-- Returns a deep copy. Metatables are not copied. Cycles are preserved.
function TableUtil.DeepCopy<T>(value: T): T
	local seen: { [any]: any } = {}
	local function copy(v: any): any
		if type(v) ~= "table" then
			return v
		end
		if seen[v] then
			return seen[v]
		end
		local result = {}
		seen[v] = result
		for key, inner in v do
			result[copy(key)] = copy(inner)
		end
		return result
	end
	return copy(value)
end

-- Freezes a table and every nested table. Returns the same table.
function TableUtil.DeepFreeze<T>(value: T): T
	local function freeze(v: any)
		if type(v) ~= "table" or table.isfrozen(v) then
			return
		end
		for _, inner in v do
			freeze(inner)
		end
		table.freeze(v)
	end
	freeze(value)
	return value
end

--[[
	Returns a new table: a deep copy of `base` with `override` merged on top.
	Nested dictionaries merge; arrays and other values in `override` replace.
]]
function TableUtil.DeepMerge(base: { [any]: any }, override: { [any]: any }?): { [any]: any }
	local result = TableUtil.DeepCopy(base)
	if not override then
		return result
	end
	for key, value in override do
		local current = result[key]
		if
			type(value) == "table"
			and type(current) == "table"
			and not TableUtil.IsArray(value)
			and not TableUtil.IsArray(current)
		then
			result[key] = TableUtil.DeepMerge(current, value)
		else
			result[key] = TableUtil.DeepCopy(value)
		end
	end
	return result
end

-- True for a non-empty table whose keys are exactly 1..n.
function TableUtil.IsArray(value: any): boolean
	if type(value) ~= "table" then
		return false
	end
	local count = 0
	for _ in value do
		count += 1
	end
	return count > 0 and count == #value
end

--[[
	Reads a nested value by dotted path, e.g. GetPath(t, "Settings.MaxPlayers").
	Returns nil when any segment is missing.
]]
function TableUtil.GetPath(root: { [any]: any }, path: string): any
	local current: any = root
	for segment in string.gmatch(path, "[^%.]+") do
		if type(current) ~= "table" then
			return nil
		end
		current = current[segment]
	end
	return current
end

function TableUtil.Keys(value: { [any]: any }): { any }
	local keys = {}
	for key in value do
		table.insert(keys, key)
	end
	return keys
end

-- Sorted string keys, for deterministic iteration.
function TableUtil.SortedKeys(value: { [string]: any }): { string }
	local keys = {}
	for key in value do
		if type(key) == "string" then
			table.insert(keys, key)
		end
	end
	table.sort(keys)
	return keys
end

return table.freeze(TableUtil)
