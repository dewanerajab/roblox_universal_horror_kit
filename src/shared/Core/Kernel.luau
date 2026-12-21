--!strict
--[[
	Kernel
	The HorrorKit runtime. Owns the module registry and runs every module
	through the standard lifecycle:

		Register -> Init -> Start -> Stop -> Destroy

	Guarantees:
	  - Modules initialize in dependency order (DependencyResolver) and stop /
	    destroy in reverse order.
	  - Disabled modules, and modules whose required dependency is missing,
	    disabled, failed or on a cycle, never run. The reason is recorded.
	  - Each lifecycle call is protected. With FailurePolicy "Isolate" a
	    failing module is marked Failed and its dependents are skipped while
	    the rest keeps running. With "Abort" everything already initialized is
	    torn down and the Kernel enters the Failed state.
	  - Start and Stop each run at most once. Registering after Start errors.
	  - Every module gets a Trove that is cleaned after its Destroy.

	The Kernel does not know about genres, maps or the network. The same
	Kernel runs on the server (gameplay modules) and on the client
	(controllers).

	Usage:
		local kernel = Kernel.new({ Environment = "Server", Config = config, Logger = logger })
		kernel:RegisterModule(require(path.To.Module))
		local report = kernel:Start()
		if not report.Success then ... end
		game:BindToClose(function() kernel:Stop() end)
]]

local ConfigManager = require(script.Parent.ConfigManager)
local Constants = require(script.Parent.Parent.Constants.Constants)
local CoreTypes = require(script.Parent.Parent.Types.CoreTypes)
local DependencyResolver = require(script.Parent.DependencyResolver)
local EventManager = require(script.Parent.EventManager)
local Logger = require(script.Parent.Logger)
local ModuleRegistry = require(script.Parent.ModuleRegistry)
local Schema = require(script.Parent.Parent.Utilities.Schema)
local StateManager = require(script.Parent.StateManager)
local Trove = require(script.Parent.Parent.Utilities.Trove)

type ModuleDefinition = CoreTypes.ModuleDefinition
type ModuleContext = CoreTypes.ModuleContext
type KernelReport = CoreTypes.KernelReport

local ModuleState = Constants.ModuleState
local KernelState = Constants.KernelState
local FailurePolicy = Constants.FailurePolicy
local KernelEvents = Constants.KernelEvents

export type Options = {
	Environment: string?,
	Config: ConfigManager.ConfigManager?,
	Logger: Logger.Logger?,
	Events: EventManager.EventManager?,
	State: StateManager.StateManager?,
	FailurePolicy: string?,
	-- Seconds a lifecycle call may take before a warning is logged.
	SlowCallWarning: number?,
	-- Overrides how the Kernel decides whether a module is enabled.
	IsModuleEnabled: ((definition: ModuleDefinition) -> boolean)?,
}

type ModuleRecord = {
	Definition: ModuleDefinition,
	State: string,
	Reason: string?,
	Context: ModuleContext?,
	Trove: Trove.Trove?,
}

local Kernel = {}
Kernel.__index = Kernel

type KernelData = {
	Environment: string,
	Config: ConfigManager.ConfigManager?,
	Logger: Logger.Logger,
	Events: EventManager.EventManager,
	State: StateManager.StateManager,

	_log: Logger.Logger,
	_registry: ModuleRegistry.ModuleRegistry,
	_records: { [string]: ModuleRecord },
	_order: { string },
	_state: string,
	_policy: string,
	_slowCallWarning: number,
	_isEnabled: (definition: ModuleDefinition) -> boolean,
	_ownsEvents: boolean,
	_ownsState: boolean,
	_report: KernelReport?,
}

export type Kernel = typeof(setmetatable({} :: KernelData, Kernel))

local function countKeys(map: { [any]: any }): number
	local count = 0
	for _ in map do
		count += 1
	end
	return count
end

