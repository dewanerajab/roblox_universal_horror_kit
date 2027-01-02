# API Reference (v1.1.1)

`local HorrorKit = require(ReplicatedStorage.HorrorKit)` exposes every class
below. Server-only APIs are marked.

## Kernel

```lua
local kernel = HorrorKit.Kernel.new({
	Environment = "Server",          -- "Server" | "Client" | "Test" (default "Server")
	Config = config,                 -- ConfigManager?; enables profile-driven module flags
	Logger = logger,                 -- Logger?; default Logger at Config Logging.Level
	Events = events, State = state,  -- optional; created and owned by the Kernel if omitted
	FailurePolicy = "Isolate",       -- overrides Config
	SlowCallWarning = 5,             -- seconds
	IsModuleEnabled = function(def) return true end, -- optional override
})
```

| Method | Returns | Notes |
|---|---|---|
| `RegisterModule(def)` | def | errors if invalid, duplicate or after Start |
| `RegisterModules(defs)` | — | |
| `Start()` | KernelReport | runs once; see Lifecycle.md |
| `Stop()` | `{string}` errors | reverse Stop then Destroy; idempotent |
| `GetState()` | string | `Constants.KernelState` |
| `GetModuleState(name)` | string? | `Constants.ModuleState` |
| `GetModule(name)` | module? | only if Initialized/Started |
| `GetStatuses()` | `{ {Name, State, Reason} }` | registration order |
| `GetReport()` | KernelReport? | |
| fields | `Environment`, `Config`, `Logger`, `Events`, `State` | |

## ModuleRegistry

`ModuleRegistry.new()`, `ValidateDefinition(def) -> (ok, errors)`,
`IsValidName(name)`, `:Register(def)`, `:Has(name)`, `:Get(name)`,
`:GetNames()`, `:GetAll()`, `:Count()`, `:Lock()`, `:IsLocked()`.

## DependencyResolver

```lua
local result = DependencyResolver.Resolve(nodes, isEnabled?)
-- result.Order, result.Disabled, result.Skipped[name] = reason, result.Cycles = { {"A","B","A"} }
DependencyResolver.GetDependents(nodes, "A") --> transitive required dependents
```

## ModuleLoader

```lua
ModuleLoader.Discover(container)          --> { ModuleScript }
ModuleLoader.Load(moduleScript)           --> (definition?, error?)
ModuleLoader.LoadFromContainer(container) --> { Definitions, Sources, Errors }
```

## ConfigManager

```lua
ConfigManager.Validate(profile)           --> (ok, errors)
ConfigManager.ApplyDefaults(profile)      --> merged table
local config = ConfigManager.new(profile) -- errors if invalid
config:Get("Settings.MaxPlayers")
config:GetProfile()                       -- server only, frozen
config:IsModuleEnabled(name, default?)
config:IsModuleListed(name)
config:GetListedModules()
config:GetModuleSettings(name)            -- frozen, {} if none
config:GetPublicConfig()                  -- safe for clients
```

## EventManager

```lua
local events = EventManager.new({ Logger = logger, Strict = false })
events:Declare("Fear.Changed")
local connection = events:Subscribe("Fear.Changed", fn)
events:Once("Fear.Changed", fn)
events:Publish("Fear.Changed", ...)
events:Wait("Fear.Changed", timeout?)
events:GetSubscriberCount(name)
events:IsDeclared(name)
EventManager.IsValidName(name)
events:Destroy()
```

## StateManager

```lua
local state = StateManager.new({ Phases = definition? })
state:Get(key) state:Set(key, value) state:Update(key, fn)
state:OnChanged(key, fn(new, old))       --> Connection
state.Changed:Connect(fn(key, new, old))
state:Snapshot()
state:GetPhase() state:CanSetPhase(p) state:SetPhase(p) --> (ok, reason?)
state.PhaseChanged:Connect(fn(new, old))
StateManager.DEFAULT_PHASES
```

## Logger

```lua
local logger = Logger.new({ Level = "Info", Prefix = "HorrorKit", UseDefaultSink = true })
local log = logger:Scope("Fear")
log:Debug(fmt, ...) log:Info(...) log:Warn(...) log:Error(...)
logger:SetLevel("Debug") logger:GetLevel() logger:IsEnabled("Debug")
local remove = logger:AddSink(function(record) end) -- record: Level, Scope, Message, Time
```

## Utilities

