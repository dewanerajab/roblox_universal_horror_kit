--!strict
--[[
	LobbyProfile: HorrorKit profile of a lobby server. No horror modules on
	purpose; the lobby is the place where players still know who is who.
]]

return {
	Name = "YANG MEMANGGIL Lobby",
	Version = "0.1.0",
	FrameworkVersion = "^1.1.1",
	GameMode = "Cooperative",
	FailurePolicy = "Isolate",

	Modules = {
		Interaction = true,
		Spawn = true,
		Rooms = true,
		PlaceTravel = true,
		Lobby = true,
	},

	ModuleSettings = {
		Spawn = { Strategy = "RoundRobin", DefaultGroup = "Lobby" },
		Rooms = {
			Count = 6,
			MaxPlayers = 6,
			Countdown = 5,
			Choices = { "Chapter1" }, -- released chapters, in order
		},
	},

	Settings = {
		MaxPlayers = 24,
		Difficulty = "Normal",
		EnableJumpscares = false,
	},

	Logging = { Level = "Info" },
}
