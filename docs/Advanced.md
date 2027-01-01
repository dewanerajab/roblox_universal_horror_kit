# Advanced Systems (Phase 6)

Six opt-in server modules in `server/Modules/Advanced` and three client
controllers in `client/Controllers/Advanced`. Enable a module in the profile
(`Modules = { Procedural = true, ... }`) and configure it under
`ModuleSettings.<Name>`. Every module validates its settings at boot.

| Module | Dependencies | Optional dependencies |
|---|---|---|
| Procedural | none | listens to `Round.Starting` when RegenerateEachRound |
| AdvancedAI | AI, Entities, MapRegistry, PlayerManager | Fear (Hunter scoring), Combat |
| DynamicEvents | EventDirector, MapRegistry, PlayerManager | Audio, Atmosphere, Entities, Sanity, Fear |
| Evidence | PlayerManager, RemoteManager, MapRegistry | Interaction (listens to `Session.Started`) |
| Dialogue | PlayerManager, RemoteManager, MapRegistry | Interaction, Inventory, Objectives |
| Cutscene | PlayerManager, RemoteManager, MapRegistry | Audio |

A missing optional module only disables the feature that uses it.

## Shared utility: Rng

`HorrorKit.Rng.new(seed)` is a small deterministic generator (xorshift32):
`NextUInt()`, `NextNumber(min?, max?)`, `NextInteger(min, max)`,
`Pick(list)`, `Shuffle(list)` (in place), `Weighted(map)` (keys sorted, so
the result only depends on the seed). Procedural, AdvancedAI, DynamicEvents
and Evidence use it so a fixed `Seed` gives the same result every time.

## Procedural

Grid-based level generation from room templates (Models in
`ServerStorage[RoomFolder]`, default `HorrorKitRooms`).

```lua
ModuleSettings = {
	Procedural = {
		CellSize = 60,                -- studs per grid cell (rooms are built to fit one cell)
		MinRooms = 6, MaxRooms = 12,
		Seed = 1234,                  -- optional; same seed = same layout
		StartRoom = "Entrance",
		EndRoom = "Exit",             -- optional, placed at the deepest open exit
		Rooms = {
			Entrance = { Exits = { "N" } },
			Exit = { Exits = { "S" } },
			Hallway = { Exits = { "N", "S" }, Weight = 3 },
			Corner = { Exits = { "N", "E" }, Weight = 2 },
			Hub = { Exits = { "N", "E", "S", "W" }, Weight = 1, Max = 2 },
		},
		GenerateOnStart = true,
		RegenerateEachRound = false,  -- new layout at every Round.Starting
	},
}
```

- Directions are the template's own sides at rotation 0: N = -Z, E = +X,
  S = +Z, W = -X. The model pivot is the cell centre. Rooms are rotated in
  quarter turns to fit; two rooms connect only where both have facing exits.
- After placing a room, children named `HK_Wall_<Dir>` are removed where that
  side is connected and `HK_Door_<Dir>` where it is not. Rooms get attributes
  `HK_RoomTemplate`, `HK_Cell` ("x,z"), `HK_Depth`, `HK_Connected`.
- Tagged parts inside rooms (spawns, items, hiding spots, path nodes...) are
  picked up by MapRegistry like any other map object.
- `Generate` tries up to 10 derived seeds before giving up.

API: `Generate(seed?) -> (ok, layout | reason)`, `GenerateLayout(seed) -> layout`
(pure, no instances), `Clear()`, `GetLayout()`, `GetRoomAt(x, z)`, `GetFolder()`.
Reasons: `NoTemplates`, `MissingTemplate`, `TooFewRooms`.
Events: `Procedural.Generated(layout)`, `Procedural.Cleared()`.

## AdvancedAI

Extends AI (HorrorEngine.md) in two ways.

1. **Pathfinding.** Installs an `AI.SetMover` hook so every entity moves along
   PathfindingService paths (unless its entity type sets `Pathfinding = false`).
   Paths are recomputed when the goal moves more than `RecomputeDistance`,
   when the path is blocked, or when it is finished. If no path exists the
   entity walks straight and `AdvancedAI.PathFailed` is published.
2. **Behaviours** `Hunter` and `Wanderer` (entity type `Behavior = "..."`):
   - **Hunter** roams path nodes in random order, picks the most interesting
     visible player (score = Fear × `FearWeight` − distance), chases and attacks
     like Stalker; after losing the target it checks the last known position,
     then the `SearchNodes` nearest path nodes. Stealth noise sends it searching.
     Type settings: DetectionRange 70, AttackRange 5, AttackCooldown 1.5,
     WalkSpeed 10, ChaseSpeed 20, FearWeight 0.5, SearchNodes 3, SearchTime 10.
   - **Wanderer** never attacks. When it sees a player it stops and stares for
     `StareTime`, adding `StareFear` Fear per second, then roams on or vanishes
     (`VanishAfterStare`). Type settings: DetectionRange 40, WalkSpeed 6,
     StareTime 3, StareFear 8, VanishAfterStare false.

