# HorrorKit

Universal, modular horror-game framework for Roblox (Luau).

Build very different horror games (survival, escape, chase, stealth,
psychological, co-op, asymmetric, ...) by choosing a **GameProfile**,
enabling **modules**, connecting a **map adapter** and adding your own
modules, without rewriting the Core.

**Version:** 0.2.0 (Phases 0–2: Core, world & player foundation). See
[docs/Status.md](docs/Status.md) for what is done, tested and pending.

> Developed entirely outside Roblox Studio. Nothing here modifies Studio.
> Integration is a separate, explicit step (docs/Installation.md).

## Quick start

```
rokit install                 # toolchain from rokit.toml
tools/Scripts/check.sh        # format, lint, strict types, tests, build
tools/Scripts/build.sh        # → build/HorrorKit.rbxl
```

## Write a module

```lua
-- src/server/Modules/Horror/Fear.luau
return {
	Name = "Fear",
	Dependencies = { "Sanity" },
	Init = function(self, context)
		context.Trove:Add(context.Events:Subscribe("Fear.Add", function(player, amount)
			context.State:Update("Fear." .. player.UserId, function(v) return (v or 0) + amount end)
		end))
	end,
}
```

Enable it in your profile: `Modules = { Sanity = true, Fear = true }`.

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
| [MapIntegration](docs/MapIntegration.md) | CollectionService tags and attributes |
| [RemoteCommunication](docs/RemoteCommunication.md) | handshake, server authority |
| [Testing](docs/Testing.md) | running and writing tests |
| [APIReference](docs/APIReference.md) | public API |
| [Troubleshooting](docs/Troubleshooting.md) | common errors |
| [Status](docs/Status.md) | done / pending / known issues |
