--!strict
--[[
	Preset: Escape Horror (1-4 players)
	Find three fuses, crack the safe and unlock the exit gate while a Stalker
	patrols the building. Hide in lockers, sprint when chased, keep the
	flashlight charged. The session ends when every objective is done.

	Map needs (MapIntegration.md):
	  - HK_PlayerSpawn, HK_EntitySpawn (HK_EntityType = "Stalker"), HK_PathNode
	  - 3 fuse pickups: HK_Interactable (HK_Action = "PickupItem") + HK_ItemSpawn (HK_ItemId = "Fuse")
	  - gate key pickup (HK_ItemId = "GateKey"), usually placed behind the safe by the game
	  - exit gate: HK_Interactable (HK_Action = "PuzzleItem") + HK_Puzzle (HK_PuzzleId = "ExitGate")
	  - lockers: HK_HidingSpot + HK_Interactable (HK_Action = "Hide")
	  - checkpoints: HK_Checkpoint (HK_Id, HK_Order) along the route
	  - ServerStorage.HorrorKitEntities.StalkerModel
	The keypad UI for the safe sends Puzzle.Submit("Safe", code).

	Asset ids "rbxassetid://0" are placeholders: replace them with your own.
	To use it: Profiles/ActiveProfile.luau --> require(script.Parent.Presets.EscapeHorror)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CoreTypes = require(ReplicatedStorage.HorrorKit.Types.CoreTypes)

local profile: CoreTypes.GameProfile = {
	Name = "Escape Horror",
	Version = "1.0.0",
	FrameworkVersion = "^1.0.0",
	GameMode = "Cooperative",
	FailurePolicy = "Isolate",

	Modules = {
		Spawn = true,
		Interaction = true,
		Inventory = true,
		Objectives = true,
		Puzzle = true,
		Stealth = true,
		Stamina = true,
		Flashlight = true,
		Combat = true,
		Entities = true,
		AI = true,
		Fear = true,
		Jumpscare = true,
		Audio = true,
		Atmosphere = true,
		EventDirector = true,
		DynamicEvents = true,
		Checkpoint = true,
	},

	ModuleSettings = {
		SessionManager = { AutoStart = "OnMinPlayers", MinPlayers = 1 },
		Inventory = {
			Slots = 6,
			Items = {
				Fuse = { Name = "Fuse", MaxStack = 3 },
				GateKey = { Name = "Gate key", MaxStack = 1 },
			},
		},
		Objectives = {
			EndSessionOnComplete = true,
			List = {
				{
					Id = "FindFuses",
					Text = "Find 3 fuses",
					Required = 3,
					Event = "Inventory.ItemAdded",
					Match = "Fuse",
				},
				{ Id = "OpenSafe", Text = "Open the office safe", Event = "Puzzle.Solved", Match = "Safe" },
				{ Id = "UnlockGate", Text = "Unlock the exit gate", Event = "Puzzle.Solved", Match = "ExitGate" },
			} :: { any },
		},
		Puzzle = {
			Puzzles = {
				Safe = { Type = "Code", Code = "0451", MaxAttempts = 3, LockoutTime = 20 },
				ExitGate = { Type = "Item", Item = "GateKey", ConsumeItem = true },
			},
		},
		Checkpoint = { Mode = "Player" },
		Stealth = { MaxHideDistance = 8, RevealDistance = 12 },
		Stamina = { SprintSpeed = 24, DrainPerSecond = 18 },
		Flashlight = { DrainPerSecond = 0.5 },
		Combat = { DefaultEntityDamage = 35 },
		Entities = {
			Types = {
				Stalker = {
					Template = "StalkerModel",
					MaxCount = 1,
					Behavior = "Stalker",
					Damage = 35,
					DetectionRange = 55,
					WalkSpeed = 9,
					ChaseSpeed = 19,
				},
			},
		},
		AI = { FearOnSpotted = 20 },
		Jumpscare = {
			MinInterval = 45,
			Definitions = {
				LockerFace = { Image = "rbxassetid://0", Sound = "rbxassetid://0", Duration = 1, FearAmount = 35 },
			},
		},
		Audio = {
			Sounds = {
				Ambience = { SoundId = "rbxassetid://0", Volume = 0.4, Looped = true },
				Bang = { SoundId = "rbxassetid://0", Volume = 1, RollOffMaxDistance = 90 },
			},
		},
		Atmosphere = {
			DefaultPreset = "Night",
			Presets = {
				Night = { ClockTime = 0, Brightness = 0.5, FogEnd = 250, Ambient = { 25, 25, 35 } },
				Blackout = { ClockTime = 0, Brightness = 0, FogEnd = 80, Ambient = { 5, 5, 10 } },
			},
		},
		EventDirector = {
			Interval = 30,
			Events = {
				LightsFlicker = { Weight = 3, Cooldown = 40 },
				DistantSound = { Weight = 2, Cooldown = 60, MinTension = 10 },
				PowerOutage = { Weight = 1, Cooldown = 180, MinTension = 40 },
			},
		},
		DynamicEvents = {
			Events = {
				LightsFlicker = { Duration = 3, Interval = 0.15 },
				DistantSound = { Sound = "Bang", MinDistance = 30, MaxDistance = 70 },
				PowerOutage = { Duration = 15, Preset = "Blackout" },
			},
		},
	},

	Settings = { MaxPlayers = 4, Difficulty = "Normal", EnableJumpscares = true },
	Gameplay = {},
	Horror = {},
	Multiplayer = {},
	Logging = { Level = "Info" },
	Public = { Genre = "Escape" },
}

return profile
