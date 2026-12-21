--!strict
--[[
	Objectives (server, opt-in: Modules = { Objectives = true })
	Shared objectives for the whole server (co-op friendly). Defined in order
	in the profile:

		ModuleSettings = {
			Objectives = {
				List = {
					{ Id = "FindKeys", Text = "Find the 3 keys", Required = 3,
					  Event = "Inventory.ItemAdded", Match = "Key" },
					{ Id = "OpenGate", Text = "Open the gate", Requires = { "FindKeys" },
					  Event = "Puzzle.Solved", Match = "Gate" },
					{ Id = "Notes", Text = "Read every note", Required = 5, Optional = true },
					{ Id = "Escape", Text = "Escape", Requires = { "OpenGate" } },
				},
				EndSessionOnComplete = false,
			},
		}

	Status: Locked (a Requires objective is not completed), Active, Completed.
	Automatic progress: when Event is published and Match is nil or equals
	one of the event's arguments, the objective gains 1 progress. Anything
	else can call objectives:Progress / objectives:Complete.

	When every non-optional objective is completed, Objectives.AllCompleted
	is published once (and the active session ends when EndSessionOnComplete).

	API: Progress(id, amount?, player?) --> (ok, reason?), Complete(id, player?),
	     Get(id), GetAll(), IsCompleted(id), AreAllCompleted(), Reset(),
	     GetMarkers(id) (HK_Objective map objects with HK_ObjectiveId = id)
	Reasons: UnknownObjective, Locked, Completed
	Events: Objectives.Progressed(id, progress, required, player?),
	        Objectives.Completed(id, player?), Objectives.Unlocked(id),
	        Objectives.AllCompleted()
	Remote to every client: Objectives.Update(list) with
	        { Id, Text, Progress, Required, Status, Optional } entries
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)

export type Objective = {
	Id: string,
	Text: string,
	Required: number,
	Progress: number,
	Status: string,
	Optional: boolean,
	Requires: { string },
}

local context: CoreTypes.ModuleContext? = nil
local list: { Objective } = {}
local byId: { [string]: Objective } = {}
local configs: { any } = {}
local allDone = false
local endSessionOnComplete = false

local Objectives = {
	Name = "Objectives",
	Dependencies = { "RemoteManager", "MapRegistry" },
	OptionalDependencies = { "SessionManager" },
	SettingsSchema = Schema.Record({
		EndSessionOnComplete = Schema.Boolean({ Optional = true }),
		List = Schema.Array(
			Schema.Record({
				Id = Schema.String({ MinLength = 1, MaxLength = 64 }),
				Text = Schema.String({ Optional = true, MaxLength = 200 }),
				Required = Schema.Number({ Optional = true, Integer = true, Min = 1, Max = 100000 }),
				Requires = Schema.Array(Schema.String({ MinLength = 1 }), { Optional = true }),
				Optional = Schema.Boolean({ Optional = true }),
				Event = Schema.String({ Optional = true, MinLength = 1 }),
				Match = Schema.Any({ Optional = true }),
			}),
			{ Optional = true }
		),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

local function snapshot(): { any }
	local result = {}
	for _, objective in list do
		table.insert(result, {
			Id = objective.Id,
			Text = objective.Text,
			Progress = objective.Progress,
			Required = objective.Required,
			Status = objective.Status,
			Optional = objective.Optional,
		})
	end
	return result
end

local function broadcast()
	ctx().GetModule("RemoteManager"):FireAllClients("Objectives.Update", snapshot())
end

local function requirementsMet(objective: Objective): boolean
	for _, id in objective.Requires do
		local other = byId[id]
		if not other or other.Status ~= "Completed" then
			return false
		end
	end
	return true
end

-- Unlocks objectives whose requirements are now met and checks for the end.
local function refresh()
	local moduleContext = ctx()
	for _, objective in list do
		if objective.Status == "Locked" and requirementsMet(objective) then
			objective.Status = "Active"
			moduleContext.Events:Publish("Objectives.Unlocked", objective.Id)
		end
	end
	if not allDone and Objectives.AreAllCompleted(Objectives) then
		allDone = true
		moduleContext.Events:Publish("Objectives.AllCompleted")
		if endSessionOnComplete and moduleContext.HasModule("SessionManager") then
			moduleContext.GetModule("SessionManager"):EndSession("ObjectivesCompleted")
		end
	end
end

local function build()
	list = {}
	byId = {}
	allDone = false
	for _, config in configs do
		local objective: Objective = {
			Id = config.Id,
			Text = config.Text or config.Id,
			Required = config.Required or 1,
			Progress = 0,
			Status = "Locked",
			Optional = config.Optional == true,
			Requires = config.Requires or {},
		}
		table.insert(list, objective)
		byId[objective.Id] = objective
	end
	for _, objective in list do
		if #objective.Requires == 0 then
			objective.Status = "Active"
		end
	end
end

function Objectives.Get(_self: any, id: string): Objective?
	local objective = byId[id]
	return if objective then table.clone(objective) else nil
end

function Objectives.GetAll(_self: any): { any }
	return snapshot()
end

function Objectives.IsCompleted(_self: any, id: string): boolean
	local objective = byId[id]
	return objective ~= nil and objective.Status == "Completed"
end

function Objectives.AreAllCompleted(_self: any): boolean
	local any = false
	for _, objective in list do
		if not objective.Optional then
			any = true
			if objective.Status ~= "Completed" then
				return false
			end
		end
	end
	return any
end

function Objectives.Progress(_self: any, id: string, amount: number?, player: Player?): (boolean, string?)
	assert(context, "Objectives is not running")
	local objective = byId[id]
	if not objective then
		return false, "UnknownObjective"
	end
	if objective.Status == "Locked" then
		return false, "Locked"
	end
	if objective.Status == "Completed" then
		return false, "Completed"
	end
	local moduleContext = ctx()
	objective.Progress = math.min(objective.Required, objective.Progress + (amount or 1))
	moduleContext.Events:Publish("Objectives.Progressed", id, objective.Progress, objective.Required, player)
	if objective.Progress >= objective.Required then
		objective.Status = "Completed"
		moduleContext.Events:Publish("Objectives.Completed", id, player)
		refresh()
	end
	broadcast()
	return true
end

function Objectives.Complete(_self: any, id: string, player: Player?): (boolean, string?)
	local objective = byId[id]
	if not objective then
		return false, "UnknownObjective"
	end
	return Objectives.Progress(Objectives, id, objective.Required, player)
end

function Objectives.Reset(_self: any)
	build()
	broadcast()
end

function Objectives.GetMarkers(_self: any, id: string): { any }
	local result = {}
	for _, object in ctx().GetModule("MapRegistry"):GetAll("Objective") do
		if object.Instance:GetAttribute("HK_ObjectiveId") == id then
			table.insert(result, object)
		end
	end
	return result
end

function Objectives.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	configs = moduleContext.Settings.List or {}
	endSessionOnComplete = moduleContext.Settings.EndSessionOnComplete == true
	local seen: { [string]: boolean } = {}
	for _, config in configs do
		if seen[config.Id] then
			error("Duplicate objective id '" .. config.Id .. "'")
		end
		seen[config.Id] = true
	end
	for _, config in configs do
		for _, required in config.Requires or {} do
			if not seen[required] then
				error("Objective '" .. config.Id .. "' requires unknown objective '" .. required .. "'")
			end
		end
	end
	build()

	local remotes = moduleContext.GetModule("RemoteManager")
	remotes:DeclareEvent("Objectives.Update")
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Joined", function(player: Player)
		remotes:FireClient("Objectives.Update", player, snapshot())
	end))

	for _, config in configs do
		local eventName = config.Event
		if eventName then
			local id = config.Id
			local match = config.Match
			moduleContext.Trove:Add(moduleContext.Events:Subscribe(eventName, function(...)
				local args = table.pack(...)
				local player: Player? = nil
				local matched = match == nil
				for index = 1, args.n do
					local arg = args[index]
					if match ~= nil and arg == match then
						matched = true
					end
					if player == nil and typeof(arg) == "Instance" and arg:IsA("Player") then
						player = arg
					end
				end
				local objective = byId[id]
				if matched and objective and objective.Status == "Active" then
					Objectives.Progress(Objectives, id, 1, player)
				end
			end))
		end
	end
end

function Objectives.Destroy(_self: any)
	list = {}
	byId = {}
	context = nil
end

return Objectives
