# Anticipation

> Not yet tested in Roblox Studio, see [Status.md](Status.md).

A sign comes first, then a wait, and then something happens, or nothing does.
Players are afraid of the sign, because they know what it can mean and never
know when it is true. Opt-in: `Modules = { Anticipation = true }`. It needs
EventDirector and Proximity; Audio, Radio and Unseen only for what you use.

## One sign, step by step

| Step | What happens |
|---|---|
| Cue | A sound from a place, a line on the radio, or an event such as a flicker |
| Reacts | The sound falls silent when somebody comes within `StopsAt` of its source |
| Waits | `MinWait` to `MaxWait` seconds of nothing |
| Result | Picked by weight: an event, a small change nobody sees happen, or nothing |

```lua
Modules = { Anticipation = true, EventDirector = true, DynamicEvents = true,
	Proximity = true, Unseen = true, Audio = true },
ModuleSettings = {
	Anticipation = {
		MaxFalse = 2,
		Cues = {
			Bell = {
				Cue = { Kind = "Sound", Sound = "Bell", Group = "Well", StopsAt = 25, Duration = 30 },
				MinWait = 20,
				MaxWait = 60,
				Results = {
					Chase = { Weight = 1, Event = "Ambush" },
					Door = { Weight = 2, Changes = {
						{ Kind = "Move", Object = "Door", To = "DoorOpen" },
					} },
					Nothing = { Weight = 3 },
				},
			},
			Warning = {
				Cue = { Kind = "Radio", From = "Base", Text = "Do not go near the well tonight." },
				Results = { Blackout = { Event = "PowerOutage" }, Nothing = { Weight = 2 } },
			},
		},
	},
	EventDirector = {
		Events = {
			Bell = { Weight = 2, Cooldown = 180 }, -- the sign itself
			Ambush = { Weight = 0 },               -- only after a sign
		},
	},
}
```

Every cue is also an EventDirector event, so the director, an `HK_EventTrigger` with
`HK_Event = "Bell"`, or `Anticipation:Run("Bell", player)` can start it.

## On the map

- `HK_CuePoint` with `HK_Group = "Well"`: a place the sound may come from. One
  at `MinDistance` to `MaxDistance` (40 to 120) from the player is picked. Without a
  `Group` the sound comes from any direction.
- `HK_ChangeObject` and `HK_ChangeTarget` for `Changes`, as in EnvironmentalMemory.md.
  They are made while nobody looks, and taken back when the session ends.

`examples/EmptyHouse` has a road lamp whose flicker is a sign, next to the traces of
Traces.md.

## Keeping a sign worth fearing

- After `MaxFalse` empty results in a row the next one is real. With `MaxFalse = 0` a
  sign never lies. Good numbers come from playtests, not from this kit.
- A result that cannot happen (cooldown, no spawn near) is replaced by another.
- Use one sound for one cue only, and let its results fit together. A sign that
  can mean everything means nothing.
- Use a looped sound for `StopsAt`: the silence is what players notice.
- Only one sign runs at a time. Raise `MaxActive` if they may overlap.

Events for your own code: `Anticipation.Started(name, player, position?)`,
`Anticipation.Reacted(name, player)`, `Anticipation.Waiting(name, seconds)` and
`Anticipation.Resolved(name, result, player, happened)`.
