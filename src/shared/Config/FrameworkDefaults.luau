--!strict
--[[
	FrameworkDefaults
	Default values merged under every GameProfile before validation, so a
	profile only needs to state what it changes. Contains no secrets and no
	game-specific values.
]]

local Constants = require(script.Parent.Parent.Constants.Constants)

return {
	FrameworkVersion = "^" .. Constants.FRAMEWORK_VERSION,
	GameMode = Constants.GameMode.SinglePlayer,
	FailurePolicy = Constants.FailurePolicy.Isolate,
	Modules = {},
	ModuleSettings = {},
	Settings = {
		MaxPlayers = 1,
		Difficulty = Constants.Difficulty.Normal,
	},
	Gameplay = {},
	Horror = {},
	Multiplayer = {},
	Logging = {
		Level = "Info",
	},
	Public = {},
}
