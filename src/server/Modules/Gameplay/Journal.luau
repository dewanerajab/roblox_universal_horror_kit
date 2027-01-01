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
			Letter = {
				Title = "A letter", Text = "The ink has run.", -- without a version
				Set = "Letter", -- a set of the Perception module
				Versions = {
					Calm = { Text = "We left on Tuesday." },
					Afraid = { Text = "They took us on Tuesday." },
				},
			},
		}
	With Set and Versions, each player reads the version that Perception gave them
	in that set, in the notebook as on the map. No client is told that there are
	others. When Perception gives a player another version, the page changes.

	API: Add(id, player?) --> (ok, reason?), Has(id), HasEntry(id) (is there such an
	     entry), GetAll(player?) (as this player reads it), Reset()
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
type Versions = { Set: string, Versions: { [string]: { Title: string?, Text: string } } }

local ACTION = "Document"

local context: CoreTypes.ModuleContext? = nil
local entries: { [string]: Entry } = {}
local versions: { [string]: Versions } = {} -- of entries that differ per player
local found: { Entry } = {}

local Journal = {
	Name = "Journal",
	Dependencies = { "RemoteManager", "PlayerManager" },
	OptionalDependencies = { "Interaction", "Perception" },
	SettingsSchema = Schema.Record({
		Entries = Schema.Map(
			Schema.String({ MinLength = 1, MaxLength = 64 }),
			Schema.Record({
				Title = Schema.String({ MinLength = 1, MaxLength = 100 }),
				Text = Schema.String({ MinLength = 1, MaxLength = 4000 }),
				Category = Schema.String({ Optional = true, MinLength = 1, MaxLength = 64 }),
				Set = Schema.String({ Optional = true, MinLength = 1, MaxLength = 64 }),
				Versions = Schema.Map(
					Schema.String({ MinLength = 1, MaxLength = 64 }),
					Schema.Record({
						Title = Schema.String({ Optional = true, MinLength = 1, MaxLength = 100 }),
						Text = Schema.String({ MinLength = 1, MaxLength = 4000 }),
					}),
					{ Optional = true }
				),
			}, {
				Check = function(entry)
					return if (entry.Set ~= nil) == (entry.Versions ~= nil)
						then nil
						else "Set and Versions belong together"
				end,
			}),
			{ Optional = true }
		),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	assert(context, "Journal is not running")
	return context
end

local function read(entry: Entry, player: Player): Entry
	local own = versions[entry.Id]
	if not own or not ctx().HasModule("Perception") then
		return entry
	end
	local name = ctx().GetModule("Perception"):GetVersion(player, own.Set)
	local version = if name then own.Versions[name] else nil
	return if version
		then { Id = entry.Id, Title = version.Title or entry.Title, Text = version.Text, Category = entry.Category }
		else entry
end

local function differs(setName: string?): boolean
	for _, entry in found do
		local own = versions[entry.Id]
		if own and (setName == nil or own.Set == setName) then
			return true
		end
	end
	return false
end

local function sendTo(player: Player)
	ctx().GetModule("RemoteManager"):FireClient("Journal.Update", player, Journal.GetAll(Journal, player))
end

local function send()
	if not differs() then
		ctx().GetModule("RemoteManager"):FireAllClients("Journal.Update", found)
		return
	end
	for _, player in ctx().GetModule("PlayerManager"):GetPlayers() do
		sendTo(player)
	end
end

function Journal.HasEntry(_self: any, id: string): boolean
	return entries[id] ~= nil
end

function Journal.Has(_self: any, id: string): boolean
	for _, entry in found do
		if entry.Id == id then
			return true
		end
	end
	return false
end

function Journal.GetAll(_self: any, player: Player?): { Entry }
	local list = table.clone(found)
	if player then
		for index, entry in list do
			list[index] = read(entry, player)
		end
	end
	return list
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
	versions = {}
	found = {}
	for id, entry in moduleContext.Settings.Entries or {} do
		if entry.Set then
			versions[id] = { Set = entry.Set, Versions = entry.Versions }
		end
		entries[id] = { Id = id, Title = entry.Title, Text = entry.Text, Category = entry.Category }
	end
	local remotes = moduleContext.GetModule("RemoteManager")
	remotes:DeclareEvent("Journal.Update")
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Joined", function(player: Player)
		sendTo(player)
	end))
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Perception.Assigned", function(player: Player, set: string)
		if differs(set) then
			sendTo(player)
		end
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

function Journal.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	local perception = if moduleContext.HasModule("Perception") then moduleContext.GetModule("Perception") else nil
	for id, own in versions do
		if not perception then
			moduleContext.Logger:Warn("Entry '%s' has versions, which need the Perception module", id)
			continue
		end
		for name in own.Versions do
			if not perception:HasVersion(own.Set, name) then
				moduleContext.Logger:Warn("Entry '%s': Perception has no version '%s' in set '%s'", id, name, own.Set)
			end
		end
	end
end

function Journal.Destroy(_self: any)
	entries = {}
	found = {}
	context = nil
end

return Journal
