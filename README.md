# HorrorKit

Universal, modular horror-game framework for Roblox (Luau).

Build very different horror games (survival, escape, chase, stealth,
psychological, co-op, asymmetric, ...) by choosing a **GameProfile**,
enabling **modules**, connecting a **map adapter** and adding your own
modules, without rewriting the Core.

**Version:** 1.1.1 (all phases 0–8, plus Checkpoint, Equipment, Quest and Hallucination; fixes from the first Studio test). See
[docs/Status.md](docs/Status.md) for what is done, tested and pending.

> **Not yet tested in Roblox Studio:** EnvironmentalMemory, Perception, Anticipation,
> Traces, Suspense, Narrative (with Journal versions per player) and `Mimic:ShowDouble`.
> They pass the tests outside Studio only. All of them are off unless your profile
> enables them. What is left to check is in [docs/Status.md](docs/Status.md).

> Developed entirely outside Roblox Studio. Nothing here modifies Studio.
> Integration is a separate, explicit step (docs/Installation.md).

## Quick start

```
rokit install                 # toolchain from rokit.toml
tools/Scripts/check.sh        # format, lint, strict types, tests, build
tools/Scripts/build.sh        # → build/HorrorKit.rbxl
tools/Scripts/release.sh      # → build/release/HorrorKit-<version>.zip + manifest.json
```

## Games built on it

[`games/YangMemanggil`](games/YangMemanggil/README.md) has its own Rojo project
and builds to a separate place file. HorrorKit itself knows nothing about it.

## Write a module

```lua
-- src/server/Modules/Gameplay/CreakyFloor.luau
return {
	Name = "CreakyFloor",
	Dependencies = { "Fear" }, -- starts after Fear; Fear events are declared
	Init = function(self, context)
		context.Trove:Add(context.Events:Subscribe("Fear.LevelChanged", function(player, level)
			context.Logger:Info("%s is now %s", player.Name, level)
		end))
	end,
}
```

Enable it in your profile: `Modules = { Fear = true, CreakyFloor = true }`.

## Documentation

| Doc | Topic |
|---|---|
| [Architecture](docs/Architecture.md) | layers, components, boot sequence |
| [Installation](docs/Installation.md) | toolchain, folder structure, Studio integration |
| [ModuleDevelopment](docs/ModuleDevelopment.md) | writing modules, context, rules |
| [Lifecycle](docs/Lifecycle.md) | Register → Init → Start → Stop → Destroy, failure policies |
| [DependencyManagement](docs/DependencyManagement.md) | dependencies, cycles, ordering |
| [GameProfile](docs/GameProfile.md) | every profile field |
| [Services](docs/Services.md) | PlayerManager, SessionManager, RemoteManager, MapRegistry, Spawn, Interaction |
| [Presets](docs/Presets.md) | five example GameProfiles (escape, psychological, survival, co-op investigation, asymmetric) |
| [Advanced](docs/Advanced.md) | Procedural, AdvancedAI, DynamicEvents, Evidence, Dialogue, Cutscene |
| [Multiplayer](docs/Multiplayer.md) | Roles, PlayerSync, Rounds, Coop, Asymmetric, Spectator |
| [Gameplay](docs/Gameplay.md) | Combat, Stamina, Flashlight, Inventory, Objectives, Puzzle, Stealth, Progression |
| [Presence](docs/Presence.md) | Proximity, Radio, Encounters, Mimic, Journal: separation, false messages and look-alikes |
| [HorrorEngine](docs/HorrorEngine.md) | Fear, Sanity, Jumpscare, Audio, Atmosphere, Entities, AI, Event Director |
| [MapIntegration](docs/MapIntegration.md) | CollectionService tags and attributes |
| [RemoteCommunication](docs/RemoteCommunication.md) | handshake, server authority |
| [Testing](docs/Testing.md) | running and writing tests |
| [APIReference](docs/APIReference.md) | public API |
| [Troubleshooting](docs/Troubleshooting.md) | common errors |
| [Status](docs/Status.md) | done / pending / known issues, audit results |
| [FeatureCoverage](docs/FeatureCoverage.md) | each system in the brief: DONE / PARTIAL / PENDING |
| [ReleaseNotes](docs/ReleaseNotes.md) | release summary and Studio integration guide |
