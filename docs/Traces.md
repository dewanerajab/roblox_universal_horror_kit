# Traces

> Not yet tested in Roblox Studio, see [Status.md](Status.md).

Something is here, and the players never see it. They find what it leaves behind,
and it is always gone when they arrive. Opt-in: `Modules = { Traces = true }`. It
needs Proximity; Audio for sounds, Unseen for marks.

| Kind | What players notice | What makes it a trace |
|---|---|---|
| `Sound` | Plates in an empty house, humming in the woods | Only while the zone is empty. It stops when somebody comes near, and starts again somewhere else |
| `Light` | A window is lit in the distance | It goes out before anybody gets there |
| `Marks` | Footprints, one more every time they look | Each appears while nobody can see it |

```lua
Modules = { Traces = true, Proximity = true, Unseen = true, Audio = true },
ModuleSettings = {
	Traces = {
		StartDelay = 20,
		Traces = {
			Kitchen = { Kind = "Sound", Zone = "House", Sounds = { "Plates", "Chair" }, MinGap = 30, MaxGap = 90 },
			Humming = { Kind = "Sound", Group = "Woods", Sounds = { "Hum" }, StopsAt = 30 },
			Window = { Kind = "Light", Object = "AtticLamp", Zone = "House", OnFrom = 60, OffAt = 35 },
			Prints = { Kind = "Marks", Objects = { "Print1", "Print2", "Print3" }, MinGap = 10, MaxGap = 40 },
		},
	},
}
```

## On the map

- `HK_Zone` for `Zone`: the house that has to be empty. A sound without a `Group`
  comes from the middle of it.
- `HK_CuePoint` with `HK_Group` for `Group`: places a sound may come from. Put at
  least two far apart, so that it can move away from the player.
- `HK_ChangeObject` for the lamp and for every mark. Marks also get
  `HK_Hidden = true`. Lamps of a `Light` trace are off from the start; do not use them
  in other modules as well.

`examples/EmptyHouse` has a window, footprints and, from Anticipation, a road lamp
whose flicker sometimes means something. Build it with
`rojo build examples/EmptyHouse/default.project.json -o build/EmptyHouseDemo.rbxl`.

## Somebody, not nothing

A place where nothing lives is only empty, and players stop being afraid of it.
Let every trace fit one somebody. Sounds that a person makes at home, prints that
lead to where the player has just been, a lamp that somebody had to switch on.
A few of them, far apart, do more than many.

`Traces:SetEnabled(false)` silences everything for a while, for example during a
chase. Traces start over when a session ends. Events for your own code:
`Traces.Left(name, kind, detail)` and `Traces.Vanished(name, player?)`.
