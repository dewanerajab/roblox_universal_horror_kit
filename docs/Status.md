# Project Status — v1.1.1 (Phases 0–8 + 1.1.0 systems + Studio fixes)

Last verified: 2026-12-22 (v1.1.1), with Lune 0.10.4, luau-lsp 1.71.0, Selene 0.29.0,
StyLua 2.7.0, Rojo 7.6.1.

> **Not yet tested in Roblox Studio (1 January 2027):** EnvironmentalMemory, Perception,
> Anticipation, Traces, Suspense, Narrative, Journal versions per player, and
> `Mimic:ShowDouble` with its impostors. 358 tests pass outside Studio. Each
> "Unreleased" section below lists what is still to be checked there.

## Unreleased: Presence modules and the YANG MEMANGGIL prototype

Proximity, Radio, Encounters, Mimic, Unseen, Journal, MimicController and
`games/YangMemanggil` (Area 2). Strict types, lint, build and the full
suite pass (283 tests).

First Studio run, 2026-12-23, driven by script: boots without framework errors;
notice, documenting with E, notebook, objective and radio work with real input;
a glimpse appeared at the screen edge for 0.3 s and left while the view turned.
With two test clients, the delayed message and the figure reached only the
separated player, the figure's feet stood on the floor, it left when looked
away from, and its server rig was removed.

Second Studio run, 2026-12-23, driven by script: with one client, a door in the
recorded row stayed shut while watched and opened with a creak about a second
after the player turned away; a raincoat moved, wood floors creaked, the bell
knocked three times, and the forest faded out and back. With two clients, both
heard silence first, then one got the false message and the other the figure.
PENDING there: whether the volumes feel right to a person.

Third Studio run, 2026-12-23, driven by script: Rooms and PlaceTravel under the
lobby of YANG MEMANGGIL. With one client: join, leave, limit, access, countdown
and a teleport that carried its data. With two clients: leader, ready, a
countdown cancelled by a member, and three failed teleports followed by the room
reopening (Studio refuses teleports in a multi-client test).
PENDING: a group arriving together on a reserved live server.

Fourth Studio run, 2026-12-23, driven by script with one client: `GlimpseAnywhere`
placed silhouettes in the open, on a dock and among trees, 14 to 33 studs away at
71 to 90 percent of the way to the screen edge, each gone within about a second.
A prepared spot inside a building still worked. `MimicHintChance` marked 3 of 4
mimic messages at 0.75.

Studio run, 2027-01-01, driven by script with one client in the village: figures and
watchers that were stared at, looked away from, or chased were never in view in the
frame they appeared or were removed, and a stand-in for the real teammate sent the figure
off on foot. PENDING: two real clients, a phone, a person playing.

Fifth Studio run, 2026-12-23, driven by script: `Mimic:ShowWalker` on the
decorated village map. With one client, walkers crossed 60 to 90 studs away and
were gone after 2 to 4 seconds; a search took 5 to 34 ms on the server. With two
clients the teammate's look reached only the observer. Not seen in Studio: a
walker cut short because the real teammate appears (unit test only).

PENDING in Studio: how the figure looks and walks on screen (R6, accessories,
layered clothing), glimpses and panel layout on phones, 3 to 6 clients, CPU cost
of 15 player pairs sampled twice a second, and a playtest by people.

## Unreleased: EnvironmentalMemory and Perception

Checked outside Studio only. PENDING in Studio: `examples/EnvironmentalMemory`
with one and two players, on a real camera, with real lights and replication, and
with StreamingEnabled. The simulated client shares its instances with the server,
so that two real clients see different things is not shown by any test yet.

## Unreleased: doubles and impostors (Mimic)

Checked outside Studio only. PENDING in Studio, with `examples/UncannyMimic`: the
head and the lean on real R6 and R15 avatars, also with the avatar joint upgrade
(AnimationConstraint instead of Motor6D); walk and idle animations; how an
impostor turns (AlignOrientation) and walks with pathfinding; its look to two real
clients; and a playtest of how well each quirk reads.

## Unreleased: Anticipation and Traces

Checked outside Studio only. PENDING in Studio: `examples/EmptyHouse`; whether a sound that stops is
noticed at `StopsAt` 25, and a playtest of the waits,
of `MaxFalse` and of how close a window light should let players come.

## Unreleased: Suspense and Narrative