| Module | API |
|---|---|
| Signal | `new(onError?)`, `:Connect`, `:Once`, `:Fire`, `:Wait(timeout?)`, `:DisconnectAll`, `:GetListenerCount`, `:Destroy`; Connection `:Disconnect`, `.Connected` |
| Trove | `new()`, `:Add(item)`, `:Remove(item)`, `:Count()`, `:Clean() -> errors`, `:Destroy()` |
| Schema | `String`, `Number`, `Boolean`, `Any`, `Enum`, `Record`, `Map`, `Array`, `Validate(schema, value) -> (ok, errors)`; options `Optional`, `MinLength`, `MaxLength`, `Pattern`, `Enum`, `Min`, `Max`, `Integer`, `AllowExtra`, `Check` |
| Semver | `Parse`, `Compare`, `Satisfies(version, range)`, `IsValidRange` |
| StateMachine | `new({Initial, Transitions})`, `ValidateDefinition`, `:GetState`, `:CanTransition`, `:Transition`, `.Changed`, `:Destroy` |
| TableUtil | `DeepCopy`, `DeepFreeze`, `DeepMerge`, `IsArray`, `GetPath`, `Keys`, `SortedKeys` |
| RateLimiter | `new({Rate, Burst?, Clock?})`, `:Check(key) -> boolean`, `:Forget(key)` |

Schema also has `Schema.Instance({ ClassName? })`; numbers reject `math.huge`
unless `AllowInfinite = true`.

## Built-in services and foundation modules

PlayerManager, SessionManager, RemoteManager, MapRegistry, RemoteClient,
Spawn and Interaction are documented with examples in Services.md,
RemoteCommunication.md and MapIntegration.md.

## Server only

```lua
ServerBoot.Run({
	Profile = profile,                 -- required
	ModulesContainer = folder?,        -- discovered with ModuleLoader
	Modules = { def }?,                -- extra definitions
	IncludeServices = true,            -- register Core/Services built-ins
	RuntimeParent = ReplicatedStorage?,
	Logger = logger?, EncodeJson = fn?, BindToClose = fn?,
}) --> { Kernel, Config, Report, LoadErrors, RuntimeFolder }

RuntimePublisher.Publish(parent, config, ready, encodeJson) --> Folder
```

## Horror engine (server, opt-in modules)

Full settings and behaviour: HorrorEngine.md. Methods are called on the module
returned by `context.GetModule(name)`.

