--!strict
--[[
	ModuleLoader
	Discovers module definitions in the DataModel so the Kernel can register
	them, without hard-coded lists.

	Discovery rules (applied to every descendant of the given container):
	  - Only ModuleScripts are loaded.
	  - A ModuleScript whose ancestor (below the container) is another
	    ModuleScript is a private submodule and is not loaded.
	  - Names starting with "_" are ignored (helpers, work in progress).
	  - Folders are walked recursively, so modules can be grouped
	    (Modules/Gameplay, Modules/Horror, ...).

	A module that fails to require, or returns something that is not a valid
	definition, is reported in Errors and not returned. Loading never throws.

	Usage:
		local result = ModuleLoader.LoadFromContainer(ServerScriptService.HorrorKitServer.Modules)
		for _, definition in result.Definitions do kernel:RegisterModule(definition) end
		for _, message in result.Errors do logger:Error(message) end
]]

local CoreTypes = require(script.Parent.Parent.Types.CoreTypes)
local ModuleRegistry = require(script.Parent.ModuleRegistry)

export type LoadResult = {
	Definitions: { CoreTypes.ModuleDefinition },
	Sources: { [string]: Instance },
	Errors: { string },
}

local ModuleLoader = {}

local function isSubmodule(instance: Instance, container: Instance): boolean
	local parent = instance.Parent
	while parent and parent ~= container do
		if parent:IsA("ModuleScript") then
			return true
		end
		parent = parent.Parent
	end
	return false
end

-- Lists the ModuleScripts that would be loaded, sorted by full name.
function ModuleLoader.Discover(container: Instance): { ModuleScript }
	local found: { ModuleScript } = {}
	for _, descendant in container:GetDescendants() do
		if
			descendant:IsA("ModuleScript")
			and string.sub(descendant.Name, 1, 1) ~= "_"
			and not isSubmodule(descendant, container)
		then
			table.insert(found, descendant :: ModuleScript)
		end
	end
	table.sort(found, function(a, b)
		return a:GetFullName() < b:GetFullName()
	end)
	return found
end

-- Requires one ModuleScript and validates the returned definition.
function ModuleLoader.Load(moduleScript: ModuleScript): (CoreTypes.ModuleDefinition?, string?)
	local ok, result = pcall(require, moduleScript)
	if not ok then
		return nil, string.format("%s failed to load: %s", moduleScript:GetFullName(), tostring(result))
	end
	local valid, errors = ModuleRegistry.ValidateDefinition(result)
	if not valid then
		return nil,
			string.format("%s is not a valid module: %s", moduleScript:GetFullName(), table.concat(errors, "; "))
	end
	return result :: CoreTypes.ModuleDefinition, nil
end

function ModuleLoader.LoadFromContainer(container: Instance): LoadResult
	local result: LoadResult = { Definitions = {}, Sources = {}, Errors = {} }
	for _, moduleScript in ModuleLoader.Discover(container) do
		local definition, err = ModuleLoader.Load(moduleScript)
		if definition then
			local existing = result.Sources[definition.Name]
			if existing then
				table.insert(
					result.Errors,
					string.format(
						"Module name '%s' is used by both %s and %s; the second was ignored",
						definition.Name,
						existing:GetFullName(),
						moduleScript:GetFullName()
					)
				)
			else
				result.Sources[definition.Name] = moduleScript
				table.insert(result.Definitions, definition)
			end
		elseif err then
			table.insert(result.Errors, err)
		end
	end
	return result
end

return table.freeze(ModuleLoader)
