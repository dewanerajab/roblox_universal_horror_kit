--!strict
--[[
	PlayerSync (server, opt-in: Modules = { PlayerSync = true })
	Small public per-player values that every client can see (ready state,
	chosen character, emote, status text). Values are stored as Player
	attributes named HK_<Key>, which Roblox replicates to every client.

		ModuleSettings = {
			PlayerSync = {
				Keys = {
					Ready = { Type = "boolean", ClientWritable = true, Default = false },
					Emote = { Type = "string", ClientWritable = true, MaxLength = 20 },
					Kills = { Type = "number", Min = 0 },          -- server only
				},
			},
		}

	Only declared keys can be set. ClientWritable keys can be changed by the
	owning player through the remote "PlayerSync.Set"(key, value); the value
	is checked against the key (Type, MaxLength, Min, Max) and rate limited.
	Everything else is server-only.

	API: Set(player, key, value) --> (ok, reason?), Get(player, key), GetAll(key) --> { [Player]: value },
	     AllEqual(key, value, players?) (e.g. everyone Ready)
	Reasons: UnknownKey, BadValue, NotTracked (client writes to server-only keys are dropped)
	Events: PlayerSync.Changed(player, key, value, previous)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)

local context: CoreTypes.ModuleContext? = nil
local keys: { [string]: { [string]: any } } = {}
local schemas: { [string]: Schema.SchemaNode } = {}

local PlayerSync = {
	Name = "PlayerSync",
	Dependencies = { "PlayerManager", "RemoteManager" },
	SettingsSchema = Schema.Record({
		Keys = Schema.Map(
			Schema.String({ MinLength = 1, MaxLength = 32, Pattern = "^%a[%w_]*$" }),
			Schema.Record({
				Type = Schema.Enum({ "boolean", "number", "string" }),
				ClientWritable = Schema.Boolean({ Optional = true }),
				Default = Schema.Any({ Optional = true }),
				MaxLength = Schema.Number({ Optional = true, Integer = true, Min = 1, Max = 200 }),
				Min = Schema.Number({ Optional = true }),
				Max = Schema.Number({ Optional = true }),
			}),
			{ Optional = true }
		),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

local function buildSchema(config: { [string]: any }): Schema.SchemaNode
	if config.Type == "boolean" then
		return Schema.Boolean()
	elseif config.Type == "number" then
		return Schema.Number({ Min = config.Min, Max = config.Max })
	end
	return Schema.String({ MaxLength = config.MaxLength or 50 })
end

function PlayerSync.Get(_self: any, player: Player, key: string): any
	return player:GetAttribute("HK_" .. key)
end

function PlayerSync.GetAll(_self: any, key: string): { [Player]: any }
	local result = {}
	for _, player in ctx().GetModule("PlayerManager"):GetPlayers() do
		result[player] = player:GetAttribute("HK_" .. key)
	end
	return result
end

function PlayerSync.AllEqual(_self: any, key: string, value: any, players: { Player }?): boolean
	local list = players or ctx().GetModule("PlayerManager"):GetPlayers()
	if #list == 0 then
		return false
	end
	for _, player in list do
		if player:GetAttribute("HK_" .. key) ~= value then
			return false
		end
	end
	return true
end

function PlayerSync.Set(_self: any, player: Player, key: string, value: any): (boolean, string?)
	assert(context, "PlayerSync is not running")
	local schema = schemas[key]
	if not schema then
		return false, "UnknownKey"
	end
	if not ctx().GetModule("PlayerManager"):IsActive(player) then
		return false, "NotTracked"
	end
	if value ~= nil and not Schema.Validate(schema, value) then
		return false, "BadValue"
	end
	local attribute = "HK_" .. key
	local previous = player:GetAttribute(attribute)
	if previous == value then
		return true
	end
	player:SetAttribute(attribute, value)
	ctx().Events:Publish("PlayerSync.Changed", player, key, value, previous)
	return true
end

function PlayerSync.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	keys = moduleContext.Settings.Keys or {}
	schemas = {}
	for key, config in keys do
		schemas[key] = buildSchema(config)
		if config.Default ~= nil and not Schema.Validate(schemas[key], config.Default) then
			error("PlayerSync key '" .. key .. "' has a Default that does not match its Type")
		end
	end

	local remotes = moduleContext.GetModule("RemoteManager")
	remotes:DeclareEvent("PlayerSync.Set", {
		ClientCanFire = true,
		Args = { Schema.String({ MinLength = 1, MaxLength = 32 }), Schema.Any({ Optional = true }) },
		RateLimit = { Rate = 4, Burst = 8 },
	})
	remotes:OnServerEvent("PlayerSync.Set", function(player: Player, key: string, value: any)
		local config = keys[key]
		if not config or not config.ClientWritable then
			moduleContext.Logger:Debug("%s tried to set read-only sync key '%s'", player.Name, key)
			return
		end
		PlayerSync.Set(PlayerSync, player, key, value)
	end)

	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Joined", function(player: Player)
		for key, config in keys do
			if config.Default ~= nil then
				PlayerSync.Set(PlayerSync, player, key, config.Default)
			end
		end
	end))
end

function PlayerSync.Destroy(_self: any)
	context = nil
end

return PlayerSync