| Module | Methods |
|---|---|
| Hallucination | `Trigger(player, id, force?) -> (ok, reason?)`, `SetEnabled(bool)`, `IsEnabled()`, `Tick(dt)`, `SetSeed(seed)` |
| Proximity | `IsSeparated(player)`, `GetSeparatedTime(player)`, `CanSee(a, b)`, `IsClear(from, to)`, `GetNearest(player)`, `GetDistance(a, b)`, `GetPosition(player)`, `GetZone(player)`, `IsInZone(player, zoneId)`, `IsOccupied(zoneId)`, `GetNearestTo(position) -> (distance, player?)`, `GetZoneLabel(id)`, `GetZonesBetween(player, minAgo, maxAgo)` |
| Radio | `Send({ To, From, Text, Values?, Mimic?, Kind? }) -> (ok, reason?)`, `GetLabel(player)`, `GetLog()` |
| Encounters | `Register(name, definition)`, `Trigger(name, player) -> (ok, reason?)`, `SetEnabled(bool)`, `SetPaused(bool)`, `IsPaused()`, `AddPressure(amount)`, `GetCount(player, name?)`, `GetTeamCount(name)`, `Reset()` |
| Mimic | `ShowFigure(observer, subject, { Line?, OnEnded?, Acts?, Items?, Held?, Duration? }?) -> (ok, reason?)`, `CanShowFigure(observer, subject)`, `ShowWalker(observer, subject, options?)`, `ShowWatcher(observer, subject, options?) -> (ok, reason?, at?)`, `ShowGlimpse(observer, options?)`, `ShowDouble(observer, subject, { Line?, OnEnded?, Dress?, Behavior?, Action?, Quirks?, Level? }?) -> (ok, reason?, quirks?)`, `SetLevel(level)`, `GetLevel()`, `Expose(observer) -> boolean`, `GetImpostor(observer) -> entity?`, `Hide(observer)`, `IsActive(observer)`; event `Mimic.Exposed(entity, player, cause)` |
| Unseen | `Move(id, part, cframe, { Delay?, MaxDistance?, OnApplied? }) -> boolean`, `Change(id, object, apply, { To?, Points?, When?, Delay?, MaxDistance?, OnApplied? }) -> boolean`, `IsWaiting(id)`, `Cancel(id)`; event `Unseen.Applied(id, object)` |
| EnvironmentalMemory | `GetVisits(zoneId, player?) -> number`, `IsOccupied(zoneId) -> boolean`, `Reset()`; events `Memory.Visited(zoneId, visit, player?)`, `Memory.Returned(zoneId, visit, player)`, `Memory.Changed(zoneId, visit, kind, objectId, player?)`, `Memory.Reset()` |
| Perception | `HasVersion(set, version)`, `GetVersion(player, set) -> version?`, `SetVersion(player, set, version?) -> (ok, reason?)`, `SetLayer(player, name, changes?)`, `Reshuffle()`, `SetSeed(seed)`; event `Perception.Assigned(player, set, version?)` |
| Anticipation | `Run(name, player?) -> (ok, reason?)`, `Cancel(name)`, `IsRunning(name)`, `GetFalseCount(name)`, `Reset()`; events `Anticipation.Started`, `Reacted`, `Waiting`, `Resolved`. Guide: Anticipation.md |
| Traces | `SetEnabled(bool)`, `IsEnabled()`, `IsActive(name)`, `GetTimes(name)`, `Hurry(name)`, `Reset()`; events `Traces.Left(name, kind, detail)`, `Traces.Vanished(name, player?)`. Guide: Traces.md |
| Suspense | `GetTension()`, `GetPhase()`, `GetProgress()`, `SetProgress(0..1?)`, `AddTension(amount)`, `SetPhase(phase)`, `SetEnabled(bool)`, `IsEnabled()`, `Reset()`, `Tick(dt)`; event `Suspense.PhaseChanged(phase, previous?, reason)`. Guide: Suspense.md |
| Narrative | `GetClues()`, `GetConflicts()`, `GetScores() -> { [theory]: { For, Against } }`, `GetTruth()`, `SetTruth(theory)`, `OpenChoice() -> (ok, reason?)`, `Choose(player, theory) -> (ok, reason?)`, `Conclude() -> (ok, reason?)`, `IsChoiceOpen()`, `GetResult()`, `Reset()`, `Tick(dt)`; events `Narrative.ClueFound`, `Conflict`, `Collected`, `ChoiceOpened`, `Chosen`, `Concluded`. Guide: Narrative.md |
| Journal | `Add(id, player?) -> (ok, reason?)`, `Has(id)`, `HasEntry(id)`, `GetAll(player?)`, `Reset()` |
| Fear, Sanity | `Get(player)`, `Set(player, value, source?)`, `Add(player, amount, source?)`, `GetLevel(player)`, `GetAverage()`, `GetPlayers()`, `Tick(dt)`, field `Meter` |
| Jumpscare | `Has(id)`, `Trigger(player, id, {Force}?) -> (ok, reason?)`, `TriggerMany(players, id) -> {Player}`, `SetClock(fn)` |
| Audio | `Has(key)`, `PlayAt(key, instance \| Vector3) -> Sound?`, `PlayFor(player, key) -> boolean`, `PlayGlobal(key) -> Sound?`, `SetAmbient(key?) -> boolean`, `GetAmbient()`, `Release(sound)`, `Hush(player, seconds, level?)` |
| Atmosphere | `SetPreset(name, transition?) -> (ok, reason?)`, `GetPreset()`, `HasPreset(name)` |
| Entities | `Spawn(type, at?, model?) -> (Entity?, reason?)`, `Despawn(entity)`, `DespawnAll(type?) -> number`, `Get(id)`, `GetByModel(model)`, `GetAll(type?)`, `SetState(entity, state) -> (ok, reason?)`, `DefineType(name, config)`, `ValidateTemplates() -> {string}` |
| AI | `RegisterBehavior(name, {Update, Start?})`, `GetBrain(entity)`, `GetBehavior(name)`, `GetRoot(entity)`, `CanSee(entity, player)`, `FindTarget(entity, range, requireSight?)`, `DistanceTo(entity, position)`, `MoveTo(entity, position, speed?)`, `AddVisibilityFilter(fn) -> remove`, `Tick(dt)` |
| AI (Phase 4 additions) | `Stun(entity, seconds) -> boolean`, `Alert(entity, position, searchTime?) -> boolean`, `IsHidden(entity, player)` |
| EventDirector | `RegisterEvent(name, handler)`, `Trigger(name, info?) -> (ok, reason?)`, `PickAndRun() -> string?`, `HasEvent(name)`, `SetPaused(bool)`, `IsPaused()`, `Tick(dt)`, `GetTension()`, `SetTensionProvider(fn?)`, `SetRandom(fn)` |

