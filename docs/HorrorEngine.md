# Horror Engine (Phase 3)

Eight opt-in server modules in `src/server/Modules/Horror/` and three client
controllers in `src/client/Controllers/Horror/`. Enable only what your game
needs in the GameProfile:

```lua
Modules = {
	Fear = true, Sanity = true, Jumpscare = true, Audio = true,
	Atmosphere = true, Entities = true, AI = true, EventDirector = true,
},
```

All decisions are made on the server. Clients receive only their own meter
values, jumpscares addressed to them, and sounds addressed to them. Every
module file starts with a header comment that lists its settings, API and
events; this page is the overview.

## Dependency map

| Module | Requires | Optional |
|---|---|---|
| Fear | PlayerManager | RemoteManager |
| Sanity | PlayerManager | RemoteManager, Fear |
| Jumpscare | PlayerManager, RemoteManager | Fear |
| Audio | RemoteManager | — |
| Atmosphere | — | — |
| Entities | MapRegistry | — |
| AI | Entities, PlayerManager, MapRegistry | Fear |
| EventDirector | MapRegistry, PlayerManager | Fear |

Optional dependencies mean the module works without them and uses them when
they are enabled (for example a jumpscare adds Fear only if Fear is on).

## Fear and Sanity (player meters)

Both are built with `server/Core/MeterModule.luau` on top of
`server/Core/PlayerMeter.luau`, which you can reuse for your own meters
(stamina, battery, oxygen).

| | Fear | Sanity |
|---|---|---|
| Range / start | 0..100, starts 0 | 0..100, starts 100 |
| Levels | Calm 0, Uneasy 25, Scared 50, Terrified 80 | Broken 0, Fractured 25, Shaken 50, Stable 75 |
| Over time | decays `DecayPerSecond` (4) after `DecayDelay` (3 s) without new fear | drains `BaseDrainPerSecond` (0) + `FearDrainPerSecond` (1) × fear ratio; regenerates `RegenPerSecond` (0.5) while Fear is 0 |
| Extra event | — | `Sanity.Depleted(player)` |

Common settings: `Max`, `Initial`, `Levels`, `TickInterval` (0.5 s), `AutoTick`
(true), `Replicate` (true).

API: `Get`, `Set`, `Add(player, amount, source?)`, `GetLevel`, `GetAverage`,
`GetPlayers`, `Tick(dt)`.
Events: `<Name>.Changed`, `<Name>.LevelChanged`, `<Name>.ReachedMin`,
`<Name>.ReachedMax`.
Remote: `<Name>.Update(value, level)` to the owning player only, sent when the
value moves by at least 1 or the level changes. On the client,
`HorrorStateController` writes `Fear.Value`, `Fear.Level`, `Sanity.Value`,
`Sanity.Level` into client State.

## Jumpscare

Jumpscares are data (`Definitions` with `Image`, `Sound`, `Duration`,
`FearAmount`, `Volume`; asset ids must be `rbxassetid://<number>`).
`Trigger(player, id, { Force })` returns `(ok, reason)` with reasons
`Disabled`, `UnknownJumpscare`, `NotTracked`, `Cooldown` (`MinInterval`,
default 20 s per player). `Settings.EnableJumpscares = false` in the profile
turns every jumpscare off. The client `JumpscareController` shows a
full-screen image and plays the sound; replace it with
`SetPresenter(fn(id, definition))`.

## Audio

A sound library in `Sounds` (`SoundId`, `Volume`, `PlaybackSpeed`, `Looped`,
`RollOffMinDistance`, `RollOffMaxDistance`, `RollOffMode`). `PlayAt(key, part | attachment | Vector3)` for 3D
sound, `PlayFor(player, key)` for one player (played by `AudioController`),
`PlayGlobal(key)`, and `SetAmbient(key | nil)` for one looping ambience.
`Hush(player, seconds, level?)` fades that ambience for one player only and
brings it back afterwards: silence as a warning, without a new sound. Set
`RollOffMode = "InverseTapered"` when a 3D sound must end at its maximum distance.
Server-created sounds are named `HK_<key>` and cleaned up two seconds after they
end, so that clients play short ones to the end, or on shutdown.

## Atmosphere

Named Lighting presets (`ClockTime`, `Brightness`, `ExposureCompensation`,
`FogStart`, `FogEnd`, `FogColor`, `Ambient`, `OutdoorAmbient`; colours as
`{ R, G, B }` 0–255). `DefaultPreset` is applied on Start.
`SetPreset(name, transitionSeconds?)` tweens with TweenService when a
transition is given. Event `Atmosphere.PresetChanged(name, previous)`.

## Entities

