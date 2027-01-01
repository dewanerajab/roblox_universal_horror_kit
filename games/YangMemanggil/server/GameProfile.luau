--!strict
--[[
	GameProfile of YANG MEMANGGIL, first playtest (Area 2 only).
	Every number is provisional until playtested; see README.md.
]]

local Area2 = require(script.Parent.Area2)

-- A sound in the world that fades out completely at `reach` studs.
local function near(asset: string, volume: number, reach: number, speed: number?)
	return {
		SoundId = "rbxassetid://" .. asset,
		Volume = volume,
		PlaybackSpeed = speed,
		RollOffMode = "InverseTapered",
		RollOffMinDistance = reach / 8,
		RollOffMaxDistance = reach,
	}
end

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
		Audio = true,
		Unseen = true,
		Village = true,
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
		-- Roblox Creator Store sounds published by ProSoundEffects.
		Audio = {
			Sounds = {
				Forest = { SoundId = "rbxassetid://9112808840", Volume = 0.35, Looped = true },
				DoorCreak = near("9114135682", 0.8, 110),
				Creak1 = near("9125563505", 0.5, 45),
				Creak2 = near("9125563589", 0.5, 45),
				Creak3 = near("9125563842", 0.5, 45),
				Bell = near("9120917813", 1.5, 220, 0.8),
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