Checked outside Studio only. PENDING in Studio: `examples/TwoStories` with one and two
players: both read a different letter, the notebook fits on the screen, the mouse is
free during the choice in first person, and the choice waits for both. PENDING: a
playtest of Suspense with real players. The rates, the
length of each phase and the tension per event are starting values that no player
has tried yet.

## Phases

| Phase | Status |
|---|---|
| 0 Environment & setup | Done |
| 1 Core foundation | Done (tested outside Studio) |
| 2 World & player foundation | Done (tested outside Studio) |
| 3 Horror engine | Done (tested outside Studio) |
| 4 Gameplay systems | Done (tested outside Studio) |
| 5 Multiplayer | Done (tested outside Studio, one process) |
| 6 Advanced systems | Done (tested outside Studio, simulated services) |
| 7 Integration & presets | Done (tested outside Studio, simulated services) |
| 8 Final audit & release | Done (release package built; Studio integration not done, waiting for approval) |

## Release readiness (v1.1.1)

HorrorKit is **ready to be integrated into Roblox Studio for testing**. It
is **not yet verified in Studio**: every check below ran outside Studio,
and the Studio-only checks under "Pending Studio integration tests" are
still open. Integration happens only after explicit approval
(ReleaseNotes.md has the step-by-step guide).

Systems from the brief that are partial or not built are listed in
FeatureCoverage.md. Nothing is PENDING since 1.1.0 (Quest, Equipment,
Checkpoint and Hallucination were added). Item, Resource Management, Health, Dynamic Lighting, Ambient Sound,
Psychological/Paranormal Events, Threat Director, Tension, Social Deduction,
Competitive and HK_Exit are PARTIAL.

## Phase 8 audit

| Check | Result |
|---|---|
| Full test suite | PASS (see totals below) |
| Inter-module integration | PASS: all 34 opt-in modules (1.1.0) boot together with no failure, skip or error and a player joins and leaves; all 5 presets boot and play their loop |
| Dependencies | PASS: no cycles; every `GetModule` call is declared (the Kernel enforces it at runtime and the tests exercise every module); dependency graph recorded in the manifest |
| Configuration | PASS: every module has a SettingsSchema; profile schema rejects unknown fields; presets validated at boot |
| Server-client security | PASS (by review): all 13 client-fireable remotes declare argument schemas (types, lengths, ranges, NaN/inf rejected) and rate limits; RemoteManager drops untracked senders and extra arguments; answers (puzzle codes, evidence answer, dialogue conditions) stay on the server; damage, items, objectives, roles and AI are server-decided |
| Possible errors | PASS (by review): no deprecated `wait`/`spawn`/`delay`, no `_G`, no `loadstring`; every `WaitForChild` has a timeout; every source file is `--!strict`; no TODO/FIXME left |
| Fixes made in the audit | Logger: a local named `shared` shadowed the Roblox global (renamed) |
| Documentation | Updated for every phase; new FeatureCoverage.md and ReleaseNotes.md |
| File completeness | Every file is listed with size and SHA-256 in `manifest.json` |
| Ready for Roblox | `rojo build` produces the place file and three `.rbxm` models |

The security review is a manual code review, not a penetration test against
a live server. Real exploit traffic needs Studio or a live server (pending test 6).

## Fixed in 1.1.1

Three bugs found in the first Studio run of 1.1.0, each with a regression
test (Advanced.spec, WorldPlayer.spec), all PASS:

- Spawn and Checkpoint: characters are positioned after the engine has
  placed them (new `Core/CharacterPlacement`), so they no longer end up at
  a SpawnLocation instead of the HorrorKit spawn or checkpoint.
- AdvancedAI: ground waypoints count as reached by horizontal distance
  plus a separate height check, so entities no longer stall at a waypoint
  because the root sits at hip height.
- MapRegistry: no "attribute ... is not used by" warning when another tag
  on the same part uses that attribute (e.g. HK_Interactable + HK_ItemSpawn).

## Added in 1.1.0

Checkpoint, Equipment, Quest (Gameplay), Hallucination (Horror) and the
client HallucinationController; hooks `Spawn:SetOverride` and
`Combat:SetWeaponCheck`; map tag HK_Checkpoint; presets extended (Escape:
Checkpoint; Survival: Equipment, shared Checkpoint; Psychological:
Hallucination, Quest). Nothing in the Core changed.

1.1.0 specific (Extensions.spec, simulated in one process):