Templates are Models in `ServerStorage.HorrorKitEntities` (configurable with
`TemplateFolder`). Each type sets `Template`, optional `MaxCount` and
`Behavior`, plus any fields its behaviour reads. `Spawn(type, at?)` accepts a
CFrame, a MapObject, or nothing (picks an `HK_EntitySpawn` whose
`HK_EntityType` matches). Spawned models get `HK_EntityId`, `HK_EntityType`,
`HK_EntityState` attributes and server network ownership. Each entity has a
state machine: Idle, Patrol, Chase, Search, Attack, Stunned. Failure reasons:
`UnknownType`, `NoTemplate`, `MaxCount`, `NoSpawnPoint`.

## AI

`RegisterBehavior(name, { Update = fn(brain, dt, ai), Start = fn? })`; an
entity whose type has `Behavior = name` gets a brain on spawn. A failing
behaviour is logged and does not stop other brains. Perception helpers:
`GetRoot`, `FindTarget(entity, range, requireSight)`, `CanSee` (raycast plus
visibility filters), `AddVisibilityFilter` (for future Stealth/hiding),
`DistanceTo`, `MoveTo`, `IsHidden`. Control: `Stun(entity, seconds)` and
`Alert(entity, position, searchTime?)` (added in Phase 4, used by Combat and
Stealth).

Built-in behaviour **Stalker**: patrols `HK_PathNode` objects (ordered by
`HK_Order`, optionally limited to `PatrolGroup`), chases a visible player in
`DetectionRange`, attacks within `AttackRange`, searches the last known
position for `SearchTime`, then patrols again. Events `AI.TargetSpotted`
(adds `FearOnSpotted` Fear), `AI.TargetLost`, `AI.Attack`. Damage is not
applied by AI; the Combat module (Phase 4) subscribes to `AI.Attack`.

Movement uses `Humanoid:MoveTo` in a straight line by default.
`AI.SetMover(fn?)` (Phase 6) installs a movement hook: `fn(entity, position,
speed?)` returns true when it handled the move. The AdvancedAI module uses
it for PathfindingService paths (Advanced.md).

## Event Director

Scripted horror events are registered by your modules
(`RegisterEvent(name, handler)`) and scheduled by the profile (`Weight`,
`Cooldown`, `MinTension`, `MaxTension`, `Phases`, `Once`). Every `Interval`
seconds (20) the director picks one eligible event by weight. Tension (0–100)
is the average Fear, or your own `SetTensionProvider`. `Trigger(name, info?)`
runs an event manually (cooldown and Once still apply); reasons
`UnknownEvent`, `Cooldown`, `Used`, `HandlerError`.

Map triggers: a BasePart tagged `HK_EventTrigger` with `HK_Event = "<name>"`
runs that event when a player's character touches it (`HK_Once = true` runs
it only once). Event `Director.EventTriggered(name, info)`.

## Hallucination (1.1.0)

Visions that only one player sees or hears, more often as their Sanity
drops (`Dependencies = { Sanity }`). Every `Interval` seconds each player
rolls `Chance`. One vision is then picked by `Weight` among those with
`MaxSanity` >= the player's Sanity that are off `Cooldown`.

Kinds:

- **Figure**: a clone of `ReplicatedStorage[ClientFolder][Template]`, shown
  only on that player's client, `MinDistance` to `MaxDistance` away
  (`Behind` places it behind the character). It disappears after `Duration`,
  or as soon as the camera looks at it (`VanishOnLook`).
- **Sound**: `Audio:PlayFor`.
- **Screen**: a local `Desaturate`, `Blur` or `Tint` effect.
- **Custom**: sends `Data` to a presenter you register with
  `HallucinationController:SetPresenter`.

`FearAmount` adds Fear. `OnDepleted` shows a vision at once when Sanity
reaches 0. The server only sends `Hallucination.Show(id, data)` to the
target player. Nothing is created on the server or seen by others.
API: `Trigger(player, id, force?)`, `SetEnabled`, `IsEnabled`, `Tick(dt)`,
`SetSeed`.

## Example: everything together

```lua
Modules = { Fear = true, Sanity = true, Jumpscare = true, Audio = true,
	Atmosphere = true, Entities = true, AI = true, EventDirector = true, MyScares = true },
ModuleSettings = {
	Entities = { Types = { Stalker = { Template = "Stalker", MaxCount = 1, Behavior = "Stalker" } } },
	Jumpscare = { Definitions = { Face = { Image = "rbxassetid://123", FearAmount = 35 } } },
	Atmosphere = { DefaultPreset = "Night", Presets = { Night = { ClockTime = 0, FogEnd = 120 } } },
	EventDirector = { Events = { Lights = { Weight = 2, Cooldown = 30 } } },
},
```

```lua
-- src/server/Modules/Gameplay/MyScares.luau
return {
	Name = "MyScares",
	Dependencies = { "EventDirector", "Atmosphere", "Entities" },
	Init = function(_, context)
		context.GetModule("EventDirector"):RegisterEvent("Lights", function()
			context.GetModule("Atmosphere"):SetPreset("Night", 0.5)
		end)
	end,
	Start = function(_, context)
		context.GetModule("Entities"):Spawn("Stalker")
	end,
}
```
