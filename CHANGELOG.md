# Changelog

## Unreleased

Presence modules for psychological co-op horror, and the first prototype of
YANG MEMANGGIL built on them. Run in Studio by script with one and two test
clients. No existing module, kernel or profile behaviour changed.

**Not yet tested in Roblox Studio:** EnvironmentalMemory, Perception, Anticipation,
Traces, Suspense, Narrative, Journal versions per player and `Mimic:ShowDouble` with
Behavior "Attack". They pass the tests outside Studio only, and are off unless a profile
enables them. ShowDouble with "Interact" was run in Studio by script, one player.

### Added
- Proximity (`server/Modules/Multiplayer`): who is separated, who can see
  whom, and a five-minute history of the zones players were in.
- Radio (`server/Modules/Multiplayer`): one-way messages written by the game.
  True and mimic messages look identical to clients; the origin stays on the
  server and no UserId is sent. Optional callsigns instead of names.
- Encounters (`server/Modules/Horror`): rare personal encounters with
  per-player caps and a team gap that only real encounters use up.
- Mimic (`server/Modules/Horror`) and the client MimicController: a teammate's
  look shown to one player, and silhouettes at the edge of the screen. A glimpse the
  camera sweeps away within a quarter second counts as not seen.
  `ShowWatcher` puts somebody in plain sight behind the player, or ahead of
  them while the game covers the screen (`Ahead`, client State `View.Covered`).
  `Manner` changes how a walker or watcher behaves: backwards, turning round, or
  moving along with the player.
  `ShowFigure` takes `Acts` and `Items`: what it does once it is there (walk to things,
  follow, look about, type, jump, swap tools, fire a flash), not only stand and speak.
- Audio: `Equalizer` per sound, so that a sound can be shaped for phone speakers.
- Audio: a finished sound stays for two seconds. Short sounds were removed on the
  server before clients had played them.
- Journal (`server/Modules/Gameplay`): shared findings, each recorded once;
  GameplayController keeps them in client State `Journal.Entries`.
- Rooms (`server/Modules/Multiplayer`): rooms inside one lobby server, with a
  leader, ready, limit, friends-only access and a countdown.
- PlaceTravel (`server/Modules/Multiplayer`): sends a group to a new private
  server and retries failed teleports.
  `ServerId` goes back into a private server that is already running, `Public` to any
  public server of the place. Both not yet tested on live servers.
- `games/YangMemanggil` lobby: dock with six boats, room panel (R), StartMode
  (lobby or chapter in one place). Run in Studio by script with one and two
  clients, see Status.md; a group teleport on live servers is not yet tested.
- Unseen (`server/Modules/Horror`): moves a part only while no player can see
  its old or new place.
- Audio: `Hush(player, seconds, level?)`, `RollOffMinDistance`, `RollOffMode`.
- Mimic: `GlimpseAnywhere` lets a glimpse find its place from the player's
  camera, besides `HK_GlimpseSpot` parts.
- Mimic: figures, walkers and watchers pass for a person. They start only where the
  camera cannot see them, move at their teammate's `WalkSpeed`, turn instead of
  snapping round, hold their tool, and leave on foot around obstacles until they are out
  of sight. Before, they were removed or faded in view, also behind invisible walls.
  `Mimic.Line` now passes the model as well, for a chat bubble above it.
- Mimic: `ShowWalker`, somebody who crosses the distance and is gone when
  something hides them; `Dress` changes the look for solo play.
- Radio: `MimicHintChance` marks a share of the mimic messages for a small
  visible tell on the client. Off by default.
- Map tags `HK_Zone` and `HK_GlimpseSpot`, attributes `HK_Label`, `HK_Entry`.
- `games/YangMemanggil`: own Rojo project, GameProfile, Chapter1 (Area 2),
  radio lines, greybox test map, radio and notebook panels.
- `games/YangMemanggil` Village module: doors and raincoats that change behind
  the player, creaking floors, a distant bell, forest ambience; silence before
  false messages and figures.
- docs/Presence.md.

- EnvironmentalMemory (`server/Modules/Horror`): rooms (`HK_Zone`) that change
  between visits, in stages: objects move, appear or disappear, lights go on or
  off, and an EventDirector event can run on return. Per zone the same for every
  player, or with `Mode = "Player"` different for each.
  Example in `examples/EnvironmentalMemory`, guide in docs/EnvironmentalMemory.md.
- Perception (`server/Modules/Horror`) and the client PerceptionController: the
  same object looks different to each player, split evenly, at random, by role, by
  Sanity or set by the game. Guide in docs/Perception.md.
