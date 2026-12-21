--!strict
--[[
	Dialogue (server, opt-in: Modules = { Dialogue = true })
	Branching conversations run by the server: the client only shows lines
	and sends the index of the choice the player picked.

		ModuleSettings = {
			Dialogue = {
				Dialogues = {
					Caretaker = {
						Start = "hello",
						Nodes = {
							hello = { Speaker = "Caretaker", Text = "You shouldn't be here.",
								Choices = {
									{ Text = "I need the key.", Next = "key", Condition = "NotHasItem:CellarKey" },
									{ Text = "Goodbye." },                       -- no Next: ends
								} },
							key = { Speaker = "Caretaker", Text = "Take it. Don't open the cellar.",
								Actions = { "GiveItem:CellarKey", "SetFlag:MetCaretaker" }, Next = "bye" },
							bye = { Speaker = "Caretaker", Text = "..." },
						},
					},
				},
			},
		}

	A node shows Text; with Choices the player picks one (choices whose
	Condition fails are hidden), otherwise "continue" goes to Next or ends.
	Actions run when a node is shown or a choice is picked.

	Conditions ("Name" or "Name:arg"): HasItem, NotHasItem (Inventory),
	Flag, NotFlag, ObjectiveCompleted, ObjectiveActive (Objectives), plus
	dialogue:RegisterCondition(name, fn(player, arg) -> boolean).
	Actions: GiveItem, TakeItem (Inventory), SetFlag, ClearFlag,
	CompleteObjective, ProgressObjective (Objectives), Event (publishes
	Dialogue.Event(arg, player)), plus dialogue:RegisterAction(name, fn(player, arg)).
	Unknown names fail at Start, so typos are caught early.

	Starting: Interaction (HK_Interactable with HK_Action = "Talk" and
	HK_Dialogue = "<id>") or dialogue:Begin(player, id, source?). A dialogue
	with a source instance ends when the player moves more than MaxDistance away.

	Remotes: Dialogue.Show(view) and Dialogue.End(reason) to the player;
	Dialogue.Choose(index) (0 = continue) and Dialogue.Close() from the player.
	view = { Dialogue, Node, Speaker, Text, Choices = { { Index, Text } } }

	API: Begin(player, id, source?) --> (ok, reason?), Choose(player, index) --> (ok, reason?),
	     End(player, reason?), GetActive(player), SetFlag(player, name, value), GetFlag(player, name),
	     RegisterCondition(name, fn), RegisterAction(name, fn)
	Reasons: UnknownDialogue, NotTracked, NoDialogue, BadChoice, TooFar
	Events: Dialogue.Started(player, id), Dialogue.NodeShown(player, id, node),
	        Dialogue.Chose(player, id, node, index), Dialogue.Ended(player, id, reason), Dialogue.Event(name, player)
	Settings: Dialogues, MaxDistance (15)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)

type Session = { id: string, node: string, source: Instance?, visible: { number } }
type Condition = (player: Player, arg: string?) -> boolean
type Action = (player: Player, arg: string?) -> ...any

local context: CoreTypes.ModuleContext? = nil
local dialogues: { [string]: any } = {}
local sessions: { [Player]: Session } = {}
local flags: { [Player]: { [string]: boolean } } = {}
local conditions: { [string]: Condition } = {}
local actions: { [string]: Action } = {}
local maxDistance = 15

local choiceSchema = Schema.Record({
	Text = Schema.String({ MinLength = 1, MaxLength = 300 }),
	Next = Schema.String({ Optional = true }),
	Condition = Schema.String({ Optional = true }),
	Actions = Schema.Array(Schema.String(), { Optional = true }),
})

local Dialogue = {
	Name = "Dialogue",
	Dependencies = { "PlayerManager", "RemoteManager", "MapRegistry" },
	OptionalDependencies = { "Interaction", "Inventory", "Objectives" },
	SettingsSchema = Schema.Record({
		MaxDistance = Schema.Number({ Optional = true, Min = 1, Max = 1000 }),
		Dialogues = Schema.Map(
			Schema.String({ MinLength = 1, MaxLength = 64 }),
			Schema.Record({
				Start = Schema.String({ MinLength = 1 }),
				Nodes = Schema.Map(
					Schema.String({ MinLength = 1, MaxLength = 64 }),
					Schema.Record({
						Speaker = Schema.String({ Optional = true, MaxLength = 64 }),
						Text = Schema.String({ MinLength = 1, MaxLength = 1000 }),
						Next = Schema.String({ Optional = true }),
						Actions = Schema.Array(Schema.String(), { Optional = true }),
						Choices = Schema.Array(choiceSchema, { Optional = true }),
					})
				),
			}),
			{ Optional = true }
		),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

local function split(spec: string): (string, string?)
	local name, arg = string.match(spec, "^([^:]+):(.+)$")
	if name then
		return name, arg
	end
	return spec, nil
end

local function module(name: string): any?
	local moduleContext = ctx()
	return if moduleContext.HasModule(name) then moduleContext.GetModule(name) else nil
end

local BUILTIN_CONDITIONS: { [string]: Condition } = {
	HasItem = function(player, arg)
		local inventory = module("Inventory")
		return inventory ~= nil and inventory:Has(player, arg)
	end,
	NotHasItem = function(player, arg)
		local inventory = module("Inventory")
		return inventory == nil or not inventory:Has(player, arg)
	end,
	Flag = function(player, arg)
		return (flags[player] or {})[arg :: string] == true
	end,
	NotFlag = function(player, arg)
		return (flags[player] or {})[arg :: string] ~= true
	end,
	ObjectiveCompleted = function(_player, arg)
		local objectives = module("Objectives")
		return objectives ~= nil and objectives:IsCompleted(arg)
	end,
	ObjectiveActive = function(_player, arg)
		local objectives = module("Objectives")
		local objective = objectives and objectives:Get(arg)
		return objective ~= nil and objective.Status == "Active"
	end,
}

local BUILTIN_ACTIONS: { [string]: Action } = {
	GiveItem = function(player, arg)
		local inventory = module("Inventory")
		if inventory then
			inventory:Give(player, arg)
		end
	end,
	TakeItem = function(player, arg)
		local inventory = module("Inventory")
		if inventory then
			inventory:Remove(player, arg, 1)
		end
	end,
	SetFlag = function(player, arg)
		Dialogue.SetFlag(Dialogue, player, arg :: string, true)
	end,
	ClearFlag = function(player, arg)
		Dialogue.SetFlag(Dialogue, player, arg :: string, false)
	end,
	CompleteObjective = function(player, arg)
		local objectives = module("Objectives")
		if objectives then
			objectives:Complete(arg, player)
		end
	end,
	ProgressObjective = function(player, arg)
		local objectives = module("Objectives")
		if objectives then
			objectives:Progress(arg, 1, player)
		end
	end,
	Event = function(player, arg)
		ctx().Events:Publish("Dialogue.Event", arg, player)
	end,
}

function Dialogue.RegisterCondition(_self: any, name: string, fn: Condition)
	assert(conditions[name] == nil, "Dialogue condition '" .. name .. "' already exists")
	conditions[name] = fn
end

function Dialogue.RegisterAction(_self: any, name: string, fn: Action)
	assert(actions[name] == nil, "Dialogue action '" .. name .. "' already exists")
	actions[name] = fn
end

function Dialogue.SetFlag(_self: any, player: Player, name: string, value: boolean)
	local set = flags[player] or {}
	flags[player] = set
	set[name] = if value then true else nil
end

function Dialogue.GetFlag(_self: any, player: Player, name: string): boolean
	return (flags[player] or {})[name] == true
end

function Dialogue.GetActive(_self: any, player: Player): (string?, string?)
	local session = sessions[player]
	if not session then
		return nil, nil
	end
	return session.id, session.node
end

local function check(player: Player, spec: string?): boolean
	if not spec then
		return true
	end
	local name, arg = split(spec)
	local ok, result = pcall(conditions[name], player, arg)
	if not ok then
		ctx().Logger:Error("Dialogue condition '%s' failed: %s", spec, tostring(result))
		return false
	end
	return result == true
end

local function run(player: Player, list: { string }?)
	local specs: { string } = list or {}
	for _, spec in specs do
		local name, arg = split(spec)
		local ok, err = pcall(actions[name], player, arg)
		if not ok then
			ctx().Logger:Error("Dialogue action '%s' failed: %s", spec, tostring(err))
		end
	end
end

function Dialogue.End(_self: any, player: Player, reason: string?): boolean
	local session = sessions[player]
	if not session then
		return false
	end
	sessions[player] = nil
	local moduleContext = ctx()
	moduleContext.GetModule("RemoteManager"):FireClient("Dialogue.End", player, reason or "Finished")
	moduleContext.Events:Publish("Dialogue.Ended", player, session.id, reason or "Finished")
	return true
end

local function show(player: Player, session: Session)
	local node = dialogues[session.id].Nodes[session.node]
	local view = {
		Dialogue = session.id,
		Node = session.node,
		Speaker = node.Speaker,
		Text = node.Text,
		Choices = {},
	}
	session.visible = {}
	for index, choice in node.Choices or {} do
		if check(player, choice.Condition) then
			table.insert(session.visible, index)
			table.insert(view.Choices, { Index = index, Text = choice.Text })
		end
	end
	run(player, node.Actions)
	local moduleContext = ctx()
	moduleContext.GetModule("RemoteManager"):FireClient("Dialogue.Show", player, view)
	moduleContext.Events:Publish("Dialogue.NodeShown", player, session.id, session.node)
end

local function goTo(player: Player, session: Session, nextNode: string?)
	if not nextNode then
		Dialogue.End(Dialogue, player, "Finished")
		return
	end
	session.node = nextNode
	show(player, session)
end

local function tooFar(player: Player, source: Instance?): boolean
	if not source then
		return false
	end
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local position: Vector3? = nil
	if source:IsA("BasePart") then
		position = (source :: BasePart).Position
	elseif source:IsA("Model") then
		position = (source :: Model):GetPivot().Position
	end
	if not root or not root:IsA("BasePart") or not position then
		return false
	end
	return ((root :: BasePart).Position - position).Magnitude > maxDistance
end

function Dialogue.Begin(_self: any, player: Player, id: string, source: Instance?): (boolean, string?)
	assert(context, "Dialogue is not running")
	local definition = dialogues[id]
	if not definition then
		return false, "UnknownDialogue"
	end
	if not ctx().GetModule("PlayerManager"):IsActive(player) then
		return false, "NotTracked"
	end
	if tooFar(player, source) then
		return false, "TooFar"
	end
	if sessions[player] then
		Dialogue.End(Dialogue, player, "Replaced")
	end
	local session: Session = { id = id, node = definition.Start, source = source, visible = {} }
	sessions[player] = session
	ctx().Events:Publish("Dialogue.Started", player, id)
	show(player, session)
	return true
end

function Dialogue.Choose(_self: any, player: Player, index: number): (boolean, string?)
	local session = sessions[player]
	if not session then
		return false, "NoDialogue"
	end
	if tooFar(player, session.source) then
		Dialogue.End(Dialogue, player, "TooFar")
		return false, "TooFar"
	end
	local node = dialogues[session.id].Nodes[session.node]
	local choices = node.Choices or {}
	if #session.visible == 0 then
		if index ~= 0 then
			return false, "BadChoice"
		end
		goTo(player, session, node.Next)
		return true
	end
	if not table.find(session.visible, index) then
		return false, "BadChoice"
	end
	local choice = choices[index]
	-- Re-check: the world may have changed since the choice was shown.
	if not check(player, choice.Condition) then
		return false, "BadChoice"
	end
	ctx().Events:Publish("Dialogue.Chose", player, session.id, session.node, index)
	run(player, choice.Actions)
	if sessions[player] == session then
		goTo(player, session, choice.Next)
	end
	return true
end

local function validate()
	for id, definition in dialogues do
		if not definition.Nodes[definition.Start] then
			error(string.format("Dialogue '%s' starts at missing node '%s'", id, definition.Start))
		end
		for nodeId, node in definition.Nodes do
			local function checkNext(nextNode: string?)
				if nextNode and not definition.Nodes[nextNode] then
					error(string.format("Dialogue '%s' node '%s' points to missing node '%s'", id, nodeId, nextNode))
				end
			end
			local function checkSpec(kind: string, spec: string?)
				if not spec then
					return
				end
				local name = split(spec)
				local known = if kind == "condition" then conditions[name] else actions[name]
				if not known then
					error(string.format("Dialogue '%s' node '%s' uses unknown %s '%s'", id, nodeId, kind, name))
				end
			end
			checkNext(node.Next)
			for _, spec in node.Actions or {} do
				checkSpec("action", spec)
			end
			for _, choice in node.Choices or {} do
				checkNext(choice.Next)
				checkSpec("condition", choice.Condition)
				for _, spec in choice.Actions or {} do
					checkSpec("action", spec)
				end
			end
		end
	end
end

function Dialogue.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	dialogues = moduleContext.Settings.Dialogues or {}
	maxDistance = moduleContext.Settings.MaxDistance or 15
	sessions = {}
	flags = {}
	conditions = table.clone(BUILTIN_CONDITIONS)
	actions = table.clone(BUILTIN_ACTIONS)

	local remotes = moduleContext.GetModule("RemoteManager")
	remotes:DeclareEvent("Dialogue.Show")
	remotes:DeclareEvent("Dialogue.End")
	remotes:DeclareEvent("Dialogue.Choose", {
		ClientCanFire = true,
		Args = { Schema.Number({ Integer = true, Min = 0, Max = 50 }) },
		RateLimit = { Rate = 4, Burst = 6 },
	})
	remotes:DeclareEvent("Dialogue.Close", { ClientCanFire = true, RateLimit = { Rate = 2, Burst = 4 } })
	remotes:OnServerEvent("Dialogue.Choose", function(player: Player, index: number)
		Dialogue.Choose(Dialogue, player, index)
	end)
	remotes:OnServerEvent("Dialogue.Close", function(player: Player)
		Dialogue.End(Dialogue, player, "Closed")
	end)
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Leaving", function(player: Player)
		sessions[player] = nil
		flags[player] = nil
	end))
	if moduleContext.HasModule("Interaction") then
		moduleContext.GetModule("Interaction"):RegisterAction("Talk", {
			CanInteract = function(_player: Player, object: any): (boolean, string?)
				local id = object.Instance:GetAttribute("HK_Dialogue")
				return id ~= nil and dialogues[id] ~= nil, "UnknownDialogue"
			end,
			Handler = function(player: Player, object: any)
				Dialogue.Begin(Dialogue, player, object.Instance:GetAttribute("HK_Dialogue"), object.Instance)
			end,
		})
	end
end

-- Conditions and actions are registered during other modules' Init.
function Dialogue.Start(_self: any, _moduleContext: CoreTypes.ModuleContext)
	validate()
end

function Dialogue.Destroy(_self: any)
	sessions = {}
	context = nil
end

return Dialogue