| Area | Status |
|---|---|
| Checkpoint: touch and interaction, respawn at the checkpoint through Spawn's override, forward only, unknown ids, per player, cleared at session end; Shared mode without Spawn, client update | PASS |
| Equipment: needs the item, slots, replacing, held tool clone, attributes, re-applied after respawn, unequip when the item is removed, client remotes, Combat weapons only while equipped, boot validation | PASS / PENDING (holding a real Tool in Studio) |
| Quest: per-player progress from events (other players' events ignored), ordered steps, dialogue conditions and actions, MaxActive, rewards (items, XP, event), Requires + AutoStart, ForEveryone, ClientAccept, Abandon, boot validation | PASS |
| Hallucination: only players under MaxSanity, weighted pick, cooldown, sound via Audio to that player only, disabled switch, figure placed behind within range on that client only, vanishes when looked at, screen effect, Fear added, OnDepleted, boot validation | PASS / PENDING (look and feel in Studio) |

## Implemented in Phase 8

Final audit (above), `docs/FeatureCoverage.md` (brief vs. built),
`docs/ReleaseNotes.md` (release and Studio integration guide), release
tooling `tools/Scripts/release.sh` and `tools/Scripts/manifest.luau`
(manifest with framework version, file hashes, modules and dependencies,
test status, pending lists), an all-modules integration test.

## Implemented in Phase 7

Five GameProfile presets in `server/Profiles/Presets`: EscapeHorror,
PsychologicalHorror, SurvivalHorror, CoopInvestigation, AsymmetricHorror.
They differ only in configuration (modules, module settings, game mode);
no Core or module code was changed for them. `CoreTypes.GameProfile` type
for editor help. See Presets.md.

## Implemented in Phase 6

Procedural (grid level generation from room templates), AdvancedAI
(PathfindingService movement, Hunter and Wanderer behaviours),
DynamicEvents (light flicker, power outage, distant sound, whisper, ambush
for EventDirector), Evidence (investigation journal and guesses),
Dialogue (server-run branching dialogue with conditions and actions),
Cutscene (server timeline, client camera and subtitles); Dialogue,
Evidence and Cutscene client controllers; `Rng` utility; `AI.SetMover`;
map tags HK_Light, HK_CameraPoint, HK_EvidenceSpot and `HK_Dialogue`.
See Advanced.md.

## Implemented in Phase 5

Roles (roles and teams), PlayerSync (public per-player values, Ready),
Rounds (round loop and win conditions), Coop (downed, revive, bleed out,
team wipe), Asymmetric (players as monsters, character rigs, server-checked
attacks), Spectator (server-chosen targets, client camera);
MultiplayerController and SpectatorController; Combat lethal handler,
`Kill`, enemy teams. See Multiplayer.md.

## Implemented in Phase 4

Combat, Stamina, Flashlight (survival), Inventory (with map pickups),
Objectives, Puzzle (Code, Sequence, Item, custom types), Stealth (hiding
spots, noise), Progression (XP, levels, unlocks, stats, DataStore with
session lock); client GameplayController; AI Stun/Alert/IsHidden;
PlayerManager `Player.CharacterAdded`. See Gameplay.md.

## Implemented in Phase 3

PlayerMeter + MeterModule (reusable per-player meters), Fear, Sanity,
Jumpscare, Audio, Atmosphere, Entities (entity foundation), AI (AI
foundation + built-in Stalker behaviour), EventDirector; client
HorrorStateController, JumpscareController, AudioController. See
HorrorEngine.md.

## Implemented in Phase 2

PlayerManager, SessionManager, RemoteManager (+ client RemoteClient),
MapRegistry with TagMapAdapter and MapTags definitions, Spawn interface,
Interaction foundation, RateLimiter, Schema.Instance.

## Implemented in Phase 1

Kernel, ModuleRegistry, ModuleLoader, DependencyResolver (dependency
manager), ConfigManager + GameProfile schema/defaults, EventManager,
StateManager (+ phase machine), Logger, Utilities (Signal, Trove, Schema,
Semver, StateMachine, TableUtil), server Bootstrap/ServerBoot, client
Bootstrap/ClientBoot, server→client ready handshake (RuntimePublisher),
DefaultProfile/ActiveProfile.

## Static checks

| Check | Result |
|---|---|
| StyLua format check (src, tests) | PASS |
| Selene lint (src, tests) | PASS (0 errors, 0 warnings) — uses bundled `tools/Validation/horrorkit.yml` std, not the full generated Roblox std (see Known issues) |
| luau-lsp strict type check (src) with Roblox definitions | PASS (0 errors) |
| `rojo build` | PASS |

## Test matrix (brief §8)

| # | Area | Status | Evidence |
|---|---|---|---|
| 1 | Framework initialization | PASS | Boot.spec: real Bootstrap.server boots DefaultProfile |
| 2 | Module registration | PASS | Modules.spec, Kernel.spec |
| 3 | Dependency resolution | PASS | Modules.spec (ordering, optional deps, skip propagation) |
| 4 | Circular dependency detection | PASS | Modules.spec, Kernel.spec |
| 5 | Disabled module handling | PASS | Kernel.spec (profile opt-in, EnabledByDefault, dependents) |
| 6 | Initialization failure handling | PASS | Kernel.spec (Isolate, Abort, settings schema) |
| 7 | Lifecycle execution | PASS | Kernel.spec (order, reverse shutdown, idempotence) |
| 8 | Event communication | PASS | CoreServices.spec, Boot.spec composition test |
| 9 | Configuration validation | PASS | CoreServices.spec (ConfigManager), Boot.spec (invalid profile refuses boot) |
| 10 | Server-client communication | PASS (simulated in one process: handshake, RemoteManager validation, rate limits, functions, server→client) / PENDING (real network in Studio) | Boot.spec, WorldPlayer.spec |
| 11 | Player joining and leaving | PASS (simulated Players service) / PENDING (real clients) | WorldPlayer.spec PlayerManager, SessionManager |
| 12 | Resource cleanup | PASS | Utilities.spec, Kernel.spec, WorldPlayer.spec (per-player Trove, remotes folder, prompts on shutdown) |
| 13 | Module compatibility | PASS (framework version range check; 8 horror modules boot together and with custom modules) Phase 4 gameplay, Phase 5 multiplayer and Phase 6 advanced modules boot with them; all 5 presets boot unchanged with 16–20 modules each; 1.1.0: 34 modules at once) | CoreServices.spec, HorrorEngine.spec, Gameplay.spec, Multiplayer.spec, Advanced.spec, Presets.spec, Extensions.spec |

