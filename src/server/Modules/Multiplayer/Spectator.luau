--!strict
--[[
	Spectator (server, opt-in: Modules = { Spectator = true })
	Players who are out (died, bled out, or added manually) watch the players
	still in play. The server decides who spectates and who can be watched;
	the client (SpectatorController) only moves its own camera.

	Each spectator receives "Spectator.Update"({ Spectating, Targets }) where
	Targets are the players they may watch: tracked, alive, not spectating,
	and teammates only when Roles is on and AllowEnemyTargets is false.
	Spectators get the Player attribute HK_Spectating = true.

	Automatic rules: SpectateOnDeath (Combat.PlayerDied); when Rounds is on,
	only during the Playing phase (OnlyDuringRounds) and everyone stops
	spectating when the round ends. A spectator who respawns stops
	spectating unless KeepOnRespawn.

	Note: Roblox respawns dead characters automatically. For "out until the
	round ends", set Players.CharacterAutoLoads = false and spawn players
	at round start.

	API: Add(player) --> ok, Remove(player) --> ok, IsSpectating(player),
	     GetSpectators(), GetTargets(player), Clear()
	Events: Spectator.Started(player), Spectator.Stopped(player)
	Settings: SpectateOnDeath true, OnlyDuringRounds true, AllowEnemyTargets false, KeepOnRespawn false
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)

local context: CoreTypes.ModuleContext? = nil
local spectators: { [Player]: boolean } = {}
local cfg = { SpectateOnDeath = true, OnlyDuringRounds = true, AllowEnemyTargets = false, KeepOnRespawn = false }

local Spectator = {
	Name = "Spectator",
	Dependencies = { "PlayerManager", "RemoteManager" },
	OptionalDependencies = { "Roles", "Rounds", "Combat", "Coop" },
	SettingsSchema = Schema.Record({
		SpectateOnDeath = Schema.Boolean({ Optional = true }),
		OnlyDuringRounds = Schema.Boolean({ Optional = true }),
		AllowEnemyTargets = Schema.Boolean({ Optional = true }),
		KeepOnRespawn = Schema.Boolean({ Optional = true }),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

local function alive(player: Player): boolean
	local moduleContext = ctx()
	if moduleContext.HasModule("Combat") and moduleContext.GetModule("Combat"):IsDead(player) then
		return false
	end
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	return humanoid ~= nil and humanoid.Health > 0
end

function Spectator.IsSpectating(_self: any, player: Player): boolean
	return spectators[player] == true
end

function Spectator.GetSpectators(_self: any): { Player }
	local result = {}
	for _, player in ctx().GetModule("PlayerManager"):GetPlayers() do
		if spectators[player] then
			table.insert(result, player)
		end
	end
	return result
end

function Spectator.GetTargets(_self: any, viewer: Player): { Player }
	local moduleContext = ctx()
	local roles = if moduleContext.HasModule("Roles") then moduleContext.GetModule("Roles") else nil
	local result = {}
	for _, player in moduleContext.GetModule("PlayerManager"):GetPlayers() do
		if player ~= viewer and not spectators[player] and alive(player) then
			if cfg.AllowEnemyTargets or not roles or not roles:AreEnemies(viewer, player) then
				table.insert(result, player)
			end
		end
	end
	return result
end

local function sendTo(player: Player)
	local remotes = ctx().GetModule("RemoteManager")
	remotes:FireClient("Spectator.Update", player, {
		Spectating = spectators[player] == true,
		Targets = if spectators[player] then Spectator.GetTargets(Spectator, player) else {},
	})
end

-- Tells every spectator about target changes.
local function refresh()
	for player in table.clone(spectators) do
		sendTo(player)
	end
end

function Spectator.Add(_self: any, player: Player): boolean
	assert(context, "Spectator is not running")
	if spectators[player] or not ctx().GetModule("PlayerManager"):IsActive(player) then
		return false
	end
	spectators[player] = true
	player:SetAttribute("HK_Spectating", true)
	ctx().Events:Publish("Spectator.Started", player)
	sendTo(player)
	refresh()
	return true
end

function Spectator.Remove(_self: any, player: Player): boolean
	if not spectators[player] then
		return false
	end
	spectators[player] = nil
	player:SetAttribute("HK_Spectating", false)
	ctx().Events:Publish("Spectator.Stopped", player)
	sendTo(player)
	refresh()
	return true
end

function Spectator.Clear(_self: any)
	for player in table.clone(spectators) do
		Spectator.Remove(Spectator, player)
	end
end

local function roundRunning(): boolean
	local moduleContext = ctx()
	if not cfg.OnlyDuringRounds or not moduleContext.HasModule("Rounds") then
		return true
	end
	return moduleContext.GetModule("Rounds"):GetState().Phase == "Playing"
end

function Spectator.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	spectators = {}
	local s = moduleContext.Settings
	cfg.SpectateOnDeath = s.SpectateOnDeath ~= false
	cfg.OnlyDuringRounds = s.OnlyDuringRounds ~= false
	cfg.AllowEnemyTargets = s.AllowEnemyTargets == true
	cfg.KeepOnRespawn = s.KeepOnRespawn == true

	moduleContext.GetModule("RemoteManager"):DeclareEvent("Spectator.Update")
	local events = moduleContext.Events
	moduleContext.Trove:Add(events:Subscribe("Combat.PlayerDied", function(player: Player)
		if cfg.SpectateOnDeath and roundRunning() then
			Spectator.Add(Spectator, player)
		else
			refresh()
		end
	end))
	for _, name in { "Coop.Downed", "Coop.Revived", "Roles.Assigned" } do
		moduleContext.Trove:Add(events:Subscribe(name, refresh))
	end
	moduleContext.Trove:Add(events:Subscribe("Round.Ended", function()
		Spectator.Clear(Spectator)
	end))
	moduleContext.Trove:Add(events:Subscribe("Player.CharacterAdded", function(player: Player)
		if spectators[player] and not cfg.KeepOnRespawn then
			Spectator.Remove(Spectator, player)
		else
			refresh()
		end
	end))
	moduleContext.Trove:Add(events:Subscribe("Player.Leaving", function(player: Player)
		spectators[player] = nil
	end))
	moduleContext.Trove:Add(events:Subscribe("Player.Left", function()
		refresh()
	end))
end

function Spectator.Destroy(_self: any)
	spectators = {}
	context = nil
end

return Spectator
