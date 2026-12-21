# Map Integration

> **Status: planned for Phase 2.** Phase 1 only reserves the tag names in
> `Constants.Tags`. The MapRegistry and the tag-based Map Adapter are not
> implemented yet.

HorrorKit never uses hard-coded Workspace paths. Maps are integrated with
CollectionService **tags** and instance **attributes**, so any map layout
works.

## Reserved tags

| Tag | Put it on | Used by (planned) |
|---|---|---|
| `HK_PlayerSpawn` | BasePart / Attachment | Spawn System |
| `HK_EntitySpawn` | BasePart / Attachment | Entity / AI System |
| `HK_PathNode` | BasePart / Attachment | AI patrol paths |
| `HK_Exit` | BasePart / Model | Escape objectives |
| `HK_Interactable` | BasePart / Model | Interaction System |
| `HK_HidingSpot` | BasePart / Model | Stealth System |
| `HK_Objective` | any Instance | Objective System |
| `HK_Puzzle` | Model / Folder | Puzzle System |
| `HK_ItemSpawn` | BasePart / Attachment | Item System |
| `HK_EventTrigger` | BasePart | Event Director |

The attribute reference (for example `HK_Id`, `HK_Group`, `HK_Order`) will be
defined and documented together with the Phase 2 implementation.

## Planned behaviour

- Discover tagged instances at start and on `GetInstanceAddedSignal` /
  `GetInstanceRemovedSignal` (streaming-safe).
- Validate each instance's class and attributes; invalid ones are reported,
  not fatal.
- Provide a typed query API to modules, e.g. `MapRegistry:GetAll("HK_PlayerSpawn")`.
- Allow custom adapters for maps that cannot be tagged.
