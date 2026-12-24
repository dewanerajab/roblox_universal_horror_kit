# Feature Coverage (v1.1.1)

The master brief (sections 2, 4 and 6) listed the systems below. This
table says, for each one, whether it is built and where.

- **DONE**: implemented and tested outside Studio. Studio-only checks are
  listed in Status.md.
- **PARTIAL**: covered by other modules, but there is no dedicated system.
- **PENDING**: not built. Games can add it as their own module. Nothing in
  the Core blocks it.

The release manifest (`build/release/manifest.json`) reads this table.

## Core system (brief 4A)

| Item | Status | Where |
|---|---|---|
| Kernel | DONE | shared/Core/Kernel |
| ModuleRegistry | DONE | shared/Core/ModuleRegistry |
| ModuleLoader | DONE | shared/Core/ModuleLoader, DependencyResolver |
| ConfigManager | DONE | shared/Core/ConfigManager |
| EventManager | DONE | shared/Core/EventManager |
| StateManager | DONE | shared/Core/StateManager |
| PlayerManager | DONE | server/Core/Services/PlayerManager |
| SessionManager | DONE | server/Core/Services/SessionManager |
| RemoteManager | DONE | server/Core/Services/RemoteManager, client/Core/RemoteClient |
| MapRegistry | DONE | server/Core/Services/MapRegistry, Adapters/TagMapAdapter |
| Logger | DONE | shared/Core/Logger |
| Utility | DONE | shared/Utilities (Signal, Trove, Schema, Semver, StateMachine, TableUtil, RateLimiter, Rng) |

## Gameplay modules (brief 4B)

| Item | Status | Where |
|---|---|---|
| AI System | DONE | Horror/AI, Advanced/AdvancedAI |
| Entity System | DONE | Horror/Entities |
| Interaction System | DONE | Foundation/Interaction |
| Objective System | DONE | Gameplay/Objectives |
| Quest System | DONE | Gameplay/Quest (1.1.0): per-player quest chains, rewards, Dialogue conditions/actions |
| Puzzle System | DONE | Gameplay/Puzzle |
| Inventory System | DONE | Gameplay/Inventory |
| Item System | PARTIAL | Item definitions, use handlers and map pickups (Inventory) and held tools (Equipment); no item instances or durability |
| Equipment System | DONE | Gameplay/Equipment (1.1.0): slots, held tools, character attributes, weapons that need to be equipped |
| Stealth System | DONE | Gameplay/Stealth |
| Combat System | DONE | Gameplay/Combat |
| Survival System | DONE | Gameplay/Stamina, Gameplay/Flashlight |
| Resource Management | PARTIAL | Inventory stacks and slots, Flashlight battery, ammo consumed by weapons; no crafting or generic resource meters |
| Health System | PARTIAL | Combat (player Humanoid health, entity health, heal, invulnerability); no regeneration or damage types |
| Spawn System | DONE | Foundation/Spawn |
| Progression System | DONE | Gameplay/Progression |
| Checkpoint System | DONE | Gameplay/Checkpoint (1.1.0): HK_Checkpoint, per player or shared, forward only, Spawn override |
| Round System | DONE | Multiplayer/Rounds |
| Role System | DONE | Multiplayer/Roles |
| Procedural Generation | DONE | Advanced/Procedural |
| Evidence System | DONE | Advanced/Evidence |
| Dialogue System | DONE | Advanced/Dialogue |
| Cutscene System | DONE | Advanced/Cutscene |
| Spectator System | DONE | Multiplayer/Spectator |

## Horror modules (brief 4C)

| Item | Status | Where |
|---|---|---|
| Fear System | DONE | Horror/Fear |
| Sanity System | DONE | Horror/Sanity |
| Hallucination System | DONE | Horror/Hallucination + HallucinationController (1.1.0): Sanity-driven figures, sounds, screen effects seen only by one player |
| Jumpscare System | DONE | Horror/Jumpscare |
| Atmosphere System | DONE | Horror/Atmosphere |
| Dynamic Lighting | PARTIAL | DynamicEvents (flicker, outage on HK_Light) plus Atmosphere presets; no light-reactive gameplay |
| Audio Horror System | DONE | Horror/Audio |
| Ambient Sound System | PARTIAL | Audio:SetAmbient (one global loop); no zones or layered ambience |
| Psychological Events | PARTIAL | DynamicEvents Whisper (Sanity loss), Wanderer stare (Fear) |
| Paranormal Events | PARTIAL | DynamicEvents LightsFlicker, PowerOutage, DistantSound |
| Threat Director | PARTIAL | EventDirector with DynamicEvents Ambush; no separate monster pacing logic |
| Event Director | DONE | Horror/EventDirector |
| Tension Management | PARTIAL | EventDirector tension (average Fear, or SetTensionProvider) with MinTension/MaxTension |

## Multiplayer formats (brief 2)

| Item | Status | Where |
|---|---|---|
| Single-player | DONE | PsychologicalHorror preset |
| Cooperative Horror | DONE | Coop module; EscapeHorror, SurvivalHorror presets |
| Asymmetric Horror | DONE | Asymmetric module; AsymmetricHorror preset |
| Social Deduction Horror | PARTIAL | GameMode value, Roles, Rounds. Roles are public (the HK_Role attribute replicates), so hidden roles, voting and reveals need a game module |
| Competitive Horror | PARTIAL | GameMode value, Roles teams, Combat enemy hits, Rounds win conditions; no scoring module |
| Round-based Multiplayer | DONE | Rounds; CoopInvestigation, AsymmetricHorror presets |

## Map adapter tags (brief 4D)

| Item | Status | Where |
|---|---|---|
| HK_PlayerSpawn | DONE | Spawn |
| HK_EntitySpawn | DONE | Entities |
| HK_PathNode | DONE | AI, AdvancedAI (HK_Next is stored but not used) |
| HK_Exit | PARTIAL | Tag and attributes are validated and tracked by MapRegistry; no built-in module reacts to exits |
| HK_Interactable | DONE | Interaction |
| HK_HidingSpot | DONE | Stealth |
| HK_Objective | DONE | Objectives (markers) |
| HK_Puzzle | DONE | Puzzle |
| HK_ItemSpawn | DONE | Inventory |
| HK_EventTrigger | DONE | EventDirector |

## Added after the brief

| Item | Status | Where |
|---|---|---|
| Interactive Fog | DONE | shared/Systems/InteractiveFog, Horror/InteractiveFog, InteractiveFogController (unreleased; Studio check pending) |

Tags added later: HK_Light, HK_CameraPoint and HK_EvidenceSpot (see
MapIntegration.md).
