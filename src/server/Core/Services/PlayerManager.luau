--!strict
--[[
	PlayerManager (server, built-in, enabled by default)
	Tracks the lifecycle of every player and gives each one a Trove that is
	cleaned when they leave, so per-player connections never leak.

	Events published (context.Events):
		Player.Joined(player, record)    after the record exists
		Player.CharacterAdded(player, character)  every spawn of a tracked player
		Player.Leaving(player, record)   before the record and its Trove are cleaned
		Player.Left(userId)              after cleanup

	Players already in the server when the Kernel starts are processed in
	Start, so modules that subscribe in Init receive Player.Joined for them.

	Settings (ModuleSettings.PlayerManager):
		KickWhenFull  boolean  kick players beyond Settings.MaxPlayers (default false)
		FullMessage   string   kick message

	Usage from another module (Dependencies = { "PlayerManager" }):
		local players = context.GetModule("PlayerManager")
		for _, player in players:GetPlayers() do ... end
		players:GetPlayerTrove(player):Add(player.CharacterAdded:Connect(onCharacter))
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)
local Trove = require(HorrorKit.Utilities.Trove)

export type PlayerRecord = {
	Player: Player,
	UserId: number,
	JoinedAt: number,
	Trove: Trove.Trove,
	-- Free storage for modules, keyed by module name by convention.
	Data: { [string]: any },
}

local records: { [Player]: PlayerRecord } = {}
local order: { Player } = {}
local context: CoreTypes.ModuleContext? = nil
local kickWhenFull = false
local fullMessage = "This server is full."

local PlayerManager = {
	Name = "PlayerManager",
	EnabledByDefault = true,
	SettingsSchema = Schema.Record({
		KickWhenFull = Schema.Boolean({ Optional = true }),
		FullMessage = Schema.String({ Optional = true, MaxLength = 200 }),
	}),
}

local function maxPlayers(): number
	local ctx = context :: CoreTypes.ModuleContext
	if ctx.Config then
		return ctx.Config:Get("Settings.MaxPlayers")
	end
	return math.huge
end

local function onPlayerAdded(player: Player)
	local ctx = context :: CoreTypes.ModuleContext
	if records[player] then
		return
	end
	if kickWhenFull and #order >= maxPlayers() then
		ctx.Logger:Info("Kicking %s: server is full (%d)", player.Name, maxPlayers())
		player:Kick(fullMessage)
		return
	end
	local record: PlayerRecord = {
		Player = player,
		UserId = player.UserId,
		JoinedAt = os.clock(),
		Trove = Trove.new(),
		Data = {},
	}
	records[player] = record
	table.insert(order, player)
	ctx.Logger:Debug("%s joined (%d players)", player.Name, #order)
	ctx.Events:Publish("Player.Joined", player, record)
	record.Trove:Add(player.CharacterAdded:Connect(function(character: Model)
		ctx.Events:Publish("Player.CharacterAdded", player, character)
	end))
end

local function onPlayerRemoving(player: Player)
	local ctx = context :: CoreTypes.ModuleContext
	local record = records[player]
	if not record then
		return
	end
	ctx.Events:Publish("Player.Leaving", player, record)
	for _, err in record.Trove:Clean() do
		ctx.Logger:Warn("Cleanup for %s failed: %s", player.Name, err)
	end
	records[player] = nil
	local index = table.find(order, player)
	if index then
		table.remove(order, index)
	end
	ctx.Logger:Debug("%s left (%d players)", player.Name, #order)
	ctx.Events:Publish("Player.Left", record.UserId)
end

function PlayerManager.Init(_self: any, ctx: CoreTypes.ModuleContext)
	context = ctx
	records = {}
	order = {}
	kickWhenFull = ctx.Settings.KickWhenFull == true
	fullMessage = ctx.Settings.FullMessage or "This server is full."
end

function PlayerManager.Start(_self: any, ctx: CoreTypes.ModuleContext)
	ctx.Trove:Add(Players.PlayerAdded:Connect(onPlayerAdded))
	ctx.Trove:Add(Players.PlayerRemoving:Connect(onPlayerRemoving))
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end
end

function PlayerManager.Destroy(_self: any)
	for _, record in records do
		record.Trove:Clean()
	end
	records = {}
	order = {}
	context = nil
end

-- Tracked players in join order.
function PlayerManager.GetPlayers(_self: any): { Player }
	return table.clone(order)
end

function PlayerManager.GetCount(_self: any): number
	return #order
end

function PlayerManager.IsActive(_self: any, player: any): boolean
	return records[player] ~= nil
end

function PlayerManager.GetRecord(_self: any, player: Player): PlayerRecord?
	return records[player]
end

-- Trove cleaned when the player leaves. Errors for untracked players.
function PlayerManager.GetPlayerTrove(_self: any, player: Player): Trove.Trove
	local record = records[player]
	assert(record, "GetPlayerTrove: player is not tracked")
	return record.Trove
end

function PlayerManager.IsFull(_self: any): boolean
	if context == nil then
		return false
	end
	return #order >= maxPlayers()
end

return PlayerManager
