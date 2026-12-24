# Interactive Fog

Fog around every player that is pushed aside by their bodies, drags along with
their movement and slowly closes again. Every client draws the fog of every
player it can see, so players see each other's reactions.

**Test status:** simulation tests pass outside Studio. A first two-client
Studio test (PC) confirmed that each player sees the other's fog react in both
modes and that respawn and leaving clean up. It also found a frame rate that
was too low; the lighter version still has to be measured again. Phones, real
server latency and three or more players are untested.

## How it works

Roblox has no API to move single particles. A `ParticleEmitter` with
`LockedToPart = true` does move its living particles together with its
`Attachment`, so the fog is made of many small emitters ("puffs"), and a light
simulation moves their Attachments.

- Puffs stand on a grid fixed in the world. A character walks *through* them;
  cells entering `FogRadius` get a puff, cells leaving it fade out.
- Bodies (and feet or hands when close) create an air flow: outwards in front,
  dragged along beside, curling back behind. Puffs follow it, thin out, and
  drift home at `RecoverySpeed`.
- Speed and limb movement are measured on each client from the characters
  Roblox already replicates. No RemoteEvents. The grid depends only on world
  coordinates, so all clients build the same fog.

| File | Responsibility |
|---|---|
| `init` | Public API, server and client |
| `FogConfig` | Defaults, validation, merging |
| `FogPresets` | Named looks |
| `FogController` | The one Heartbeat loop, when to plan, statistics |
| `FogCharacters` | Players → positions, speeds, limbs, distance tiers |
| `FogField` | Which puffs exist, moving and fading them |
| `FogInteraction` | The physics, pure functions |
| `FogWake` | Wisps torn off beside a moving body |
| `FogRenderer` | Emitter pool; the only file that touches Instances |
| `FogNetworking` | Settings from server to clients, optional persistent characters |

## Installation

With HorrorKit: sync or copy `src/shared`, `src/server` and `src/client` as in
docs/Installation.md, then enable the module in your GameProfile:

```lua
Modules = { InteractiveFog = true },
ModuleSettings = {
	InteractiveFog = { Preset = "Graveyard" },
},
```

If you replace an existing HorrorKit in a place, keep a copy of your own
`Profiles/ActiveProfile` first.

## API

```lua
local Fog = require(ReplicatedStorage.HorrorKit.Systems.InteractiveFog)
```

| Method | |
|---|---|
| `Fog:Start(options?)` | Start; options = `Preset` and any config field. Without options, earlier settings are kept |
| `Fog:Stop()` | Remove everything, including the emitter pool |
| `Fog:SetMode("Ground" \| "FullBody")` | |
| `Fog:SetDensity(0..1)` | |
| `Fog:SetRadius(4..40)` | studs |
| `Fog:SetEnabled(boolean)` | Fade in/out, keeps the pool ready |
| `Fog:ApplyPreset(name)` | `GroundMist`, `Graveyard`, `Swamp`, `Haze`, `DenseFog` |
| `Fog:Reset()` | Back to the `Start` settings, calms the fog |
| `Fog:Configure(options)` | Several config fields at once |
| `Fog:GetConfig()`, `Fog:IsRunning()`, `Fog:GetPresetNames()` | |
| `Fog:GetStats()` | Client: emitters, script time, reaction per player |

`Start` and the setters return `true`, or `false` and a message; an invalid
value changes nothing. Called on the **server** they apply to everyone and to
late joiners. Called on a **client** they apply to that client until the
server's next change. Inside a server module:

```lua
Dependencies = { "InteractiveFog" },
...
function Blackout:Start(context)
	local fog = context.GetModule("InteractiveFog")
	context.Trove:Add(context.Events:Subscribe("Fear.ThresholdReached", function()
		fog:ApplyPreset("DenseFog")
	end))
end
```

A graphics setting for one player (client):

```lua
Fog:Configure({ MaximumActiveEmitters = 60, Density = 0.4 })
```

## Configuration

