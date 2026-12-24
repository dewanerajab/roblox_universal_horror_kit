# Architecture Overview

HorrorKit is a modular framework for Roblox horror games. A game is built by
choosing a **GameProfile**, enabling **modules**, connecting a **map adapter**
(Phase 2) and adding custom modules where needed. The Core never changes per
game.

```
                 GameProfile (server only)
                          │ validated by ConfigManager
                          ▼
┌─────────────────────── Kernel ───────────────────────┐
│ ModuleRegistry → DependencyResolver → Init → Start   │
│                                                      │
│  shared services given to every module:              │
│  Config · Settings · EventManager · StateManager ·   │
│  Logger (scoped) · Trove (auto-cleaned)              │
└──────────────────────────────────────────────────────┘
        ▲ modules discovered by ModuleLoader
        │
  Modules/Gameplay  Modules/Horror  Modules/Multiplayer  Modules/Advanced  (yours)
```

## Layers

| Layer | Location (Rojo) | Purpose |
|---|---|---|
| Shared runtime | `ReplicatedStorage.HorrorKit` (`src/shared`) | Kernel, registry, loader, config, events, state, logger, utilities, types, constants. Runs on server **and** client. Contains no secrets. |
| Server | `ServerScriptService.HorrorKitServer` (`src/server`) | Bootstrap script, server boot, runtime publisher, profiles, gameplay modules, adapters. Never replicated to clients. |
| Client | `StarterPlayer.StarterPlayerScripts.HorrorKitClient` (`src/client`) | Client bootstrap and controllers. Presentation only; never authoritative. |

### Deviation from the initial folder plan (and why)

The brief placed `Core/` under `src/server`. The Kernel, registry, loader,
event bus, state store and logger are needed on the client as well (client
controllers follow the same lifecycle), so they live in `src/shared/Core`.
Duplicating them would violate "avoid duplicated logic". Nothing in
`src/shared` contains server-only data: the GameProfile and all server boot
code stay in `src/server`. Server-only Core services (PlayerManager,
SessionManager, RemoteManager, MapRegistry) live in `src/server/Core/Services`.

## Core components (Phase 1)

| Component | File | Responsibility |
|---|---|---|
| Kernel | `shared/Core/Kernel.luau` | Lifecycle runtime: register, resolve, Init, Start, Stop, Destroy; failure policies; per-module context and Trove. |
| ModuleRegistry | `shared/Core/ModuleRegistry.luau` | Validates and stores module definitions; rejects duplicates; locks after start. |
| DependencyResolver | `shared/Core/DependencyResolver.luau` | Pure dependency resolution: disabled/missing/skipped propagation, cycle detection, deterministic topological order. |
| ModuleLoader | `shared/Core/ModuleLoader.luau` | Discovers ModuleScripts in a container and loads them safely. |
| ConfigManager | `shared/Core/ConfigManager.luau` | Validates the GameProfile, applies defaults, stores a frozen copy, exposes a public subset. |
| EventManager | `shared/Core/EventManager.luau` | In-process pub/sub with `Domain.Action` names, optional strict declarations, isolated listener errors. |
| StateManager | `shared/Core/StateManager.luau` | Key/value state with change signals plus the game-phase state machine. |
| Logger | `shared/Core/Logger.luau` | Leveled, scoped logging with pluggable sinks. |
| Utilities | `shared/Utilities/*` | Signal, Trove, Schema, Semver, StateMachine, TableUtil. |
| ServerBoot | `server/Core/ServerBoot.luau` | Validates profile, builds Kernel, loads modules, starts, publishes runtime, binds shutdown. |
| RuntimePublisher | `server/Core/RuntimePublisher.luau` | Server→client ready handshake through attributes. |
| ClientBoot | `client/ClientBoot.luau` | Waits for the server (with timeout), reads public config, starts client Kernel. |

## Built-in services and foundation modules (Phase 2)