Phase 2 specific:

| Area | Status |
|---|---|
| Map tags, attribute validation, runtime tag changes, custom adapters | PASS (simulated CollectionService) |
| Spawn selection, groups, auto-positioning | PASS (simulated characters) |
| Interaction checks (distance, cooldown, alive, enabled, actions), prompts, remote path | PASS (simulated) |

Phase 3 specific (HorrorEngine.spec, all simulated in one process):

| Area | Status |
|---|---|
| Fear/Sanity: clamping, levels, events, decay delay, fear-driven drain, regen, depletion, per-player replication, leave cleanup, settings validation | PASS |
| Jumpscare: remote to the target only, Fear added, per-player interval, Force, global disable, asset id validation | PASS |
| Audio: 3D at part/position, global, per-player via client controller, single ambience loop, cleanup | PASS (fake Sound) / PENDING (real playback, roll-off) |
| Atmosphere: instant and tweened presets, boot failure on bad config | PASS (fake Lighting/TweenService) / PENDING (visual check) |
| Entities: templates from ServerStorage, network ownership, spawn points, MaxCount, missing template warning, despawn on shutdown | PASS (fake models) |
| AI Stalker: patrol → chase → attack → search → patrol, Fear on spotted, visibility filters, dead players ignored, custom behaviours, error isolation | PASS (scripted raycasts, MoveTo recorded) / PENDING (real movement, raycasts, obstacles) |
| EventDirector: tension/weight picks, phases, Once, cooldowns, manual triggers, handler errors, touch triggers with debounce and HK_Once | PASS (simulated Touched) |

Phase 4 specific (Gameplay.spec, simulated in one process):

| Area | Status |
|---|---|
| Combat: AI attacks damage players, invulnerability window, death once, heal cap, weapon checks (item, cooldown, range, friendly fire, unknown), entity health and kill/despawn, stun via AI, client remote | PASS |
| Stamina: sprint only while moving, drain, exhaustion lock, regen delay, invalid payload dropped, replication | PASS / PENDING (real MoveDirection and WalkSpeed feel) |
| Flashlight: SpotLight on/off, drain, auto off when empty, recharge, replication | PASS / PENDING (light look in Studio) |
| Inventory: starting items, stacks and slots, replication, use handlers, Consume = false, map pickups, chance rolls, full inventory refusal | PASS |
| Objectives: event-driven progress with Match, unlock order, optional objectives, AllCompleted once, session end, client list, reset, boot validation | PASS |
| Puzzle: codes never sent to clients, lockout, sequences shared between players, item puzzles and buttons via Interaction, custom types, unknown type fails Start | PASS |
| Stealth: hidden players skipped by AI, capacity, reveal on moving away, "Seen" while chased, Interaction toggle, noise alerts | PASS / PENDING (character placement inside spots) |
| Progression: XP curve, unlocks, max level, stats, client data, DataStore save/load, session lock across servers, stale lock takeover, migration, retries, save on shutdown | PASS (fake DataStore) / PENDING (real DataStore limits, throttling, BindToClose timing) |

