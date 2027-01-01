--!strict
--[[
	MapTags
	Single source of truth for map integration: every CollectionService tag
	HorrorKit understands, which classes it may be placed on, and which
	attributes it reads. MapRegistry validates tagged instances against this.
	Reference table: docs/MapIntegration.md
]]

local Constants = require(script.Parent.Parent.Constants.Constants)
local Schema = require(script.Parent.Parent.Utilities.Schema)

local Tags = Constants.Tags

export type TagDefinition = {
	Kind: string,
	Tag: string,
	Classes: { string },
	Attributes: { [string]: Schema.SchemaNode },
	Description: string,
}

local POSITIONED = { "BasePart", "Model", "Attachment" }

-- Attributes every tagged object may carry.
local COMMON: { [string]: Schema.SchemaNode } = {
	HK_Id = Schema.String({ Optional = true, MinLength = 1, MaxLength = 64 }),
	HK_Group = Schema.String({ Optional = true, MinLength = 1, MaxLength = 64 }),
	HK_Enabled = Schema.Boolean({ Optional = true }),
}

local function define(
	kind: string,
	classes: { string },
	attributes: { [string]: Schema.SchemaNode },
	description: string
): TagDefinition
	local merged: { [string]: Schema.SchemaNode } = table.clone(COMMON)
	for name, schema in attributes do
		merged[name] = schema
	end
	return {
		Kind = kind,
		Tag = (Tags :: any)[kind],
		Classes = classes,
		Attributes = merged,
		Description = description,
	}
end

local definitions: { [string]: TagDefinition } = {
	PlayerSpawn = define("PlayerSpawn", POSITIONED, {}, "Where players spawn."),
	EntitySpawn = define("EntitySpawn", POSITIONED, {
		HK_EntityType = Schema.String({ Optional = true, MinLength = 1 }),
	}, "Where entities/monsters spawn."),
	PathNode = define("PathNode", POSITIONED, {
		HK_Order = Schema.Number({ Optional = true, Integer = true }),
		HK_Next = Schema.String({ Optional = true }),
	}, "Patrol path node; HK_Next lists HK_Id values separated by commas."),
	Exit = define("Exit", POSITIONED, {
		HK_Locked = Schema.Boolean({ Optional = true }),
	}, "An exit players can escape through."),
	Interactable = define("Interactable", POSITIONED, {
		HK_Action = Schema.String({ MinLength = 1, MaxLength = 64 }),
		HK_Prompt = Schema.String({ Optional = true, MaxLength = 100 }),
		HK_MaxDistance = Schema.Number({ Optional = true, Min = 1, Max = 100 }),
		HK_HoldDuration = Schema.Number({ Optional = true, Min = 0, Max = 30 }),
		HK_Cooldown = Schema.Number({ Optional = true, Min = 0, Max = 3600 }),
		HK_Dialogue = Schema.String({ Optional = true, MinLength = 1, MaxLength = 64 }),
		HK_Entry = Schema.String({ Optional = true, MinLength = 1, MaxLength = 64 }),
	}, "Something players interact with; HK_Action names the registered action."),
	HidingSpot = define("HidingSpot", POSITIONED, {
		HK_Capacity = Schema.Number({ Optional = true, Integer = true, Min = 1, Max = 16 }),
	}, "A place to hide (lockers, beds, closets)."),
	Objective = define("Objective", { "Instance" }, {
		HK_ObjectiveId = Schema.String({ Optional = true, MinLength = 1 }),
	}, "An objective target or marker."),
	Puzzle = define("Puzzle", { "Model", "Folder", "BasePart" }, {
		HK_PuzzleId = Schema.String({ Optional = true, MinLength = 1 }),
		HK_Step = Schema.String({ Optional = true, MinLength = 1, MaxLength = 64 }),
	}, "A puzzle or one of its parts; HK_Step names the input a button sends."),
	ItemSpawn = define("ItemSpawn", POSITIONED, {
		HK_ItemId = Schema.String({ Optional = true, MinLength = 1 }),
		HK_Chance = Schema.Number({ Optional = true, Min = 0, Max = 1 }),
		HK_Count = Schema.Number({ Optional = true, Integer = true, Min = 1, Max = 999 }),
	}, "Where items may spawn."),
	EventTrigger = define("EventTrigger", { "BasePart" }, {
		HK_Event = Schema.String({ MinLength = 1, MaxLength = 64 }),
		HK_Once = Schema.Boolean({ Optional = true }),
	}, "A volume that fires a scripted event when a player enters."),
	Light = define(
		"Light",
		{ "BasePart", "Model", "Light" },
		{},
		"A light (or a part/model with lights) that horror events may flicker or switch off."
	),
	CameraPoint = define("CameraPoint", POSITIONED, {
		HK_FieldOfView = Schema.Number({ Optional = true, Min = 1, Max = 120 }),
	}, "A camera position for cutscenes (looks along the part's front)."),
	EvidenceSpot = define("EvidenceSpot", POSITIONED, {
		HK_Evidence = Schema.String({ MinLength = 1, MaxLength = 64 }),
	}, "Where a type of evidence can be found when the hidden answer has it."),
	Checkpoint = define("Checkpoint", POSITIONED, {
		HK_Order = Schema.Number({ Optional = true, Integer = true }),
	}, 'A respawn point players save by touching it (or interacting with HK_Action = "Checkpoint").'),
	Zone = define("Zone", { "BasePart" }, {
		HK_Label = Schema.String({ Optional = true, MinLength = 1, MaxLength = 64 }),
	}, "A named volume (HK_Id) Proximity tracks players in; HK_Label is its display name."),
	GlimpseSpot = define(
		"GlimpseSpot",
		POSITIONED,
		{},
		"Ground point where Mimic may stand a silhouette at the edge of one player's view."
	),
	CuePoint = define(
		"CuePoint",
		POSITIONED,
		{},
		"Where a sound of Anticipation or Traces may come from; HK_Group says which ones belong together."
	),
	ChangeObject = define("ChangeObject", { "BasePart", "Model" }, {
		HK_Hidden = Schema.Boolean({ Optional = true }),
	}, "Something EnvironmentalMemory or Perception changes; HK_Hidden hides it until they show it."),
	ChangeTarget = define(
		"ChangeTarget",
		{ "BasePart", "Model" },
		{},
		"Where EnvironmentalMemory or Perception moves an object to. Visible in the editor, hidden in the game."
	),
}

-- Every Constants.Tags entry must have a definition (and vice versa).
for kind: string in Tags :: { [string]: string } do
	assert(definitions[kind], "MapTags is missing a definition for " .. kind)
end

local byTag: { [string]: TagDefinition } = {}
for _, definition in definitions do
	byTag[definition.Tag] = definition
end

return table.freeze({
	ByKind = table.freeze(definitions),
	ByTag = table.freeze(byTag),
})