local function emptyReport(state: string): KernelReport
	return {
		Success = false,
		State = state,
		Order = {},
		Started = {},
		Disabled = {},
		Skipped = {},
		Failed = {},
		UnknownProfileModules = {},
		Errors = {},
		DurationMs = 0,
	}
end

function Kernel.new(options: Options?): Kernel
	local opts: Options = options or {}
	local config = opts.Config
	local rootLogger: Logger.Logger = opts.Logger
		or Logger.new({ Level = if config then config:Get("Logging.Level") else "Info" })
	local policy = opts.FailurePolicy or (if config then config:Get("FailurePolicy") else nil) or FailurePolicy.Isolate
	assert(
		policy == FailurePolicy.Isolate or policy == FailurePolicy.Abort,
		"Unknown FailurePolicy: " .. tostring(policy)
	)

	local isEnabled = opts.IsModuleEnabled
	if not isEnabled then
		if config then
			isEnabled = function(definition: ModuleDefinition): boolean
				return config:IsModuleEnabled(definition.Name, definition.EnabledByDefault == true)
			end
		else
			isEnabled = function(definition: ModuleDefinition): boolean
				return definition.EnabledByDefault ~= false
			end
		end
	end

	local events = opts.Events or EventManager.new({ Logger = rootLogger:Scope("Events") })
	local state = opts.State or StateManager.new({ Phases = if config then config:Get("Phases") else nil })

	local self = setmetatable(
		{
			Environment = opts.Environment or Constants.Environment.Server,
			Config = config,
			Logger = rootLogger,
			Events = events,
			State = state,

			_log = rootLogger:Scope("Kernel"),
			_registry = ModuleRegistry.new(),
			_records = {},
			_order = {},
			_state = KernelState.Idle,
			_policy = policy,
			_slowCallWarning = opts.SlowCallWarning or 5,
			_isEnabled = isEnabled :: (ModuleDefinition) -> boolean,
			_ownsEvents = opts.Events == nil,
			_ownsState = opts.State == nil,
			_report = nil,
		} :: KernelData,
		Kernel
	)
	return self
end

-- Register ----------------------------------------------------------------

function Kernel.RegisterModule(self: Kernel, definition: ModuleDefinition): ModuleDefinition
	if self._state ~= KernelState.Idle then
		error("Cannot register module after the Kernel has started", 2)
	end
	self._registry:Register(definition)
	self._records[definition.Name] = { Definition = definition, State = ModuleState.Registered }
	return definition
end

function Kernel.RegisterModules(self: Kernel, definitions: { ModuleDefinition })
	for _, definition in definitions do
		self:RegisterModule(definition)
	end
end

-- Queries -------------------------------------------------------------------

function Kernel.GetState(self: Kernel): string
	return self._state
end

function Kernel.GetModuleState(self: Kernel, name: string): string?
	local record = self._records[name]
	return if record then record.State else nil
end

-- The module table if it is initialized or started, otherwise nil.
function Kernel.GetModule(self: Kernel, name: string): any
	local record = self._records[name]
	if record and (record.State == ModuleState.Initialized or record.State == ModuleState.Started) then
		return record.Definition
	end
	return nil
end

function Kernel.GetStatuses(self: Kernel): { CoreTypes.ModuleStatus }
	local statuses = {}
	for _, name in self._registry:GetNames() do
		local record = self._records[name]
		table.insert(statuses, { Name = name, State = record.State, Reason = record.Reason })
	end
	return statuses
end

function Kernel.GetReport(self: Kernel): KernelReport?
	return self._report
end

-- Internals -----------------------------------------------------------------

local function setModuleState(self: Kernel, name: string, newState: string, reason: string?)
	local record = self._records[name]
	local oldState = record.State
	record.State = newState
	record.Reason = reason
	if oldState ~= newState then
		self.Events:Publish(KernelEvents.ModuleStateChanged, name, newState, oldState)
	end
