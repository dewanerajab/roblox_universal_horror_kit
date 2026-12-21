# Changelog

## 0.2.0 — 2026-12-21

Phase 2 (world & player foundation).

### Added
- Built-in server services (enabled by default): PlayerManager,
  SessionManager, RemoteManager, MapRegistry. ServerBoot registers them from
  `src/server/Core/Services`.
- RemoteManager: declared remotes with Schema-validated arguments, per-player
  token-bucket rate limits, tracked-sender check, locked declarations,
  protected handlers, rejection stats. Client built-in RemoteClient.
- MapRegistry + TagMapAdapter: CollectionService tags and attributes
  (`Config/MapTags.luau`), validation with typo warnings, runtime tag changes,
  custom adapters, Workspace-only tracking by default.
- Foundation modules (opt-in): Spawn (spawn interface, strategies, groups,
  auto-positioning) and Interaction (server-authoritative interactions,
  ProximityPrompts, remote requests, distance/cooldown/alive checks).
- Utilities: RateLimiter; Schema.Instance and rejection of infinite numbers.
- Test harness: fake Players, CollectionService, RemoteEvent/RemoteFunction
  with network copy semantics, characters; 35 new tests (123 total).
- docs/Services.md; MapIntegration.md and RemoteCommunication.md rewritten.

### Changed
- Framework version 0.2.0; DefaultProfile targets `^0.2.0` (profiles that
  target `^0.1.0` must be updated: 0.x minor versions are not compatible).
- Trove:Add is no longer generic (works around a type-checker issue).

## 0.1.0 — 2026-12-21

Phase 0 (environment) and Phase 1 (Core foundation).

### Added
- Rojo project, toolchain pins (rokit.toml), Selene/StyLua config, strict Luau.
- Core: Kernel (lifecycle, failure policies Isolate/Abort, per-module context
  and Trove), ModuleRegistry, ModuleLoader, DependencyResolver (skip
  propagation, cycle detection, deterministic order), ConfigManager,
  EventManager, StateManager with game-phase machine, Logger.
- Utilities: Signal, Trove, Schema, Semver, StateMachine, TableUtil.
- GameProfile schema, framework defaults, DefaultProfile and ActiveProfile.
- Server bootstrap (ServerBoot, RuntimePublisher) and client bootstrap
  (ClientBoot) with a timeout-safe ready handshake.
- Lune test harness that runs unmodified source against a fake DataModel
  built from the Rojo sourcemap; 88 unit and integration tests.
- Documentation set in docs/.