- Mimic: `ShowDouble`, a teammate's look that stands, comes closer or follows, with
  at least one of nine quirks (`shared/Utilities/Quirks`), from subtle to obvious.
  `Behavior = "Interact"` shows it to one player and cannot harm;
  `"Attack"` sends an impostor everybody sees, which hunts once found out
  (`server/Core/Impostor`, event `Mimic.Exposed`). Client DoubleController.
  Example in `examples/UncannyMimic`, guide in docs/Presence.md.
- Entities: `DefineType(name, config)` and an optional model for `Spawn`. AI:
  `GetBehavior(name)`.
- Anticipation (`server/Modules/Horror`): a sign (sound, radio line or event), a
  random wait, then an event, a small change or nothing. Sounds fall silent when
  somebody comes close, and the number of false signs in a row is limited.
  Guide in docs/Anticipation.md. Map tag `HK_CuePoint`.
- Traces (`server/Modules/Horror`): sounds in places that are empty, lights that go
  out before anybody arrives, and marks that appear unseen. Example in
  `examples/EmptyHouse`, guide in docs/Traces.md.
- Suspense (`server/Modules/Horror`): tension that builds, peaks and lets players
  rest, from fear, chases, separation, progress and time. It paces EventDirector,
  Encounters, Traces, Atmosphere and ambience. Guide in docs/Suspense.md.
- Narrative (`server/Modules/Gameplay`): clues that fit more than one theory,
  conflicts between clues, collections, and a choice at the end with an open, team,
  fixed or random truth. Example in `examples/TwoStories`, guide in docs/Narrative.md.
- Journal: entries with versions that differ per player (`Set`, `Versions`, through
  Perception), `HasEntry(id)`, `GetAll(player?)`. Perception: `HasVersion(set, version)`.
- EventDirector and Encounters: `SetPaused(bool)`, `IsPaused()`.
- Proximity: `IsOccupied(zoneId)`, `GetNearestTo(position)`.
- Audio: `Release(sound)`. EventDirector: `HasEvent(name)`.
- Unseen: `Change(id, object, apply, options?)` for any change to a part or a
  model, with `Points` and `When`. `Move` works as before.
- Proximity: `IsInZone(player, zoneId)`. DynamicEvents: `SetLight`, `GetLight`.
- Map tags `HK_ChangeObject` (`HK_Hidden`) and `HK_ChangeTarget`.

### Changed
- `check.sh`, `analyze.sh`, `test.sh`, `build.sh` and the release manifest
  also cover `games/`.
- Test runtime: optional ray casts against parts, other sourcemaps, parts keep
  Position and CFrame in step, correct `CFrame.lookAt`.

### Fixed
- Mimic: a copy of an R6 character pivoted on its head, so it stood 1.5 studs in the ground.
- Audio: finished sounds and their anchor parts are released at once instead of
  being kept until shutdown.

### Fixed (first Studio run of the prototype)
- Test map: chalk numbers were too small to read, and the light was too dark.
- Notebook button was hidden behind Roblox's player list.

53 new tests (279 total).

## 1.1.1 — 2026-12-22

Bug fixes found in the first Studio integration test. No API changes.

### Fixed
- Spawn and Checkpoint: characters are positioned after the engine has
  placed them (new `Core/CharacterPlacement`), so they no longer end up at
  a SpawnLocation instead of the HorrorKit spawn or checkpoint.
- AdvancedAI: ground waypoints count as reached by horizontal distance
  plus a separate height check, so entities no longer stall at a waypoint
  because the root sits at hip height.
- MapRegistry: no "attribute ... is not used by" warning when another tag
  on the same part uses that attribute (e.g. HK_Interactable + HK_ItemSpawn).

2 new tests (226 total).

## 1.1.0 — 2026-12-22

The four systems left PENDING in 1.0.0. Tested outside Studio only.

### Added
- Checkpoint (`server/Modules/Gameplay`): saved respawn points from
  `HK_Checkpoint` map parts, reached by touch or interaction. Per player or
  shared, forward only, cleared at session end.
- Equipment (`server/Modules/Gameplay`): equip slots for Inventory items,
  held tools cloned into the character, character attributes, applied again
  after respawn, and Combat weapons that only work while equipped.
- Quest (`server/Modules/Gameplay`): per-player quest chains with ordered
  steps driven by events, Requires, AutoStart, Repeatable, MaxActive,
  rewards (items, XP, event) and Dialogue conditions and actions.