end

-- Calls a lifecycle function with error capture and a slow-call warning.
local function invoke(self: Kernel, name: string, phase: string, fn: (...any) -> ...any, ...: any): (boolean, string?)
	local finished = false
	local warnThread = task.delay(self._slowCallWarning, function()
		if not finished then
			self._log:Warn(
				"%s.%s has been running for over %s seconds (is it yielding?)",
				name,
				phase,
				tostring(self._slowCallWarning)
			)
		end
	end)
	local ok, err = xpcall(fn, debug.traceback, ...)
	finished = true
	pcall(task.cancel, warnThread)
	if ok then
		return true, nil
	end
	return false, tostring(err)
end

local function buildContext(self: Kernel, definition: ModuleDefinition, trove: Trove.Trove): ModuleContext
	local name = definition.Name
	local allowed: { [string]: boolean } = {}
	local required: { string } = definition.Dependencies or {}
	local optional: { string } = definition.OptionalDependencies or {}
	for _, dependency in required do
		allowed[dependency] = true
	end
	for _, dependency in optional do
		allowed[dependency] = true
	end
	local config = self.Config
	local context: ModuleContext = {
		Name = name,
		Environment = self.Environment,
		Config = config,
		Settings = if config then config:GetModuleSettings(name) else table.freeze({}),
		Events = self.Events,
		State = self.State,
		Logger = self.Logger:Scope(name),
		Trove = trove,
		GetModule = function(target: string): any
			if not allowed[target] then
				error(string.format("%s tried to access '%s' without declaring it as a dependency", name, target), 2)
			end
			return self:GetModule(target)
		end,
		HasModule = function(target: string): boolean
			return allowed[target] == true and self:GetModule(target) ~= nil
		end,
	}
	return table.freeze(context)
end

local function cleanup(self: Kernel, name: string, callDestroy: boolean): { string }
	local record = self._records[name]
	local errors = {}
	local destroy = record.Definition.Destroy
	if callDestroy and destroy then
		local ok, err = invoke(self, name, "Destroy", destroy, record.Definition)
		if not ok then
			table.insert(errors, string.format("%s.Destroy failed: %s", name, tostring(err)))
		end
	end
	if record.Trove then
		for _, err in record.Trove:Clean() do
			table.insert(errors, string.format("%s cleanup failed: %s", name, err))
		end
	end
	return errors
end

local function skipDependents(
	self: Kernel,
	failedName: string,
	report: KernelReport,
	wasInitialized: { [string]: boolean }
)
	local nodes = self._registry:GetAll()
	for _, dependent in DependencyResolver.GetDependents(nodes :: any, failedName) do
		local record = self._records[dependent]
		local state = record.State
		if state == ModuleState.Registered or state == ModuleState.Initialized then
			local reason = string.format("dependency '%s' failed", failedName)
			if state == ModuleState.Initialized and wasInitialized[dependent] then
				for _, err in cleanup(self, dependent, true) do
					table.insert(report.Errors, err)
				end
			end
			setModuleState(self, dependent, ModuleState.Skipped, reason)
			report.Skipped[dependent] = reason
			self._log:Warn("Skipped %s: %s", dependent, reason)
		end
	end
end

-- Tears down everything already running, used by the Abort policy.
local function teardown(self: Kernel, report: KernelReport)
	for index = #self._order, 1, -1 do
		local name = self._order[index]
		local record = self._records[name]
		if record.State == ModuleState.Started then
			local stop = record.Definition.Stop
			if stop then
				local ok, err = invoke(self, name, "Stop", stop, record.Definition)
				if not ok then
					table.insert(report.Errors, string.format("%s.Stop failed: %s", name, tostring(err)))
				end
			end
			setModuleState(self, name, ModuleState.Stopped)
		end
	end
	for index = #self._order, 1, -1 do
		local name = self._order[index]
		local record = self._records[name]
		if record.State == ModuleState.Stopped or record.State == ModuleState.Initialized then
			for _, err in cleanup(self, name, true) do
				table.insert(report.Errors, err)
			end
			setModuleState(self, name, ModuleState.Destroyed)
		end
	end
