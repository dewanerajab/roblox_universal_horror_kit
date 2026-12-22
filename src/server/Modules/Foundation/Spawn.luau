--!strict
--[[
	Spawn (server, opt-in: Modules = { Spawn = true })
	Spawn interface built on MapRegistry "PlayerSpawn" objects (HK_PlayerSpawn).
	Other modules (rounds, checkpoints, roles) choose spawn points through it
	instead of reading the map directly.

	Settings (ModuleSettings.Spawn):
		Strategy      "Random" | "RoundRobin" | "First"   (default "Random")
		DefaultGroup  string, only use spawns with this HK_Group (default: any)
		AutoPosition  boolean, move each new character to a spawn (default true)
		HeightOffset  number, studs above the spawn point (default 3)

	API:
		spawn:GetSpawnPoints(group?)        --> enabled spawn MapObjects
		spawn:PickSpawn(player, group?)     --> MapObject?
		spawn:GetSpawnCFrame(player, group?)--> CFrame?
		spawn:SetPlayerGroup(player, group?)  -- e.g. team or role spawns
		spawn:Respawn(player)               -- LoadCharacter; AutoPosition places it
		spawn:SetOverride(fn(player) -> CFrame?)  -- chosen first (Checkpoint uses it)

	Events published:
		Spawn.Positioned(player, character, object)   (object is nil when the override placed it)
		Spawn.NoSpawnPoint(player, group)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)
local CharacterPlacement = require(script.Parent.Parent.Parent.Core.CharacterPlacement)

local context: CoreTypes.ModuleContext? = nil
local strategy = "Random"
local defaultGroup: string? = nil
local autoPosition = true
local heightOffset = 3
local roundRobinIndex = 0
local override: ((player: Player) -> CFrame?)? = nil
local playerGroups: { [Player]: any } = {}

local Spawn = {
	Name = "Spawn",
	Dependencies = { "MapRegistry", "PlayerManager" },
	SettingsSchema = Schema.Record({
		Strategy = Schema.Enum({ "Random", "RoundRobin", "First" }, { Optional = true }),
		DefaultGroup = Schema.String({ Optional = true, MinLength = 1 }),
		AutoPosition = Schema.Boolean({ Optional = true }),
		HeightOffset = Schema.Number({ Optional = true, Min = 0, Max = 50 }),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

local function map(): any
	return ctx().GetModule("MapRegistry")
end

function Spawn.GetSpawnPoints(_self: any, group: string?): { any }
	local registry = map()
	local result = {}
	for _, object in registry:GetAll("PlayerSpawn") do
		if registry:IsEnabled(object) and (group == nil or object.Group == group) then
			table.insert(result, object)
		end
	end
	return result
end

function Spawn.SetPlayerGroup(_self: any, player: Player, group: string?)
	playerGroups[player] = group
end

function Spawn.PickSpawn(_self: any, player: Player, group: string?): any
	local chosenGroup = group or playerGroups[player] or defaultGroup
	local points = Spawn.GetSpawnPoints(Spawn, chosenGroup)
	if #points == 0 then
		return nil
	end
	if strategy == "First" then
		return points[1]
	elseif strategy == "RoundRobin" then
		roundRobinIndex = roundRobinIndex % #points + 1
		return points[roundRobinIndex]
	end
	return points[math.random(1, #points)]
end

-- Lets another module (Checkpoint) choose a player's spawn CFrame first.
-- The override returns nil to fall back to spawn points.
function Spawn.SetOverride(_self: any, fn: ((player: Player) -> CFrame?)?)
	override = fn
end

function Spawn.GetSpawnCFrame(_self: any, player: Player, group: string?): CFrame?
	if override then
		local cframe = override(player)
		if cframe then
			return cframe
		end
	end
	local object = Spawn.PickSpawn(Spawn, player, group)
	if not object then
		return nil
	end
	local cframe = map():GetCFrame(object)
	if not cframe then
		return nil
	end
	return cframe + Vector3.new(0, heightOffset, 0)
end

-- Moves a character to a spawn point. Returns true on success.
function Spawn.PositionCharacter(_self: any, player: Player, character: Model, group: string?): boolean
	if override then
		local cframe = override(player)
		if cframe then
			character:PivotTo(cframe)
			ctx().Events:Publish("Spawn.Positioned", player, character, nil)
			return true
		end
	end
	local object = Spawn.PickSpawn(Spawn, player, group)
	local cframe = object and map():GetCFrame(object)
	if not object or not cframe then
		local missingGroup = group or playerGroups[player] or defaultGroup
		ctx().Logger:Warn("No spawn point for %s (group %s)", player.Name, tostring(missingGroup))
		ctx().Events:Publish("Spawn.NoSpawnPoint", player, missingGroup)
		return false
	end
	character:PivotTo(cframe + Vector3.new(0, heightOffset, 0))
	ctx().Events:Publish("Spawn.Positioned", player, character, object)
	return true
end

function Spawn.Respawn(_self: any, player: Player)
	player:LoadCharacterAsync()
end

function Spawn.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	local settings = moduleContext.Settings
	strategy = settings.Strategy or "Random"
	defaultGroup = settings.DefaultGroup
	autoPosition = settings.AutoPosition ~= false
	heightOffset = settings.HeightOffset or 3
	roundRobinIndex = 0
	playerGroups = {}
	override = nil

	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Joined", function(player: Player, record: any)
		if not autoPosition then
			return
		end
		record.Trove:Add(player.CharacterAdded:Connect(function(character: Model)
			CharacterPlacement.RunWhenPlaced(character, function()
				if context and player.Character == character then
					Spawn.PositionCharacter(Spawn, player, character)
				end
			end)
		end))
	end))
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Left", function()
		-- Player instances are gone; drop group entries for players no longer tracked.
		local players = moduleContext.GetModule("PlayerManager")
		for player in playerGroups do
			if not players:IsActive(player) then
				playerGroups[player] = nil
			end
		end
	end))
end

function Spawn.Destroy(_self: any)
	playerGroups = {}
	context = nil
end

return Spawn
