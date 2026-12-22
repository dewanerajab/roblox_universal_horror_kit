# Gameplay Systems (Phase 4, plus Checkpoint, Equipment and Quest in 1.1.0)

Opt-in server modules in `src/server/Modules/Gameplay/` and the client
`GameplayController` in `src/client/Controllers/Gameplay/`. Each module file
begins with a header comment listing every setting, method, reason and event;
this page is the overview.

```lua
Modules = {
	Combat = true, Stamina = true, Flashlight = true, Inventory = true,
	Objectives = true, Puzzle = true, Stealth = true, Progression = true,
	Checkpoint = true, Equipment = true, Quest = true, -- 1.1.0
},
```

The server decides everything. Clients only send requests (sprint, flashlight,
use item, puzzle input, weapon use) through declared, schema-checked and
rate-limited remotes, and receive their own state.

## Dependency map

| Module | Requires | Optional |
|---|---|---|
| Combat | PlayerManager, RemoteManager | Entities, AI, Inventory |
| Stamina | PlayerManager, RemoteManager | — |
| Flashlight | PlayerManager, RemoteManager | — |
| Inventory | PlayerManager, RemoteManager, MapRegistry | Interaction |
| Objectives | RemoteManager, MapRegistry | SessionManager |
| Puzzle | PlayerManager, RemoteManager, MapRegistry | Inventory, Interaction |
| Stealth | PlayerManager, MapRegistry, RemoteManager | AI, Entities, Interaction |
| Progression | PlayerManager, RemoteManager | — |
| Checkpoint | PlayerManager, MapRegistry, RemoteManager | Spawn, Interaction, SessionManager |
| Equipment | PlayerManager, RemoteManager, Inventory | Combat |
| Quest | PlayerManager, RemoteManager | Inventory, Progression, Dialogue |

## Combat

Health for players (their `Humanoid.Health`) and for entities whose type sets
`Health`. `Damage(target, amount, source?)` with an invulnerability window
(`InvulnerabilityTime`, 0.5 s), `Heal`, `IsDead`, `Stun(entity, seconds)`.
Monster attacks are applied automatically: every `AI.Attack` deals
`entity.Config.Damage` (or `DefaultEntityDamage`, 20). Killed entities are
despawned (`DespawnKilledEntities`).

Weapons are data (`Damage`, `Stun`, `Range`, `Cooldown`, `Item`,
`ConsumeItem`). `UseWeapon(player, id, target?)` checks: alive, known weapon,
owns the item (when Inventory is on), cooldown, real target, range, and no
player targets unless `FriendlyFire` or the target is on an enemy team
(Roles, Phase 5). `SetLethalHandler` (used by Coop) and `Kill` were added in
Phase 5.

## Survival: Stamina and Flashlight

Both are per-player meters (same base as Fear/Sanity), replicated to their
owner.

- **Stamina**: the client asks to sprint; the server sets `SprintSpeed`
  only while the player is moving and has stamina, drains it, and blocks
  sprinting after exhaustion until `MinToSprint`. Regenerates after
  `RegenDelay`.
- **Flashlight**: the meter is the battery. Turning it on creates a
  server SpotLight `HK_Flashlight` in the character (everyone sees it),
  drains `DrainPerSecond`, switches off when empty. `Recharge(player, amount)`
  for battery items.

## Inventory

Item definitions (`Name`, `MaxStack`, `Usable`, `Consume`), `Slots`, and
`StartingItems`. `Give`, `Remove`, `Has`, `Count`, `GetItems`, `CanFit`.
Usable items run a handler registered with `RegisterUse(id, fn)`; one item is
consumed unless the handler returns false or the item has `Consume = false`.

Map pickups (needs Interaction): tag a part `HK_Interactable`
(`HK_Action = "PickupItem"`) and `HK_ItemSpawn` (`HK_ItemId`, optional
`HK_Count`, `HK_Chance`). A full inventory refuses the pickup ("Full").

## Objectives