## Gameplay (server, opt-in modules)

Full settings and behaviour: Gameplay.md.

| Module | Methods |
|---|---|
| Combat | `SetWeaponCheck(fn?)` (1.1.0), `SetLethalHandler(fn?)`, `Kill(player, source?)`, `Damage(target, amount, source?) -> (ok, reason?)`, `Heal(player, amount)`, `GetHealth(target)`, `IsDead(player)`, `Stun(entity, seconds)`, `UseWeapon(player, id, target?) -> (ok, reason?)`, `SetClock(fn)` |
| Stamina | meter methods, `SetSprinting(player, bool)`, `IsSprinting(player)`, `IsExhausted(player)` |
| Flashlight | meter methods, `SetOn(player, bool) -> (ok, reason?)`, `IsOn(player)`, `Recharge(player, amount)` |
| Inventory | `Give(player, id, count?) -> (ok, reason?)`, `Remove(player, id, count?)`, `Has`, `Count`, `GetItems`, `CanFit`, `Clear`, `RegisterUse(id, fn)`, `Use(player, id) -> (ok, reason?)`, `GetDefinition(id)`, `SetRandom(fn)` |
| Objectives | `Progress(id, amount?, player?) -> (ok, reason?)`, `Complete(id, player?)`, `Get(id)`, `GetAll()`, `IsCompleted(id)`, `AreAllCompleted()`, `Reset()`, `GetMarkers(id)` |
| Puzzle | `Submit(player, id, input) -> (solved, result)`, `Solve(id, player?)`, `Reset(id)`, `IsSolved(id)`, `GetProgress(id)`, `RegisterType(name, fn)`, `SetClock(fn)` |
| Stealth | `Hide(player, spot) -> (ok, reason?)`, `Unhide(player, reason?)`, `IsHidden(player)`, `GetSpot(player)`, `GetOccupants(spot)`, `MakeNoise(position, radius, source?) -> number`, `Check()` |
| Progression | `AddXP(player, amount, reason?) -> (ok, levelsGained \| reason)`, `GetLevel`, `GetXP`, `XPToNext(level)`, `GetData`, `IsLoaded`, `HasUnlock`, `Unlock`, `IncrementStat`, `GetStat`, `Save(player, release?)`, `SetStore(store)` |
| Checkpoint | `Set(player?, id) -> (ok, reason?)`, `Get(player)`, `GetCFrame(player)`, `Clear(player?)`, `Respawn(player)`, `GetAll()` |
| Equipment | `Equip(player, itemId) -> (ok, reason?)`, `Unequip(player, slot, reason?)`, `GetEquipped(player)`, `GetItemIn(player, slot)`, `IsEquipped(player, itemId)`, `GetSlot(itemId)` |
| Quest | `Begin(player, id) -> (ok, reason?)`, `Abandon(player, id)`, `Progress(player, id, amount?)`, `GetStatus(player, id)`, `GetStep(player, id)`, `GetAll(player)`, `Reset(player)` |

## Multiplayer (server, opt-in modules)

Full settings and behaviour: Multiplayer.md.

| Module | Methods |
|---|---|
| Roles | `Assign(player, role) -> (ok, reason?)`, `GetRole`, `GetTeam`, `GetPlayers(role)`, `GetTeamPlayers(team)`, `AreEnemies(a, b)`, `AutoAssign(players?)`, `HasRole`, `GetRoleConfig`, `SetRandom(fn)` |
| PlayerSync | `Set(player, key, value) -> (ok, reason?)`, `Get(player, key)`, `GetAll(key)`, `AllEqual(key, value, players?)` |
| Rounds | `GetState()`, `ForceStart()`, `EndRound(winner?, reason?)`, `AddCondition(fn) -> remove`, `Tick(dt)` |
| Coop | `IsDowned`, `Down(player, source?)`, `StartRevive(reviver, target) -> (ok, reason?)`, `CancelRevive(target, reason?)`, `Revive(target, reviver?)`, `GetDowns`, `Tick(dt)` |
| Asymmetric | `Attack(player, target) -> (ok, reason?)`, `IsPlayable(player)`, `GetRoleSettings(player)`, `SetClock(fn)` |
| Spectator | `Add(player)`, `Remove(player)`, `IsSpectating`, `GetSpectators()`, `GetTargets(player)`, `Clear()` |