end

-- Start ---------------------------------------------------------------------

--[[
	Resolves dependencies, then runs Init on every runnable module followed by
	Start on every initialized module. Returns a KernelReport. Calling Start a
	second time returns the first report without running anything.
]]
function Kernel.Start(self: Kernel): KernelReport
	if self._state == KernelState.Starting then
		error("Kernel:Start called while the Kernel is already starting (called from a module?)", 2)
	end
	if self._state ~= KernelState.Idle then
		self._log:Warn("Kernel:Start called more than once; ignoring")
		return self._report or emptyReport(self._state)
	end
	local startedAt = os.clock()
	self._state = KernelState.Starting
	self._registry:Lock()

	local report = emptyReport(KernelState.Starting)
	self._report = report

	-- Profile entries that name no registered module are probably typos.
	if self.Config then
		for _, listed in self.Config:GetListedModules() do
			if not self._registry:Has(listed) then
				table.insert(report.UnknownProfileModules, listed)
				self._log:Warn("GameProfile lists module '%s' but no such module is registered", listed)
			end
		end
		for _, definition in self._registry:GetAll() do
			if not self.Config:IsModuleListed(definition.Name) then
				self._log:Info(
					"Module '%s' is not listed in the GameProfile; %s by default",
					definition.Name,
					if definition.EnabledByDefault == true then "enabled" else "disabled"
				)
			end
		end
	end

	local resolution = DependencyResolver.Resolve(self._registry:GetAll() :: any, function(name)
		return self._isEnabled(self._records[name].Definition)
	end)
	self._order = resolution.Order
	report.Order = table.clone(resolution.Order)

	for _, name in resolution.Disabled do
		setModuleState(self, name, ModuleState.Disabled, "disabled by configuration")
		table.insert(report.Disabled, name)
	end
	for name, reason in resolution.Skipped do
		setModuleState(self, name, ModuleState.Skipped, reason)
		report.Skipped[name] = reason
		self._log:Warn("Skipped %s: %s", name, reason)
		if string.find(reason, "missing module", 1, true) then
			table.insert(report.Errors, string.format("%s %s", name, reason))
		end
	end
	for _, cycle in resolution.Cycles do
		local message = "Circular dependency: " .. table.concat(cycle, " -> ")
		table.insert(report.Errors, message)
		self._log:Error(message)
	end

	local aborted = false
	local initialized: { [string]: boolean } = {}

	local function fail(name: string, phase: string, err: string)
		local message = string.format("%s.%s failed: %s", name, phase, err)
		report.Failed[name] = message
		table.insert(report.Errors, message)
		self._log:Error(message)
		setModuleState(self, name, ModuleState.Failed, message)
		if self._policy == FailurePolicy.Abort then
			aborted = true
		end
	end

	-- Init phase
	for _, name in self._order do
		if aborted then
			break
		end
		local record = self._records[name]
		if record.State ~= ModuleState.Registered then
			continue -- skipped because a dependency failed earlier
		end
		local definition = record.Definition

		if definition.SettingsSchema and self.Config then
			local ok, errors = Schema.Validate(
				definition.SettingsSchema,
				self.Config:GetModuleSettings(name),
				"ModuleSettings." .. name
			)
			if not ok then
				fail(name, "Settings", table.concat(errors, "; "))
				if not aborted then
					skipDependents(self, name, report, initialized)
				end
				continue
			end
		end

		local trove = Trove.new()
		record.Trove = trove
		record.Context = buildContext(self, definition, trove)

		setModuleState(self, name, ModuleState.Initializing)
		local init = definition.Init
		local ok, err = true, nil
		if init then
			ok, err = invoke(self, name, "Init", init, definition, record.Context)
		end
		if ok then
			initialized[name] = true
			setModuleState(self, name, ModuleState.Initialized)
		else
			fail(name, "Init", err :: string)
			for _, cleanupError in cleanup(self, name, false) do
				table.insert(report.Errors, cleanupError)
			end
			if not aborted then
				skipDependents(self, name, report, initialized)
			end
		end
	end

	-- Start phase
	if not aborted then
		for _, name in self._order do
			if aborted then
				break
			end
			local record = self._records[name]
			if record.State ~= ModuleState.Initialized then
				continue
			end
			local definition = record.Definition
			setModuleState(self, name, ModuleState.Starting)
			local start = definition.Start
			local ok, err = true, nil
			if start then
				ok, err = invoke(self, name, "Start", start, definition, record.Context)
			end
			if ok then
				setModuleState(self, name, ModuleState.Started)
				table.insert(report.Started, name)
			else
				fail(name, "Start", err :: string)
				for _, cleanupError in cleanup(self, name, true) do
					table.insert(report.Errors, cleanupError)
				end
				if not aborted then
					skipDependents(self, name, report, initialized)
				end
			end
		end
	end

	if aborted then
		self._log:Error("FailurePolicy is Abort: tearing down all modules")
		teardown(self, report)
		report.Started = {}
		self._state = KernelState.Failed
	else
		self._state = KernelState.Running
	end

	report.State = self._state
	report.Success = not aborted and #report.Errors == 0
	report.DurationMs = (os.clock() - startedAt) * 1000

	self._log:Info(
		"Kernel %s: %d started, %d disabled, %d skipped, %d failed (%.2f ms)",
		self._state,
		#report.Started,
		#report.Disabled,
		countKeys(report.Skipped),
		countKeys(report.Failed),
		report.DurationMs
	)
	self.Events:Publish(KernelEvents.Started, report)
	return report
