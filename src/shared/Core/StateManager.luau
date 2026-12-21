--!strict
--[[
	StateManager
	Holds shared game state for one side (server or client):
	  1. A key/value store with change notifications.
	  2. The game phase, a StateMachine with an explicit transition table.

	On the server this is the source of truth. Replicating chosen keys to
	clients is the job of RemoteManager (Phase 2); StateManager never sends
	anything over the network by itself.

	Usage:
		local state = StateManager.new()
		state:OnChanged("Round.TimeLeft", function(new, old) end)
		state:Set("Round.TimeLeft", 120)
		state:Update("Round.TimeLeft", function(t) return t - 1 end)

		state:GetPhase()            --> "Initializing"
		state:SetPhase("Lobby")     --> true
		state:SetPhase("Ended")     --> false, "Lobby -> Ended is not allowed"
]]

local Signal = require(script.Parent.Parent.Utilities.Signal)
local StateMachine = require(script.Parent.Parent.Utilities.StateMachine)
local TableUtil = require(script.Parent.Parent.Utilities.TableUtil)

export type Options = {
	Phases: StateMachine.Definition?,
}

-- Generic phases that fit single-player, co-op and round-based games.
-- A GameProfile may replace this with its own definition.
local DEFAULT_PHASES: StateMachine.Definition = {
	Initial = "Initializing",
	Transitions = {
		Initializing = { "Lobby", "InProgress", "Shutdown" },
		Lobby = { "InProgress", "Shutdown" },
		InProgress = { "Ending", "Lobby", "Shutdown" },
		Ending = { "Lobby", "Ended", "Shutdown" },
		Ended = { "Lobby", "Shutdown" },
		Shutdown = {},
	},
}

local StateManager = {}
StateManager.__index = StateManager
StateManager.DEFAULT_PHASES = TableUtil.DeepFreeze(TableUtil.DeepCopy(DEFAULT_PHASES))

type StateManagerData = {
	Changed: Signal.Signal, -- (key, newValue, oldValue)
	PhaseChanged: Signal.Signal, -- (newPhase, oldPhase)
	_values: { [string]: any },
	_keySignals: { [string]: Signal.Signal },
	_phase: StateMachine.StateMachine,
}

export type StateManager = typeof(setmetatable({} :: StateManagerData, StateManager))

function StateManager.new(options: Options?): StateManager
	local opts: Options = options or {}
	local phase = StateMachine.new(opts.Phases or DEFAULT_PHASES)
	local self = setmetatable(
		{
			Changed = Signal.new(),
			PhaseChanged = Signal.new(),
			_values = {},
			_keySignals = {},
			_phase = phase,
		} :: StateManagerData,
		StateManager
	)
	phase.Changed:Connect(function(newPhase, oldPhase)
		self.PhaseChanged:Fire(newPhase, oldPhase)
	end)
	return self
end

local function checkKey(key: any)
	assert(type(key) == "string" and #key > 0, "State key must be a non-empty string")
end

function StateManager.Get(self: StateManager, key: string): any
	checkKey(key)
	return self._values[key]
end

--[[
	Sets a value. Listeners fire only when the value actually changes
	(compared with ==, so mutate tables through Update with a new table).
]]
function StateManager.Set(self: StateManager, key: string, value: any)
	checkKey(key)
	local old = self._values[key]
	if old == value then
		return
	end
	self._values[key] = value
	local keySignal = self._keySignals[key]
	if keySignal then
		keySignal:Fire(value, old)
	end
	self.Changed:Fire(key, value, old)
end

-- Sets the key to transform(currentValue). Returns the new value.
function StateManager.Update(self: StateManager, key: string, transform: (current: any) -> any): any
	local value = transform(self:Get(key))
	self:Set(key, value)
	return value
end

-- Subscribes to one key. Callback receives (newValue, oldValue).
function StateManager.OnChanged(self: StateManager, key: string, callback: (any, any) -> ()): Signal.Connection
	checkKey(key)
	local keySignal = self._keySignals[key]
	if not keySignal then
		keySignal = Signal.new()
		self._keySignals[key] = keySignal
	end
	return keySignal:Connect(callback)
end

-- Returns a shallow copy of every key/value.
function StateManager.Snapshot(self: StateManager): { [string]: any }
	return table.clone(self._values)
end

function StateManager.GetPhase(self: StateManager): string
	return self._phase:GetState()
end

function StateManager.CanSetPhase(self: StateManager, phase: string): boolean
	return self._phase:CanTransition(phase)
end

-- Moves the game phase. Returns (true) or (false, reason).
function StateManager.SetPhase(self: StateManager, phase: string): (boolean, string?)
	return self._phase:Transition(phase)
end

function StateManager.Destroy(self: StateManager)
	self.Changed:Destroy()
	self.PhaseChanged:Destroy()
	for _, keySignal in self._keySignals do
		keySignal:Destroy()
	end
	table.clear(self._keySignals)
	self._phase:Destroy()
end

return StateManager
