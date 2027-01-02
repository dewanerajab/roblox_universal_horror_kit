# Multiplayer (Phase 5)

Opt-in server modules in `src/server/Modules/Multiplayer/` and two client
controllers in `src/client/Controllers/Multiplayer/`. Every module file starts
with a header comment that lists all settings, methods, reasons and events.

```lua
Modules = {
	Roles = true, PlayerSync = true, Rounds = true,
	Coop = true, Asymmetric = true, Spectator = true,
	Combat = true, -- needed by Coop and Asymmetric
},
```

## Dependency map

| Module | Requires | Optional |
|---|---|---|
| Roles | PlayerManager | — |
| PlayerSync | PlayerManager, RemoteManager | — |
| Rounds | PlayerManager, SessionManager, RemoteManager | Roles, PlayerSync, Combat, Coop, Objectives |
| Coop | PlayerManager, RemoteManager, Combat | Roles, AI |
| Asymmetric | PlayerManager, RemoteManager, Roles, Combat | AI |
| Spectator | PlayerManager, RemoteManager | Roles, Rounds, Combat, Coop |

## Roles (roles and teams)

Roles have an optional `Team` (default: the role name), `Min` and `Max`.
Everyone gets `DefaultRole` on join. `AutoAssign` (and every round start when
`AssignOnRoundStart`) fills each role's `Min` with random players, then gives
the rest `DefaultRole`. Roles reset after a round (`ResetOnRoundEnd`).
The role and team are Player attributes `HK_Role` and `HK_Team`, so every
client sees them. Players on different teams are enemies: Combat lets
enemies hit each other with weapons even without `FriendlyFire`.

## PlayerSync (public per-player values)

Declared keys (`boolean`, `number`, `string` with limits) stored as Player
attributes `HK_<Key>`. Keys marked `ClientWritable` can be changed by their
owner through a checked, rate-limited remote (lobby Ready, emotes,
character choice). `AllEqual("Ready", true)` checks everyone.

## Rounds (round loop)

`Waiting → Intermission → Playing → Results → Waiting` (or `Finished` after
`MaxRounds`). A round starts when there are `MinPlayers` (and everyone is
Ready when `RequireReady`), after `IntermissionTime`. Each round is one
SessionManager session; keep SessionManager `AutoStart = "Manual"`.
`Round.Starting(players)` is published first (Roles assigns roles,
Objectives reset), then `Round.Started`.

Ways a round ends: all objectives done (`ObjectivesWinner`), no survivor up
(`NoSurvivorsWinner`; survivors are players on `SurvivorTeam`, or everyone
without Roles; "up" means alive and not downed), a custom condition
(`AddCondition`), time up (`TimeUpWinner`, none by default), `EndRound`, or
the session ending another way. Clients get `Round.State` (phase, seconds
left, round, winner, reason) once per second and on every phase change.

## Coop (downed and revive)

With Coop on, lethal damage downs a player instead of killing them
(Combat lethal handler): health `DownedHealth`, speed `DownedWalkSpeed`,
character attribute `HK_Downed`. A teammate within `ReviveDistance` revives
them in `ReviveTime` seconds (`Coop.Revive` remote or `StartRevive`), shown
as `HK_ReviveProgress`. Moving away, being downed or dying cancels the
revive. A downed player bleeds out after `BleedOutTime`. Lethal damage to a
downed player kills (`FinishDowned`); after `MaxDowns` downs the next lethal
hit kills. AI monsters ignore downed players (`DownedIgnoredByAI`).
`Coop.TeamWiped(team)` fires when a whole team is down or dead.

## Asymmetric (players as monsters)

For roles listed in `Asymmetric.Roles`, the server applies `WalkSpeed` and
`MaxHealth` on role change and on every respawn, marks the character
`HK_PlayableRole`, and can swap the character for a rig from
`ServerStorage.HorrorKitCharacters` (`CharacterTemplate`). Monster attacks
are server-checked (role, alive, cooldown, enemy team, range) and deal
`Damage` through Combat, so Coop and Rounds react normally. AI monsters
ignore player monsters.

## Spectator

Players who die during a round become spectators (`SpectateOnDeath`,
`OnlyDuringRounds`) and are cleared when the round ends. The server sends
each spectator the players they may watch (alive, not spectating, teammates
only unless `AllowEnemyTargets`). The client `SpectatorController` moves the
camera (`Next`, `Previous`, `GetTarget`) and returns it to the local
character afterwards. Roblox respawns dead players by default; for "out until
the round ends", set `Players.CharacterAutoLoads = false` and spawn players
at round start.

## Client controllers

- **MultiplayerController**: client State `Round.State`, `Spectator.State`;
  requests `SetSync(key, value)`, `Revive(player)`, `CancelRevive()`,
  `MonsterAttack(target)`.
- **SpectatorController**: camera control for spectators, client event
  `Spectator.TargetChanged(player?)`.

## Example: 4v1 asymmetric round game

```lua
Modules = { Roles = true, Rounds = true, Combat = true, Coop = true,
	Asymmetric = true, Spectator = true, PlayerSync = true, Objectives = true },
ModuleSettings = {
	SessionManager = { AutoStart = "Manual" },
	Roles = { DefaultRole = "Survivor", Roles = {
		Survivor = { Team = "Survivors" },
		Killer = { Team = "Monsters", Min = 1, Max = 1 },
	} },
	Asymmetric = { Roles = { Killer = { WalkSpeed = 20, Damage = 50, AttackRange = 6, AttackCooldown = 2 } } },
	PlayerSync = { Keys = { Ready = { Type = "boolean", ClientWritable = true, Default = false } } },
	Rounds = { MinPlayers = 2, RequireReady = true, RoundTime = 600, TimeUpWinner = "Monsters" },
	Objectives = { List = { { Id = "Generators", Required = 5, Event = "Puzzle.Solved" }, { Id = "Escape", Requires = { "Generators" } } } },
},
```

## Rooms and PlaceTravel (lobby servers)

`Rooms` keeps a fixed number of rooms in one lobby server. The first player in
a room leads it, sets the limit, access and choice (for example a chapter),
and starts the countdown once everyone is ready. When it ends,
`Rooms.Departing(id, members, choice)` is published and the game decides what
happens; call `Rooms:Reopen(id)` when it fails.

`PlaceTravel:Send(players, { PlaceId, Data })` moves a group to a new reserved
server of a place in the same experience. It retries, and publishes
`PlaceTravel.Failed(player, reason)` when a player cannot be moved. `Data` is
readable by clients; do not trust it.

`ServerId = "..."` sends players into the private server with that id instead of a
new one, for somebody who lost the connection; the id is `game.PrivateServerId`
there. `Public = true` sends them to any public server of the place.

Not covered yet: returning to a running server after a disconnect. Settings,
reasons and events are listed at the top of each module.
