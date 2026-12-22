# Built-in Services and Foundation Modules (Phase 2)

## Built-in services

Registered by ServerBoot from `src/server/Core/Services`, **enabled by
default** (disable with `Modules = { Name = false }`).

| Service | Depends on | Purpose |
|---|---|---|
| PlayerManager | — | player lifecycle, per-player Trove |
| SessionManager | PlayerManager | play sessions (match/round/run), drives game phase |
| RemoteManager | PlayerManager (optional) | validated, rate-limited server↔client remotes |
| MapRegistry | — | tag/attribute map objects through adapters |

Client built-in: **RemoteClient** (`src/client/Core`), enabled by default.

### PlayerManager

Events: `Player.Joined(player, record)`, `Player.CharacterAdded(player, character)`, `Player.Leaving(player, record)`,
`Player.Left(userId)`. Existing players are processed in Start, so modules
that subscribe in Init see them.

```lua
local players = context.GetModule("PlayerManager")
players:GetPlayers()          -- join order
players:GetCount()  players:IsActive(player)  players:IsFull()
players:GetRecord(player)     -- { Player, UserId, JoinedAt, Trove, Data }
players:GetPlayerTrove(player):Add(player.CharacterAdded:Connect(fn))
```

Settings: `KickWhenFull` (boolean, default false; uses `Settings.MaxPlayers`),
`FullMessage` (string).

### SessionManager

One active session at a time. Phases move only when the phase machine allows
it (custom `Phases` are respected).

```lua
local sessions = context.GetModule("SessionManager")
local session = sessions:StartSession(participants?) -- default: all tracked players
sessions:EndSession("Escaped")
sessions:GetActiveSession()  sessions:IsParticipant(player)
sessions:AddParticipant(player)  sessions:RemoveParticipant(player)
```

Session: `{ Id, Active, StartedAt, EndedAt, EndReason, Participants, Data }`.
Events: `Session.Started`, `Session.Ended(session, reason)`,
`Session.ParticipantAdded`, `Session.ParticipantRemoved`.

Settings: `AutoStart` (`"Manual"` | `"OnMinPlayers"`), `MinPlayers`,
`AllowLateJoin` (default true), `EndWhenEmpty` (default true, reason
`"Empty"`), `ReturnToLobby` (default true, otherwise phase `Ended`). On
server shutdown the active session ends with reason `"Shutdown"`.

### RemoteManager / RemoteClient

See RemoteCommunication.md.

### MapRegistry

See MapIntegration.md.

## Foundation modules (opt-in)

Located in `src/server/Modules/Foundation`. Enable in the profile.

### Spawn — `Modules = { Spawn = true }`

Uses `HK_PlayerSpawn` objects. With `AutoPosition` (default) every new
character is moved to a spawn point.

```lua
local spawn = context.GetModule("Spawn")
spawn:GetSpawnPoints(group?)        spawn:PickSpawn(player, group?)
spawn:GetSpawnCFrame(player, group?) spawn:PositionCharacter(player, character, group?)
spawn:SetPlayerGroup(player, "Red") spawn:Respawn(player)
spawn:SetOverride(fn(player) -> CFrame?)   -- chosen before spawn points (Checkpoint uses it)
```

Settings: `Strategy` (`Random` | `RoundRobin` | `First`), `DefaultGroup`,
`AutoPosition`, `HeightOffset` (default 3). Events: `Spawn.Positioned`,
`Spawn.NoSpawnPoint`.

### Interaction — `Modules = { Interaction = true }`

Server-authoritative interactions with `HK_Interactable` objects. Prompts
(ProximityPrompt) are created from attributes; clients may also send
`Interaction.Request(instance)`.

```lua
-- in your module: Dependencies = { "Interaction" }
context.GetModule("Interaction"):RegisterAction("OpenDoor", {
	CanInteract = function(player, object) return hasKey(player), "NeedsKey" end, -- optional
	Handler = function(player, object) openDoor(object.Instance) end,
})
```

Server checks: tracked player with a living character, tracked and enabled
Interactable, distance ≤ `HK_MaxDistance` (default 10) + `DistanceTolerance`
(default 2), per-player cooldown (`HK_Cooldown`, default 0.5 s), registered
action, `CanInteract`. Result reasons: `NotTracked`, `NotInteractable`,
`Disabled`, `NoCharacter`, `TooFar`, `Cooldown`, `UnknownAction`, `Denied`
(or your reason), `HandlerError`.

Events: `Interaction.Performed(player, object, action)`,
`Interaction.Rejected(player, instance, reason)`. The client receives
`Interaction.Result(instance, ok, reason)`.

Settings: `DefaultMaxDistance`, `DistanceTolerance`, `DefaultCooldown`,
`CreatePrompts`.
