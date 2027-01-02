--!strict
--[[
	PlaceTravel (server, opt-in: Modules = { PlaceTravel = true })
	Sends a group of players together to a new private (reserved) server of a
	place in the same experience, and retries when Roblox reports a failure.

		travel:Send(players, {
			PlaceId = 123,             -- default: this place
			Data = { Chapter = "1" },  -- optional
		}) --> (ok, reason?)           -- yields until Roblox accepted or refused

	ServerId = "..." sends them into the private server with that id instead of a new
	one, for a player who lost the connection: it is what game.PrivateServerId says
	there. Roblox starts that server again when it has closed meanwhile. Public = true
	sends them to any public server of the place, e.g. back to a lobby.

	Data reaches the other server through Player:GetJoinData(). Clients can
	read it, so never put anything there that has to be trusted.

	A teleport can still fail after it was accepted. Failure, Flooded and
	GameFull are tried again for that player, into the same server; when that
	does not help, PlaceTravel.Failed tells the game.

	Settings (ModuleSettings.PlaceTravel):
		Attempts      tries per player and per group (default 3)
		RetryDelay    seconds, doubled after every try (default 2)

	API: Send(players, options), SetTransport(transport) for tests
	Reasons: NoPlayers, TeleportFailed
	Events: PlaceTravel.Sent(players, serverId)   serverId is nil when Public
	        PlaceTravel.Failed(player, reason)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)

export type SendOptions = {
	PlaceId: number?,
	ServerId: string?,
	Public: boolean?,
	Data: { [string]: any }?,
}
type Trip = { PlaceId: number, ServerId: string?, Data: { [string]: any }?, Tries: number }
export type Transport = {
	NewServerId: () -> string,
	-- Errors when Roblox refuses the teleport. Without a serverId: a public server.
	Teleport: (placeId: number, players: { Player }, serverId: string?, data: { [string]: any }?) -> (),
	-- Calls back when an accepted teleport fails later.
	OnFailed: (callback: (player: Player, result: string) -> ()) -> RBXScriptConnection,
	Wait: (seconds: number) -> (),
}

local RETRY = { Failure = true, Flooded = true, GameFull = true }

local context: CoreTypes.ModuleContext? = nil
local trips: { [Player]: Trip } = {}
local attempts, retryDelay = 3, 2
local override: Transport? = nil

local PlaceTravel = {
	Name = "PlaceTravel",
	Dependencies = { "PlayerManager" },
	SettingsSchema = Schema.Record({
		Attempts = Schema.Number({ Optional = true, Integer = true, Min = 1, Max = 10 }),
		RetryDelay = Schema.Number({ Optional = true, Min = 0, Max = 60 }),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	assert(context, "PlaceTravel is not running")
	return context
end

local function robloxTransport(): Transport
	local TeleportService = game:GetService("TeleportService")
	local HttpService = game:GetService("HttpService")
	return {
		NewServerId = function(): string
			return HttpService:GenerateGUID(false)
		end,
		Teleport = function(placeId, players, serverId, data)
			local options = Instance.new("TeleportOptions")
			if serverId then
				options.ReservedServerId = serverId
			end
			if data then
				options:SetTeleportData(data)
			end
			TeleportService:TeleportAsync(placeId, players, options)
		end,
		OnFailed = function(callback)
			return TeleportService.TeleportInitFailed:Connect(
				function(player: Player, result: Enum.TeleportResult, message: string)
					ctx().Logger:Warn("Teleport of %s failed: %s %s", player.Name, result.Name, message)
					callback(player, result.Name)
				end
			)
		end,
		Wait = function(seconds: number)
			task.wait(seconds)
		end,
	}
end

local transport: Transport

-- For tests: call before the Kernel starts.
function PlaceTravel.SetTransport(_self: any, newTransport: Transport?)
	override = newTransport
end

local function present(players: { Player }): { Player }
	local result: { Player } = {}
	for _, player in players do
		if context and ctx().GetModule("PlayerManager"):IsActive(player) then
			table.insert(result, player)
		end
	end
	return result
end

local function teleport(trip: Trip, players: { Player }): boolean
	local ok, message = pcall(function(): string?
		transport.Teleport(trip.PlaceId, players, trip.ServerId, trip.Data)
		return nil
	end)
	if not ok and context then
		ctx().Logger:Warn("Teleport refused: %s", tostring(message))
	end
	return ok
end

function PlaceTravel.Send(_self: any, players: { Player }, options: SendOptions?): (boolean, string?)
	local opts: SendOptions = options or {}
	local trip: Trip = {
		PlaceId = opts.PlaceId or game.PlaceId,
		ServerId = if opts.Public then nil else opts.ServerId or transport.NewServerId(),
		Data = opts.Data,
		Tries = 1,
	}
	for try = 1, attempts do
		local group = present(players)
		if #group == 0 then
			return false, "NoPlayers"
		end
		for _, player in group do
			trips[player] = table.clone(trip)
		end
		if teleport(trip, group) then
			ctx().Events:Publish("PlaceTravel.Sent", group, trip.ServerId)
			return true, nil
		end
		for _, player in group do
			trips[player] = nil
		end
		if try < attempts then
			transport.Wait(retryDelay * 2 ^ (try - 1))
		end
	end
	return false, "TeleportFailed"
end

local function onFailed(player: Player, result: string)
	local trip = trips[player]
	if not trip then
		return
	end
	while RETRY[result] and trip.Tries < attempts do
		transport.Wait(retryDelay * 2 ^ (trip.Tries - 1))
		if trips[player] ~= trip or #present({ player }) == 0 then
			return -- left, or on another trip by now
		end
		trip.Tries += 1
		if teleport(trip, { player }) then
			return -- a later failure is reported again
		end
	end
	trips[player] = nil
	ctx().Events:Publish("PlaceTravel.Failed", player, result)
end

function PlaceTravel.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	trips = {}
	attempts = moduleContext.Settings.Attempts or 3
	retryDelay = moduleContext.Settings.RetryDelay or 2
	transport = override or robloxTransport()
	moduleContext.Trove:Add(transport.OnFailed(onFailed))
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Leaving", function(player: Player)
		trips[player] = nil
	end))
end

function PlaceTravel.Destroy(_self: any)
	trips = {}
	override = nil
	context = nil
end

return PlaceTravel
