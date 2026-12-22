--!strict
--[[
	Preset: Survival Horror (1-2 players)
	Scarce resources and monsters that can be fought. Players pick up
	weapons and ammo, sprint with limited stamina, manage flashlight battery,
	and gain XP that is kept between sessions. Hunters roam the map with
	pathfinding and prefer the most frightened player; ambushes come as the
	tension rises.

	Map needs (MapIntegration.md):
	  - HK_PlayerSpawn, HK_EntitySpawn (HK_EntityType = "Crawler" / "Brute"), HK_PathNode
	  - pickups: HK_Interactable (HK_Action = "PickupItem") + HK_ItemSpawn with
	    HK_ItemId = "Pipe" / "Shells" / "Shotgun" / "Medkit" / "Battery" (HK_Chance for scarcity)
	  - hiding spots: HK_HidingSpot + HK_Interactable (HK_Action = "Hide")
	  - safe rooms: HK_Checkpoint (HK_Id, HK_Order) — the team respawns at the furthest one reached
	  - held weapon models in ServerStorage.HorrorKitTools (PipeTool, ShotgunTool); weapons
	    only work while equipped (your UI sends the Equipment.Equip remote)
	  - ServerStorage.HorrorKitEntities.CrawlerModel and BruteModel
	Game code registers what Medkit and Battery do, e.g.
	  inventory:RegisterUse("Medkit", function(player) combat:Heal(player, 50) end)
	  inventory:RegisterUse("Battery", function(player) flashlight:Recharge(player, 50) end)
	Progression uses Storage = "Memory" so it works in Play Solo; switch to
	"DataStore" (with Studio API access) to keep XP between servers.

	Asset ids "rbxassetid://0" are placeholders: replace them with your own.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CoreTypes = require(ReplicatedStorage.HorrorKit.Types.CoreTypes)

local profile: CoreTypes.GameProfile = {
	Name = "Survival Horror",
	Version = "1.0.0",
	FrameworkVersion = "^1.0.0",
	GameMode = "Cooperative",
	FailurePolicy = "Isolate",

	Modules = {
		Spawn = true,
		Interaction = true,
		Inventory = true,
		Objectives = true,
		Combat = true,
		Stamina = true,
		Flashlight = true,
		Stealth = true,
		Progression = true,
		Entities = true,
		AI = true,
		AdvancedAI = true,
		Fear = true,
		Jumpscare = true,
		Audio = true,
		Atmosphere = true,
		EventDirector = true,
		DynamicEvents = true,
		Equipment = true,
		Checkpoint = true,
	},

	ModuleSettings = {
		SessionManager = { AutoStart = "OnMinPlayers", MinPlayers = 1 },
		Inventory = {
			Slots = 8,
			Items = {
				Pipe = { Name = "Lead pipe", MaxStack = 1 },
				Shotgun = { Name = "Shotgun", MaxStack = 1 },
				Shells = { Name = "Shotgun shells", MaxStack = 12 },
				Medkit = { Name = "Medkit", MaxStack = 3, Usable = true },
				Battery = { Name = "Battery", MaxStack = 4, Usable = true },
			},
			StartingItems = { Battery = 1 },
		},
		Equipment = {
			Slots = { "Hand" },
			Items = {
				Pipe = { Slot = "Hand", Tool = "PipeTool", Weapons = { "Pipe" } },
				Shotgun = { Slot = "Hand", Tool = "ShotgunTool", Weapons = { "Shotgun" } },
			},
		},
		Checkpoint = { Mode = "Shared", OnlyForward = true },
		Combat = {
			InvulnerabilityTime = 0.8,
			Weapons = {
				Pipe = { Damage = 20, Range = 7, Cooldown = 0.9, Item = "Pipe" },
				Shotgun = { Damage = 60, Range = 30, Cooldown = 1.2, Item = "Shells", ConsumeItem = true },
			},
		},
		Objectives = {
			EndSessionOnComplete = true,
			List = {
				{ Id = "Clear", Text = "Kill 10 creatures", Required = 10, Event = "Combat.EntityKilled" },
				{
					Id = "Supplies",
					Text = "Find a medkit",
					Event = "Inventory.ItemAdded",
					Match = "Medkit",
					Optional = true,
				},
			} :: { any },
		},
		Stamina = { SprintSpeed = 23, DrainPerSecond = 22, RegenPerSecond = 12 },
		Flashlight = { DrainPerSecond = 1.5 },
		Stealth = { RevealDistance = 18 },
		Progression = {
			Storage = "Memory",
			XPBase = 100,
			XPGrowth = 1.4,
			MaxLevel = 30,
			Unlocks = { { Level = 3, Id = "ExtraSlot" }, { Level = 6, Id = "ShotgunStart" } },
		},
		Entities = {
			Types = {
				Crawler = {
					Template = "CrawlerModel",
					MaxCount = 6,
					Behavior = "Hunter",
					Health = 40,
					Damage = 15,
					WalkSpeed = 10,
					ChaseSpeed = 18,
					DetectionRange = 60,
				},
				Brute = {
					Template = "BruteModel",
					MaxCount = 1,
					Behavior = "Hunter",
					Health = 300,
					Damage = 45,
					WalkSpeed = 7,
					ChaseSpeed = 14,
					AttackRange = 7,
					FearWeight = 1,
				},
			},
		},
		AI = { FearOnSpotted = 10 },
		AdvancedAI = { AgentRadius = 2.5, AgentHeight = 6, RecomputeDistance = 8 },
		Jumpscare = {
			MinInterval = 60,
			Definitions = {
				CrawlerLunge = { Image = "rbxassetid://0", Sound = "rbxassetid://0", Duration = 0.7, FearAmount = 25 },
			},
		},
		Audio = {
			Sounds = {
				Wind = { SoundId = "rbxassetid://0", Volume = 0.35, Looped = true },
				Screech = { SoundId = "rbxassetid://0", Volume = 1, RollOffMaxDistance = 120 },
			},
		},
		Atmosphere = {
			DefaultPreset = "Overcast",
			Presets = {
				Overcast = { ClockTime = 17, Brightness = 1, FogEnd = 300, FogColor = { 60, 60, 65 } },
			},
		},
		EventDirector = {
			Interval = 40,
			Events = {
				DistantSound = { Weight = 3, Cooldown = 45 },
				Ambush = { Weight = 1, Cooldown = 120, MinTension = 30 },
			},
		},
		DynamicEvents = {
			Events = {
				DistantSound = { Sound = "Screech", MinDistance = 40, MaxDistance = 90 },
				Ambush = { EntityType = "Crawler", MaxDistance = 70, Lifetime = 60 },
			},
		},
	},

	Settings = { MaxPlayers = 2, Difficulty = "Hard", EnableJumpscares = true },
	Gameplay = {},
	Horror = {},
	Multiplayer = {},
	Logging = { Level = "Info" },
	Public = { Genre = "Survival" },
}

return profile
