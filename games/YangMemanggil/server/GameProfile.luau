--!strict
--[[
	GameProfile of YANG MEMANGGIL, first playtest (Area 2 only).
	Every number is provisional until playtested; see README.md.
]]

local Area2 = require(script.Parent.Area2)

return {
	Name = "YANG MEMANGGIL",
	Version = "0.1.0",
	FrameworkVersion = "^1.1.1",
	GameMode = "Cooperative",
	FailurePolicy = "Isolate",

	-- AI, Combat, Fear, Sanity and Jumpscare stay off on purpose.
	Modules = {
		Interaction = true,
		Spawn = true,
		Objectives = true,
		Journal = true,
		Proximity = true,
		Radio = true,
		Encounters = true,
		Mimic = true,
		Chapter1 = true,
	},

	ModuleSettings = {
		Proximity = {
			SeparationDistance = 40,
			PairDistance = 30,
			SeparationTime = 20,
			HistoryTime = 300,
		},
		Radio = {
			NameMode = "DisplayName", -- "Callsign" shows "Regu 2" instead of names
		},
		Encounters = {
			MaxPerPlayer = 2,
			TeamGap = 240,
			StartDelay = 120,
			Limits = {
				-- The figure waits for a first DelayedMessage, then is preferred
				-- so that a session really has its 1 or 2.
				DelayedMessage = { Weight = 1 },
				FamiliarStranger = { Weight = 3, MaxPerPlayer = 1, MaxPerTeam = 2 },
				Glimpse = { MaxPerPlayer = 4, PlayerGap = 300, GapJitter = 180 },
			},
		},
		Mimic = { MinDistance = 15, MaxDistance = 25, Duration = 12 },
		Journal = { Entries = Area2.Entries },
		Objectives = {
			List = {
				{
					Id = "ChalkRows",
					Text = "Catat angka kapur di enam deret rumah",
					Required = #Area2.Rows,
					Event = "Journal.EntryAdded",
					Match = "Chalk",
				},
			},
		},
	},

	Settings = {
		MaxPlayers = 6,
		Difficulty = "Normal",
		EnableJumpscares = false,
	},

	Logging = { Level = "Info" },
}
