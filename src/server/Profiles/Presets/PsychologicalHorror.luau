--!strict
--[[
	Preset: Psychological Horror (single player)
	No combat and no monster that can kill. Fear and Sanity carry the game:
	whispers, flickering lights and power cuts wear the player down, and a
	"Watcher" appears, stares and vanishes (AdvancedAI Wanderer). A story is
	told through dialogue, notes and cutscenes.

	Map needs (MapIntegration.md):
	  - HK_PlayerSpawn, HK_EntitySpawn (HK_EntityType = "Watcher"), HK_PathNode
	  - HK_Light objects (lights that flicker / go out)
	  - an NPC part: HK_Interactable (HK_Action = "Talk", HK_Dialogue = "Mother")
	  - note pickups: HK_Interactable (HK_Action = "PickupItem") + HK_ItemSpawn (HK_ItemId = "Note")
	  - camera points HK_CameraPoint with HK_Id = "Hall" and "Door"
	  - ServerStorage.HorrorKitEntities.WatcherModel
	Game code reacts to Sanity.Depleted (ending, blackout, ...), plays the
	"Intro" cutscene when it wants (Cutscene:Play("Intro")) and completes the
	last objective when the door opens (Objectives:Complete("OpenDoor")).

	Asset ids "rbxassetid://0" are placeholders: replace them with your own.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CoreTypes = require(ReplicatedStorage.HorrorKit.Types.CoreTypes)

local profile: CoreTypes.GameProfile = {
	Name = "Psychological Horror",
	Version = "1.0.0",
	FrameworkVersion = "^1.0.0",
	GameMode = "SinglePlayer",
	FailurePolicy = "Isolate",

	Modules = {
		Spawn = true,
		Interaction = true,
		Inventory = true,
		Objectives = true,
		Flashlight = true,
		Entities = true,
		AI = true,
		AdvancedAI = true,
		Fear = true,
		Sanity = true,
		Jumpscare = true,
		Audio = true,
		Atmosphere = true,
		EventDirector = true,
		DynamicEvents = true,
		Dialogue = true,
		Cutscene = true,
	},

	ModuleSettings = {
		SessionManager = { AutoStart = "OnMinPlayers", MinPlayers = 1 },
		Inventory = {
			Slots = 4,
			Items = {
				Note = { Name = "Diary page", MaxStack = 10 },
				Photo = { Name = "Old photo", MaxStack = 1 },
			},
		},
		Objectives = {
			EndSessionOnComplete = true,
			List = {
				{ Id = "TalkToMother", Text = "Talk to mother", Event = "Dialogue.Event", Match = "MotherDone" },
				{
					Id = "ReadDiary",
					Text = "Find the diary pages",
					Required = 5,
					Event = "Inventory.ItemAdded",
					Match = "Note",
				},
				{ Id = "OpenDoor", Text = "Open the locked door", Requires = { "TalkToMother", "ReadDiary" } },
			} :: { any },
		},
		Fear = { DecayPerSecond = 3, DecayDelay = 4 },
		Sanity = { BaseDrainPerSecond = 0.05, FearDrainPerSecond = 1.5, RegenPerSecond = 0.2 },
		Flashlight = { DrainPerSecond = 1 },
		Entities = {
			Types = {
				Watcher = {
					Template = "WatcherModel",
					MaxCount = 1,
					Behavior = "Wanderer",
					WalkSpeed = 5,
					DetectionRange = 45,
					StareTime = 4,
					StareFear = 10,
					VanishAfterStare = true,
				},
			},
		},
		AI = { FearOnSpotted = 0 },
		AdvancedAI = { AgentRadius = 2, AgentHeight = 6 },
		Jumpscare = {
			MinInterval = 120,
			Definitions = {
				MirrorFace = { Image = "rbxassetid://0", Sound = "rbxassetid://0", Duration = 0.8, FearAmount = 40 },
			},
		},
		Audio = {
			Sounds = {
				Drone = { SoundId = "rbxassetid://0", Volume = 0.3, Looped = true },
				Whisper = { SoundId = "rbxassetid://0", Volume = 0.8 },
				Knock = { SoundId = "rbxassetid://0", Volume = 1, RollOffMaxDistance = 60 },
			},
		},
		Atmosphere = {
			DefaultPreset = "Dim",
			Presets = {
				Dim = { ClockTime = 20, Brightness = 0.6, FogEnd = 180, FogColor = { 30, 30, 40 } },
				Dark = { ClockTime = 0, Brightness = 0, FogEnd = 50, Ambient = { 3, 3, 6 } },
			},
		},
		EventDirector = {
			Interval = 25,
			Events = {
				Whisper = { Weight = 3, Cooldown = 45 },
				LightsFlicker = { Weight = 3, Cooldown = 30 },
				Knock = { Weight = 2, Cooldown = 60, MinTension = 15 },
				PowerOutage = { Weight = 1, Cooldown = 240, MinTension = 50 },
				WatcherAppears = { Weight = 1, Cooldown = 120, MinTension = 25 },
			},
		},
		DynamicEvents = {
			Events = {
				Whisper = { Sound = "Whisper", SanityLoss = 6 },
				LightsFlicker = { Duration = 4, Interval = 0.2 },
				Knock = { Kind = "DistantSound", Sound = "Knock", MinDistance = 15, MaxDistance = 40 },
				PowerOutage = { Duration = 20, Preset = "Dark" },
				WatcherAppears = { Kind = "Ambush", EntityType = "Watcher", MaxDistance = 80, Lifetime = 25 },
			},
		},
		Dialogue = {
			Dialogues = {
				Mother = {
					Start = "greet",
					Nodes = {
						greet = {
							Speaker = "Mother",
							Text = "You're home late. Did you lock the door?",
							Choices = {
								{ Text = "Yes.", Next = "lie" },
								{ Text = "Which door?", Next = "door" },
							},
						},
						lie = {
							Speaker = "Mother",
							Text = "Then who keeps knocking?",
							Actions = { "Event:MotherDone" },
						},
						door = {
							Speaker = "Mother",
							Text = "The one we never open. Your father's diary says why.",
							Actions = { "SetFlag:KnowsDoor", "Event:MotherDone" },
						},
					},
				},
			},
		},
		Cutscene = {
			Cutscenes = {
				Intro = {
					Length = 9,
					Skippable = true,
					FreezePlayers = true,
					Steps = {
						{ At = 0, Camera = "Hall" },
						{ At = 0.5, Subtitle = "Nobody has lived here since the funeral.", Duration = 3.5 },
						{ At = 4, Camera = "Door", Tween = 4 },
						{ At = 8.5, Event = "IntroDone" },
					} :: { any },
				},
			},
		},
	},

	Settings = { MaxPlayers = 1, Difficulty = "Normal", EnableJumpscares = true },
	Gameplay = {},
	Horror = {},
	Multiplayer = {},
	Logging = { Level = "Info" },
	Public = { Genre = "Psychological" },
}

return profile
