--!strict
--[[
	Preset: Asymmetric Multiplayer Horror (1 monster vs up to 4 survivors, rounds)
	One player is chosen as the Monster each round and plays a stronger rig.
	Survivors repair three generators (sequence puzzles that teammates can
	share) while the Monster hunts them. Survivors are downed instead of
	killed and can revive each other; dead survivors spectate their team.

	Round flow (Rounds): Waiting (everyone Ready, at least 2 players) -->
	Intermission (roles drawn) --> Playing.
	  - Survivors win when all generators are repaired.
	  - Monster wins when no survivor is left standing.
	  - Time up: Survivors win (they held out).

	Map needs (MapIntegration.md):
	  - HK_PlayerSpawn (HK_Group "Survivors" / "Monsters"; see Spawn:SetPlayerGroup)
	  - generator panels: HK_Interactable (HK_Action = "PuzzleStep") + HK_Puzzle
	    (HK_PuzzleId = "Gen1" / "Gen2" / "Gen3", HK_Step = "Red" / "Blue" / ...)
	  - ServerStorage.HorrorKitCharacters.MonsterRig (Humanoid + HumanoidRootPart)
	Clients: MultiplayerController (Ready, Revive, MonsterAttack), SpectatorController.

	Asset ids "rbxassetid://0" are placeholders: replace them with your own.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CoreTypes = require(ReplicatedStorage.HorrorKit.Types.CoreTypes)

local profile: CoreTypes.GameProfile = {
	Name = "Asymmetric Horror",
	Version = "1.0.0",
	FrameworkVersion = "^0.7.0",
	GameMode = "Asymmetric",
	FailurePolicy = "Isolate",

	Modules = {
		Spawn = true,
		Interaction = true,
		Objectives = true,
		Puzzle = true,
		Stamina = true,
		Flashlight = true,
		Combat = true,
		Roles = true,
		PlayerSync = true,
		Rounds = true,
		Coop = true,
		Asymmetric = true,
		Spectator = true,
		Fear = true,
		Audio = true,
		Atmosphere = true,
	},

	ModuleSettings = {
		SessionManager = { AutoStart = "Manual" },
		PlayerSync = {
			Keys = { Ready = { Type = "boolean", ClientWritable = true, Default = false } },
		},
		Roles = {
			DefaultRole = "Survivor",
			Roles = {
				Survivor = { Team = "Survivors" },
				Monster = { Team = "Monsters", Min = 1, Max = 1 },
			},
			AssignOnRoundStart = true,
			ResetOnRoundEnd = true,
		},
		Rounds = {
			MinPlayers = 2,
			RequireReady = true,
			IntermissionTime = 15,
			RoundTime = 480,
			ResultsTime = 10,
			SurvivorTeam = "Survivors",
			NoSurvivorsWinner = "Monsters",
			ObjectivesWinner = "Survivors",
			TimeUpWinner = "Survivors",
		},
		Objectives = {
			List = {
				{ Id = "Generators", Text = "Repair 3 generators", Required = 3, Event = "Puzzle.Solved" },
			} :: { any },
		},
		Puzzle = {
			Puzzles = {
				Gen1 = { Type = "Sequence", Sequence = { "Red", "Blue", "Green" } },
				Gen2 = { Type = "Sequence", Sequence = { "Blue", "Blue", "Red", "Green" } },
				Gen3 = { Type = "Sequence", Sequence = { "Green", "Red", "Green", "Blue", "Red" } },
			},
		},
		Asymmetric = {
			Roles = {
				Monster = {
					WalkSpeed = 19,
					MaxHealth = 1000,
					Damage = 50,
					AttackRange = 7,
					AttackCooldown = 1.8,
					CharacterTemplate = "MonsterRig",
				},
			},
		},
		Coop = { BleedOutTime = 40, ReviveTime = 5, MaxDowns = 2 },
		Stamina = { SprintSpeed = 22, DrainPerSecond = 20 },
		Flashlight = { DrainPerSecond = 0.6 },
		Spectator = { AllowEnemyTargets = false },
		Audio = {
			Sounds = {
				Heartbeat = { SoundId = "rbxassetid://0", Volume = 0.7, Looped = true },
			},
		},
		Atmosphere = {
			DefaultPreset = "Night",
			Presets = {
				Night = { ClockTime = 23, Brightness = 0.4, FogEnd = 220, Ambient = { 20, 20, 30 } },
			},
		},
	},

	Settings = { MaxPlayers = 5, Difficulty = "Normal", EnableJumpscares = false },
	Gameplay = {},
	Horror = {},
	Multiplayer = { FriendlyFire = false },
	Logging = { Level = "Info" },
	Public = { Genre = "Asymmetric", MonsterCount = 1 },
}

return profile
