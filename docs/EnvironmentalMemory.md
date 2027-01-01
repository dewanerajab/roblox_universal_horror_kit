# EnvironmentalMemory

Rooms that are different when the players come back. The module counts visits to
a zone, waits until the room is empty, and prepares the next visit while nobody
is looking. Every player sees the same room.

```lua
Modules = { Proximity = true, Unseen = true, EnvironmentalMemory = true }
```

## Setting up a room

1. Cover the room with an invisible part: tag `HK_Zone`, attribute
   `HK_Id = "Bedroom"`. A room that is not a box can use several parts with the
   same `HK_Id`.
2. Tag what changes `HK_MemoryObject` and give it an `HK_Id`. Something that
   should only appear later also gets `HK_Hidden = true`; it stays visible in the
   editor.
3. For a move, put a copy of the object where it should end up, tag it
   `HK_MemoryTarget` and give it its own `HK_Id`. It is hidden in the game.
4. Write the stages in the profile:

```lua
EnvironmentalMemory = {
	MinStay = 5,    -- seconds inside before a visit counts
	MinAway = 20,   -- seconds empty before the room changes
	Zones = {
		Bedroom = {
			Stages = {
				{ Visit = 2, Changes = {
					{ Kind = "Move", Object = "Chair", To = "ChairByDoor" },
				} },
				{ Visit = 3, OnReturn = "Whisper", Changes = {
					{ Kind = "Show", Object = "Writing" },
					{ Kind = "LightOff", Object = "Lamp" },
				} },
			},
		},
	},
}
```

`Visit = 2` is what players find the second time they come in. Kinds: `Move`,
`Show`, `Hide`, `LightOn`, `LightOff`. `OnReturn` runs an EventDirector event when
the first player is back inside.

`examples/EnvironmentalMemory` has two finished rooms:
`rojo build examples/EnvironmentalMemory/default.project.json -o build/EnvironmentalMemoryDemo.rbxl`.

## Good to know

- Walking through does not count as a visit, and stepping out for a moment does
  not start a new one. A visit belongs to the team: it ends when everybody has
  left. Dying counts as leaving.
- A change waits while somebody is in the room, closer than
  `Unseen.MinDistance`, or can see the object. If the players come back first,
  it happens the next time the room is empty.
- The server knows where a character faces, not where the camera points. That
  fits first person; for third person set `Unseen.ViewAngle = 180`.
- Do not hide or move what players need to finish. The server log warns when a
  change affects an exit, objective, puzzle, item, evidence, checkpoint or spawn.
- Do not put one `HK_MemoryObject` inside another.
- Lights keep their new state after a `DynamicEvents` outage or flicker.
- At the end of a session everything goes back (`ResetOnSessionEnd`). Visits are
  not saved between sessions.
- Other modules can react to `Memory.Returned(zoneId, visit, player)`, for
  example to add Fear.