Phase 5 specific (Multiplayer.spec, several simulated players in one process):

| Area | Status |
|---|---|
| Roles: default role, attributes, Max, Min fill with seeded random, enemies, Combat enemy hits, boot validation | PASS |
| PlayerSync: defaults, client-writable checks, server-only keys, bad values, AllEqual | PASS |
| Rounds: waiting/intermission/playing/results loop, session per round, role assignment and reset, time up, RequireReady and reset, no-survivor win, MaxRounds, custom conditions, objectives win, client state | PASS |
| Coop: down instead of death, revive over time via remote, cancel when too far, enemy/self refused, bleed out, finishing downed, team wipe, MaxDowns | PASS |
| Coop: AI ignores downed players | Implemented, NOT TESTED (same filter mechanism as Stealth, which is tested) |
| Asymmetric: role stats, rig swap, server-checked attacks via remote, cooldown, range, not playable, AI ignores player monsters | PASS / PENDING (real character swap and animations) |
| Asymmetric: re-apply after respawn | Implemented, NOT TESTED |
| Spectator: only during rounds, teammate targets, client camera follow and cycle, cleared at round end | PASS / PENDING (real camera) |

Phase 6 specific (Advanced.spec, simulated in one process):

| Area | Status |
|---|---|
| Procedural: same seed gives the same layout, every room reachable, Min/Max rooms, Start/End room, template Max, rotation, walls/doors opened, attributes, tagged parts tracked, config and template errors | PASS (fake models and pivots) / PENDING (real room geometry and seams) |
| Procedural: RegenerateEachRound | Implemented, NOT TESTED |
| AdvancedAI: follows waypoints, recomputes when the goal moves, straight fallback when no path, per-type Pathfinding = false | PASS (fake PathfindingService) / PENDING (real navmesh, Costs, jumping, Blocked) |
| AdvancedAI: Hunter target scoring and node search, Wanderer stare, Fear and vanish | PASS (scripted sight) |
| DynamicEvents: flicker and restore, outage with Atmosphere preset, whisper (Audio + Sanity), distant sound anchor, ambush spawn near the player, unknown built-in rejected | PASS / PENDING (light look in a real place) |
| Evidence: hidden answer, investigate spots, journal narrowing, rule out, wrong/right guesses, fail after last guess, answer only revealed when closed, new case per session | PASS |
| Dialogue: conditions, actions (items, flags, objectives), continue/choices, client controller, ends when the player walks away, broken links and unknown names at Start | PASS / PENDING (real UI) |
| Cutscene: server timeline, camera points, client camera tween and subtitles, freeze and restore, skip with remaining events, missing camera refused | PASS (fake Camera/TweenService) / PENDING (real camera look) |

Phase 7 specific (Presets.spec, simulated in one process):

| Area | Status |
|---|---|
| Every preset boots unchanged: no failed or skipped modules, every listed module Started, no errors, only missing-asset warnings | PASS |
| Presets use distinct module sets and game modes | PASS |
| Escape: monster damage, fuses, code safe, item gate, objectives end the session | PASS |
| Psychological: dialogue choice sets a flag and completes an objective, notes unlock the last objective, whisper drains Sanity, no Combat | PASS |
| Survival: weapons need items, ammo consumed, kills count for the objective, XP and level up | PASS |
| Co-op Investigation: Ready gate, round start, new case, evidence narrows to one kind, correct guess wins the round; ghost downs, teammate revives | PASS |
| Asymmetric: monster drawn at round start with rig and stats, attacks down survivors (not kill), shared generator sequences win the round | PASS |
| Presets in a real place with real map, templates and assets | PENDING (Studio test 14) |
| All 34 opt-in modules enabled at once: boot, join, leave, stop | PASS |

Totals: 226 tests, 226 PASS, 0 FAIL.

## Pending Studio integration tests

These cannot run outside Studio and have not been run:

1. Boot in Play Solo and a 2-player local server; confirm output and
   `HK_Ready = true`.
