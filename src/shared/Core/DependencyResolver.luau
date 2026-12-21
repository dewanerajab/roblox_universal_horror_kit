--!strict
--[[
	DependencyResolver
	Pure function that turns registered modules into a safe initialization
	order. Used by ModuleLoader/Kernel; has no Roblox dependencies.

	Resolve() does, in this order:
	  1. Splits modules into enabled and disabled.
	  2. Skips enabled modules whose required dependency is missing, disabled
	     or itself skipped (repeated until nothing changes).
	  3. Detects circular dependencies (required and optional edges) among the
	     remaining modules. Every module on a cycle is skipped with the cycle
	     path as the reason, and step 2 runs again for their dependents.
	  4. Topologically sorts what is left (Kahn's algorithm). Ties keep
	     registration order, so the result is deterministic.

	Optional dependencies only affect ordering: if present and runnable they
	initialize first; if absent or disabled the module still runs.

	Usage:
		local result = DependencyResolver.Resolve(definitions, function(name) return true end)
		result.Order    --> { "Logger", "Sanity", "Fear" }
		result.Skipped  --> { Combat = "requires disabled module 'Health'" }
		result.Cycles   --> { { "A", "B", "A" } }
]]

export type Node = {
	Name: string,
	Dependencies: { string }?,
	OptionalDependencies: { string }?,
	[string]: any,
}

export type Result = {
	Order: { string },
	Disabled: { string },
	Skipped: { [string]: string },
	Cycles: { { string } },
}

local DependencyResolver = {}

local function requiredOf(node: Node): { string }
	return node.Dependencies or {}
end

local function optionalOf(node: Node): { string }
	return node.OptionalDependencies or {}
end

function DependencyResolver.Resolve(nodes: { Node }, isEnabled: ((name: string) -> boolean)?): Result
	local byName: { [string]: Node } = {}
	local order: { string } = {}
	for _, node in nodes do
		byName[node.Name] = node
		table.insert(order, node.Name)
	end

	local disabled: { string } = {}
	local skipped: { [string]: string } = {}
	local runnable: { [string]: boolean } = {}

	for _, name in order do
		if isEnabled == nil or isEnabled(name) then
			runnable[name] = true
		else
			table.insert(disabled, name)
		end
	end

	local function propagateSkips()
		local changed = true
		while changed do
			changed = false
			for _, name in order do
				if not runnable[name] then
					continue
				end
				for _, dependency in requiredOf(byName[name]) do
					local reason: string? = nil
					if byName[dependency] == nil then
						reason = string.format("requires missing module '%s'", dependency)
					elseif table.find(disabled, dependency) then
						reason = string.format("requires disabled module '%s'", dependency)
					elseif not runnable[dependency] then
						reason = string.format("requires skipped module '%s'", dependency)
					end
					if reason then
						runnable[name] = nil
						skipped[name] = reason
						changed = true
						break
					end
				end
			end
		end
	end

	local function runnableEdges(name: string): { string }
		local edges = {}
		for _, dependency in requiredOf(byName[name]) do
			if runnable[dependency] then
				table.insert(edges, dependency)
			end
		end
		for _, dependency in optionalOf(byName[name]) do
			if runnable[dependency] then
				table.insert(edges, dependency)
			end
		end
		return edges
	end

	-- Depth-first search for cycles. Returns each distinct cycle once.
	local function findCycles(): { { string } }
		local WHITE, GRAY, BLACK = 0, 1, 2
		local color: { [string]: number } = {}
		local stack: { string } = {}
		local cycles: { { string } } = {}
		local seenCycle: { [string]: boolean } = {}

		local function visit(name: string)
			color[name] = GRAY
			table.insert(stack, name)
			for _, dependency in runnableEdges(name) do
				local state = color[dependency] or WHITE
				if state == GRAY then
					local start = table.find(stack, dependency) :: number
					local cycle = {}
					for index = start, #stack do
						table.insert(cycle, stack[index])
					end
					table.insert(cycle, dependency)
					local members = table.clone(cycle)
					table.remove(members)
					table.sort(members)
					local key = table.concat(members, ",")
					if not seenCycle[key] then
						seenCycle[key] = true
						table.insert(cycles, cycle)
					end
				elseif state == WHITE then
					visit(dependency)
				end
			end
			table.remove(stack)
			color[name] = BLACK
		end

		for _, name in order do
			if runnable[name] and (color[name] or WHITE) == WHITE then
				visit(name)
			end
		end
		return cycles
	end

	propagateSkips()
	local cycles = findCycles()
	if #cycles > 0 then
		for _, cycle in cycles do
			local path = table.concat(cycle, " -> ")
			for index = 1, #cycle - 1 do
				local member = cycle[index]
				if runnable[member] then
					runnable[member] = nil
					skipped[member] = "circular dependency: " .. path
				end
			end
		end
		propagateSkips()
	end

	-- Kahn's algorithm, ties broken by registration order. Module counts are
	-- small (tens), so the simple restart loop is clearer than a heap.
	local resolved: { string } = {}
	local done: { [string]: boolean } = {}
	local progress = true
	while progress do
		progress = false
		for _, name in order do
			if runnable[name] and not done[name] then
				local ready = true
				for _, dependency in runnableEdges(name) do
					if not done[dependency] then
						ready = false
						break
					end
				end
				if ready then
					done[name] = true
					table.insert(resolved, name)
					progress = true
					break -- restart so earlier-registered modules win ties
				end
			end
		end
	end

	return {
		Order = resolved,
		Disabled = disabled,
		Skipped = skipped,
		Cycles = cycles,
	}
end

--[[
	Every module that transitively requires `name` through required
	dependencies, in registration order. The Kernel uses this to skip the
	dependents of a module that fails at runtime.
]]
function DependencyResolver.GetDependents(nodes: { Node }, name: string): { string }
	local affected: { [string]: boolean } = { [name] = true }
	local changed = true
	while changed do
		changed = false
		for _, node in nodes do
			if not affected[node.Name] then
				for _, dependency in requiredOf(node) do
					if affected[dependency] then
						affected[node.Name] = true
						changed = true
						break
					end
				end
			end
		end
	end
	local result = {}
	for _, node in nodes do
		if node.Name ~= name and affected[node.Name] then
			table.insert(result, node.Name)
		end
	end
	return result
end

return table.freeze(DependencyResolver)