- Hallucination (`server/Modules/Horror`) and the client
  HallucinationController: Sanity-driven visions (figures, sounds, screen
  effects, custom) that only the target player sees, OnDepleted, and Fear.
- Hooks: `Spawn:SetOverride(fn)` and `Combat:SetWeaponCheck(fn)`.
- Map tag `HK_Checkpoint`.
- Presets: Escape gains Checkpoint; Survival gains Equipment and a shared
  Checkpoint; Psychological gains Hallucination and a side Quest.
- 10 new tests in `Integration/Extensions.spec.luau`; the all-modules test
  now covers 34 modules (224 tests in total).

### Changed
- Framework version 1.1.0. Profiles targeting `^1.0.0` still boot.

## 1.0.0 — 2026-12-21

Phase 8 (final audit and release). First complete release. Tested outside
Roblox Studio only; Studio integration tests are pending (Status.md).

### Added
- Release tooling: `tools/Scripts/release.sh` builds
  `build/release/HorrorKit-<version>.zip` (source, docs, tests, tools, place
  file, three `.rbxm` models, manifest, check log) from the committed tree.
  `tools/Scripts/manifest.luau` writes `manifest.json`, which records the
  framework version, toolchain, every file with its SHA-256, every module
  with its dependencies, controllers, presets, test results, and the pending
  features and Studio tests.
- docs/FeatureCoverage.md (each system in the brief marked DONE, PARTIAL or
  PENDING) and docs/ReleaseNotes.md (release summary and Studio integration
  guide).
- Integration test that enables all 30 opt-in modules at once (214 total).

### Changed
- Framework version 1.0.0; DefaultProfile and presets target `^1.0.0`.
- Logger: renamed a local that shadowed the Roblox `shared` global.

## 0.7.0 — 2026-12-21

Phase 7 (integration and presets).

### Added
- Five GameProfile presets in `server/Profiles/Presets`: EscapeHorror,
  PsychologicalHorror, SurvivalHorror, CoopInvestigation, AsymmetricHorror.
  Built only from configuration; no Core or module changes.
- `CoreTypes.GameProfile` type for profiles.
- docs/Presets.md. tests/Integration/Presets.spec.luau: every preset boots
  unchanged and plays its core loop; 8 new tests (213 total).

### Changed
- Framework version 0.7.0; DefaultProfile targets `^0.7.0`.

## 0.6.0 — 2026-12-21

Phase 6 (advanced systems).

### Added
- Opt-in advanced modules in `server/Modules/Advanced`: Procedural (grid
  level generation from room templates, seeded), AdvancedAI
  (PathfindingService movement, Hunter and Wanderer behaviours),
  DynamicEvents (LightsFlicker, PowerOutage, DistantSound, Whisper, Ambush
  for EventDirector), Evidence (investigation journal, rule out, guesses),
  Dialogue (server-run branching dialogue, conditions, actions), Cutscene
  (server timeline, camera points, subtitles, skip).
- Client DialogueController, EvidenceController, CutsceneController.
- `Rng` utility (deterministic seeded random), exported as `HorrorKit.Rng`.
- AI: `SetMover(fn?)` movement hook.
- MapTags: HK_Light, HK_CameraPoint, HK_EvidenceSpot; optional
  `HK_Dialogue` on HK_Interactable.
- docs/Advanced.md. Test harness: PathfindingService fake, lights, Camera,
  Model pivots that move their parts, Humanoid jump properties; 20 new tests
  (205 total).

### Changed
- Framework version 0.6.0; DefaultProfile targets `^0.6.0`.

## 0.5.0 — 2026-12-21

Phase 5 (multiplayer).

### Added
- Opt-in multiplayer modules in `server/Modules/Multiplayer`: Roles (roles,
  teams, auto-assign), PlayerSync (public per-player values, Ready), Rounds
  (round loop, win conditions), Coop (downed, revive, bleed out, team
  wipe), Asymmetric (players as monsters, rigs, server-checked attacks),
  Spectator (server-chosen targets).
- Client MultiplayerController and SpectatorController.
- Combat: `SetLethalHandler`, `Kill`; enemy teams (Roles) can hit each
  other with weapons.
- docs/Multiplayer.md. Test harness: workspace.CurrentCamera; 15 new tests
  (185 total).

### Changed
- Framework version 0.5.0; DefaultProfile targets `^0.5.0`.

## 0.4.0 — 2026-12-21

Phase 4 (gameplay systems).

