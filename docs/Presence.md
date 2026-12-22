# Presence

Modules for co-op horror that works through doubt: is that message, or that
person, really my teammate? All are opt-in and know nothing about any story.
Settings, reasons and events are listed in full at the top of each source file.

| Module | Answers |
|---|---|
| `Multiplayer/Proximity` | Who is separated, who can see whom, where was everyone? |
| `Multiplayer/Radio` | Deliver a line of text to chosen players; remember on the server if it was true |
| `Horror/Encounters` | Is it time for an encounter, and for whom? |
| `Horror/Mimic` | Show one player a figure or a glimpse nobody else sees |
| `Gameplay/Journal` | What has the team found so far? |

They work together, but each can be used alone (Mimic needs Proximity).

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
  for both. The origin exists only in `Radio:GetLog()` and `Radio.Sent` on the
  server, and a mimic record has no `SenderUserId`.
- **The real player and the look-alike never share a view.** Mimic refuses to
  start, and stops, when the real one is near or visible.
- **Nothing here touches Roblox chat.** Radio carries text written by the game,
  in one direction, and players cannot type into it. Keep mimic lines neutral;
  show players a notice that named messages may not be from that person.

## Server and client

The server picks the player, the moment and a figure's path. The camera exists
only on the client, so MimicController decides when a figure or glimpse ends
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
  in clear view. `HK_Enabled = false` keeps a spot closed until a module opens it.
- `HK_Interactable` with `HK_Action = "Document"` and `HK_Entry`: a finding.

A figure needs no markers, only cover 15 to 25 studs ahead of the player with
open ground beside it. Without cover it is refused (`NoPlace`), at no cost.