Settings: `Pathfinding` (true), `AgentRadius` 2, `AgentHeight` 5,
`AgentCanJump` true, `RecomputeDistance` 6, `WaypointReach` 3, `Costs`
(PathfindingModifier labels or materials → cost), `Seed`.
API: `GetPath(entity) -> { Waypoints, Index, Goal }?`, `InvalidatePath(entity)`.
Events: `AdvancedAI.PathComputed(entity, count)`, `AdvancedAI.PathFailed(entity, status)`,
`AdvancedAI.Stare(entity, player)`, plus `AI.TargetSpotted` / `AI.TargetLost` /
`AI.Attack` from Hunter. Note: `ComputeAsync` yields, so brains update one after
another.

## DynamicEvents

Ready-made horror events registered with EventDirector. Each key under
`Events` enables one built-in under that name; the director's own `Events`
settings decide when it runs.

```lua
ModuleSettings = {
	DynamicEvents = {
		Events = {
			LightsFlicker = { Duration = 3, Interval = 0.15 },            -- HK_Light objects (optional Group)
			PowerOutage = { Duration = 20, Preset = "Blackout" },          -- lights off (+ Atmosphere preset)
			DistantSound = { Sound = "Scream", MinDistance = 25, MaxDistance = 60 },
			Whisper = { Sound = "Whisper", SanityLoss = 5 },               -- Audio:PlayFor + Sanity
			Ambush = { EntityType = "Stalker", MaxDistance = 60, Lifetime = 30 },
			BasementFlicker = { Kind = "LightsFlicker", Group = "Basement" }, -- reuse a built-in
		},
	},
	EventDirector = { Events = { LightsFlicker = { Weight = 3, Cooldown = 30 }, PowerOutage = { MinTension = 50 } } },
}
```

The target player is the director's `info.Player` (map triggers) or a random
tracked player with a character. Lights are map objects tagged `HK_Light`
(a Light, or a part/model containing Lights; optional `HK_Group`).

API: `Flicker(duration, interval, group?)`, `Outage(duration, preset?)`,
`RestoreLights()`, `IsOutage()`, `SetLight(light, enabled)` (a lasting change
that an outage or flicker in progress will not undo), `GetLight(light)`, `Run(name, info?)`, `Tick(dt)`, `SetSeed(seed)`.
Events: `Dynamic.Started(name, info)`, `Dynamic.Ended(name)`.
Settings: `Events`, `AutoTick` (true), `Seed`.

## Evidence

Investigation gameplay: a hidden answer (the kind of ghost, killer,
creature...) leaves certain types of evidence. Players find evidence, the
shared journal narrows the possible kinds, and the team guesses.

```lua
ModuleSettings = {
	Evidence = {
		Types = { "ColdSpot", "Residue", "Voices", "Prints", "Static" },
		Kinds = {
			Shade = { "ColdSpot", "Prints", "Static" },
			Hollow = { "Residue", "Voices", "Static" },
			Mimic = { "ColdSpot", "Voices", "Prints" },
		},
		MaxGuesses = 1,
		ChooseOn = "Session",   -- "Start" | "Session"
	},
}
```

- The answer never leaves the server while the case is open. Clients get the
  journal (`Evidence.Update`) `{ Found, RuledOut, Possible, GuessesLeft, Status, Answer? }`;
  `Answer` is only filled once `Status` is `Solved` or `Failed`.
- Finding evidence: a part tagged `HK_Interactable` (`HK_Action = "Investigate"`)
  and `HK_EvidenceSpot` (`HK_Evidence = "<type>"`), or `Collect(player, type)`
  from your own tools.
- Remotes from clients: `Evidence.Guess(kind)`, `Evidence.RuleOut(type, bool)`.

API: `Investigate(player, spot)`, `Collect(player, type)`, `Guess(player, kind)`,
`RuleOut(type, bool)`, `GetJournal()`, `GetPossibleKinds()`, `GetAnswer()`,
`SetAnswer(kind)`, `NewCase(kind?)`.
Reasons: `NotASpot`, `Nothing`, `AlreadyFound`, `UnknownType`, `UnknownKind`,
`Closed`, `NoGuessesLeft`, `Wrong`.
Events: `Evidence.CaseOpened`, `Evidence.Found(type, player)`,
`Evidence.WrongGuess(kind, player)`, `Evidence.Solved(kind, player)`, `Evidence.Failed(answer)`.

## Dialogue

Branching conversations run by the server; the client only shows lines and
sends the index of the chosen option.

