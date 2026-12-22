--!strict
--[[
	Quest (server, opt-in: Modules = { Quest = true })
	Per-player quests made of ordered steps. Objectives are shared by the
	whole server; quests belong to one player each (side stories, NPC
	errands, personal goals).

		ModuleSettings = {
			Quest = {
				MaxActive = 3,                       -- 0 = no limit
				Quests = {
					LostDog = {
						Title = "The lost dog",
						Description = "Mrs. Hale's dog ran into the woods.",
						ClientAccept = false,            -- true: the client may accept it (remote Quest.Accept)
						Steps = {
							{ Text = "Find the dog collar", Event = "Inventory.ItemAdded", Match = "DogCollar" },
							{ Text = "Search the cabin", Event = "Dialogue.Event", Match = "CabinSearched" },
							{ Text = "Return to Mrs. Hale" },   -- no Event: completed by code or dialogue
						},
						Rewards = { Items = { Battery = 2 }, XP = 50 },
					},
					Revenge = { Title = "Revenge", Requires = { "LostDog" }, AutoStart = true,
						Steps = { { Text = "Kill 3 crawlers", Event = "Combat.EntityKilled", Required = 3 } } },
				},
			},
		}

	Statuses: Locked (a Requires quest is not completed), Available, Active,
	Completed. AutoStart quests start as soon as they are available.
	Repeatable quests become Available again after completion.

	Automatic progress: when a step's Event is published, the player is the
	first event argument that is a tracked Player, and Match (if set) must
	equal one of the other arguments. ForEveryone = true on a step gives the
	progress to every player who is on that step (for events with no player).

	Rewards on completion: Items (Inventory), XP (Progression), Event
	(published as Quest.Reward(name, player)).

	Dialogue (when enabled) gains conditions QuestAvailable, QuestActive,
	QuestCompleted and actions StartQuest, ProgressQuest, e.g.
	{ Text = "I'll find him.", Condition = "QuestAvailable:LostDog", Actions = { "StartQuest:LostDog" } }.

	API: Begin(player, id) --> (ok, reason?) (named Begin because Start is a lifecycle method), Abandon(player, id) --> ok, Progress(player, id, amount?) --> (ok, reason?),
	     GetStatus(player, id), GetStep(player, id) --> (index?, progress?), GetAll(player) --> view list, Reset(player)
	Reasons: UnknownQuest, NotTracked, Locked, Active, Completed, TooMany, NotActive
	Events: Quest.Started(player, id), Quest.StepCompleted(player, id, step), Quest.Completed(player, id),
	        Quest.Abandoned(player, id), Quest.Reward(name, player)
	Remotes: Quest.Update(list) to the owner; Quest.Accept(id) and Quest.Abandon(id) from the owner.
	view = { Id, Title, Description, Status, Step, StepCount, StepText, Progress, Required }
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)

type Step = { Text: string, Event: string?, Match: any, Required: number?, ForEveryone: boolean? }
type QuestConfig = {
	Title: string,
	Description: string?,
	Steps: { Step },
	Requires: { string }?,
	AutoStart: boolean?,
	Repeatable: boolean?,
	ClientAccept: boolean?,
	Abandonable: boolean?,
	Rewards: { Items: { [string]: number }?, XP: number?, Event: string? }?,
}
type Progress = { Status: string, Step: number, Progress: number, Completions: number }

local context: CoreTypes.ModuleContext? = nil
local quests: { [string]: QuestConfig } = {}
local order: { string } = {}
local maxActive = 0
local states: { [Player]: { [string]: Progress } } = {}

local stepSchema = Schema.Record({
	Text = Schema.String({ MinLength = 1, MaxLength = 200 }),
	Event = Schema.String({ Optional = true, MinLength = 1 }),
	Match = Schema.Any({ Optional = true }),
	Required = Schema.Number({ Optional = true, Integer = true, Min = 1, Max = 100000 }),
	ForEveryone = Schema.Boolean({ Optional = true }),
})

local Quest = {
	Name = "Quest",
	Dependencies = { "PlayerManager", "RemoteManager" },
	OptionalDependencies = { "Inventory", "Progression", "Dialogue" },
	SettingsSchema = Schema.Record({
		MaxActive = Schema.Number({ Optional = true, Integer = true, Min = 0, Max = 100 }),
		Quests = Schema.Map(
			Schema.String({ MinLength = 1, MaxLength = 64 }),
			Schema.Record({
				Title = Schema.String({ MinLength = 1, MaxLength = 100 }),
				Description = Schema.String({ Optional = true, MaxLength = 500 }),
				Steps = Schema.Array(stepSchema, { MinLength = 1 }),
				Requires = Schema.Array(Schema.String({ MinLength = 1 }), { Optional = true }),
				AutoStart = Schema.Boolean({ Optional = true }),
				Repeatable = Schema.Boolean({ Optional = true }),
				ClientAccept = Schema.Boolean({ Optional = true }),
				Abandonable = Schema.Boolean({ Optional = true }),
				Rewards = Schema.Record({
					Items = Schema.Map(
						Schema.String(),
						Schema.Number({ Integer = true, Min = 1 }),
						{ Optional = true }
					),
					XP = Schema.Number({ Optional = true, Min = 0 }),
					Event = Schema.String({ Optional = true, MinLength = 1 }),
				}, { Optional = true }),
			}),
			{ Optional = true }
		),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

local function stateOf(player: Player): { [string]: Progress }
	local perPlayer = states[player]
	if not perPlayer then
		perPlayer = {}
		states[player] = perPlayer
	end
	return perPlayer
end

local function isCompleted(player: Player, id: string): boolean
	local entry = stateOf(player)[id]
	return entry ~= nil and entry.Completions > 0
end

function Quest.GetStatus(_self: any, player: Player, id: string): string?
	local config = quests[id]
	if not config then
		return nil
	end
	local entry = stateOf(player)[id]
	if entry and entry.Status == "Active" then
		return "Active"
	end
	if entry and entry.Completions > 0 and not config.Repeatable then
		return "Completed"
	end
	for _, required in (config.Requires or {}) :: { string } do
		if not isCompleted(player, required) then
			return "Locked"
		end
	end
	return "Available"
end

function Quest.GetStep(_self: any, player: Player, id: string): (number?, number?)
	local entry = stateOf(player)[id]
	if not entry or entry.Status ~= "Active" then
		return nil, nil
	end
	return entry.Step, entry.Progress
end

function Quest.GetAll(_self: any, player: Player): { any }
	local list = {}
	for _, id in order do
		local config = quests[id]
		local status = Quest.GetStatus(Quest, player, id)
		local entry = stateOf(player)[id]
		local active = status == "Active" and entry
		local step = if active then config.Steps[(entry :: Progress).Step] else nil
		table.insert(list, {
			Id = id,
			Title = config.Title,
			Description = config.Description,
			Status = status,
			Step = if active then (entry :: Progress).Step else nil,
			StepCount = #config.Steps,
			StepText = step and step.Text,
			Progress = if active then (entry :: Progress).Progress else nil,
			Required = step and (step.Required or 1),
		})
	end
	return list
end

local function send(player: Player)
	ctx().GetModule("RemoteManager"):FireClient("Quest.Update", player, Quest.GetAll(Quest, player))
end

local function activeCount(player: Player): number
	local n = 0
	for _, entry in stateOf(player) do
		if entry.Status == "Active" then
			n += 1
		end
	end
	return n
end

local startAvailable: (player: Player) -> ()

local function giveRewards(player: Player, config: QuestConfig)
	local moduleContext = ctx()
	local rewards = config.Rewards
	if not rewards then
		return
	end
	if rewards.Items and moduleContext.HasModule("Inventory") then
		local inventory = moduleContext.GetModule("Inventory")
		for itemId, count in rewards.Items do
			local ok, reason = inventory:Give(player, itemId, count)
			if not ok then
				moduleContext.Logger:Warn(
					"Quest reward %s x%d for %s failed: %s",
					itemId,
					count,
					player.Name,
					tostring(reason)
				)
			end
		end
	end
	if rewards.XP and rewards.XP > 0 and moduleContext.HasModule("Progression") then
		moduleContext.GetModule("Progression"):AddXP(player, rewards.XP, "Quest")
	end
	if rewards.Event then
		moduleContext.Events:Publish("Quest.Reward", rewards.Event, player)
	end
end

local function advance(player: Player, id: string, amount: number)
	local config = quests[id]
	local entry = stateOf(player)[id]
	local step = config.Steps[entry.Step]
	entry.Progress += amount
	if entry.Progress < (step.Required or 1) then
		send(player)
		return
	end
	ctx().Events:Publish("Quest.StepCompleted", player, id, entry.Step)
	if entry.Step < #config.Steps then
		entry.Step += 1
		entry.Progress = 0
		send(player)
		return
	end
	entry.Status = "Completed"
	entry.Completions += 1
	entry.Step = 0
	entry.Progress = 0
	ctx().Events:Publish("Quest.Completed", player, id)
	giveRewards(player, config)
	startAvailable(player)
	send(player)
end

function Quest.Begin(_self: any, player: Player, id: string): (boolean, string?)
	assert(context, "Quest is not running")
	if not quests[id] then
		return false, "UnknownQuest"
	end
	if not ctx().GetModule("PlayerManager"):IsActive(player) then
		return false, "NotTracked"
	end
	local status = Quest.GetStatus(Quest, player, id)
	if status ~= "Available" then
		return false, status
	end
	if maxActive > 0 and activeCount(player) >= maxActive then
		return false, "TooMany"
	end
	local perPlayer = stateOf(player)
	local previous = perPlayer[id]
	perPlayer[id] = { Status = "Active", Step = 1, Progress = 0, Completions = previous and previous.Completions or 0 }
	ctx().Events:Publish("Quest.Started", player, id)
	send(player)
	return true
end

function Quest.Abandon(_self: any, player: Player, id: string): boolean
	local entry = stateOf(player)[id]
	if not entry or entry.Status ~= "Active" then
		return false
	end
	entry.Status = "Abandoned"
	entry.Step = 0
	entry.Progress = 0
	ctx().Events:Publish("Quest.Abandoned", player, id)
	send(player)
	return true
end

function Quest.Progress(_self: any, player: Player, id: string, amount: number?): (boolean, string?)
	if not quests[id] then
		return false, "UnknownQuest"
	end
	local entry = stateOf(player)[id]
	if not entry or entry.Status ~= "Active" then
		return false, "NotActive"
	end
	advance(player, id, amount or 1)
	return true
end

function Quest.Reset(_self: any, player: Player)
	states[player] = {}
	startAvailable(player)
	send(player)
end

startAvailable = function(player: Player)
	for _, id in order do
		if quests[id].AutoStart and Quest.GetStatus(Quest, player, id) == "Available" then
			local entry = stateOf(player)[id]
			if not entry or entry.Status ~= "Abandoned" then
				Quest.Begin(Quest, player, id)
			end
		end
	end
end

-- Called for every published event that some step listens to.
local function onEvent(eventName: string, ...: any)
	local players = ctx().GetModule("PlayerManager")
	local args = table.pack(...)
	local actor: Player? = nil
	for index = 1, args.n do
		local value = args[index]
		if typeof(value) == "Instance" and value:IsA("Player") and players:IsActive(value) then
			actor = value
			break
		end
	end
	for player, perPlayer in states do
		for id, entry in perPlayer do
			if entry.Status == "Active" then
				local step = quests[id].Steps[entry.Step]
				if step.Event == eventName and (player == actor or step.ForEveryone) then
					local matched = step.Match == nil
					for index = 1, args.n do
						if not matched and args[index] == step.Match then
							matched = true
						end
					end
					if matched then
						advance(player, id, 1)
					end
				end
			end
		end
	end
end

local function registerDialogue(dialogue: any)
	dialogue:RegisterCondition("QuestAvailable", function(player: Player, arg: string?): boolean
		return arg ~= nil and Quest.GetStatus(Quest, player, arg) == "Available"
	end)
	dialogue:RegisterCondition("QuestActive", function(player: Player, arg: string?): boolean
		return arg ~= nil and Quest.GetStatus(Quest, player, arg) == "Active"
	end)
	dialogue:RegisterCondition("QuestCompleted", function(player: Player, arg: string?): boolean
		return arg ~= nil and isCompleted(player, arg)
	end)
	dialogue:RegisterAction("StartQuest", function(player: Player, arg: string?)
		if arg then
			Quest.Begin(Quest, player, arg)
		end
	end)
	dialogue:RegisterAction("ProgressQuest", function(player: Player, arg: string?)
		if arg then
			Quest.Progress(Quest, player, arg)
		end
	end)
end

function Quest.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	quests = moduleContext.Settings.Quests or {}
	maxActive = moduleContext.Settings.MaxActive or 0
	states = {}
	order = {}
	for id in quests do
		table.insert(order, id)
	end
	table.sort(order)

	local remotes = moduleContext.GetModule("RemoteManager")
	remotes:DeclareEvent("Quest.Update")
	remotes:DeclareEvent("Quest.Accept", {
		ClientCanFire = true,
		Args = { Schema.String({ MinLength = 1, MaxLength = 64 }) },
		RateLimit = { Rate = 2, Burst = 4 },
	})
	remotes:DeclareEvent("Quest.Abandon", {
		ClientCanFire = true,
		Args = { Schema.String({ MinLength = 1, MaxLength = 64 }) },
		RateLimit = { Rate = 2, Burst = 4 },
	})
	remotes:OnServerEvent("Quest.Accept", function(player: Player, id: string)
		local config = quests[id]
		if config and config.ClientAccept then
			Quest.Begin(Quest, player, id)
		end
	end)
	remotes:OnServerEvent("Quest.Abandon", function(player: Player, id: string)
		local config = quests[id]
		if config and config.Abandonable ~= false then
			Quest.Abandon(Quest, player, id)
		end
	end)

	if moduleContext.HasModule("Dialogue") then
		registerDialogue(moduleContext.GetModule("Dialogue"))
	end

	local listened: { [string]: boolean } = {}
	for _, config in quests do
		for _, step in config.Steps do
			if step.Event and not listened[step.Event] then
				local eventName = step.Event :: string
				listened[eventName] = true
				moduleContext.Trove:Add(moduleContext.Events:Subscribe(eventName, function(...)
					onEvent(eventName, ...)
				end))
			end
		end
	end
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Joined", function(player: Player)
		states[player] = {}
		startAvailable(player)
		send(player)
	end))
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Leaving", function(player: Player)
		states[player] = nil
	end))
end

function Quest.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	for id, config in quests do
		for _, required in (config.Requires or {}) :: { string } do
			if not quests[required] then
				error(string.format("Quest '%s' requires unknown quest '%s'", id, required))
			end
		end
		local rewards = config.Rewards
		if rewards and rewards.Items and not moduleContext.HasModule("Inventory") then
			moduleContext.Logger:Warn("Quest '%s' rewards items but Inventory is not enabled", id)
		end
		if rewards and rewards.XP and not moduleContext.HasModule("Progression") then
			moduleContext.Logger:Warn("Quest '%s' rewards XP but Progression is not enabled", id)
		end
	end
end

function Quest.Destroy(_self: any)
	states = {}
	context = nil
end

return Quest
