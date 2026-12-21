--!strict
--[[
	Logger
	Leveled, scoped logging. Every module gets a logger scoped to its name.
	Output goes to sinks; the default sink uses print/warn. Tests add a memory
	sink to assert on messages.

	Output format:
		[HorrorKit][Info][Kernel] Started 4 modules in 2.1 ms

	Usage:
		local logger = Logger.new({ Level = "Info" })
		local kernelLog = logger:Scope("Kernel")
		kernelLog:Info("Started %d modules", 4)
		kernelLog:Debug("hidden unless Level = Debug")
]]

local Constants = require(script.Parent.Parent.Constants.Constants)

local LogLevel = Constants.LogLevel

export type LevelName = "Debug" | "Info" | "Warn" | "Error" | "None"

export type LogRecord = {
	Level: LevelName,
	Scope: string,
	Message: string,
	Time: number,
}

export type Sink = (record: LogRecord) -> ()

export type Options = {
	Level: LevelName?,
	Prefix: string?,
	UseDefaultSink: boolean?,
}

type Shared = {
	level: number,
	prefix: string,
	sinks: { Sink },
}

local Logger = {}
Logger.__index = Logger

type LoggerData = {
	_shared: Shared,
	_scope: string,
}

export type Logger = typeof(setmetatable({} :: LoggerData, Logger))

local LEVEL_NAMES: { [number]: LevelName } = {
	[LogLevel.Debug] = "Debug",
	[LogLevel.Info] = "Info",
	[LogLevel.Warn] = "Warn",
	[LogLevel.Error] = "Error",
	[LogLevel.None] = "None",
}

local function levelValue(name: string): number
	local value = (LogLevel :: any)[name]
	assert(type(value) == "number", "Unknown log level: " .. tostring(name))
	return value
end

local function defaultSink(prefix: string): Sink
	return function(record: LogRecord)
		local line = string.format("[%s][%s][%s] %s", prefix, record.Level, record.Scope, record.Message)
		if record.Level == "Warn" or record.Level == "Error" then
			warn(line)
		else
			print(line)
		end
	end
end

function Logger.new(options: Options?): Logger
	local opts: Options = options or {}
	local prefix = opts.Prefix or Constants.FRAMEWORK_NAME
	local shared: Shared = {
		level = levelValue(opts.Level or "Info"),
		prefix = prefix,
		sinks = {},
	}
	if opts.UseDefaultSink ~= false then
		table.insert(shared.sinks, defaultSink(prefix))
	end
	return setmetatable({ _shared = shared, _scope = "Core" } :: LoggerData, Logger)
end

-- Returns a logger that shares level and sinks but writes under another scope.
function Logger.Scope(self: Logger, scope: string): Logger
	return setmetatable({ _shared = self._shared, _scope = scope } :: LoggerData, Logger)
end

function Logger.GetScope(self: Logger): string
	return self._scope
end

-- Changes the level for this logger and every logger scoped from the same root.
function Logger.SetLevel(self: Logger, level: LevelName)
	self._shared.level = levelValue(level)
end

function Logger.GetLevel(self: Logger): LevelName
	return LEVEL_NAMES[self._shared.level]
end

function Logger.IsEnabled(self: Logger, level: LevelName): boolean
	return levelValue(level) >= self._shared.level and level ~= "None"
end

-- Adds a sink. Returns a function that removes it.
function Logger.AddSink(self: Logger, sink: Sink): () -> ()
	table.insert(self._shared.sinks, sink)
	return function()
		local index = table.find(self._shared.sinks, sink)
		if index then
			table.remove(self._shared.sinks, index)
		end
	end
end

local function format(message: string, ...: any): string
	if select("#", ...) == 0 then
		return message
	end
	local ok, result = pcall(string.format, message, ...)
	if ok then
		return result
	end
	-- Fall back to concatenation so a bad format string never throws.
	local parts = { message }
	for index = 1, select("#", ...) do
		table.insert(parts, tostring((select(index, ...))))
	end
	return table.concat(parts, " ")
end

function Logger.Log(self: Logger, level: LevelName, message: string, ...: any)
	if not self:IsEnabled(level) then
		return
	end
	local record: LogRecord = {
		Level = level,
		Scope = self._scope,
		Message = format(tostring(message), ...),
		Time = os.clock(),
	}
	for _, sink in self._shared.sinks do
		-- A failing sink must never break the caller.
		pcall(sink, record)
	end
end

function Logger.Debug(self: Logger, message: string, ...: any)
	self:Log("Debug", message, ...)
end

function Logger.Info(self: Logger, message: string, ...: any)
	self:Log("Info", message, ...)
end

function Logger.Warn(self: Logger, message: string, ...: any)
	self:Log("Warn", message, ...)
end

-- Logs at Error level. Does not throw; callers decide whether to error().
function Logger.Error(self: Logger, message: string, ...: any)
	self:Log("Error", message, ...)
end

return Logger
