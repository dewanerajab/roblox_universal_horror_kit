--!strict
--[[
	HorrorKit (shared entry point)
	require(ReplicatedStorage.HorrorKit) returns the public framework API.
	Everything here is safe on both server and client.
]]

local Constants = require(script.Constants.Constants)

return table.freeze({
	Version = Constants.FRAMEWORK_VERSION,
	Constants = Constants,

	Kernel = require(script.Core.Kernel),
	ModuleRegistry = require(script.Core.ModuleRegistry),
	ModuleLoader = require(script.Core.ModuleLoader),
	DependencyResolver = require(script.Core.DependencyResolver),
	ConfigManager = require(script.Core.ConfigManager),
	EventManager = require(script.Core.EventManager),
	StateManager = require(script.Core.StateManager),
	Logger = require(script.Core.Logger),

	Signal = require(script.Utilities.Signal),
	Trove = require(script.Utilities.Trove),
	Schema = require(script.Utilities.Schema),
	Semver = require(script.Utilities.Semver),
	StateMachine = require(script.Utilities.StateMachine),
	TableUtil = require(script.Utilities.TableUtil),
	Rng = require(script.Utilities.Rng),
})