| Field | Default | Meaning |
|---|---|---|
| `Enabled` | `true` | Fog visible |
| `FogMode` | `"Ground"` | `Ground` (feet to knees) or `FullBody` |
| `FogRadius` | `14` | Studs around each character |
| `Density` | `0.6` | Opacity, 0 to 1 |
| `ParticleLifetime` | `4` | Longest particle life in seconds |
| `ParticleSpeed` | `0.35` | Own movement of particles, studs/s |
| `RecoverySpeed` | `0.6` | How fast fog closes; time is about `1 / RecoverySpeed` seconds |
| `InteractionSensitivity` | `1` | Strength of the reaction, 0 to 3 |
| `MaximumActiveEmitters` | `140` | Hard limit per client, all players together |
| `UpdateInterval` | `1/30` | Seconds between simulation steps; 0 = every frame |
| `DistanceQuality` | 3 tiers | See below |
| `MobileQuality` | `0.55` | On touch devices: multiplies the emitter limit and the fog area |
| `KeepCharactersLoaded` | `false` | See Streaming |
| `Color`, `LightInfluence`, `Texture` | grey, `1`, Roblox smoke | Look |
| `Modes` | `Ground`, `FullBody` | Layout per mode: spacing, layer heights, sizes, reach, limbs, wake |

`DistanceQuality` is a list ordered by `MaxDistance` (camera to character).
Beyond the last tier there is no fog.

| Tier | Up to | RadiusScale | OpacityScale | UpdateEvery | Limbs | Wake |
|---|---|---|---|---|---|---|
| 1 | 70 | 1 | 1 | 1 | yes | yes |
| 2 | 150 | 0.75 | 0.8 | 2 | no | yes |
| 3 | 300 | 0.65 | 0.55 | 4 | no | no |

`MaxLayers` limits the layers. `Stride = 2` uses every second cell with larger
puffs: cheaper, but a straight walk can then pass between puffs without a
reaction, so the default tiers keep 1.

Arrays replace the default completely, so pass every tier you want.

## Streaming

If `StreamingEnabled` removes a distant character from a client, that client
sees neither the character nor its fog; both return together. Characters
normally stay loaded within `StreamingTargetRadius` (default 1024, above the
300 studs of tier 3), but devices with little memory may drop them beyond
`StreamingMinRadius`. If players must always see each other, set
`KeepCharactersLoaded = true`: the server then marks characters `Persistent`.
It is off by default because it affects the whole game: more memory, and every
client always knows where every player is.

## Performance

- One Heartbeat connection for all fog; no script, thread or remote per puff.
- Emitters are pooled and never exceed `MaximumActiveEmitters`. When the limit
  is reached characters share it: everyone keeps the fog near the body and
  loses the outer rings first.
- Raycasts happen only when a cell appears (at most 24 per plan), never per frame.
- Standing still: calm puffs update four times less often and no raycasts run.
- Large transparent particles cost GPU fill rate, far more than script time.
  Puffs within 3.5 studs of the camera would cover the whole screen, so they
  are not drawn at all; invisible puffs (`Density = 0`) are not drawn either.
- Estimated drawing, in full screens of particles (third person, walking):
  Graveyard about 2.5, DenseFog about 5.7. FullBody costs about twice Ground.
- For weak devices lower, in this order: `FogRadius`, `ParticlesPerPuff`,
  `SizeMin`/`SizeMax`, `FullBody` → `Ground`; for phones `MobileQuality`.
  `Density` changes opacity only and does not make it faster (except 0).

## Limitations

- Puffs move, single particles do not; very fine swirls are not possible.
- Fog finds the ground when a cell appears. It does not follow moving
  platforms, and may poke through thin walls.
- Only player characters disturb the fog, not monsters or props.
- Roblox lowers particle rates by itself on low graphics settings.
- Other players' positions arrive with network delay, so their fog reacts as
  late as their character moves on your screen.

## Two-player test in Studio

`examples/InteractiveFogDemo` builds a small test place:

```
rojo build examples/InteractiveFogDemo -o build/InteractiveFogDemo.rbxl
```

1. Open it, choose a local server test with **2 players**, and start it.
2. In window 1 press `0`: that character walks back and forth by itself.
3. In window 2 look at player 1. The fog must part around them, and the
   "disturbed" number on their line must rise while they move and fall after.
4. Swap roles. Then repeat with `2` (FullBody) and at the yellow markers
   (50, 100, 200 studs).
5. Respawn one player and close one window; the other shows no leftover fog.
