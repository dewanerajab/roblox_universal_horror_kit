# GameProfile Configuration

A GameProfile is a Luau table that describes one game. It lives on the server
(`src/server/Profiles`) and is never replicated. `Profiles/ActiveProfile.luau`
chooses which profile boots. Five complete examples are in
`Profiles/Presets` (Presets.md); start from the closest one.

Profiles can be annotated with `CoreTypes.GameProfile`
(`ReplicatedStorage.HorrorKit.Types.CoreTypes`) for editor help.

Defaults from `shared/Config/FrameworkDefaults.luau` are merged under the
profile, then the result is validated against
`shared/Config/GameProfileSchema.luau`. **If validation fails, the server does
not start** and every problem is listed.

## Example

```lua
return {
	Name = "Ward 13",
	Version = "1.0.0",
	FrameworkVersion = "^0.7.0",

	GameMode = "Cooperative",
	FailurePolicy = "Isolate",

	Modules = {
		AI = true,
		Inventory = true,
		Objectives = true,
		Combat = false,
	},

	ModuleSettings = {
		Inventory = { Slots = 6 },
		AI = { PatrolSpeed = 10 },
	},

	Settings = {
		MaxPlayers = 4,
		Difficulty = "Hard",
		EnableJumpscares = true,
	},

	Gameplay = {},
	Horror = { BaseFear = 10 },
	Multiplayer = { FriendlyFire = false },

	Logging = { Level = "Info" },

	Public = { ShowObjectiveMarkers = true },
}
```

## Fields

| Field | Type | Default | Rules |
|---|---|---|---|
| `Name` | string | — (required) | 1–100 characters |
| `Version` | string | — (required) | game version, `MAJOR.MINOR.PATCH` |
| `FrameworkVersion` | string | `^<current>` | range (`^0.1.0`, `~0.1.0`, `>=0.1.0`, `0.1.0`, `*`) that must include the running HorrorKit version |
| `GameMode` | enum | `SinglePlayer` | `SinglePlayer`, `Cooperative`, `Asymmetric`, `SocialDeduction`, `Competitive`, `RoundBased` |
| `FailurePolicy` | enum | `Isolate` | `Isolate` or `Abort` (see Lifecycle.md) |
| `Modules` | `{[name]: boolean}` | `{}` | enable/disable modules. Unlisted modules are disabled unless `EnabledByDefault = true` |
| `ModuleSettings` | `{[name]: table}` | `{}` | passed to the module as `context.Settings`; validated by the module's `SettingsSchema` |
| `Settings.MaxPlayers` | integer | `1` | 1–200 |
| `Settings.Difficulty` | enum | `Normal` | `Easy`, `Normal`, `Hard`, `Nightmare` |
| `Settings.*` | any | | extra gameplay-wide settings are allowed |
| `Gameplay`, `Horror`, `Multiplayer` | table | `{}` | free-form groups read by modules via `context.Config:Get("Horror.BaseFear")` |
| `ModuleSettings.PlayerManager` etc. | table | | built-in service settings, see Services.md |
| `Logging.Level` | enum | `Info` | `Debug`, `Info`, `Warn`, `Error`, `None` |
| `Public` | `{[string]: string \| number \| boolean}` | `{}` | the only custom values sent to clients |
| `Phases` | `{Initial, Transitions}` | built-in phases | optional custom game-phase machine |

Unknown top-level fields are errors (catches typos).

## Built-in phases

```
Initializing → Lobby | InProgress | Shutdown
Lobby        → InProgress | Shutdown
InProgress   → Ending | Lobby | Shutdown
Ending       → Lobby | Ended | Shutdown
Ended        → Lobby | Shutdown
```

Custom example (endless exploration game):

```lua
Phases = {
	Initial = "Loading",
	Transitions = {
		Loading = { "Exploring" },
		Exploring = { "Cutscene" },
		Cutscene = { "Exploring" },
	},
},
```

## What reaches the client

`ConfigManager:GetPublicConfig()` returns only:

```lua
{ Name, Version, GameMode, MaxPlayers, Difficulty, Public = { ... } }
```

`ModuleSettings`, `Modules`, `Gameplay`, `Horror`, `Multiplayer` and every
other field stay on the server.

## Reading configuration in a module

```lua
function MyModule:Init(context)
	local mine = context.Settings                       -- ModuleSettings.MyModule
	local maxPlayers = context.Config:Get("Settings.MaxPlayers")
	local baseFear = context.Config:Get("Horror.BaseFear")
end
```

The configuration is deep-frozen; writing to it errors.
