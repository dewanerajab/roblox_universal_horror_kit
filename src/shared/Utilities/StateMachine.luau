--!strict
--[[
	StateMachine
	Finite state machine with an explicit transition table. StateManager uses
	it for the game phase; gameplay modules can create their own (AI states,
	round states, door states...).

	Usage:
		local machine = StateMachine.new({
			Initial = "Idle",
			Transitions = {
				Idle = { "Chasing" },
				Chasing = { "Idle", "Attacking" },
				Attacking = { "Idle" },
			},
		})
		machine.Changed:Connect(function(newState, oldState) end)
		machine:Transition("Chasing") --> true
		machine:Transition("Attacking") --> true
		machine:Transition("Chasing") --> false, "Attacking -> Chasing is not allowed"
]]

local Signal = require(script.Parent.Signal)

export type Definition = {
	Initial: string,
	Transitions: { [string]: { string } },
}

local StateMachine = {}
StateMachine.__index = StateMachine

type StateMachineData = {
	Changed: Signal.Signal,
	_state: string,
	_transitions: { [string]: { [string]: boolean } },
}

export type StateMachine = typeof(setmetatable({} :: StateMachineData, StateMachine))

-- Validates a definition. Returns (true, {}) or (false, errors).
function StateMachine.ValidateDefinition(definition: Definition): (boolean, { string })
	local errors = {}
	if type(definition) ~= "table" then
		return false, { "definition must be a table" }
	end
	if type(definition.Transitions) ~= "table" then
		return false, { "Transitions must be a table" }
	end
	if type(definition.Initial) ~= "string" then
		table.insert(errors, "Initial must be a string")
	elseif definition.Transitions[definition.Initial] == nil then
		table.insert(errors, "Initial state '" .. definition.Initial .. "' is not in Transitions")
	end
	for from, targets in definition.Transitions do
		if type(targets) ~= "table" then
			table.insert(errors, "Transitions." .. tostring(from) .. " must be an array of state names")
			continue
		end
		for _, target in targets do
			if definition.Transitions[target] == nil then
				table.insert(
					errors,
					string.format("Transition %s -> %s targets an undeclared state", tostring(from), tostring(target))
				)
			end
		end
	end
	return #errors == 0, errors
end

function StateMachine.new(definition: Definition): StateMachine
	local ok, errors = StateMachine.ValidateDefinition(definition)
	assert(ok, "Invalid StateMachine definition: " .. table.concat(errors, "; "))
	local transitions: { [string]: { [string]: boolean } } = {}
	for from, targets in definition.Transitions do
		local allowed = {}
		for _, target in targets do
			allowed[target] = true
		end
		transitions[from] = allowed
	end
	return setmetatable(
		{
			Changed = Signal.new(),
			_state = definition.Initial,
			_transitions = transitions,
		} :: StateMachineData,
		StateMachine
	)
end

function StateMachine.GetState(self: StateMachine): string
	return self._state
end

function StateMachine.CanTransition(self: StateMachine, target: string): boolean
	local allowed = self._transitions[self._state]
	return allowed ~= nil and allowed[target] == true
end

--[[
	Moves to `target` if the transition is allowed. Fires Changed(new, old).
	Returns (true) or (false, reason).
]]
function StateMachine.Transition(self: StateMachine, target: string): (boolean, string?)
	if self._transitions[target] == nil then
		return false, "unknown state '" .. tostring(target) .. "'"
	end
	if not self:CanTransition(target) then
		return false, string.format("%s -> %s is not allowed", self._state, target)
	end
	local previous = self._state
	self._state = target
	self.Changed:Fire(target, previous)
	return true
end

function StateMachine.Destroy(self: StateMachine)
	self.Changed:Destroy()
end

return StateMachine