Client: MultiplayerController (`SetSync`, `Revive`, `CancelRevive`,
`MonsterAttack`; State `Round.State`, `Spectator.State`) and
SpectatorController (`Next`, `Previous`, `GetTarget`).

Client: GameplayController (`SetSprinting`, `SetFlashlight`, `UseItem`, `ChooseTheory`,
`SubmitPuzzle`, `UseWeapon`; State `Inventory.Items`, `Objectives.List`,
`Progression.Data`, `Stealth.Hidden`).

Reusable server classes: `PlayerMeter.new(options)` (Track, Untrack,
Get, Set, Add, GetLevel, LevelFor, GetPlayers, GetAverage, Clear) and
`MeterModule.create(spec)` in `server/Core`.

Client controllers (`client/Controllers/Horror`): HallucinationController
(`SetPresenter(kind, fn)`, `Tick(dt)`, `Clear()`; State `Hallucination.Active`), MimicController
(`Tick(dt)`; client event `Mimic.Line(text, model)`), DoubleController (`Tick(dt)`; doubles and impostors, same client event), HorrorStateController
(writes `Fear.Value/Level`, `Sanity.Value/Level` to client State),
JumpscareController (`SetPresenter(fn(id, definition))`, client event
`Jumpscare.Play`), AudioController (client event `Audio.Play`; fades the ambience on the remote `Audio.Hush`).

## Advanced (server, opt-in modules)

Full settings and behaviour: Advanced.md.

| Module | Methods |
|---|---|
| Procedural | `Generate(seed?) -> (ok, layout \| reason)`, `GenerateLayout(seed)`, `Clear()`, `GetLayout()`, `GetRoomAt(x, z)`, `GetFolder()` |
| AdvancedAI | `GetPath(entity) -> { Waypoints, Index, Goal }?`, `InvalidatePath(entity)`; behaviours `Hunter`, `Wanderer` |
| DynamicEvents | `Flicker(duration, interval, group?)`, `Outage(duration, preset?)`, `RestoreLights()`, `IsOutage()`, `SetLight(light, enabled)`, `GetLight(light)`, `Run(name, info?)`, `Tick(dt)`, `SetSeed(seed)` |
| Evidence | `Investigate(player, spot)`, `Collect(player, type)`, `Guess(player, kind)`, `RuleOut(type, bool)`, `GetJournal()`, `GetPossibleKinds()`, `GetAnswer()`, `SetAnswer(kind)`, `NewCase(kind?)` |
| Dialogue | `Begin(player, id, source?)`, `Choose(player, index)`, `End(player, reason?)`, `GetActive(player)`, `SetFlag`, `GetFlag`, `RegisterCondition(name, fn)`, `RegisterAction(name, fn)` |
| Cutscene | `Play(id, players?)`, `Stop(id, reason?)`, `Skip(player)`, `IsWatching(player)`, `Tick(dt)` |

AI (Phase 6 addition): `SetMover(fn?)`, where `fn(entity, position, speed?) -> handled`.
Shared: `HorrorKit.Rng.new(seed)` (`NextUInt`, `NextNumber`, `NextInteger`, `Pick`, `Shuffle`, `Weighted`).

Client: DialogueController (`Choose`, `Close`; State `Dialogue.Current`),
EvidenceController (`Guess`, `RuleOut`; State `Evidence.Journal`),
CutsceneController (`Skip`, `Tick`; State `Cutscene.Playing`, `Cutscene.Subtitle`).

## Client

```lua
ClientBoot.Run({ ControllersContainer?, RuntimeParent?, Timeout?, Logger?, DecodeJson?, IncludeBuiltins? })
--> { Success, Error?, Kernel?, PublicConfig? }
ClientBoot.PUBLIC_CONFIG_KEY  -- "HorrorKit.PublicConfig" in kernel.State
```

## Types

`CoreTypes.ModuleContext`, `CoreTypes.ModuleDefinition`, `CoreTypes.ModuleStatus`,
`CoreTypes.KernelReport`, and `CoreTypes.GameProfile` (Phase 7; editor help for
profiles, see GameProfile.md and Presets.md).

## Constants

`FRAMEWORK_NAME`, `FRAMEWORK_VERSION`, `ModuleState`, `KernelState`,
`FailurePolicy`, `LogLevel`, `Environment`, `GameMode`, `Difficulty`, `Tags`,
`Runtime`, `KernelEvents`.