Ordered, server-wide objectives with `Required` counts, `Requires`
(unlock order), `Optional`, and automatic progress from any framework event
(`Event` + optional `Match` against the event's arguments). Status is
Locked, Active or Completed. `Objectives.AllCompleted` fires once when every
non-optional objective is done; `EndSessionOnComplete` ends the session.
Clients receive the list (`Objectives.List` in client State).

## Puzzle

Built-in types: `Code` (exact match), `Sequence` (ordered inputs, shared
progress, restarts on a wrong input) and `Item` (needs an inventory item).
Add your own with `RegisterType(name, fn(state, player, input))`. Answers
never leave the server. `MaxAttempts` + `LockoutTime` stop brute force per
player. Inputs come from the `Puzzle.Submit` remote (keypads),
Interaction (`HK_Action = "PuzzleStep"` with `HK_Puzzle`, `HK_PuzzleId`,
`HK_Step`; or `"PuzzleItem"`), or server code.

## Stealth

Hiding spots (`HK_HidingSpot`, `HK_Capacity`) used via Interaction
(`HK_Action = "Hide"`, interact again to leave) or `Hide/Unhide`. Hidden
players are invisible to AI (visibility filter, applied even when an entity
does not need line of sight). Hiding fails with "Seen" when a monster
chasing the player is within `RevealDistance`. Moving away
(`UnhideDistance`), dying or respawning reveals the player. The character
gets `HK_Hidden`; positioning the character inside the spot is up to the
game.

`MakeNoise(position, radius, source?)` alerts entities in range: they search
that position (`AI:Alert`).

## Progression

XP curve (`XPBase × XPGrowth^(level-1)`), `MaxLevel`, level `Unlocks`,
manual `Unlock`, and `Stats`. Storage: `DataStore`, `Memory` (default) or
`None`, or a custom store via `SetStore`.

DataStore storage uses `UpdateAsync` with retries, a session lock (JobId +
time, taken over after `LockTimeout`), saves on leave, on
`AutoSaveInterval`, and on shutdown (Kernel Stop runs from
`game:BindToClose`). If loading fails (including a lock held by another
server), the player has no progression that session and nothing is saved
for them, so stored data is not overwritten; `Progression.LoadFailed` lets
the game react.

## Checkpoint (1.1.0)

Saved respawn points. Parts tagged `HK_Checkpoint` (`HK_Id`, optional
`HK_Order`) are reached by touch, or by interaction with `HK_Action =
"Checkpoint"`. A player who reached one respawns there.

- With Spawn enabled, Checkpoint installs `Spawn:SetOverride`, so Spawn
  places the character. Without Spawn, Checkpoint places characters itself.
- `Mode = "Player"` (each player has their own) or `"Shared"` (one for
  everyone, e.g. a co-op safe room).
- `OnlyForward` refuses a checkpoint with a lower `HK_Order`
  (reason `Behind`).
- `ResetOnSessionEnd` (default true) clears checkpoints when the session
  ends.

API: `Set(player?, id)`, `Get(player)`, `GetCFrame(player)`, `Clear(player?)`,
`Respawn(player)`, `GetAll()`.
Events: `Checkpoint.Reached(player?, id, object)`, `Checkpoint.Cleared(player?)`.
Remote: `Checkpoint.Update(id?)` is sent to the owner, or to everyone in
Shared mode.

## Equipment (1.1.0)

Equip slots (`Slots`, default `{ "Hand" }`) for items the player owns in
Inventory. Each `Items` entry names its `Slot` and can also set:

- `Tool`: a held model or Tool cloned from `ServerStorage[ToolFolder]` into
  the character.
- `Attributes`: set on the character while the item is equipped.
- `Weapons`: Combat weapon ids that only work while this item is equipped
  (`RequireEquippedWeapons`, through `Combat:SetWeaponCheck`, reason
  `NotEquipped`).

Behaviour:

- Equipping into a full slot replaces the item there.
- Removing the last copy from the inventory unequips it.
- Everything is applied again after a respawn.
- The character gets `HK_Equipped_<Slot> = itemId`.

Remotes from the client: `Equipment.Equip(itemId)` and
`Equipment.Unequip(slot)`. The owner receives `Equipment.Update(map)`.
API: `Equip`, `Unequip(player, slot, reason?)`, `GetEquipped`, `GetItemIn`,
`IsEquipped`, `GetSlot`.

## Quest (1.1.0)

Per-player quests made of ordered steps. Objectives belong to the whole
server; each quest belongs to one player.

- **Progress.** A step with `Event` (and optional `Match`) advances for the
  first tracked Player in the event's arguments. `ForEveryone` gives it to
  every player on that step. A step without `Event` advances through
  `Progress` or a dialogue action.
- **Statuses.** `Locked` (a `Requires` quest is not done yet), `Available`,
  `Active`, `Completed`.
- **Other options.** `AutoStart`, `Repeatable` and `MaxActive`.
  `ClientAccept` lets the client start a quest with `Quest.Accept`.
  `Abandonable` (default true) lets the client drop it with `Quest.Abandon`.
- **Rewards.** `Items` (Inventory), `XP` (Progression) and `Event`
  (published as `Quest.Reward(name, player)`).
- **Dialogue.** Adds the conditions `QuestAvailable:id`, `QuestActive:id`
  and `QuestCompleted:id`, and the actions `StartQuest:id` and
  `ProgressQuest:id`.

API: `Begin(player, id)` (named Begin because `Start` is a lifecycle
method), `Abandon`, `Progress(player, id, amount?)`, `GetStatus`,
`GetStep`, `GetAll(player)`, `Reset(player)`.
Remote to the owner: `Quest.Update(list)`.

## Client: GameplayController

Writes `Inventory.Items`, `Objectives.List`, `Progression.Data` and
`Stealth.Hidden` to client State, republishes `Puzzle.Result` and
`Puzzle.Solved` as client events, and offers request helpers:
`SetSprinting`, `SetFlashlight`, `UseItem`, `SubmitPuzzle`, `UseWeapon`.
Stamina and Flashlight values arrive through `HorrorStateController`
(`Stamina.Value/Level`, `Flashlight.Value/Level`).

## AI additions used by Phase 4

`AI:Stun(entity, seconds)` pauses the behaviour (state Stunned, then
Search). `AI:Alert(entity, position, searchTime?)` sends idle/patrolling
entities to search a position. `AI:IsHidden(entity, player)` applies the
visibility filters. New events `AI.Stunned`, `AI.Alerted`. PlayerManager now
also publishes `Player.CharacterAdded(player, character)`.
