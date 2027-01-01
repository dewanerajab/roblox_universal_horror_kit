--!strict
--[[
	Constants
	Framework-wide constant values. This is the single source of truth for the
	framework version, lifecycle state names, log levels and map tag names.
	Safe to replicate: contains no server secrets.
]]

local Constants = {}

Constants.FRAMEWORK_NAME = "HorrorKit"
Constants.FRAMEWORK_VERSION = "1.1.1"

-- Lifecycle states a module moves through inside the Kernel.
Constants.ModuleState = table.freeze({
	Registered = "Registered",
	Disabled = "Disabled", -- turned off by the GameProfile
	Skipped = "Skipped", -- not run because a dependency is missing, disabled or failed
	Initializing = "Initializing",
	Initialized = "Initialized",
	Starting = "Starting",
	Started = "Started",
	Stopping = "Stopping",
	Stopped = "Stopped",
	Destroyed = "Destroyed",
	Failed = "Failed",
})

-- Lifecycle states of the Kernel itself.
Constants.KernelState = table.freeze({
	Idle = "Idle",
	Starting = "Starting",
	Running = "Running",
	Stopping = "Stopping",
	Stopped = "Stopped",
	Failed = "Failed",
})

-- What the Kernel does when a module fails during Init or Start.
--   Isolate: mark the module Failed, skip everything that depends on it, continue.
--   Abort:   stop and destroy everything already initialized and report failure.
Constants.FailurePolicy = table.freeze({
	Isolate = "Isolate",
	Abort = "Abort",
})

Constants.LogLevel = table.freeze({
	Debug = 1,
	Info = 2,
	Warn = 3,
	Error = 4,
	None = 5,
})

Constants.Environment = table.freeze({
	Server = "Server",
	Client = "Client",
	Test = "Test",
})

Constants.GameMode = table.freeze({
	SinglePlayer = "SinglePlayer",
	Cooperative = "Cooperative",
	Asymmetric = "Asymmetric",
	SocialDeduction = "SocialDeduction",
	Competitive = "Competitive",
	RoundBased = "RoundBased",
})

Constants.Difficulty = table.freeze({
	Easy = "Easy",
	Normal = "Normal",
	Hard = "Hard",
	Nightmare = "Nightmare",
})

-- CollectionService tags used by the Map Adapter (implemented in Phase 2).
Constants.Tags = table.freeze({
	PlayerSpawn = "HK_PlayerSpawn",
	EntitySpawn = "HK_EntitySpawn",
	PathNode = "HK_PathNode",
	Exit = "HK_Exit",
	Interactable = "HK_Interactable",
	HidingSpot = "HK_HidingSpot",
	Objective = "HK_Objective",
	Puzzle = "HK_Puzzle",
	ItemSpawn = "HK_ItemSpawn",
	EventTrigger = "HK_EventTrigger",
	Light = "HK_Light",
	CameraPoint = "HK_CameraPoint",
	EvidenceSpot = "HK_EvidenceSpot",
	Checkpoint = "HK_Checkpoint",
	Zone = "HK_Zone",
	GlimpseSpot = "HK_GlimpseSpot",
	ChangeObject = "HK_ChangeObject",
	ChangeTarget = "HK_ChangeTarget",
	CuePoint = "HK_CuePoint",
})

-- Name of the folder the server creates in ReplicatedStorage to tell clients
-- that the server runtime is ready, plus the attribute names it carries.
Constants.Runtime = table.freeze({
	FolderName = "HorrorKitRuntime",
	ReadyAttribute = "HK_Ready",
	VersionAttribute = "HK_FrameworkVersion",
	PublicConfigAttribute = "HK_PublicConfig",
	RemotesFolderName = "HorrorKitRemotes",
	ClientReadyTimeout = 30,
	ImpostorTag = "HorrorKitImpostor", -- server-made models DoubleController poses
})

-- Built-in kernel event names published on the EventManager.
Constants.KernelEvents = table.freeze({
	ModuleStateChanged = "Kernel.ModuleStateChanged",
	Started = "Kernel.Started",
	Stopped = "Kernel.Stopped",
})

return table.freeze(Constants)
