# Project Status — v0.2.0 (Phases 0–2)

Last verified: 2026-12-21 (v0.2.0), with Lune 0.10.4, luau-lsp 1.71.0, Selene 0.29.0,
StyLua 2.7.0, Rojo 7.6.1.

## Phases

| Phase | Status |
|---|---|
| 0 Environment & setup | Done |
| 1 Core foundation | Done (tested outside Studio) |
| 2 World & player foundation | Done (tested outside Studio) |
| 3–8 | Not started |

## Implemented in Phase 2

PlayerManager, SessionManager, RemoteManager (+ client RemoteClient),
MapRegistry with TagMapAdapter and MapTags definitions, Spawn interface,
Interaction foundation, RateLimiter, Schema.Instance.

## Implemented in Phase 1

Kernel, ModuleRegistry, ModuleLoader, DependencyResolver (dependency
manager), ConfigManager + GameProfile schema/defaults, EventManager,
StateManager (+ phase machine), Logger, Utilities (Signal, Trove, Schema,
Semver, StateMachine, TableUtil), server Bootstrap/ServerBoot, client
Bootstrap/ClientBoot, server→client ready handshake (RuntimePublisher),
DefaultProfile/ActiveProfile.

## Static checks

| Check | Result |
|---|---|
| StyLua format check (src, tests) | PASS |
| Selene lint (src, tests) | PASS (0 errors, 0 warnings) — uses bundled `tools/Validation/horrorkit.yml` std, not the full generated Roblox std (see Known issues) |
| luau-lsp strict type check (src) with Roblox definitions | PASS (0 errors) |
| `rojo build` | PASS |

## Test matrix (brief §8)

| # | Area | Status | Evidence |
|---|---|---|---|
| 1 | Framework initialization | PASS | Boot.spec: real Bootstrap.server boots DefaultProfile |
| 2 | Module registration | PASS | Modules.spec, Kernel.spec |
| 3 | Dependency resolution | PASS | Modules.spec (ordering, optional deps, skip propagation) |
| 4 | Circular dependency detection | PASS | Modules.spec, Kernel.spec |
| 5 | Disabled module handling | PASS | Kernel.spec (profile opt-in, EnabledByDefault, dependents) |
| 6 | Initialization failure handling | PASS | Kernel.spec (Isolate, Abort, settings schema) |
| 7 | Lifecycle execution | PASS | Kernel.spec (order, reverse shutdown, idempotence) |
| 8 | Event communication | PASS | CoreServices.spec, Boot.spec composition test |
| 9 | Configuration validation | PASS | CoreServices.spec (ConfigManager), Boot.spec (invalid profile refuses boot) |
| 10 | Server-client communication | PASS (simulated in one process: handshake, RemoteManager validation, rate limits, functions, server→client) / PENDING (real network in Studio) | Boot.spec, WorldPlayer.spec |
| 11 | Player joining and leaving | PASS (simulated Players service) / PENDING (real clients) | WorldPlayer.spec PlayerManager, SessionManager |
| 12 | Resource cleanup | PASS | Utilities.spec, Kernel.spec, WorldPlayer.spec (per-player Trove, remotes folder, prompts on shutdown) |
| 13 | Module compatibility | PASS (framework version range check) / PENDING (gameplay modules do not exist yet) | CoreServices.spec |

Phase 2 specific:

| Area | Status |
|---|---|
| Map tags, attribute validation, runtime tag changes, custom adapters | PASS (simulated CollectionService) |
| Spawn selection, groups, auto-positioning | PASS (simulated characters) |
| Interaction checks (distance, cooldown, alive, enabled, actions), prompts, remote path | PASS (simulated) |

Totals: 123 tests, 123 PASS, 0 FAIL.

## Pending Studio integration tests

These cannot run outside Studio and have not been run:

1. Boot in Play Solo and a 2-player local server; confirm output and
   `HK_Ready = true`.
2. Attribute replication of `HorrorKitRuntime` to real clients.
3. `game:BindToClose` stopping the Kernel on real server shutdown.
4. `game.Loaded` wait in Bootstrap.client with real replication.
5. Performance of boot with many modules (not measured).
6. RemoteManager with real clients, real latency and exploit-style payloads.
7. ProximityPrompt behaviour (hold duration, line of sight) and character
   positioning timing with real `CharacterAdded`.
8. CollectionService behaviour with StreamingEnabled.
9. Multiple simultaneous clients.

## Known issues / limitations

- Selene uses a minimal bundled std because `selene generate-roblox-std`
  could not reach the Roblox API dump from this environment. Run it locally
  and set `std = "roblox"` for full Roblox API linting.
- Rojo does not create folders that contain only README.md (e.g. empty
  `Modules/Gameplay`). The loaders handle missing folders.
- Signal listeners run synchronously; a yielding listener delays the
  listeners after it (documented behaviour).
- `LICENSE` is MIT by default; change it if you want different terms.
- MapRegistry validates attributes when an instance is tracked; later
  attribute edits (except `HK_Enabled`) are not re-validated until re-tagged.
- Spawn positions characters immediately on `CharacterAdded`; if Studio shows
  the character snapping back, a `task.defer` may be needed (pending test 7).
- `HK_Next` on path nodes is stored but not interpreted yet (AI is Phase 3).
