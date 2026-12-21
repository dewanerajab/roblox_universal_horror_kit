--!strict
--[[
	DefaultProfile
	A minimal, valid GameProfile used when no other profile is selected.
	It enables no gameplay modules: the framework boots, publishes its runtime
	state, and waits for modules to be added.

	Copy this file to start your own profile, then point ActiveProfile at it.
	Field reference: docs/GameProfile.md
]]

return {
	Name = "HorrorKit Default",
	Version = "0.1.0",
	FrameworkVersion = "^0.3.0",

	GameMode = "SinglePlayer",
	FailurePolicy = "Isolate",

	-- Module name -> enabled. Modules not listed here are disabled unless the
	-- module sets EnabledByDefault = true.
	Modules = {},

	-- Per-module settings, read by a module through context.Settings.
	ModuleSettings = {},

	Settings = {
		MaxPlayers = 1,
		Difficulty = "Normal",
		EnableJumpscares = true,
	},

	Gameplay = {},
	Horror = {},
	Multiplayer = {},

	Logging = {
		Level = "Info",
	},

	-- Only values listed here are sent to clients (plus Name, Version,
	-- GameMode, MaxPlayers and Difficulty).
	Public = {},
}
