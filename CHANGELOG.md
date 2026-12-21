# Changelog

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
