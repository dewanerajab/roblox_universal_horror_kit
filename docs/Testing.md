# Testing Guide

HorrorKit is tested **outside Roblox Studio** with Lune.

## Commands

```
tools/Scripts/test.sh                 # all tests
tools/Scripts/test.sh Kernel          # spec files whose name contains "Kernel"
tools/Scripts/test.sh --verbose       # list every test
tools/Scripts/check.sh                # format + lint + strict types + tests + rojo build
tools/Scripts/release.sh              # check.sh + manifest + place/models + release zip (build/release)
```

## How it works

`tests/TestUtils/Runtime.luau` reads the Rojo sourcemap and builds a fake
DataModel (`FakeInstance`) with exactly the tree Rojo would create. Each
ModuleScript keeps its file path; `require(moduleScript)` loads the **real,
unmodified source file** with Roblox-like globals injected (`script`,
`require`, `game`, `Instance`, `task`). Each test file gets a fresh module cache.

Modelled: `ReplicatedStorage`, `ServerScriptService`, `StarterPlayer` (from
the sourcemap), `Workspace`, `HttpService` (JSON), `RunService`,
`game:BindToClose`, `game:IsLoaded`, `Players` (`runtime:addPlayer`,
`removePlayer`, `placeCharacter`, `Kick`, `LoadCharacterAsync`),
`CollectionService` (tags, added/removed signals incl. parenting),
`RemoteEvent`/`RemoteFunction` (client and server in one process via
`runtime.localPlayer`; payloads are deep-copied and functions dropped, like
Roblox), `ProximityPrompt`, `Vector3`/`CFrame` (Lune's Roblox datatypes).

Not modelled: real replication and latency, physics, streaming, DataStores,
multiple simultaneous clients. Tests that need them are PENDING in
`docs/Status.md`.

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

`t.newRuntime({ Geometry = true })` makes `workspace:Raycast` hit the box parts in
the fake workspace. `t.newRuntime({ Sourcemap = "games/<Game>/sourcemap.json" })`
loads another Rojo project; `test.sh` generates that file for YangMemanggil.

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
| `Integration/Gameplay.spec.luau` | Combat, Stamina, Flashlight, Inventory (pickups), Objectives, Puzzle, Stealth, Progression (DataStore, session lock, retries), GameplayController |
| `Integration/Multiplayer.spec.luau` | Roles, PlayerSync, Rounds, Coop, Asymmetric, Spectator, MultiplayerController, SpectatorController |
| `Integration/Extensions.spec.luau` | Checkpoint, Equipment (with Combat), Quest (with Dialogue, Inventory, Progression), Hallucination and HallucinationController |
| `Integration/Presets.spec.luau` | All five presets boot unchanged (no failures, only missing-asset warnings) and play their core loop; all 48 opt-in modules boot together |
| `Integration/Anticipation.spec.luau` | Anticipation with the real EventDirector, Audio, Radio, Proximity and Unseen |
| `Integration/Traces.spec.luau` | Traces with the real Audio, Proximity and Unseen, and `examples/EmptyHouse` with Anticipation |
| `Integration/Suspense.spec.luau` | Suspense with the real EventDirector, Encounters, Traces, Fear, Entities, Objectives and Atmosphere |
| `Integration/Narrative.spec.luau` | Narrative with the real Journal, Perception, Interaction and EventDirector, and `examples/TwoStories` with its notebook |
| `Integration/Doubles.spec.luau` | Quirks, Mimic:ShowDouble, DoubleController and impostors, with Entities, AI and Combat |
| `Integration/Presence.spec.luau` | Proximity, Radio, Encounters, Journal, Mimic, Unseen and MimicController, with real ray casts against box geometry |
| `Integration/EnvironmentalMemory.spec.luau` | EnvironmentalMemory with the real Proximity and Unseen, and the map and profile in `examples/EnvironmentalMemory` |
| `Integration/Perception.spec.luau` | Perception, PerceptionController (camera, walls, streaming, server changes) and the Player zones of EnvironmentalMemory |
| `Integration/YangMemanggil.spec.luau` | The game in `games/YangMemanggil`: own bootstrap, profile, test map, Chapter1, radio lines, panels, and a simulated 45 minute session with six players |
| `Integration/Lobby.spec.luau` | Rooms, PlaceTravel (fake transport), and the lobby of YANG MEMANGGIL: boats, departure, failed teleports, panel |
| `Integration/Advanced.spec.luau` | Procedural, AdvancedAI (fake PathfindingService), DynamicEvents, Evidence, Dialogue, Cutscene, Advanced controllers |
| `Integration/HorrorEngine.spec.luau` | Fear, Sanity, Jumpscare, Audio, Atmosphere, Entities, AI (Stalker + custom behaviours), EventDirector, client horror controllers |
| `Integration/WorldPlayer.spec.luau` | PlayerManager, SessionManager, RemoteManager/RemoteClient security, MapRegistry/TagMapAdapter, Spawn, Interaction, cleanup |

Results for each release are recorded in `docs/Status.md` with the statuses
PASS, FAIL, PENDING and NOT APPLICABLE.
