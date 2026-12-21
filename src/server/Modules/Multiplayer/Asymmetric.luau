--!strict
--[[
	Asymmetric (server, opt-in: Modules = { Asymmetric = true }, needs Roles and Combat)
	Lets players play as the monster (1 vs many, few vs many).

		ModuleSettings = {
			Roles = { DefaultRole = "Survivor", Roles = {
				Survivor = { Team = "Survivors" },
				Monster = { Team = "Monsters", Min = 1, Max = 1 },
			} },
			Asymmetric = {
				Roles = {
					Monster = {
						WalkSpeed = 20, MaxHealth = 500,
						Damage = 35, AttackRange = 6, AttackCooldown = 1.5,
						CharacterTemplate = "MonsterRig",   -- optional Model in ServerStorage[TemplateFolder]
					},
				},
			},
		}

	When a player has a role listed here (on role change and on every
	respawn), the server applies WalkSpeed and MaxHealth, sets the character
	attribute HK_PlayableRole, and, with CharacterTemplate, replaces the
	character with a clone of that rig at the same position (the rig needs a
	Humanoid and HumanoidRootPart; animations are the game's job).

	Attacks are server-checked: remote "Asymmetric.Attack"(target) or
	asymmetric:Attack(player, targetInstance). The attacker must have a
	playable role with Damage, be alive, be off cooldown, and the target must
	be an enemy player (Roles teams) within AttackRange. Damage goes through
	Combat, so Coop downed states and Rounds win conditions apply.
	AI monsters ignore players with a playable role.

	API: Attack(player, target) --> (ok, reason?), IsPlayable(player), GetRoleSettings(player), SetClock(fn)
	Reasons: NotPlayable, Dead, Cooldown, NoTarget, NotEnemy, OutOfRange, NoDamage
	Events: Asymmetric.Applied(player, role), Asymmetric.Attack(attacker, victim)
	Settings: TemplateFolder ("HorrorKitCharacters"), Roles
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local Players = game:GetService("Players")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)

local context: CoreTypes.ModuleContext? = nil
local roleSettings: { [string]: { [string]: any } } = {}
local templateFolder = "HorrorKitCharacters"
local lastAttack: { [Player]: number } = {}
local swapping: { [Player]: boolean } = {}
local clock: () -> number = os.clock

local Asymmetric = {
	Name = "Asymmetric",
	Dependencies = { "PlayerManager", "RemoteManager", "Roles", "Combat" },
	OptionalDependencies = { "AI" },
	SettingsSchema = Schema.Record({
		TemplateFolder = Schema.String({ Optional = true, MinLength = 1 }),
		Roles = Schema.Map(
			Schema.String({ MinLength = 1 }),
			Schema.Record({
				WalkSpeed = Schema.Number({ Optional = true, Min = 0, Max = 1000 }),
				MaxHealth = Schema.Number({ Optional = true, Min = 1 }),
				Damage = Schema.Number({ Optional = true, Min = 0 }),
				AttackRange = Schema.Number({ Optional = true, Min = 1, Max = 100 }),
				AttackCooldown = Schema.Number({ Optional = true, Min = 0, Max = 60 }),
				CharacterTemplate = Schema.String({ Optional = true, MinLength = 1 }),
			}),
			{ Optional = true }
		),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

local function rootOf(model: Instance?): BasePart?
	local root = model and model:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

function Asymmetric.SetClock(_self: any, newClock: () -> number)
	clock = newClock
end

function Asymmetric.GetRoleSettings(_self: any, player: Player): { [string]: any }?
	local role = ctx().GetModule("Roles"):GetRole(player)
	return if role then roleSettings[role] else nil
end

function Asymmetric.IsPlayable(_self: any, player: Player): boolean
	return Asymmetric.GetRoleSettings(Asymmetric, player) ~= nil
end

local function swapCharacter(player: Player, templateName: string): Model?
	local folder = ServerStorage:FindFirstChild(templateFolder)
	local template = folder and folder:FindFirstChild(templateName)
	if not template or not template:IsA("Model") then
		ctx().Logger:Warn("Character template '%s' not found in ServerStorage.%s", templateName, templateFolder)
		return nil
	end
	local old = player.Character
	local oldRoot = rootOf(old)
	local rig = (template :: Model):Clone()
	rig.Name = player.Name
	if oldRoot then
		rig:PivotTo(oldRoot.CFrame)
	end
	swapping[player] = true
	rig.Parent = workspace
	player.Character = rig
	swapping[player] = nil
	if old and old ~= rig then
		old:Destroy()
	end
	return rig
end

local function apply(player: Player)
	local moduleContext = ctx()
	local role = moduleContext.GetModule("Roles"):GetRole(player)
	local config = role and roleSettings[role]
	local character = player.Character
	if not config or not character then
		if character then
			character:SetAttribute("HK_PlayableRole", nil)
		end
		return
	end
	if config.CharacterTemplate and character:GetAttribute("HK_PlayableRole") ~= role then
		character = swapCharacter(player, config.CharacterTemplate) or character
	end
	local humanoid = (character :: Model):FindFirstChildOfClass("Humanoid")
	if humanoid then
		if config.MaxHealth then
			humanoid.MaxHealth = config.MaxHealth
			humanoid.Health = config.MaxHealth
		end
		if config.WalkSpeed then
			humanoid.WalkSpeed = config.WalkSpeed
		end
	end
	(character :: Model):SetAttribute("HK_PlayableRole", role)
	moduleContext.Events:Publish("Asymmetric.Applied", player, role)
end

function Asymmetric.Attack(_self: any, player: Player, target: Instance?): (boolean, string?)
	assert(context, "Asymmetric is not running")
	local moduleContext = ctx()
	local config = Asymmetric.GetRoleSettings(Asymmetric, player)
	if not config then
		return false, "NotPlayable"
	end
	if not config.Damage then
		return false, "NoDamage"
	end
	local combat = moduleContext.GetModule("Combat")
	if combat:IsDead(player) then
		return false, "Dead"
	end
	local now = clock()
	if lastAttack[player] and now - lastAttack[player] < (config.AttackCooldown or 1) then
		return false, "Cooldown"
	end
	local victim: Player? = nil
	local node: Instance? = target
	while node and node ~= workspace do
		if node:IsA("Model") then
			victim = Players:GetPlayerFromCharacter(node)
			if victim then
				break
			end
		end
		node = node.Parent
	end
	if not victim or victim == player then
		return false, "NoTarget"
	end
	if not moduleContext.GetModule("Roles"):AreEnemies(player, victim) then
		return false, "NotEnemy"
	end
	local a, b = rootOf(player.Character), rootOf(victim.Character)
	if not a or not b or (a.Position - b.Position).Magnitude > (config.AttackRange or 6) then
		return false, "OutOfRange"
	end
	lastAttack[player] = now
	combat:Damage(victim, config.Damage, player)
	moduleContext.Events:Publish("Asymmetric.Attack", player, victim)
	return true
end

function Asymmetric.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	roleSettings = moduleContext.Settings.Roles or {}
	templateFolder = moduleContext.Settings.TemplateFolder or "HorrorKitCharacters"
	lastAttack = {}
	swapping = {}

	local remotes = moduleContext.GetModule("RemoteManager")
	remotes:DeclareEvent("Asymmetric.Attack", {
		ClientCanFire = true,
		Args = { Schema.Instance() },
		RateLimit = { Rate = 4, Burst = 6 },
	})
	remotes:OnServerEvent("Asymmetric.Attack", function(player: Player, target: Instance)
		Asymmetric.Attack(Asymmetric, player, target)
	end)

	if moduleContext.HasModule("AI") then
		moduleContext.Trove:Add(moduleContext.GetModule("AI"):AddVisibilityFilter(function(_entity, player: Player)
			return not Asymmetric.IsPlayable(Asymmetric, player)
		end))
	end

	local events = moduleContext.Events
	moduleContext.Trove:Add(events:Subscribe("Roles.Assigned", function(player: Player)
		apply(player)
	end))
	moduleContext.Trove:Add(events:Subscribe("Player.CharacterAdded", function(player: Player)
		if not swapping[player] then
			apply(player)
		end
	end))
	moduleContext.Trove:Add(events:Subscribe("Player.Leaving", function(player: Player)
		lastAttack[player] = nil
	end))
end

function Asymmetric.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	local roles = moduleContext.GetModule("Roles")
	for role, config in roleSettings do
		if not roles:HasRole(role) then
			moduleContext.Logger:Warn("Asymmetric role '%s' is not configured in Roles", role)
		end
		if config.CharacterTemplate then
			local folder = ServerStorage:FindFirstChild(templateFolder)
			if not folder or not folder:FindFirstChild(config.CharacterTemplate) then
				moduleContext.Logger:Warn("Character template '%s' is missing", config.CharacterTemplate)
			end
		end
	end
end

function Asymmetric.Destroy(_self: any)
	lastAttack = {}
	context = nil
end

return Asymmetric
