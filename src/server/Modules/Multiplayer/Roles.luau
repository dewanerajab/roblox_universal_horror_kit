--!strict
--[[
	Roles (server, opt-in: Modules = { Roles = true })
	Player roles and teams for co-op and asymmetric games.

		ModuleSettings = {
			Roles = {
				DefaultRole = "Survivor",
				Roles = {
					Survivor = { Team = "Survivors" },
					Monster = { Team = "Monsters", Min = 1, Max = 1 },
				},
				AssignOnRoundStart = true,   -- needs Rounds
				ResetOnRoundEnd = true,
			},
		}

	Every player gets DefaultRole when they join. Automatic assignment
	(AutoAssign, and at each round start when AssignOnRoundStart) first fills
	every role's Min with random players, then gives everyone else
	DefaultRole. Max is enforced by Assign. Team defaults to the role name;
	players on different teams are enemies (Combat lets enemies hit each other).

	The role is replicated as the Player attribute HK_Role (and HK_Team), so
	every client can read it without a remote.

	API: Assign(player, role) --> (ok, reason?), GetRole(player), GetTeam(player),
	     GetPlayers(role), GetTeamPlayers(team), AreEnemies(a, b), AutoAssign(players?),
	     HasRole(role), SetRandom(fn(max) -> 1..max)
	Reasons: UnknownRole, NotTracked, Full
	Events: Roles.Assigned(player, role, previous)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)

export type RoleConfig = { Team: string?, Min: number?, Max: number? }

local context: CoreTypes.ModuleContext? = nil
local roles: { [string]: RoleConfig } = {}
local assigned: { [Player]: string } = {}
local defaultRole: string? = nil
local assignOnRoundStart = true
local resetOnRoundEnd = true
local random: (max: number) -> number = function(max)
	return math.random(1, max)
end

local Roles = {
	Name = "Roles",
	Dependencies = { "PlayerManager" },
	SettingsSchema = Schema.Record({
		DefaultRole = Schema.String({ Optional = true, MinLength = 1 }),
		AssignOnRoundStart = Schema.Boolean({ Optional = true }),
		ResetOnRoundEnd = Schema.Boolean({ Optional = true }),
		Roles = Schema.Map(
			Schema.String({ MinLength = 1, MaxLength = 64 }),
			Schema.Record({
				Team = Schema.String({ Optional = true, MinLength = 1, MaxLength = 64 }),
				Min = Schema.Number({ Optional = true, Integer = true, Min = 0, Max = 100 }),
				Max = Schema.Number({ Optional = true, Integer = true, Min = 1, Max = 100 }),
			}, { AllowExtra = true }),
			{ Optional = true }
		),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

function Roles.SetRandom(_self: any, fn: (max: number) -> number)
	random = fn
end

function Roles.HasRole(_self: any, role: string): boolean
	return roles[role] ~= nil
end

function Roles.GetRoleConfig(_self: any, role: string): RoleConfig?
	return roles[role]
end

function Roles.GetRole(_self: any, player: Player): string?
	return assigned[player]
end

function Roles.GetTeam(_self: any, player: Player): string?
	local role = assigned[player]
	if not role then
		return nil
	end
	return roles[role].Team or role
end

local function sortedPlayers(filter: (player: Player) -> boolean): { Player }
	local result = {}
	for _, player in ctx().GetModule("PlayerManager"):GetPlayers() do
		if filter(player) then
			table.insert(result, player)
		end
	end
	return result
end

function Roles.GetPlayers(_self: any, role: string): { Player }
	return sortedPlayers(function(player)
		return assigned[player] == role
	end)
end

function Roles.GetTeamPlayers(_self: any, team: string): { Player }
	return sortedPlayers(function(player)
		return Roles.GetTeam(Roles, player) == team
	end)
end

function Roles.AreEnemies(_self: any, a: Player, b: Player): boolean
	local teamA, teamB = Roles.GetTeam(Roles, a), Roles.GetTeam(Roles, b)
	return teamA ~= nil and teamB ~= nil and teamA ~= teamB
end

function Roles.Assign(_self: any, player: Player, role: string): (boolean, string?)
	assert(context, "Roles is not running")
	local config = roles[role]
	if not config then
		return false, "UnknownRole"
	end
	if not ctx().GetModule("PlayerManager"):IsActive(player) then
		return false, "NotTracked"
	end
	local previous = assigned[player]
	if previous == role then
		return true
	end
	if config.Max and #Roles.GetPlayers(Roles, role) >= config.Max then
		return false, "Full"
	end
	assigned[player] = role
	player:SetAttribute("HK_Role", role)
	player:SetAttribute("HK_Team", config.Team or role)
	ctx().Events:Publish("Roles.Assigned", player, role, previous)
	return true
end

--[[
	Fills every role's Min with random players from `players` (default: all
	tracked players), then gives everyone else DefaultRole. Roles are filled
	in name order so a seeded random gives the same result.
]]
function Roles.AutoAssign(_self: any, players: { Player }?)
	local pool: { Player } = table.clone(players or ctx().GetModule("PlayerManager"):GetPlayers())
	-- Clear first so Max does not block re-assignment.
	for _, player in pool do
		assigned[player] = nil
	end
	local names = {}
	for name in roles do
		table.insert(names, name)
	end
	table.sort(names)
	for _, name in names do
		local needed = roles[name].Min or 0
		while needed > 0 and #pool > 0 do
			local player = table.remove(pool, random(#pool)) :: Player
			Roles.Assign(Roles, player, name)
			needed -= 1
		end
	end
	if defaultRole then
		for _, player in pool do
			Roles.Assign(Roles, player, defaultRole)
		end
	end
end

function Roles.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	local s = moduleContext.Settings
	roles = s.Roles or {}
	defaultRole = s.DefaultRole
	assignOnRoundStart = s.AssignOnRoundStart ~= false
	resetOnRoundEnd = s.ResetOnRoundEnd ~= false
	assigned = {}
	if defaultRole and not roles[defaultRole] then
		error("DefaultRole '" .. defaultRole .. "' is not a configured role")
	end
	for name, config in roles do
		if config.Min and config.Max and config.Min > config.Max then
			error("Role '" .. name .. "' has Min greater than Max")
		end
	end

	local events = moduleContext.Events
	moduleContext.Trove:Add(events:Subscribe("Player.Joined", function(player: Player)
		if defaultRole then
			Roles.Assign(Roles, player, defaultRole)
		end
	end))
	moduleContext.Trove:Add(events:Subscribe("Player.Leaving", function(player: Player)
		assigned[player] = nil
	end))
	moduleContext.Trove:Add(events:Subscribe("Round.Starting", function(players: { Player })
		if assignOnRoundStart then
			Roles.AutoAssign(Roles, players)
		end
	end))
	moduleContext.Trove:Add(events:Subscribe("Round.Ended", function()
		if resetOnRoundEnd and defaultRole then
			for player in table.clone(assigned) do
				Roles.Assign(Roles, player, defaultRole)
			end
		end
	end))
end

function Roles.Destroy(_self: any)
	assigned = {}
	context = nil
end

return Roles
