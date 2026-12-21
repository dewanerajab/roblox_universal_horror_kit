--!strict
--[[
	Signal
	Lightweight pure-Luau signal. Used instead of BindableEvent so values are
	passed by reference (no table copying) and so it runs outside Roblox.

	Listener errors are isolated: a listener that errors is reported through the
	optional error handler (default: warn) and does not stop other listeners.

	Usage:
		local changed = Signal.new()
		local connection = changed:Connect(function(value) print(value) end)
		changed:Fire(42)
		connection:Disconnect()
]]

type Callback = (...any) -> ...any

local Connection = {}
Connection.__index = Connection

type ConnectionData = {
	Connected: boolean,
	_signal: any,
	_callback: Callback,
}

export type Connection = typeof(setmetatable({} :: ConnectionData, Connection))

local Signal = {}
Signal.__index = Signal

type SignalData = {
	_connections: { Connection },
	_onError: ((message: string) -> ())?,
	_destroyed: boolean,
}

export type Signal = typeof(setmetatable({} :: SignalData, Signal))

-- Disconnects this listener. Safe to call more than once.
function Connection.Disconnect(self: Connection)
	if not self.Connected then
		return
	end
	self.Connected = false
	local signal = self._signal :: Signal?
	self._signal = nil
	if signal then
		local index = table.find(signal._connections, self)
		if index then
			table.remove(signal._connections, index)
		end
	end
end

--[[
	Creates a new signal.
	@param onError optional handler for listener errors (defaults to warn)
]]
function Signal.new(onError: ((message: string) -> ())?): Signal
	local self = setmetatable(
		{
			_connections = {},
			_onError = onError,
			_destroyed = false,
		} :: SignalData,
		Signal
	)
	return self
end

-- Connects a listener. Returns a Connection with :Disconnect().
function Signal.Connect(self: Signal, callback: Callback): Connection
	assert(type(callback) == "function", "Signal:Connect expects a function")
	local connection = setmetatable(
		{
			Connected = not self._destroyed,
			_signal = if self._destroyed then nil else self,
			_callback = callback,
		} :: ConnectionData,
		Connection
	)
	if not self._destroyed then
		table.insert(self._connections, connection)
	end
	return connection
end

-- Connects a listener that disconnects itself after the first fire.
function Signal.Once(self: Signal, callback: Callback): Connection
	local connection: Connection
	connection = self:Connect(function(...)
		connection:Disconnect()
		callback(...)
	end)
	return connection
end

--[[
	Calls every listener synchronously, in connection order. Listeners may
	connect or disconnect while the signal fires.
]]
function Signal.Fire(self: Signal, ...: any)
	local snapshot = table.clone(self._connections)
	for _, connection in snapshot do
		if connection.Connected then
			local ok, err = xpcall(connection._callback, debug.traceback, ...)
			if not ok then
				local message = "Signal listener error: " .. tostring(err)
				local onError = self._onError
				if onError then
					onError(message)
				else
					warn(message)
				end
			end
		end
	end
end

--[[
	Yields until the signal fires or the optional timeout (seconds) passes.
	Returns the fired values, or nothing on timeout.
]]
function Signal.Wait(self: Signal, timeout: number?): ...any
	local thread = coroutine.running()
	local done = false
	local connection: Connection
	connection = self:Connect(function(...)
		if done then
			return
		end
		done = true
		connection:Disconnect()
		task.spawn(thread, ...)
	end)
	if timeout then
		task.delay(timeout, function()
			if done then
				return
			end
			done = true
			connection:Disconnect()
			task.spawn(thread)
		end)
	end
	return coroutine.yield()
end

function Signal.DisconnectAll(self: Signal)
	for _, connection in table.clone(self._connections) do
		connection:Disconnect()
	end
end

function Signal.GetListenerCount(self: Signal): number
	return #self._connections
end

-- Disconnects every listener; later Connect calls return dead connections.
function Signal.Destroy(self: Signal)
	self:DisconnectAll()
	self._destroyed = true
end

return Signal