| Component | File | Responsibility |
|---|---|---|
| PlayerManager | `server/Core/Services/PlayerManager.luau` | Player lifecycle, per-player Trove, join/leave events |
| SessionManager | `server/Core/Services/SessionManager.luau` | Sessions (match/round/run) and game phase |
| RemoteManager | `server/Core/Services/RemoteManager.luau` | Declared, validated, rate-limited remotes |
| MapRegistry | `server/Core/Services/MapRegistry.luau` | Map objects from adapters, validated by `shared/Config/MapTags.luau` |
| TagMapAdapter | `server/Adapters/TagMapAdapter.luau` | CollectionService tag adapter |
| RemoteClient | `client/Core/RemoteClient.luau` | Client side of RemoteManager |
| Spawn (opt-in) | `server/Modules/Foundation/Spawn.luau` | Spawn interface |
| Interaction (opt-in) | `server/Modules/Foundation/Interaction.luau` | Server-authoritative interactions |
| PlayerMeter, MeterModule | `server/Core/PlayerMeter.luau`, `server/Core/MeterModule.luau` | Reusable per-player meters (used by Fear, Sanity) |
| Horror engine (opt-in) | `server/Modules/Horror/*.luau` | Fear, Sanity, Hallucination, Jumpscare, Audio, Atmosphere, Entities, AI, EventDirector (HorrorEngine.md) |
| Interactive Fog (opt-in) | `shared/Systems/InteractiveFog/`, `server/Modules/Horror/InteractiveFog.luau`, `client/Controllers/Horror/InteractiveFogController.luau` | Client-drawn fog that reacts to all players (README.md in the system folder) |
| Horror controllers | `client/Controllers/Horror/*.luau` | Client presentation of meters, jumpscares, per-player sounds, hallucinations |
| Gameplay (opt-in) | `server/Modules/Gameplay/*.luau` | Combat, Stamina, Flashlight, Inventory, Objectives, Puzzle, Stealth, Progression, Checkpoint, Equipment, Quest (Gameplay.md) |
| GameplayController | `client/Controllers/Gameplay/GameplayController.luau` | Client state and requests for gameplay modules |
| Multiplayer (opt-in) | `server/Modules/Multiplayer/*.luau` | Roles, PlayerSync, Rounds, Coop, Asymmetric, Spectator (Multiplayer.md) |
| Multiplayer controllers | `client/Controllers/Multiplayer/*.luau` | Round/spectator state, requests, spectator camera |
| Advanced (opt-in) | `server/Modules/Advanced/*.luau` | Procedural, AdvancedAI, DynamicEvents, Evidence, Dialogue, Cutscene (Advanced.md) |
| Advanced controllers | `client/Controllers/Advanced/*.luau` | Dialogue, evidence journal, cutscene camera and subtitles |
| Rng | `shared/Utilities/Rng.luau` | Deterministic seeded random (xorshift32) |
| Presets | `server/Profiles/Presets/*.luau` | Five example GameProfiles built only from configuration (Presets.md) |

Built-in services are ordinary Kernel modules with `EnabledByDefault = true`,
so they follow the same lifecycle, dependency and failure rules as any module.
Details: Services.md.

## Principles applied

- **Modular**: modules communicate through `context.Events` and
  `context.State`, or through a declared dependency via `context.GetModule`.
  Accessing an undeclared module errors.
- **Single source of truth**: all configuration comes from one validated,
  frozen GameProfile. Framework constants live in `Constants.luau`.
- **Dependency management**: declared `Dependencies` / `OptionalDependencies`,
  validated and resolved before anything runs. See DependencyManagement.md.
- **Lifecycle**: Register → Init → Start → Stop → Destroy. See Lifecycle.md.
- **Server authority**: the server owns the profile and the state. Clients only
  read a public subset. Client requests will go through RemoteManager with
  validation and rate limits (Phase 2). See RemoteCommunication.md.
- **Extensibility**: drop a ModuleScript into `Modules/` and enable it in the
  profile; no Core change.
- **Reusability**: no map paths, monsters or stories in the Core. Map
  integration uses CollectionService tags (Phase 2). See MapIntegration.md.

## Boot sequence

Server (`Bootstrap.server.luau` → `ServerBoot.Run`):

1. `ConfigManager.Validate(ActiveProfile)`; any error stops the boot.
2. Logger and ConfigManager are created.
3. Built-in services (`Core/Services`) and `HorrorKitServer.Modules` are loaded with `ModuleLoader` and registered.
4. `Kernel:Start()` resolves dependencies and runs Init then Start.
5. `RuntimePublisher.Publish` creates `ReplicatedStorage.HorrorKitRuntime` with
   `HK_FrameworkVersion`, `HK_PublicConfig` (JSON) and `HK_Ready`.
6. `game:BindToClose(kernel:Stop)`.

Client (`Bootstrap.client.luau` → `ClientBoot.Run`):

1. Waits for `game.Loaded`.
2. Waits up to 30 s for `HorrorKitRuntime` and `HK_Ready == true`.
3. Decodes the public config into `State["HorrorKit.PublicConfig"]`.
4. Loads built-in controllers (`HorrorKitClient.Core`: RemoteClient) and `HorrorKitClient.Controllers`, then starts a client Kernel.
