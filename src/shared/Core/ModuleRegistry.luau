--!strict
--[[
	ModuleRegistry
	Validates and stores module definitions by name, in registration order.
	Registration is the first lifecycle step; nothing runs here.

	Rules enforced:
	  - Name is a string matching ^[A-Za-z][A-Za-z0-9_]*$
	  - Names are unique (registering the same name twice errors)
	  - Dependencies / OptionalDependencies are arrays of valid names,
	    without duplicates and without the module itself
	  - Init / Start / Stop / Destroy, when present, are functions
	  - The registry can be locked; the Kernel locks it once it starts

	Usage:
		local registry = ModuleRegistry.new()
		registry:Register({ Name = "Fear", Dependencies = { "Sanity" } })
		registry:Get("Fear")
]]

local CoreTypes = require(script.Parent.Parent.Types.CoreTypes)

type ModuleDefinition = CoreTypes.ModuleDefinition

local NAME_PATTERN = "^[%a][%w_]*$"
local LIFECYCLE_KEYS = { "Init", "Start", "Stop", "Destroy" }

local ModuleRegistry = {}
ModuleRegistry.__index = ModuleRegistry

type ModuleRegistryData = {
	_modules: { [string]: ModuleDefinition },
	_order: { string },
	_locked: boolean,
}

export type ModuleRegistry = typeof(setmetatable({} :: ModuleRegistryData, ModuleRegistry))

function ModuleRegistry.IsValidName(name: any): boolean
	return type(name) == "string" and string.match(name, NAME_PATTERN) ~= nil
end

local function validateDependencyList(name: string, field: string, list: any, errors: { string })
	if list == nil then
		return
	end
	if type(list) ~= "table" then
		table.insert(errors, string.format("%s.%s must be an array of module names", name, field))
		return
	end
	local seen = {}
	for index, dependency in list do
		if type(index) ~= "number" then
			table.insert(errors, string.format("%s.%s must be an array, found key %s", name, field, tostring(index)))
		elseif not ModuleRegistry.IsValidName(dependency) then
			table.insert(errors, string.format("%s.%s[%d] is not a valid module name", name, field, index))
		elseif dependency == name then
			table.insert(errors, string.format("%s cannot depend on itself", name))
		elseif seen[dependency] then
			table.insert(errors, string.format("%s.%s lists %s twice", name, field, dependency))
		else
			seen[dependency] = true
		end
	end
end

--[[
	Checks a definition without registering it.
	Returns (true, {}) or (false, errors).
]]
function ModuleRegistry.ValidateDefinition(definition: any): (boolean, { string })
	local errors = {}
	if type(definition) ~= "table" then
		return false, { "module definition must be a table, got " .. typeof(definition) }
	end
	local name = definition.Name
	if not ModuleRegistry.IsValidName(name) then
		return false, { "module Name must match " .. NAME_PATTERN .. ", got " .. tostring(name) }
	end
	for _, key in LIFECYCLE_KEYS do
		local value = definition[key]
		if value ~= nil and type(value) ~= "function" then
			table.insert(errors, string.format("%s.%s must be a function", name, key))
		end
	end
	validateDependencyList(name, "Dependencies", definition.Dependencies, errors)
	validateDependencyList(name, "OptionalDependencies", definition.OptionalDependencies, errors)
	if type(definition.Dependencies) == "table" and type(definition.OptionalDependencies) == "table" then
		for _, dependency in definition.OptionalDependencies do
			if table.find(definition.Dependencies, dependency) then
				table.insert(
					errors,
					string.format("%s lists %s as both required and optional", name, tostring(dependency))
				)
			end
		end
	end
	if definition.EnabledByDefault ~= nil and type(definition.EnabledByDefault) ~= "boolean" then
		table.insert(errors, name .. ".EnabledByDefault must be a boolean")
	end
	if
		definition.SettingsSchema ~= nil
		and (type(definition.SettingsSchema) ~= "table" or definition.SettingsSchema.Kind == nil)
	then
		table.insert(errors, name .. ".SettingsSchema must be a Schema node")
	end
	return #errors == 0, errors
end

function ModuleRegistry.new(): ModuleRegistry
	return setmetatable({ _modules = {}, _order = {}, _locked = false } :: ModuleRegistryData, ModuleRegistry)
end

-- Registers a module. Errors on an invalid definition, a duplicate or a locked registry.
function ModuleRegistry.Register(self: ModuleRegistry, definition: ModuleDefinition): ModuleDefinition
	if self._locked then
		error("ModuleRegistry is locked: modules must be registered before the Kernel starts", 2)
	end
	local ok, errors = ModuleRegistry.ValidateDefinition(definition)
	if not ok then
		error("Invalid module definition: " .. table.concat(errors, "; "), 2)
	end
	if self._modules[definition.Name] then
		error(string.format("Module '%s' is already registered", definition.Name), 2)
	end
	self._modules[definition.Name] = definition
	table.insert(self._order, definition.Name)
	return definition
end

function ModuleRegistry.Has(self: ModuleRegistry, name: string): boolean
	return self._modules[name] ~= nil
end

function ModuleRegistry.Get(self: ModuleRegistry, name: string): ModuleDefinition?
	return self._modules[name]
end

-- Names in registration order.
function ModuleRegistry.GetNames(self: ModuleRegistry): { string }
	return table.clone(self._order)
end

function ModuleRegistry.GetAll(self: ModuleRegistry): { ModuleDefinition }
	local result = {}
	for _, name in self._order do
		table.insert(result, self._modules[name])
	end
	return result
end

function ModuleRegistry.Count(self: ModuleRegistry): number
	return #self._order
end

function ModuleRegistry.Lock(self: ModuleRegistry)
	self._locked = true
end

function ModuleRegistry.IsLocked(self: ModuleRegistry): boolean
	return self._locked
end

return ModuleRegistry
