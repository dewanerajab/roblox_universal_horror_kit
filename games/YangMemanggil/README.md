# YANG MEMANGGIL

Psychological co-op horror for 1 to 6 players, built on HorrorKit. This folder
holds everything that knows the story; `src/` never refers to it.

**Status: first playtest prototype, Area 2 (Permukiman Kosong) only.** Runs in
Roblox Studio without errors, checked by script with one and two test clients
(2026-12-23). Not yet played by people, so nothing here is confirmed to feel
right.

```
tools/Scripts/build.sh build/YangMemanggil.rbxl games/YangMemanggil/default.project.json
```

This writes a new, separate place file. It does not change any existing place.

| File | Holds |
|---|---|
| `server/GameProfile.luau` | enabled modules and every provisional number |
| `server/Area2.luau` | approved Area 2 texts and chalk numbers |
| `server/RadioLines.luau` | radio lines and how they are assembled |
| `server/Modules/Chapter1.luau` | true reports, Posko hints, the three encounters |
| `server/Modules/Village.luau` | changes behind the player, creaking floors, the bell, forest ambience |
| `server/TestMap.luau` | greybox map, built when the place has no `Area2TestMap` |
| `client/RadioPanel.luau` | radio, objective, caption |
| `client/NotebookPanel.luau` | notebook (J) and opening notice |

## Lobby

A public server is the lobby, the private server a boat travels to is
Chapter 1 (`server/StartMode.luau`). To test the chapter directly in Studio,
set the attribute `StartIn` = "Chapter1" on `ServerScriptService.YangMemanggil`.

| File | Holds |
|---|---|
| `server/LobbyBoot.luau`, `server/LobbyProfile.luau` | start and settings of a lobby server |
| `server/LobbyMap.luau` | greybox dock, built when the place has no `YM_Lobby` |
| `server/Modules/Lobby.luau` | boats, signs and departure |
| `client/LobbyPanel.luau` | room list and controls (R) |

Not in yet:
rejoining after a disconnect, waiting for the whole team, returning to the
lobby, chapter progress, the departure log.

## In this prototype

Six chalk rows (123 against the paper's 124), eight other findings, automatic
true messages, Delayed Message, Familiar Stranger, glimpses, honest hints.

Choices made while building, open to change after the playtest:

- The sender does not see messages sent in their name, true or false.
- Glimpse windows open once their row has been documented.
- Familiar Stranger comes only after the team had a Delayed Message.
- A figure walks back to cover when the player comes within 6 studs.

- After a row is recorded, one closed door in it opens while nobody looks; a
  raincoat hangs somewhere else after the second and the fourth row.
- A bell knocks three times every 60 to 130 seconds from a recorded row that
  is empty at that moment.
- The forest goes silent four seconds before a false message or figure.

Not in yet: Areas 1, 3, 4 and 5, the ending, Panggil Damar, the camera as a
visible tool (findings are held for one second instead), the solo figure, and
closing the server to late joiners.

## Before release

- Ask Roblox about player names in scripted messages. The fallback is
  `Radio = { NameMode = "Callsign" }`.
- Have a reader from Kalimantan check names, taboos and folklore.
