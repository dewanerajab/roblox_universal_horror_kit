# Testing Guide

HorrorKit is tested **outside Roblox Studio** with Lune.

## Commands

```
tools/Scripts/test.sh                 # all tests
tools/Scripts/test.sh Kernel          # spec files whose name contains "Kernel"
tools/Scripts/test.sh --verbose       # list every test
tools/Scripts/check.sh                # format + lint + strict types + tests + rojo build
```

## How it works

`tests/TestUtils/Runtime.luau` reads the Rojo sourcemap and builds a fake
DataModel (`FakeInstance`) with exactly the tree Rojo would create. Each
ModuleScript keeps its file path; `require(moduleScript)` loads the **real,
unmodified source file** with Roblox-like globals injected (`script`,
`require`, `game`, `Instance`, `task`). Each test file gets a fresh module cache.

Modelled services: `ReplicatedStorage`, `ServerScriptService`,
`StarterPlayer` (from the sourcemap), `HttpService` (JSON), `RunService`
(IsServer/IsClient), `game:BindToClose`, `game:IsLoaded`.

Not modelled: `Players`, networking/replication, physics, CollectionService,
DataStores. Tests that need them are marked PENDING in `docs/Status.md`.

## Writing a spec

`tests/Unit/MyThing.spec.luau`:

```lua
return function(t)
	local runtime = t.newRuntime()
	local Kernel = runtime:require("ReplicatedStorage.HorrorKit.Core.Kernel")

	t.describe("MyThing", function()
		t.it("does something", function()
			t.expect(1 + 1).toBe(2)
		end)
	end)
end
```

Matchers: `toBe`, `never_toBe`, `toEqual` (deep), `toBeNil`, `toBeTruthy`,
`toBeFalsy`, `toContain` (string or array), `toHaveLength`, `toThrow(fragment?)`,
`never_toThrow`.

## Current suites

| File | Covers |
|---|---|
| `Unit/Utilities.spec.luau` | Signal, Trove, TableUtil, Semver, Schema, StateMachine |
| `Unit/CoreServices.spec.luau` | Logger, EventManager, StateManager, ConfigManager |
| `Unit/Modules.spec.luau` | ModuleRegistry, DependencyResolver, ModuleLoader |
| `Unit/Kernel.spec.luau` | lifecycle, context, enabling, dependencies, failure policies, cleanup |
| `Integration/Boot.spec.luau` | real Bootstrap scripts, server/client handshake, timeouts, module composition |

Results for each release are recorded in `docs/Status.md` with the statuses
PASS, FAIL, PENDING and NOT APPLICABLE.
