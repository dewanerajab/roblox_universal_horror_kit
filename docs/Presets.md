# Presets (Phase 7)

Five example GameProfiles in `server/Profiles/Presets`. They use the same
Core and the same modules; only the profile changes. Each one is complete
and valid: it boots unchanged, and its core loop is played through in
`tests/Integration/Presets.spec.luau`.

Select one in `server/Profiles/ActiveProfile.luau`:

```lua
return require(script.Parent.Presets.EscapeHorror)
```

Or copy a preset next to DefaultProfile and edit it. Presets are typed with
`CoreTypes.GameProfile` for editor help; the real check is the profile schema
and each module's SettingsSchema at boot.

## Overview

| Preset | GameMode | Players | Core loop |
|---|---|---|---|
| EscapeHorror | Cooperative | 1–4 | Find fuses, crack a code safe, unlock the gate while a Stalker patrols; hide, sprint, keep the flashlight on |
| PsychologicalHorror | SinglePlayer | 1 | No combat; Fear and Sanity drained by whispers, flickers, outages and a staring Watcher; story through dialogue, notes, cutscene |
| SurvivalHorror | Cooperative | 1–2 | Scarce weapons and ammo, Hunters with pathfinding, ambushes, stamina and battery, persistent XP |
| CoopInvestigation | RoundBased | 1–4 | Each round a new case: collect evidence, narrow the ghost kind, one guess; ghost hunts at high fear; downed/revive, spectate |
| AsymmetricHorror | Asymmetric | 2–5 | One player is the Monster rig; survivors repair 3 generators (shared sequence puzzles), get downed and revive |

## Modules per preset

| Module | Escape | Psychological | Survival | Co-op Investigation | Asymmetric |
|---|---|---|---|---|---|
| Spawn, Interaction, Objectives | ✓ | ✓ | ✓ | ✓ | ✓ |
| Inventory | ✓ | ✓ | ✓ | | |
| Puzzle | ✓ | | | | ✓ |
| Stealth | ✓ | | ✓ | | |
| Stamina | ✓ | | ✓ | | ✓ |
| Flashlight | ✓ | ✓ | ✓ | ✓ | ✓ |
| Combat | ✓ | | ✓ | ✓ | ✓ |
| Progression | | | ✓ | | |
| Entities, AI | ✓ | ✓ | ✓ | ✓ | |
| AdvancedAI | | ✓ (Wanderer) | ✓ (Hunter) | ✓ (Hunter) | |
| Fear | ✓ | ✓ | ✓ | ✓ | ✓ |
| Sanity | | ✓ | | ✓ | |
| Jumpscare | ✓ | ✓ | ✓ | | |
| Audio, Atmosphere | ✓ | ✓ | ✓ | ✓ | ✓ |
| EventDirector, DynamicEvents | ✓ | ✓ | ✓ | ✓ | |
| Dialogue, Cutscene | | ✓ | | | |
| Hallucination, Quest (1.1.0) | | ✓ | | | |
| Checkpoint (1.1.0) | ✓ | | ✓ (shared) | | |
| Equipment (1.1.0) | | | ✓ | | |
| Evidence | | | | ✓ | |
| Rounds, PlayerSync, Coop, Spectator | | | | ✓ | ✓ |
| Roles, Asymmetric | | | | | ✓ |

## What the game still provides

Presets configure the framework; a real game adds its map and content:

- **Map objects** tagged as listed at the top of each preset file (spawns,
  path nodes, pickups, hiding spots, puzzles, evidence spots, lights, camera
  points). See MapIntegration.md.
- **Templates** in ServerStorage: monster models in `HorrorKitEntities`,
  the monster rig in `HorrorKitCharacters`.
- **Asset ids**: every `rbxassetid://0` is a placeholder for your own sounds
  and images.
- **UI** bound to the client controllers' State keys (objectives, keypad,
  dialogue, journal, ready button, round timer).
- **Small game hooks** noted in each file, for example:
  - Survival: `inventory:RegisterUse("Medkit", ...)` and `"Battery"`.
  - Psychological: react to `Sanity.Depleted`, play the `Intro` cutscene,
    complete `OpenDoor` when the door opens.
  - Co-op Investigation: a wrong final guess (`Evidence.Failed`) does not
    end the round unless you add `rounds:AddCondition`.
  - Asymmetric: per-team spawn groups with `Spawn:SetPlayerGroup`.

## Design notes

- Objectives in Escape have no `Requires`: a puzzle can be solved in any
  order without leaving a locked objective that never completes.
- Survival uses `Progression.Storage = "Memory"` so it works in Play Solo.
  Switch to `"DataStore"` (Studio API access on) to keep XP between servers.
- Rounds-based presets keep `SessionManager.AutoStart = "Manual"` (Rounds
  starts sessions); the others use `"OnMinPlayers"`.
- Asymmetric turns jumpscares off (`EnableJumpscares = false`): players are
  the threat there.
