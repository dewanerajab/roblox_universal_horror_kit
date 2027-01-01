# Map Integration

HorrorKit never uses hard-coded Workspace paths. Maps are connected with
CollectionService **tags** and instance **attributes**, so any map layout works.
The tag and attribute definitions live in one place:
`src/shared/Config/MapTags.luau`.

## How it works

1. A map designer adds a tag (e.g. `HK_PlayerSpawn`) and attributes to a part,
   model or attachment in Workspace.
2. `TagMapAdapter` (default adapter) finds every tagged instance at start and
   follows tags added/removed at runtime (including instances parented into
   or out of the DataModel and destroyed instances).
3. `MapRegistry` validates each instance (class + attributes). Valid ones
   become **MapObjects**; invalid ones are logged and listed in
   `MapRegistry:GetInvalid()`, never fatal.
4. Modules query MapRegistry, not the map.

Only instances inside Workspace are tracked by default, so tagged templates
in ServerStorage/ReplicatedStorage are ignored
(`ModuleSettings.MapRegistry.TrackOutsideWorkspace = true` changes this).

Attributes are validated when an instance is tracked. `HK_Enabled` is read live
(toggle it at runtime); other attribute changes need a re-tag to be
re-validated.

## Tag reference

| Tag | Allowed classes | Kind | Specific attributes |
|---|---|---|---|
| `HK_PlayerSpawn` | BasePart, Model, Attachment | PlayerSpawn | — |
| `HK_EntitySpawn` | BasePart, Model, Attachment | EntitySpawn | `HK_EntityType` string? |
| `HK_PathNode` | BasePart, Model, Attachment | PathNode | `HK_Order` integer?, `HK_Next` string? (comma-separated HK_Id list) |
| `HK_Exit` | BasePart, Model, Attachment | Exit | `HK_Locked` boolean? |
| `HK_Interactable` | BasePart, Model, Attachment | Interactable | **`HK_Action` string (required)**, `HK_Prompt` string?, `HK_MaxDistance` 1–100?, `HK_HoldDuration` 0–30?, `HK_Cooldown` 0–3600?, `HK_Dialogue` string?, `HK_Entry` string? (Journal entry for `HK_Action = "Document"`) |
| `HK_HidingSpot` | BasePart, Model, Attachment | HidingSpot | `HK_Capacity` integer 1–16? |
| `HK_Objective` | any Instance | Objective | `HK_ObjectiveId` string? |
| `HK_Puzzle` | Model, Folder, BasePart | Puzzle | `HK_PuzzleId` string?, `HK_Step` string? |
| `HK_ItemSpawn` | BasePart, Model, Attachment | ItemSpawn | `HK_ItemId` string?, `HK_Chance` 0–1?, `HK_Count` integer 1–999? |
| `HK_EventTrigger` | BasePart | EventTrigger | **`HK_Event` string (required)**, `HK_Once` boolean? |
| `HK_Light` | BasePart, Model, Light | Light | — (lights inside are flickered/switched by DynamicEvents) |
| `HK_CameraPoint` | BasePart, Model, Attachment | CameraPoint | `HK_FieldOfView` 1–120? |
| `HK_EvidenceSpot` | BasePart, Model, Attachment | EvidenceSpot | **`HK_Evidence` string (required)** |
| `HK_Checkpoint` | BasePart, Model, Attachment | Checkpoint | `HK_Order` integer? (touch needs a BasePart; HK_Id names it) |
| `HK_Zone` | BasePart | Zone | `HK_Label` string? (a box volume; HK_Id names it, the smallest zone wins). Make it invisible with CanCollide, CanTouch and CanQuery off |
| `HK_GlimpseSpot` | BasePart, Model, Attachment | GlimpseSpot | — (ground point where Mimic may stand a silhouette) |
| `HK_CuePoint` | BasePart, Model, Attachment | CuePoint | — (where a sound of Anticipation or Traces may come from; `HK_Group` says which belong together) |
| `HK_ChangeObject` | BasePart, Model | ChangeObject | `HK_Hidden` boolean? (hidden until a stage or version shows it; HK_Id names it) |
| `HK_ChangeTarget` | BasePart, Model | ChangeTarget | — (where EnvironmentalMemory, Anticipation or Perception moves an object to; HK_Id names it, hidden in the game) |

## Common attributes (every tag)

| Attribute | Type | Meaning |
|---|---|---|
| `HK_Id` | string 1–64 | stable id for `GetById`; generated (`Kind_N`) if missing |
| `HK_Group` | string 1–64 | grouping (team spawns, a floor's path nodes, ...) |
| `HK_Enabled` | boolean | `false` disables the object without removing it |

Any other attribute starting with `HK_` that the tag does not use is logged
as a warning (likely a typo, e.g. `HK_Lockd`).

## Querying from a module

```lua
-- Dependencies = { "MapRegistry" }
local map = context.GetModule("MapRegistry")
for _, exit in map:GetAll("Exit") do
	print(exit.Id, exit.Group, map:GetPosition(exit))
end
local gate = map:GetById("Exit", "MainGate")
local basement = map:GetGroup("PathNode", "Basement")
local object = map:Find(somePart)              -- any kind
context.Trove:Add(context.Events:Subscribe("Map.ObjectAdded", function(object) end))
```

MapObject fields: `Kind`, `Instance`, `Id`, `Group`, `Source` (adapter name).
Helpers: `map:GetPosition(object)`, `map:GetCFrame(object)`, `map:IsEnabled(object)`.

## Custom adapters

For maps that cannot be tagged (generated levels, legacy places), add an
adapter in your module's Init:

```lua
context.GetModule("MapRegistry"):AddAdapter({
	Name = "Procedural",
	Start = function(self, registry)
		for _, room in generatedRooms do
			registry:Track("PlayerSpawn", room.SpawnAttachment, self.Name)
		end
	end,
	Stop = function(self) end,
})
```

Tracked instances go through the same validation as tagged ones. Call
`registry:Untrack(kind, instance)` when they go away. Disable the tag adapter
with `ModuleSettings.MapRegistry.UseTagAdapter = false`.
