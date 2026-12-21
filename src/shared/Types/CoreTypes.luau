--!strict
--[[
	CoreTypes
	Public type contracts shared by the Kernel and every module.
	See docs/ModuleDevelopment.md for the full module contract.
]]

local ConfigManager = require(script.Parent.Parent.Core.ConfigManager)
local EventManager = require(script.Parent.Parent.Core.EventManager)
local Logger = require(script.Parent.Parent.Core.Logger)
local Schema = require(script.Parent.Parent.Utilities.Schema)
local StateManager = require(script.Parent.Parent.Core.StateManager)
local Trove = require(script.Parent.Parent.Utilities.Trove)

--[[
	A GameProfile as written in server/Profiles (see docs/GameProfile.md).
	The schema in shared/Config/GameProfileSchema.luau is what validates it;
	this type only helps editors. Module settings stay untyped (each module
	validates its own entry).
]]
export type GameProfile = {
	Name: string,
	Version: string,
	FrameworkVersion: string?,
	GameMode: string?,
	FailurePolicy: string?,
	Modules: { [string]: boolean }?,
	ModuleSettings: { [string]: any }?,
	Settings: { [string]: any }?,
	Gameplay: { [string]: any }?,
	Horror: { [string]: any }?,
	Multiplayer: { [string]: any }?,
	Logging: { Level: string? }?,
	Public: { [string]: any }?, -- string, number or boolean values (checked by the schema)
	Phases: any?,
}

--[[
	What the Kernel passes to a module's Init and Start.
	  Config    - read-only framework configuration
	  Settings  - this module's ModuleSettings entry (frozen, may be empty)
	  Events    - in-process event bus
	  State     - shared state store and game phase
	  Logger    - logger scoped to this module's name
	  Trove     - cleaned automatically after Destroy
	  GetModule - returns a declared dependency (errors for undeclared names)
	  Environment - "Server", "Client" or "Test"
]]
export type ModuleContext = {
	Name: string,
	Environment: string,
	Config: ConfigManager.ConfigManager?,
	Settings: { [string]: any },
	Events: EventManager.EventManager,
	State: StateManager.StateManager,
	Logger: Logger.Logger,
	Trove: Trove.Trove,
	GetModule: (name: string) -> any,
	HasModule: (name: string) -> boolean,
}

--[[
	A module is a table returned by a ModuleScript. Only Name is required.
	Lifecycle functions are called with the module table as self:
		Init(self, context)   set up state, connect events; no cross-module calls
		Start(self, context)  begin behaviour; dependencies are already started
		Stop(self)            stop behaviour (reverse order)
		Destroy(self)         release everything (reverse order)
]]
export type ModuleDefinition = {
	Name: string,
	Dependencies: { string }?,
	OptionalDependencies: { string }?,
	EnabledByDefault: boolean?,
	SettingsSchema: Schema.SchemaNode?,
	Init: ((self: any, context: ModuleContext) -> ())?,
	Start: ((self: any, context: ModuleContext) -> ())?,
	Stop: ((self: any) -> ())?,
	Destroy: ((self: any) -> ())?,
	[string]: any,
}

export type ModuleStatus = {
	Name: string,
	State: string,
	Reason: string?,
}

export type KernelReport = {
	Success: boolean,
	State: string,
	Order: { string },
	Started: { string },
	Disabled: { string },
	Skipped: { [string]: string },
	Failed: { [string]: string },
	UnknownProfileModules: { string },
	Errors: { string },
	DurationMs: number,
}

return nil