### Added
- Opt-in gameplay modules in `server/Modules/Gameplay`: Combat (player and
  entity health, AI attack damage, weapons, stuns), Stamina and Flashlight
  (survival meters), Inventory (stacks, slots, use handlers, map pickups),
  Objectives (ordered, event-driven), Puzzle (Code, Sequence, Item, custom
  types, lockouts), Stealth (hiding spots, noise), Progression (XP, levels,
  unlocks, stats, DataStore storage with retries and session locking).
- Client GameplayController; HorrorStateController also mirrors Stamina and
  Flashlight.
- AI: `Stun`, `Alert`, `IsHidden`, events `AI.Stunned`, `AI.Alerted`.
- PlayerManager publishes `Player.CharacterAdded(player, character)`.
- MapTags: `HK_Step` on HK_Puzzle, `HK_Count` on HK_ItemSpawn.
- docs/Gameplay.md. Test harness: DataStoreService fake (shared stores,
  injected failures), `game.JobId`, `Humanoid.MoveDirection`; 25 new tests
  (170 total).

### Changed
- Framework version 0.4.0; DefaultProfile targets `^0.4.0`.
- AI visibility filters now also apply when an entity does not require line
  of sight (hidden players are never targeted).
- MeterModule no longer adds RemoteManager as optional when a meter
  requires it.

## 0.3.0 — 2026-12-21

Phase 3 (horror engine).

### Added
- Opt-in horror modules in `server/Modules/Horror`: Fear, Sanity,
  Jumpscare, Audio, Atmosphere, Entities (entity foundation), AI (behaviour
  registry, perception, built-in Stalker), EventDirector (tension-weighted
  scheduling, map touch triggers).
- Reusable `PlayerMeter` and `MeterModule` in `server/Core`.
- Client controllers in `client/Controllers/Horror`: HorrorStateController,
  JumpscareController (replaceable presenter), AudioController.
- docs/HorrorEngine.md.
- Test harness: fake Humanoid, Sound, Lighting, SoundService, ServerStorage,
  TweenService, workspace:Raycast, Touched, Clone; 22 new tests (145 total).

### Changed
- Framework version 0.3.0; DefaultProfile targets `^0.3.0`.
- Selene std declares Color3, Enum, TweenInfo, RaycastParams, UDim2.

## 0.2.0 — 2026-12-21

Phase 2 (world & player foundation).

### Added
- Built-in server services (enabled by default): PlayerManager,
  SessionManager, RemoteManager, MapRegistry. ServerBoot registers them from
  `src/server/Core/Services`.
- RemoteManager: declared remotes with Schema-validated arguments, per-player
  token-bucket rate limits, tracked-sender check, locked declarations,
  protected handlers, rejection stats. Client built-in RemoteClient.
- MapRegistry + TagMapAdapter: CollectionService tags and attributes
  (`Config/MapTags.luau`), validation with typo warnings, runtime tag changes,
  custom adapters, Workspace-only tracking by default.
- Foundation modules (opt-in): Spawn (spawn interface, strategies, groups,
  auto-positioning) and Interaction (server-authoritative interactions,
  ProximityPrompts, remote requests, distance/cooldown/alive checks).
- Utilities: RateLimiter; Schema.Instance and rejection of infinite numbers.
- Test harness: fake Players, CollectionService, RemoteEvent/RemoteFunction
  with network copy semantics, characters; 35 new tests (123 total).
- docs/Services.md; MapIntegration.md and RemoteCommunication.md rewritten.

### Changed
- Framework version 0.2.0; DefaultProfile targets `^0.2.0` (profiles that
  target `^0.1.0` must be updated: 0.x minor versions are not compatible).
- Trove:Add is no longer generic (works around a type-checker issue).

## 0.1.0 — 2026-12-21

Phase 0 (environment) and Phase 1 (Core foundation).

### Added
- Rojo project, toolchain pins (rokit.toml), Selene/StyLua config, strict Luau.
- Core: Kernel (lifecycle, failure policies Isolate/Abort, per-module context
  and Trove), ModuleRegistry, ModuleLoader, DependencyResolver (skip
  propagation, cycle detection, deterministic order), ConfigManager,
  EventManager, StateManager with game-phase machine, Logger.
- Utilities: Signal, Trove, Schema, Semver, StateMachine, TableUtil.
- GameProfile schema, framework defaults, DefaultProfile and ActiveProfile.
- Server bootstrap (ServerBoot, RuntimePublisher) and client bootstrap
  (ClientBoot) with a timeout-safe ready handshake.
- Lune test harness that runs unmodified source against a fake DataModel
  built from the Rojo sourcemap; 88 unit and integration tests.
- Documentation set in docs/.
