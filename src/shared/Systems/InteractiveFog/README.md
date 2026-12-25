# Interactive Fog

Fog around every player that is pushed aside by their bodies, drags along with
their movement and slowly closes again. Every client draws the fog of every
player it can see, so players see each other's reactions.

**Test status:** simulation tests pass outside Studio. Three rounds of Studio
tests (PC) confirmed that players see each other's fog react, that the path
opens in first person, that walls and doors work, and that respawn, leaving,
`Reset()` and stairs are safe. Frames per second while walking in first person
on a weak PC: 45 without fog, 38 in Ground, 31 in FullBody. The softer edges at
floors and walls, the darker colours and the look beyond 70 studs are newer
than those tests. Phones and three or more players are untested.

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
- The fog opens slightly ahead of a body. For your own character in first
  person it opens further ahead, because the ground right at your feet is
  outside the view. Other players see the normal reaction.
- Fog stays on the character's side of walls. It flows around pillars and
  other obstacles up to about 8 studs wide and over anything lower than 4.5.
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

If you call `Start` or `FollowServer` from your own LocalScript, keep it in
`StarterPlayerScripts`, or in a ScreenGui with `ResetOnSpawn = false`. A script
that Roblox removes on respawn takes the fog's update loop with it, and the fog
freezes. The HorrorKit client is not affected.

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
| `Color`, `LightInfluence`, `Texture` | dark grey, `1`, Roblox smoke | Look |
| `Modes` | `Ground`, `FullBody` | Layout per mode: spacing, layer heights, sizes, reach, limbs, wake |

`DistanceQuality` is a list ordered by `MaxDistance` (camera to character).
Beyond the last tier there is no fog.

| Tier | Up to | RadiusScale | SizeScale | OpacityScale | Brightness | UpdateEvery | Limbs | Wake |
|---|---|---|---|---|---|---|---|---|
| 1 | 70 | 1 | 1 | 0.7 | 1 | 1 | yes | yes |
| 2 | 150 | 1 | 1.4 | 0.6 | 0.85 | 2 | no | no |
| 3 | 300 | 0.9 | 1.4 | 0.5 | 0.75 | 4 | no | no |

Players must not look like white clumps, so the fog is dark grey, gets darker
and fainter with distance (`Brightness`, `OpacityScale`), has an irregular
outline, and slopes down away from the body. The same settings limit how far
the reaction can be read: clearly nearby, faintly around 100 studs, and only a
hint beyond. Raise `Brightness` and `OpacityScale` of tiers 2 and 3 for a
clearer signal at the price of a paler patch around each player.

The colours suit dark scenes. On a bright map pass a lighter `Color`, for
example `{ 190, 195, 200 }`; in a dark one that colour is what makes clumps.

`SizeScale` enlarges puffs so they blend better; their opacity is lowered to
match. `OpacityScale` is the opacity at `MaxDistance`; it blends smoothly from the tier
before (from 1 at the camera). `MaxLayers` limits the layers. `Stride = 2` uses every second cell with larger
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
- Raycasts run only while planning, at most ten times per second: up to 24
  ground checks and 24 wall checks (1 to 5 rays each, 4 more for a new cell)
  per plan.
- Standing still: calm puffs update four times less often and no
  raycasts run, except a recheck every 3 seconds of cells behind a wall.
- Large transparent particles cost GPU fill rate, far more than script time.
  Puffs within 3.5 studs of the camera would cover the whole screen, so they
  are not drawn at all; invisible puffs (`Density = 0`) are not drawn either.
- Estimated drawing, in full screens of particles (third person, walking):
  Graveyard about 2.3, DenseFog about 4.9. FullBody costs about twice Ground.
- For weak devices lower, in this order: `FogRadius`, `ParticlesPerPuff`,
  `SizeMin`/`SizeMax`, `FullBody` → `Ground`; for phones `MobileQuality`.
  `Density` changes opacity only and does not make it faster (except 0).

## Limitations

- Puffs move, single particles do not; very fine swirls are not possible.
- Fog finds the ground when a cell appears. It does not follow moving
  platforms.
- Particles are flat images. Puffs keep about 2.4 studs from walls and are drawn
  slightly towards the camera to hide where they meet a surface, but Roblox has
  no soft particles, so a faint straight line can remain from some angles.
- Walls need `CanCollide = true` to hold fog. A puff is several studs wide, so
  in tight corners a soft edge can still show through a thin wall, and a door
  that opens lets fog in after up to 3 seconds.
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
