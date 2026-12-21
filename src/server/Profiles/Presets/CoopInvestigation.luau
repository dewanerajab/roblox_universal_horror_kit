--!strict
--[[
	Preset: Cooperative Investigation Horror (1-4 players, rounds)
	Each round is a new case: a hidden ghost kind leaves three types of
	evidence. The team searches with flashlights, collects evidence and makes
	one guess. The ghost hunts when the team's fear is high; downed players
	can be revived, dead players spectate until the round ends.

	Round flow (Rounds): Waiting (everyone Ready) --> Intermission --> Playing.
	  - Survivors win when every objective is done (3 evidence found + correct guess).
	  - Ghost wins when nobody is left standing.
	  - Time up: no winner. A wrong final guess (Evidence.Failed) does not end
	    the round by itself; add rounds:AddCondition in game code if you want that.

	Map needs (MapIntegration.md):
	  - HK_PlayerSpawn, HK_EntitySpawn (HK_EntityType = "Ghost"), HK_PathNode
	  - evidence spots: HK_Interactable (HK_Action = "Investigate") +
	    HK_EvidenceSpot (HK_Evidence = "EMF" / "ColdSpot" / "Writing" / "Orbs" / "Voices" / "Prints")
	  - HK_Light objects, ServerStorage.HorrorKitEntities.GhostModel
	Clients: EvidenceController (journal, Guess, RuleOut), MultiplayerController
	(Ready, Revive), SpectatorController.

	Asset ids "rbxassetid://0" are placeholders: replace them with your own.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CoreTypes = require(ReplicatedStorage.HorrorKit.Types.CoreTypes)

local profile: CoreTypes.GameProfile = {
	Name = "Cooperative Investigation",
	Version = "1.0.0",
	FrameworkVersion = "^0.7.0",
	GameMode = "RoundBased",
	FailurePolicy = "Isolate",

	Modules = {
		Spawn = true,
		Interaction = true,
		Objectives = true,
		Flashlight = true,
		Combat = true,
		Coop = true,
		Rounds = true,
		PlayerSync = true,
		Spectator = true,
		Evidence = true,
		Entities = true,
		AI = true,
		AdvancedAI = true,
		Fear = true,
		Sanity = true,
		Audio = true,
		Atmosphere = true,
		EventDirector = true,
		DynamicEvents = true,
	},

	ModuleSettings = {
		-- Rounds starts and ends the sessions.
		SessionManager = { AutoStart = "Manual" },
		PlayerSync = {
			Keys = { Ready = { Type = "boolean", ClientWritable = true, Default = false } },
		},
		Rounds = {
			MinPlayers = 1,
			RequireReady = true,
			IntermissionTime = 10,
			RoundTime = 900,
			ResultsTime = 10,
			SurvivorTeam = "Survivors",
			NoSurvivorsWinner = "Ghost",
			ObjectivesWinner = "Survivors",
		},
		Objectives = {
			List = {
				{ Id = "Evidence", Text = "Find 3 pieces of evidence", Required = 3, Event = "Evidence.Found" },
				{ Id = "Identify", Text = "Identify the ghost", Event = "Evidence.Solved" },
			} :: { any },
		},
		Evidence = {
			Types = { "EMF", "ColdSpot", "Writing", "Orbs", "Voices", "Prints" },
			Kinds = {
				Wraith = { "EMF", "ColdSpot", "Voices" },
				Poltergeist = { "Writing", "Orbs", "Voices" },
				Banshee = { "EMF", "Orbs", "Prints" },
				Revenant = { "ColdSpot", "Writing", "Prints" },
				Shade = { "EMF", "Writing", "Orbs" },
			},
			MaxGuesses = 1,
			ChooseOn = "Session",
		},
		Coop = { BleedOutTime = 25, ReviveTime = 4, MaxDowns = 2 },
		Combat = { DefaultEntityDamage = 50 },
		Flashlight = { DrainPerSecond = 0.8 },
		Fear = { DecayPerSecond = 2 },
		Sanity = { FearDrainPerSecond = 1, RegenPerSecond = 0 },
		Entities = {
			Types = {
				Ghost = {
					Template = "GhostModel",
					MaxCount = 1,
					Behavior = "Hunter",
					Damage = 50,
					WalkSpeed = 8,
					ChaseSpeed = 17,
					FearWeight = 1,
					SearchNodes = 4,
				},
			},
		},
		AI = { FearOnSpotted = 25 },
		AdvancedAI = { AgentHeight = 6 },
		Audio = {
			Sounds = {
				Whisper = { SoundId = "rbxassetid://0", Volume = 0.8 },
				Footsteps = { SoundId = "rbxassetid://0", Volume = 1, RollOffMaxDistance = 70 },
			},
		},
		Atmosphere = {
			DefaultPreset = "Night",
			Presets = {
				Night = { ClockTime = 1, Brightness = 0.3, FogEnd = 200, Ambient = { 15, 15, 25 } },
				Hunt = { ClockTime = 1, Brightness = 0, FogEnd = 70, FogColor = { 40, 0, 0 } },
			},
		},
		EventDirector = {
			Interval = 30,
			Events = {
				LightsFlicker = { Weight = 3, Cooldown = 30 },
				Footsteps = { Weight = 2, Cooldown = 45 },
				Whisper = { Weight = 2, Cooldown = 60, MinTension = 20 },
				Hunt = { Weight = 1, Cooldown = 150, MinTension = 45, Phases = { "InProgress" } },
			},
		},
		DynamicEvents = {
			Events = {
				LightsFlicker = { Duration = 3, Interval = 0.12 },
				Footsteps = { Kind = "DistantSound", Sound = "Footsteps", MinDistance = 15, MaxDistance = 40 },
				Whisper = { Sound = "Whisper", SanityLoss = 5 },
				Hunt = { Kind = "Ambush", EntityType = "Ghost", MaxDistance = 60, Lifetime = 40 },
			},
		},
	},

	Settings = { MaxPlayers = 4, Difficulty = "Normal", EnableJumpscares = true },
	Gameplay = {},
	Horror = {},
	Multiplayer = {},
	Logging = { Level = "Info" },
	Public = { Genre = "Investigation" },
}

return profile
