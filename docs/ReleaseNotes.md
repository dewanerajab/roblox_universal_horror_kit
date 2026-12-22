# HorrorKit Release Notes

## 1.1.1 (2026-12-22)

Fixes three bugs found when 1.1.0 was first run in Roblox Studio. Use
`HorrorKit-1.1.1.zip` instead of 1.1.0. No API or profile changes.

- Spawn and Checkpoint: characters are positioned after the engine has
  placed them (new `Core/CharacterPlacement`), so they no longer end up at
  a SpawnLocation instead of the HorrorKit spawn or checkpoint.
- AdvancedAI: ground waypoints count as reached by horizontal distance
  plus a separate height check, so entities no longer stall at a waypoint
  because the root sits at hip height.
- MapRegistry: no "attribute ... is not used by" warning when another tag
  on the same part uses that attribute (e.g. HK_Interactable + HK_ItemSpawn).

Status: 226 / 226 tests PASS outside Studio.

## 1.1.0 (2026-12-22)

Adds the four systems that 1.0.0 left PENDING. No Core changes; profiles
written for `^1.0.0` still boot.

| System | Module | What it does |
|---|---|---|
| Checkpoint | Gameplay/Checkpoint | Saved respawn points (`HK_Checkpoint`), per player or shared, forward only |
| Equipment | Gameplay/Equipment | Equip slots, held tools, weapons that must be equipped |
| Quest | Gameplay/Quest | Per-player quest chains driven by events and dialogue, with rewards |
| Hallucination | Horror/Hallucination + HallucinationController | Sanity-driven visions only the affected player sees |

Status: 224 / 224 tests PASS outside Studio. Studio integration is still
not done; the new Studio-only checks are item 15 in Status.md. Nothing in
FeatureCoverage.md is PENDING any more (some items stay PARTIAL).

The guide below applies unchanged; use `HorrorKit-1.1.0.zip` and expect
`HorrorKit 1.1.0 booting` in the output.

# 1.0.0

Released 2026-12-21. First complete release of HorrorKit, a modular,
universal horror framework for Roblox (Luau, Rojo layout), built in
phases 0–8. Per-version changes are in CHANGELOG.md.

## Status

| | |
|---|---|
| Developed and tested | Outside Roblox Studio only (Lune with a simulated DataModel) |
| Tests | 214 / 214 PASS; StyLua, Selene, luau-lsp strict and `rojo build` all clean |
| Studio integration | **Not done.** Waiting for explicit approval |
| Ready to integrate | Yes, for testing in Studio. 14 Studio-only checks are still PENDING (Status.md) |
| Brief coverage | FeatureCoverage.md: 4 systems PENDING (Quest, Equipment, Checkpoint, Hallucination), the rest DONE or PARTIAL |

## What is included

- **Core** (shared): Kernel, ModuleRegistry, ModuleLoader,
  DependencyResolver, ConfigManager, EventManager, StateManager, Logger,
  and Utilities (Signal, Trove, Schema, Semver, StateMachine, TableUtil,
  RateLimiter, Rng).
- **Built-in services** (server): PlayerManager, SessionManager,
  RemoteManager and MapRegistry with the tag-based map adapter.
- **30 opt-in modules**, grouped by folder:

  | Folder | Modules |
  |---|---|
  | Foundation | Spawn, Interaction |
  | Horror | Fear, Sanity, Jumpscare, Audio, Atmosphere, Entities, AI, EventDirector |
  | Gameplay | Combat, Stamina, Flashlight, Inventory, Objectives, Puzzle, Stealth, Progression |
  | Multiplayer | Roles, PlayerSync, Rounds, Coop, Asymmetric, Spectator |
  | Advanced | Procedural, AdvancedAI, DynamicEvents, Evidence, Dialogue, Cutscene |

- **9 client controllers** for state, presentation and requests. None of
  them draw UI. Bind your GUI to their State keys.
- **5 presets**: EscapeHorror, PsychologicalHorror, SurvivalHorror,
  CoopInvestigation and AsymmetricHorror (Presets.md).
- **Documentation** in `docs/`, and **tests** in `tests/`: unit specs plus
  integration specs per phase.
- **Release package** built by `tools/Scripts/release.sh`. It contains:
  - the source tree
  - a place file
  - three `.rbxm` models
  - `manifest.json` (versions, file hashes, modules and dependencies, test
    status, pending lists)
  - the full check log

## Studio integration guide

Do these steps only once you decide to integrate. Nothing in the
repository changes Studio by itself.

1. **Location.** The project is in `HorrorKit/`, in the project files and
   on GitHub (`dewanerajab/roblox_universal_horror_kit`, branch `main`). The
   release zip is `HorrorKit-1.0.0.zip`.
2. **Import.** Pick one of these:
   - Rojo 7.6.1: run `rojo serve` and connect the Rojo plugin.
   - Insert the three `.rbxm` models (Installation.md, Option B).
   - Open `build/HorrorKit.rbxl`.

   Either way you get three containers:

   | Container | Source |
   |---|---|
   | ReplicatedStorage.HorrorKit | `src/shared` |
   | ServerScriptService.HorrorKitServer | `src/server` |
   | StarterPlayer.StarterPlayerScripts.HorrorKitClient | `src/client` |

3. **Choose a profile** in `HorrorKitServer.Profiles.ActiveProfile`. Use
   DefaultProfile (boots with no gameplay), a preset, or your own copy.
4. **Prepare the place** for the modules you enabled:
   - Tag map parts and set their attributes (MapIntegration.md, and the
     header of each preset).
   - Put entity templates in `ServerStorage.HorrorKitEntities`, rigs in
     `ServerStorage.HorrorKitCharacters`, and rooms in
     `ServerStorage.HorrorKitRooms`.
   - Replace the placeholder asset ids (`rbxassetid://0`).
   - For Progression with DataStore, enable Studio API access.
5. **Play Solo.** The output should show
   `HorrorKit 1.0.0 booting profile ...` and `Kernel Running: ... 0 failed`.
   `ReplicatedStorage.HorrorKitRuntime` should show `HK_Ready = true`.
6. **Run the pending Studio tests** in Status.md, items 1–14. Start with
   boot and handshake (1–4), then the systems your profile uses. Record each
   one as PASS or FAIL in Status.md.

Dependencies: none outside Roblox. There are no Wally packages or external
modules; the framework only uses Roblox services.

## Known limitations

These are the main ones. The full list is in the Known issues section of
Status.md.

- No Studio verification yet. Real networking, physics, pathfinding,
  DataStores, camera and UI behaviour are untested.
- Selene ran with a minimal bundled std. Run `selene generate-roblox-std`
  locally for full API linting.
- Presets need a game's own map, templates, assets and UI. Without them
  they boot with warnings only.
- Systems marked PENDING or PARTIAL in FeatureCoverage.md need game
  modules.