2. Attribute replication of `HorrorKitRuntime` to real clients.
3. `game:BindToClose` stopping the Kernel on real server shutdown.
4. `game.Loaded` wait in Bootstrap.client with real replication.
5. Performance of boot with many modules (not measured).
6. RemoteManager with real clients, real latency and exploit-style payloads.
7. ProximityPrompt behaviour (hold duration, line of sight) and character
   positioning timing with real `CharacterAdded`.
8. CollectionService behaviour with StreamingEnabled.
9. Multiple simultaneous clients.
10. Horror engine in a real place: jumpscare GUI and sound on a real client,
    Atmosphere tween look, 3D sound roll-off, Stalker movement on real
    terrain/geometry, raycast line of sight, Touched triggers with real
    characters, Fear/Sanity replication timing.
11. Gameplay in a real place: sprint feel, flashlight look, pickups and
    hiding with real ProximityPrompts, weapons against real monsters,
    Progression with real DataStores (Studio API access enabled), two
    servers for the session lock, shutdown saves.
12. Multiplayer with several real clients: round timing, roles, Ready UI,
    downed/revive feel, monster rig swap (setting Player.Character), the
    spectator camera, CharacterAutoLoads off.
13. Advanced systems in a real place: PathfindingService on real geometry
    (Costs, jumps, blocked paths), procedural rooms built from real
    templates (seams, walls/doors, streaming), light flicker and power
    outage look, cutscene camera and subtitles on a real client, dialogue
    and evidence UI bound to the controllers' State.
14. Each preset in a real place: a map tagged as listed in the preset file,
    entity templates and rigs, real asset ids, UI, and a full playthrough
    (single player and, for the round-based presets, several clients).
15. 1.1.0 systems in a real place: checkpoint touches and respawn timing,
    held Tools (Roblox lets clients unequip Tool instances), hallucination
    figures and screen effects on a real client (only that player sees
    them, vanish on look), quest UI bound to Quest.Update.

## Known issues / limitations

- Selene uses a minimal bundled std because `selene generate-roblox-std`
  could not reach the Roblox API dump from this environment. Run it locally
  and set `std = "roblox"` for full Roblox API linting.
- Rojo does not create folders that contain only README.md (e.g. empty
  `Modules/Gameplay`). The loaders handle missing folders.
- Signal listeners run synchronously; a yielding listener delays the
  listeners after it (documented behaviour).
- `LICENSE` is MIT by default; change it if you want different terms.
- MapRegistry validates attributes when an instance is tracked; later
  attribute edits (except `HK_Enabled`) are not re-validated until re-tagged.
- Spawn positions characters immediately on `CharacterAdded`; if Studio shows
  the character snapping back, a `task.defer` may be needed (pending test 7).
- `HK_Next` on path nodes is stored but not interpreted; Stalker patrols
  nodes in `HK_Order` order.
- Without AdvancedAI, AI moves with `Humanoid:MoveTo` in straight lines and
  can get stuck on obstacles. With AdvancedAI, `ComputeAsync` yields, so many
  entities recomputing at once update one after another (not measured).
- Procedural places whole rooms on a fixed grid (one room per cell); no
  multi-cell rooms, corridors between cells or vertical levels.
- DynamicEvents restores lights to the values saved when they were first
  changed; lights changed by other code during an outage are overwritten.
- Presets reference placeholder asset ids (`rbxassetid://0`) and map
  templates that a game must provide; they boot without them (warnings only).
- Cutscene and Dialogue controllers do not draw UI; games bind their own GUI
  to the client State keys.
- Combat damages players by setting `Humanoid.Health` directly (ForceFields
  are not respected). Weapons are checked by distance only, not line of sight.
- Stealth does not move the character into the hiding spot; the game does
  that (listen to `Stealth.Hidden`).
- Progression has no DataStore budget checks or request queue; heavy use
  with many players may hit Roblox limits (pending Studio test 11).
- Objectives are shared by the whole server (no per-team objectives).
- Rounds do not spawn or teleport characters at round start; use Spawn or
  `Round.Started` in the game.
- Asymmetric swaps the character by setting `Player.Character`; animations,
  camera and controls for custom rigs are up to the game (pending test 12).
- The first `Fear.Update`/`Sanity.Update` is sent when the player joins.
  Roblox queues remote events until the client connects a listener, so this
  should arrive; the simulated test cannot show it (pending Studio test 10).
- Jumpscare and Audio asset ids in examples are placeholders; real ids must
  be supplied by the game.
