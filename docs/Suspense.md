# Suspense

> Not yet tested in Roblox Studio, see [Status.md](Status.md).

Horror that never stops gets tiring, and horror that never comes gets boring.
Suspense paces the other modules in three phases. Opt-in:
`Modules = { Suspense = true }`. It needs no other module, but does nothing visible
without at least one of EventDirector, Encounters, Atmosphere or Audio.

| Phase | What happens | Ends |
|---|---|---|
| `Build` | Small events. Tension rises from 0 to `PeakAt` | At `PeakAt` (80), or at once when a chase begins |
| `Peak` | One of `PeakEvents`, and the chase if there is one | After `MinPeak` (10 s) once something big happened and nobody is chased, or after `MaxPeak` (40 s) |
| `Relief` | No automatic events, encounters or traces. Tension falls | After `ReliefTime` (50 s), or with a chase |

```lua
Modules = { Suspense = true, EventDirector = true, DynamicEvents = true, Atmosphere = true, Fear = true },
ModuleSettings = {
	Suspense = {
		BuildTime = 180,
		ReliefTime = 50,
		PeakEvents = {
			{ Event = "PowerOutage" },
			{ Event = "Ambush", MinProgress = 0.4, Weight = 2 }, -- not in the first part
		},
		Phases = {
			Peak = { Preset = "Dark", Transition = 4 },
			Relief = { Preset = "Dusk", Transition = 10, Ambient = "Crickets" },
		},
	},
	EventDirector = {
		Events = {
			DistantKnock = { MaxTension = 50 },
			Flicker = { MinTension = 40 },
			PowerOutage = { Weight = 0 }, -- only as a peak
		},
	},
}
```

## What changes the pace

| In the game | Effect |
|---|---|
| Fear, or else Sanity | Calm players: tension rises up to 1.5 times as fast. Frightened: down to a quarter |
| Average fear of `OverwhelmedAt` (85) for 10 s | Straight to `Relief`, without a peak |
| Somebody is separated (Proximity) | 25 % faster |
| Objectives completed, or `SessionLength` passed | The build takes down to half the time, the relief down to 60 % |
| A jumpscare, an encounter, a player hit or down, an exposed mimic | Tension at once, see `Stimuli`. Not in `Relief` |

Progress is the larger of completed objectives (without optional ones) and time. Set
it yourself with `SetProgress`, for example per chapter.

`Stimuli = { ["MyGame.DoorSlammed"] = 10 }` adds events of your own, and
`["Jumpscare.Triggered"] = 0` turns a default off.

## What it does not do

- It reads what happens in the game. It cannot tell whether somebody is really afraid.
- `Trigger` on EventDirector and Encounters still works in `Relief`, and so does
  everything the map starts. Only automatic choices wait.
- `Anticipation` runs as an EventDirector event, so it waits too. A sign that already
  sounded still ends as planned.
- The starting values need a playtest in your game. Subscribe to
  `Suspense.PhaseChanged(phase, previous, reason)` and print it to see the rhythm.
