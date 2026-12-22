# Installation and Studio Integration Guide

> HorrorKit is developed outside Roblox Studio. Do not import it into a place
> until you decide to integrate. Nothing in this repository modifies Studio.

## Requirements

| Tool | Version used | Needed for |
|---|---|---|
| Rojo | 7.6.1 | building / syncing into Studio |
| Lune | 0.10.4 | running tests outside Studio |
| luau-lsp | 1.71.0 | strict type checking |
| Selene | 0.29.0 | linting |
| StyLua | 2.7.0 | formatting |

Install all of them with [Rokit](https://github.com/rojo-rbx/rokit):
`rokit install` (reads `rokit.toml`).

## Folder structure

```
HorrorKit/
├── default.project.json      Rojo project (maps src/ to the DataModel)
├── rokit.toml                pinned toolchain
├── selene.toml, stylua.toml  lint / format config
├── README.md, CHANGELOG.md, LICENSE
├── docs/                     this documentation
├── src/
│   ├── shared/               → ReplicatedStorage.HorrorKit
│   │   ├── init.luau         public API entry point
│   │   ├── Core/             Kernel, ModuleRegistry, ModuleLoader, DependencyResolver,
│   │   │                     ConfigManager, EventManager, StateManager, Logger
│   │   ├── Utilities/        Signal, Trove, Schema, Semver, StateMachine, TableUtil, RateLimiter, Rng
│   │   ├── Types/            CoreTypes
│   │   ├── Constants/        Constants
│   │   └── Config/           FrameworkDefaults, GameProfileSchema, MapTags
│   ├── server/               → ServerScriptService.HorrorKitServer
│   │   ├── Bootstrap.server.luau
│   │   ├── Core/             ServerBoot, RuntimePublisher, PlayerMeter, MeterModule
│   │   │   └── Services/     PlayerManager, SessionManager, RemoteManager, MapRegistry
│   │   ├── Modules/          Foundation/ (Spawn, Interaction), Horror/ (Fear, Sanity, Hallucination,
│   │   │                     Jumpscare, Audio, Atmosphere, Entities, AI, EventDirector), Gameplay/
│   │   │                     (Combat, Stamina, Flashlight, Inventory, Objectives, Puzzle, Stealth,
│   │   │                     Progression, Checkpoint, Equipment, Quest), Multiplayer/ (Roles, PlayerSync, Rounds, Coop,
│   │   │                     Asymmetric, Spectator), Advanced/ (Procedural, AdvancedAI,
│   │   │                     DynamicEvents, Evidence, Dialogue, Cutscene)
│   │   ├── Adapters/         TagMapAdapter
│   │   └── Profiles/         ActiveProfile, DefaultProfile, Presets/ (EscapeHorror,
│   │                         PsychologicalHorror, SurvivalHorror, CoopInvestigation,
│   │                         AsymmetricHorror)
│   ├── client/               → StarterPlayer.StarterPlayerScripts.HorrorKitClient
│   │   ├── Bootstrap.client.luau
│   │   ├── ClientBoot.luau
│   │   ├── Core/             RemoteClient
│   │   ├── Controllers/      Horror/ (HorrorStateController, JumpscareController, AudioController,
│   │   │                     HallucinationController),
│   │   │                     Gameplay/ (GameplayController), Multiplayer/ (MultiplayerController,
│   │   │                     SpectatorController), Advanced/ (DialogueController,
│   │   │                     EvidenceController, CutsceneController)
│   │   └── UI/
│   └── assets/
├── tests/                    Lune test runner, unit + integration specs
└── tools/                    test/build/check scripts, validation config
```

Folders that only contain a README.md are not created by Rojo (Rojo ignores
`.md`). The loaders handle a missing `Modules` or `Controllers` folder.

## Option A: Rojo (recommended)

Build a place file (no Studio needed):

```
tools/Scripts/build.sh            # → build/HorrorKit.rbxl
```

Or, when you decide to integrate into an existing place, run `rojo serve`
and connect with the Rojo Studio plugin. Rojo syncs only the three mapped
containers listed above.

## Option B: Models from the release package

`HorrorKit-<version>.zip` (built by `tools/Scripts/release.sh`) contains
`models/HorrorKit.rbxm`, `models/HorrorKitServer.rbxm` and
`models/HorrorKitClient.rbxm`. In Studio, insert each one (right-click the
target service > Insert from File) into:

| Model | Parent |
|---|---|
| HorrorKit.rbxm | ReplicatedStorage |
| HorrorKitServer.rbxm | ServerScriptService |
| HorrorKitClient.rbxm | StarterPlayer > StarterPlayerScripts |

`build/HorrorKit.rbxl` in the package is a complete place with the same
three containers.

## Option C: Without Rojo

1. Build the model on any machine with Rojo:
   `rojo build default.project.json -o HorrorKit.rbxl`, open the place and
   copy the three containers.
2. Or recreate by hand: every `.luau` file is a ModuleScript named after the
   file; `*.server.luau` is a Script; `*.client.luau` is a LocalScript;
   `init.luau` makes its folder a ModuleScript (`src/shared` →
   `ReplicatedStorage.HorrorKit` as a ModuleScript with children).

## After integrating

1. Edit `src/server/Profiles/ActiveProfile.luau` to select your profile.
2. Play Solo. Output should show:
   `[HorrorKit][Info][ServerBoot] HorrorKit 1.1.1 booting profile ...` and
   `[HorrorKit][Info][Kernel] Kernel Running: ...`
3. Check `ReplicatedStorage.HorrorKitRuntime` has `HK_Ready = true`.

The Studio-only checks that are still pending are listed in `docs/Status.md`.
