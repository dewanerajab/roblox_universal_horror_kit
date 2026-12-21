--!strict
--[[
	EventManager
	In-process publish/subscribe bus for communication between modules on the
	same side (server or client). Modules talk through named events instead of
	calling each other's internals.

	This is NOT network communication: server <-> client traffic goes through
	RemoteManager (Phase 2), which validates every client request.

	Event names use "Domain.Action" form, e.g. "Player.Joined", "Fear.Changed".
	With Strict = true, publishing or subscribing to an undeclared event errors,
	which catches typos early.

	Usage:
		local events = EventManager.new({ Logger = logger })
		events:Declare("Door.Opened")
		local connection = events:Subscribe("Door.Opened", function(door, player) end)
		events:Publish("Door.Opened", door, player)
		connection:Disconnect()
]]

local Signal = require(script.Parent.Parent.Utilities.Signal)
local Logger = require(script.Parent.Logger)

export type Options = {
	Logger: Logger.Logger?,
	Strict: boolean?,
}

local EventManager = {}
EventManager.__index = EventManager

type EventManagerData = {
	_signals: { [string]: Signal.Signal },
	_declared: { [string]: boolean },
	_strict: boolean,
	_logger: Logger.Logger?,
	_destroyed: boolean,
}

export type EventManager = typeof(setmetatable({} :: EventManagerData, EventManager))

local NAME_PATTERN = "^[%a_][%w_]*%.[%w_%.]+$"

function EventManager.new(options: Options?): EventManager
	local opts: Options = options or {}
	return setmetatable(
		{
			_signals = {},
			_declared = {},
			_strict = opts.Strict == true,
			_logger = opts.Logger,
			_destroyed = false,
		} :: EventManagerData,
		EventManager
	)
end

-- True if `name` follows the "Domain.Action" naming rule.
function EventManager.IsValidName(name: any): boolean
	return type(name) == "string" and string.match(name, NAME_PATTERN) ~= nil
end

local function checkName(self: EventManager, name: string, action: string)
	assert(not self._destroyed, "EventManager is destroyed")
	assert(
		EventManager.IsValidName(name),
		string.format("%s: invalid event name '%s' (expected 'Domain.Action')", action, tostring(name))
	)
	if self._strict and not self._declared[name] then
		error(string.format("%s: event '%s' was not declared", action, name), 3)
	end
end

local function getSignal(self: EventManager, name: string): Signal.Signal
	local signal = self._signals[name]
	if not signal then
		local logger = self._logger
		signal = Signal.new(function(message)
			if logger then
				logger:Error("Listener of '%s' failed: %s", name, message)
			else
				warn(message)
			end
		end)
		self._signals[name] = signal
	end
	return signal
end

-- Declares an event name. Declaring twice is allowed.
function EventManager.Declare(self: EventManager, name: string)
	assert(EventManager.IsValidName(name), "Declare: invalid event name '" .. tostring(name) .. "'")
	self._declared[name] = true
end

function EventManager.IsDeclared(self: EventManager, name: string): boolean
	return self._declared[name] == true
end

function EventManager.Subscribe(self: EventManager, name: string, callback: (...any) -> ()): Signal.Connection
	checkName(self, name, "Subscribe")
	return getSignal(self, name):Connect(callback)
end

function EventManager.Once(self: EventManager, name: string, callback: (...any) -> ()): Signal.Connection
	checkName(self, name, "Once")
	return getSignal(self, name):Once(callback)
end

--[[
	Calls every subscriber synchronously. A subscriber that errors is logged
	and does not stop the others.
]]
function EventManager.Publish(self: EventManager, name: string, ...: any)
	checkName(self, name, "Publish")
	local signal = self._signals[name]
	if signal then
		signal:Fire(...)
	end
end

-- Yields until the event is published or `timeout` seconds pass.
function EventManager.Wait(self: EventManager, name: string, timeout: number?): ...any
	checkName(self, name, "Wait")
	return getSignal(self, name):Wait(timeout)
end

function EventManager.GetSubscriberCount(self: EventManager, name: string): number
	local signal = self._signals[name]
	return if signal then signal:GetListenerCount() else 0
end

-- Disconnects every subscriber. Further use errors.
function EventManager.Destroy(self: EventManager)
	for _, signal in self._signals do
		signal:Destroy()
	end
	table.clear(self._signals)
	self._destroyed = true
end

return EventManager
