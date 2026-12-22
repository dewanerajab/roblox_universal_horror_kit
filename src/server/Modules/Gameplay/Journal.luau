--!strict
--[[
	Journal (server, opt-in: Modules = { Journal = true })
	The team's shared notebook: each finding is written once, whoever finds
	it, and everyone reads the same list. Text of undiscovered entries is
	never sent to clients.

	With Interaction enabled, a part tagged HK_Interactable with
	HK_Action = "Document" and HK_Entry = "<entry id>" records that entry.

	Settings (ModuleSettings.Journal):
		Entries = {
			Row1 = { Title = "Deret 1", Text = "22", Category = "Chalk" },
		}

	API: Add(id, player?) --> (ok, reason?), Has(id), GetAll(), Reset()
	Reasons: UnknownEntry, Known
	Event: Journal.EntryAdded(id, player?, category?)
		Objectives can count a category with
		Event = "Journal.EntryAdded", Match = "Chalk"
	Remote to every client: Journal.Update(list) in the order found, with
		{ Id, Title, Text, Category } entries
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)

export type Entry = { Id: string, Title: string, Text: string, Category: string? }

local ACTION = "Document"

local context: CoreTypes.ModuleContext? = nil
local entries: { [string]: Entry } = {}
local found: { Entry } = {}

local Journal = {
	Name = "Journal",
	Dependencies = { "RemoteManager" },
	OptionalDependencies = { "Interaction" },
	SettingsSchema = Schema.Record({
		Entries = Schema.Map(
			Schema.String({ MinLength = 1, MaxLength = 64 }),
			Schema.Record({
				Title = Schema.String({ MinLength = 1, MaxLength = 100 }),
				Text = Schema.String({ MinLength = 1, MaxLength = 4000 }),
				Category = Schema.String({ Optional = true, MinLength = 1, MaxLength = 64 }),
			}),
			{ Optional = true }
		),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	assert(context, "Journal is not running")
	return context
end

local function send()
	ctx().GetModule("RemoteManager"):FireAllClients("Journal.Update", found)
end

function Journal.Has(_self: any, id: string): boolean
	for _, entry in found do
		if entry.Id == id then
			return true
		end
	end
	return false
end

function Journal.GetAll(_self: any): { Entry }
	return table.clone(found)
end

function Journal.Add(_self: any, id: string, player: Player?): (boolean, string?)
	local entry = entries[id]
	if not entry then
		return false, "UnknownEntry"
	end
	if Journal.Has(Journal, id) then
		return false, "Known"
	end
	table.insert(found, entry)
	send()
	ctx().Events:Publish("Journal.EntryAdded", id, player, entry.Category)
	return true, nil
end

function Journal.Reset(_self: any)
	found = {}
	send()
end

function Journal.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	entries = {}
	found = {}
	for id, entry in moduleContext.Settings.Entries or {} do
		entries[id] = { Id = id, Title = entry.Title, Text = entry.Text, Category = entry.Category }
	end
	local remotes = moduleContext.GetModule("RemoteManager")
	remotes:DeclareEvent("Journal.Update")
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Joined", function(player: Player)
		remotes:FireClient("Journal.Update", player, found)
	end))
	if moduleContext.HasModule("Interaction") then
		moduleContext.GetModule("Interaction"):RegisterAction(ACTION, {
			CanInteract = function(_player: Player, object: any): (boolean, string?)
				local id = object.Instance:GetAttribute("HK_Entry")
				if type(id) ~= "string" or not entries[id] then
					return false, "UnknownEntry"
				end
				return not Journal.Has(Journal, id), "Known"
			end,
			Handler = function(player: Player, object: any)
				Journal.Add(Journal, object.Instance:GetAttribute("HK_Entry"), player)
			end,
		})
	end
end

function Journal.Destroy(_self: any)
	entries = {}
	found = {}
	context = nil
end

return Journal