```lua
ModuleSettings = {
	Dialogue = {
		Dialogues = {
			Caretaker = {
				Start = "hello",
				Nodes = {
					hello = { Speaker = "Caretaker", Text = "You shouldn't be here.",
						Choices = {
							{ Text = "I need the key.", Next = "key", Condition = "NotHasItem:CellarKey" },
							{ Text = "Goodbye." },
						} },
					key = { Speaker = "Caretaker", Text = "Take it. Don't open the cellar.",
						Actions = { "GiveItem:CellarKey", "SetFlag:MetCaretaker" }, Next = "bye" },
					bye = { Speaker = "Caretaker", Text = "..." },
				},
			},
		},
	},
}
```

- Choices whose `Condition` fails are hidden. Without choices, "continue"
  (index 0) goes to `Next` or ends.
- Conditions: `HasItem`, `NotHasItem`, `Flag`, `NotFlag`, `ObjectiveCompleted`,
  `ObjectiveActive`, plus `RegisterCondition(name, fn(player, arg))`.
- Actions: `GiveItem`, `TakeItem`, `SetFlag`, `ClearFlag`, `CompleteObjective`,
  `ProgressObjective`, `Event` (publishes `Dialogue.Event(arg, player)`), plus
  `RegisterAction(name, fn(player, arg))`.
- Broken `Next` links and unknown condition/action names fail at Start.
- Start a dialogue with an `HK_Interactable` that has `HK_Action = "Talk"` and
  `HK_Dialogue = "<id>"`, or `Begin(player, id, source?)`. With a source the
  dialogue ends when the player moves more than `MaxDistance` (15) away.

API: `Begin(player, id, source?)`, `Choose(player, index)`, `End(player, reason?)`,
`GetActive(player)`, `SetFlag`, `GetFlag`, `RegisterCondition`, `RegisterAction`.
(The API uses `Begin` because `Start` is a lifecycle method.)
Remotes: `Dialogue.Show(view)`, `Dialogue.End(reason)` to the player;
`Dialogue.Choose(index)`, `Dialogue.Close()` from the player.
Events: `Dialogue.Started`, `Dialogue.NodeShown`, `Dialogue.Chose`,
`Dialogue.Ended`, `Dialogue.Event`.

## Cutscene

Server-started cutscenes with a timeline. The server picks the watchers,
freezes them (WalkSpeed, JumpHeight, JumpPower), runs gameplay steps and
ends the scene; the client moves the camera and shows subtitles.

```lua
ModuleSettings = {
	Cutscene = {
		Cutscenes = {
			Intro = {
				Length = 8, Skippable = true, FreezePlayers = true,
				Steps = {
					{ At = 0, Camera = "IntroCam1" },               -- HK_CameraPoint with HK_Id = "IntroCam1"
					{ At = 0.5, Subtitle = "The house has been empty for years.", Duration = 3 },
					{ At = 4, Camera = "IntroCam2", Tween = 3 },
					{ At = 5, Sound = "Creak" },                    -- Audio library key, for the watchers
					{ At = 7.5, Event = "IntroDone" },              -- Cutscene.Event("IntroDone", "Intro")
				},
			},
		},
	},
}
```

Camera points are parts tagged `HK_CameraPoint` (CFrame = camera, optional
`HK_FieldOfView`), resolved on the server when the scene starts. If every
watcher skips, the remaining Event steps still run.

API: `Play(id, players?) -> (ok, reason?)`, `Stop(id, reason?)`, `Skip(player)`,
`IsWatching(player)`, `Tick(dt)`. Reasons: `UnknownCutscene`, `MissingCamera`,
`NoPlayers`, `Busy`. Events: `Cutscene.Started(id, players)`,
`Cutscene.Event(name, id)`, `Cutscene.Ended(id, reason)`.

## Client controllers

| Controller | Client State | Methods |
|---|---|---|
| DialogueController | `Dialogue.Current` = `{ Dialogue, Node, Speaker, Text, Choices }` or nil | `Choose(index)`, `Close()` |
| EvidenceController | `Evidence.Journal` | `Guess(kind)`, `RuleOut(type, bool)` |
| CutsceneController | `Cutscene.Playing`, `Cutscene.Subtitle` | `Skip()`, `Tick(dt)`; `AutoRun = false` for tests |

The controllers do not draw UI: bind your own GUI to the State keys.

## Map tags added in Phase 6

| Tag | Attributes |
|---|---|
| `HK_Light` | optional `HK_Group` |
| `HK_CameraPoint` | `HK_Id`, optional `HK_FieldOfView` (1–120) |
| `HK_EvidenceSpot` | `HK_Evidence` (required) |
| `HK_Interactable` | new optional `HK_Dialogue` |

See MapIntegration.md for the full table.