end

-- Stop ----------------------------------------------------------------------

--[[
	Calls Stop on started modules, then Destroy on every initialized module,
	both in reverse dependency order, and cleans every module Trove.
	Returns the list of errors raised during shutdown. Safe to call twice.
]]
function Kernel.Stop(self: Kernel): { string }
	if self._state == KernelState.Stopped or self._state == KernelState.Stopping then
		return {}
	end
	if self._state == KernelState.Starting then
		error("Kernel:Stop called while the Kernel is starting", 2)
	end
	local errors = {}
	if self._state == KernelState.Idle then
		self._state = KernelState.Stopped
		return errors
	end
	self._state = KernelState.Stopping

	for index = #self._order, 1, -1 do
		local name = self._order[index]
		local record = self._records[name]
		if record.State == ModuleState.Started then
			setModuleState(self, name, ModuleState.Stopping)
			local stop = record.Definition.Stop
			if stop then
				local ok, err = invoke(self, name, "Stop", stop, record.Definition)
				if not ok then
					local message = string.format("%s.Stop failed: %s", name, tostring(err))
					table.insert(errors, message)
					self._log:Error(message)
				end
			end
			setModuleState(self, name, ModuleState.Stopped)
		end
	end

	for index = #self._order, 1, -1 do
		local name = self._order[index]
		local record = self._records[name]
		if record.State == ModuleState.Stopped or record.State == ModuleState.Initialized then
			for _, err in cleanup(self, name, true) do
				table.insert(errors, err)
				self._log:Error(err)
			end
			setModuleState(self, name, ModuleState.Destroyed)
		end
	end

	self._state = KernelState.Stopped
	self._log:Info("Kernel stopped (%d shutdown errors)", #errors)
	self.Events:Publish(KernelEvents.Stopped, errors)
	if self._ownsState then
		self.State:Destroy()
	end
	if self._ownsEvents then
		self.Events:Destroy()
	end
	return errors
end

return Kernel
