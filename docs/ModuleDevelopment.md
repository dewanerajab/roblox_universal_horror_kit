# Module Development Guide

A HorrorKit module is a ModuleScript that returns a table. Only `Name` is required.

## Minimal module

```lua
--!strict
-- src/server/Modules/Horror/Fear.luau
local Fear = {
	Name = "Fear",
	Dependencies = { "Sanity" },          -- must run, initialized first
	OptionalDependencies = { "Audio" },   -- used if enabled, ordered first
}

function Fear:Init(context)
	self.threshold = context.Settings.Threshold or 50
	context.Trove:Add(context.Events:Subscribe("Fear.Add", function(player, amount)
		local value = context.State:Update("Fear." .. player.UserId, function(current)
			return math.clamp((current or 0) + amount, 0, 100)
		end)
		if value >= self.threshold then
			context.Events:Publish("Fear.ThresholdReached", player, value)
		end
	end))
end

function Fear:Start(context)
	local sanity = context.GetModule("Sanity")
	if context.HasModule("Audio") then
		context.GetModule("Audio"):Preload("Heartbeat")
	end
end

function Fear:Stop() end
function Fear:Destroy() end

return Fear
```

Enable it in the GameProfile:

```lua
Modules = { Sanity = true, Fear = true },
ModuleSettings = { Fear = { Threshold = 60 } },
```

## Definition fields

| Field | Type | Required | Notes |
|---|---|---|---|
| `Name` | string | yes | `^[A-Za-z][A-Za-z0-9_]*$`, unique |
| `Dependencies` | `{string}` | no | required modules; if any is missing, disabled, failed or on a cycle, this module is skipped |
| `OptionalDependencies` | `{string}` | no | ordering only; check with `context.HasModule` |
| `EnabledByDefault` | boolean | no | used when the GameProfile does not list the module (default `false` with a profile) |
| `SettingsSchema` | Schema node | no | validates `ModuleSettings[Name]` before Init; mismatch fails the module |
| `Init` / `Start` | `(self, context) -> ()` | no | see Lifecycle.md |
| `Stop` / `Destroy` | `(self) -> ()` | no | reverse order on shutdown |

Any other fields are yours (state, public methods).

## The context

| Field | Description |
|---|---|
| `Name` | the module name |
| `Environment` | `"Server"`, `"Client"` or `"Test"` |
| `Config` | ConfigManager (server only; `nil` on the client) |
| `Settings` | frozen `ModuleSettings[Name]` (empty table if none) |
| `Events` | EventManager shared by all modules on this side |
| `State` | StateManager shared by all modules on this side |
| `Logger` | logger scoped to this module |
| `Trove` | cleaned automatically after Destroy |
| `GetModule(name)` | a declared dependency's table, `nil` if not running. Undeclared names error. |
| `HasModule(name)` | `true` if the declared dependency is running |

The context table is frozen.

## Validating settings

```lua
local Schema = require(game:GetService("ReplicatedStorage").HorrorKit.Utilities.Schema)

return {
	Name = "Inventory",
	SettingsSchema = Schema.Record({
		Slots = Schema.Number({ Integer = true, Min = 1, Max = 20 }),
		AllowDrop = Schema.Boolean({ Optional = true }),
	}),
	Init = function(self, context)
		self.slots = context.Settings.Slots
	end,
}
```

## Where to put modules

| Folder | Contents |
|---|---|
| `src/server/Modules/Gameplay` | AI, Inventory, Objectives, Puzzle, Stealth, Combat, ... |
| `src/server/Modules/Horror` | Fear, Sanity, Jumpscare, Atmosphere, Directors, ... |
| `src/server/Modules/Multiplayer` | Roles, Rounds, Spectator, ... |
| `src/client/Controllers` | client presentation (UI, camera, local audio/VFX) |

Discovery rules (ModuleLoader):

- Every ModuleScript under the container is loaded, at any folder depth.
- ModuleScripts nested inside another ModuleScript are private submodules and
  are not loaded (use `init.luau` folders for multi-file modules).
- Names starting with `_` are ignored.
- A module that fails to load is reported and skipped; boot continues.

## Rules

1. Talk to other modules through events/state, or a declared dependency.
2. Never trust the client: validate all client input on the server (Phase 2 RemoteManager).
3. Add every connection/thread/instance you create to `context.Trove`.
4. Do not yield for long in Init/Start; spawn long work.
5. Keep genre logic out of the Core. If you need a Core change, open an
   architecture discussion first.
6. Name events `Domain.Action` (`Fear.Changed`, `Door.Opened`).

## Testing a module

See Testing.md. A module can be tested with a bare Kernel:

```lua
local kernel = Kernel.new({ Environment = "Test", Logger = silentLogger })
kernel:RegisterModule(Fear)
kernel:RegisterModule({ Name = "Sanity" })
local report = kernel:Start()
assert(report.Success)
```
