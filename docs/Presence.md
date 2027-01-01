# Presence

Modules for co-op horror that works through doubt: is that message, or that
person, really my teammate? All are opt-in and know nothing about any story.
Settings, reasons and events are listed in full at the top of each source file.

| Module | Answers |
|---|---|
| `Multiplayer/Proximity` | Who is separated, who can see whom, where was everyone? |
| `Multiplayer/Radio` | Deliver a line of text to chosen players; remember on the server if it was true |
| `Horror/Encounters` | Is it time for an encounter, and for whom? |
| `Horror/Mimic` | Show one player a figure, a distant walker or a glimpse nobody else sees |
| `Horror/Unseen` | Change part of the map only while nobody is looking |
| `Gameplay/Journal` | What has the team found so far? |

They work together, but each can be used alone (Mimic and Unseen need Proximity).

```lua
Modules = { Proximity = true, Radio = true, Encounters = true, Mimic = true, Journal = true, Interaction = true }
```

```lua
-- In a game module's Init, with these modules as Dependencies:
encounters:Register("FamiliarStranger", {
	MaxPerTeam = 2,
	CanRun = function(player) return proximity:IsSeparated(player) end,
	Run = function(player, resolve)
		local ok = mimic:ShowFigure(player, teammate, { Line = "Lost something?", OnEnded = resolve })
		return if ok then "Pending" else false
	end,
})
```

## Rules they enforce

- **Separation, not time, opens the door.** Far away is not enough: a visible
  teammate, near or far, means a player is not separated.
- **A failed encounter is free.** Unlike EventDirector, Encounters returns the
  cap and the gap when Run gives up or the player never saw the figure.
- **The client cannot tell true from false.** Radio sends `{ Id, From, Text }`
  for both, unless a game asks for a tell: `MimicHintChance` adds `Hint = true`
  to that share of the mimics. The origin exists only in `Radio:GetLog()` and `Radio.Sent` on the
  server, and a mimic record has no `SenderUserId`.
- **The real player and the look-alike never share a view.** Mimic refuses to
  start, and sends the look-alike off, when the real one is near or visible.
- **Nobody vanishes in view.** Figures, walkers and watchers start out of sight, leave on
  foot for a place out of sight, and are removed only there. Invisible walls do not count
  as cover. A glimpse is the exception: it is meant to be doubted.
- **Radio is one-way text written by the game.** Players cannot type into it. A
  game may show it in the chat window with `TextChannel:DisplaySystemMessage`,
  but then mark every line (for example `[RADIO]`), so it never passes for
  something a player typed. Keep mimic lines neutral, and show players a notice
  that named messages may not be from that person.

## Changes behind the player

`Unseen:Move(id, part, cframe, { Delay, MaxDistance, OnApplied })` waits until no
living player can see the part at its old or its new place, then moves it. The
check runs on the server with the facing of each character, so it uses a wide
angle (`ViewAngle`, 75 degrees to each side) and refuses anything closer than
`MinDistance`. With `MaxDistance` it also waits for a player to be near, for
changes that should be heard. The move is real and the same for every player;
use Mimic for what only one player may see.

## Server and client

The server picks the player, the moment and a figure's path. The camera exists
only on the client, so MimicController decides when a figure, walker or glimpse ends
and reports `Mimic.Finished(token, seen)`. The report is validated, rate
limited and affects only the encounter budget. If no answer comes, the
encounter counts as seen.

The look is a clone of the character as it is at that moment, placed in
`ReplicatedStorage.HorrorKitMimicRigs` while it is shown, so it also works
with StreamingEnabled. A modified client could notice that folder; it gains
nothing but the surprise.

## Map

- `HK_Zone`: named volumes for `GetZone` and `GetZonesBetween`.
- `HK_GlimpseSpot`: ground points in doorways, windows or between trees. The
  silhouette appears only 12 to 35 studs away, near the edge of the screen and
  in clear view. With `ModuleSettings.Mimic.GlimpseAnywhere = true` the client
  also finds places from its own camera: solid ground at the same distance and
  screen edge, with room to stand and nobody within 10 studs. Spots in range
  keep the first half of the window. `HK_Enabled = false` keeps a spot closed
  until a module opens it.
- `HK_Interactable` with `HK_Action = "Document"` and `HK_Entry`: a finding.

A figure needs no markers, only cover 15 to 25 studs ahead of the player with
open ground beside it. Without cover it is refused (`NoPlace`), at no cost.

A walker (`Mimic:ShowWalker(observer, subject, { Dress, OnEnded })`) needs cover 35
to 70 studs away. It starts out of sight, waits until the player looks that way,
crosses the open ground and never comes out from behind the next cover. It has a
teammate's look under the same rules as a figure. For solo play pass the
observer as the subject and change the rig in `Dress`.

A watcher (`Mimic:ShowWatcher(observer, subject, { Dress, OnEnded, At })`) needs
no cover: it stands 16 to 30 studs behind the player on open ground and waits.
Give the player a reason to turn around, such as a sound. Once seen for over half
a second it walks off when they look away, come close, or after a few seconds.
Pass the returned place as `At` to show teammates the same one.
Of a teammate without `Dress` it is that teammate's double, and follows the rules
of a figure: refused while the real one is near or in view, and leaving when they
come back.
With `Ahead = true` it stands in front of the player instead. It still never pops
up in view: cover the screen for a moment and set the client State `View.Covered`
to true meanwhile, and it is there when the view comes back. Players who never
turn around do not miss this one.

Both take a `Manner`, so that players do not learn what such a figure does:

| Manner | Walker | Watcher |
| --- | --- | --- |
| `Walk` (default) | crosses without a look | turns and walks off |
| `Backward` | crosses with its back first | leaves without turning its back |
| `Turn` | stops halfway and looks for two seconds | stands with its back to the player, turns round slowly, leaves |
| `Mirror` | as `Walk` | moves aside when the player does, and stays up to 9 seconds |
