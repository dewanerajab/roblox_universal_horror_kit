--!strict
--[[
	Combat (server, opt-in: Modules = { Combat = true })
	Server-authoritative health and damage for players and entities.

	Players use their Humanoid.Health (Roblox replicates it). Entities have
	health only when their type sets Health (ModuleSettings.Entities.Types.X.Health);
	entities without it cannot be damaged, only stunned.

	Monster attacks: when AI is enabled, every AI.Attack(entity, player)
	deals entity.Config.Damage (or Settings.DefaultEntityDamage) to the player.

	Weapons are data. A player uses one through the "Combat.UseWeapon"
	remote (weaponId, targetModel?) or weapon:UseWeapon on the server:

		ModuleSettings = {
			Combat = {
				Weapons = {
					Flashbang = { Damage = 0, Stun = 4, Range = 20, Cooldown = 10, Item = "Flashbang" },
					Crowbar = { Damage = 25, Range = 7, Cooldown = 0.8, Item = "Crowbar" },
				},
			},
		}

	Checks: player alive and tracked, weapon known, owns Item (when the
	weapon names one and Inventory is enabled; ConsumeItem removes one),
	cooldown, target is an entity (or a player when FriendlyFire), target in
	Range of the player's character.

	API:
		combat:Damage(target, amount, source?) --> (ok, reason?)  target: Player | Entity
		combat:Heal(player, amount)  combat:GetHealth(target)  combat:IsDead(player)
		combat:Stun(entity, seconds)            (needs AI)
		combat:UseWeapon(player, weaponId, targetInstance?) --> (ok, reason?)
	Reasons: Dead, Invulnerable, NoHealth, UnknownWeapon, NoItem, Cooldown,
	         NoTarget, OutOfRange, FriendlyFire, NotTracked, NoCharacter
	Players on enemy teams (Roles module) can hit each other without FriendlyFire.
	combat:SetWeaponCheck(fn(player, weaponId, weapon) -> (ok, reason?)) adds a weapon rule
	(Equipment uses it so weapons must be held).
	combat:SetLethalHandler(fn(player, source) -> handled) lets Coop down
	players instead of killing them; combat:Kill(player, source?) always kills.
	Events: Combat.Damaged(target, amount, source), Combat.Healed(player, amount),
	        Combat.PlayerDied(player, source), Combat.EntityKilled(entity, source),
	        Combat.WeaponUsed(player, weaponId, target?)
	Settings: DefaultEntityDamage (20), InvulnerabilityTime (0.5),
	          FriendlyFire (false), DespawnKilledEntities (true), Weapons
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)

export type Weapon = {
	Damage: number?,
	Stun: number?,
	Range: number?,
	Cooldown: number?,
	Item: string?,
	ConsumeItem: boolean?,
}

local context: CoreTypes.ModuleContext? = nil
local weapons: { [string]: Weapon } = {}
local lastHit: { [any]: number } = {}
local lastUse: { [Player]: { [string]: number } } = {}
local dead: { [Player]: boolean } = {}
local clock: () -> number = os.clock
local lethalHandler: ((player: Player, source: any) -> boolean)? = nil
local weaponCheck: ((player: Player, weaponId: string, weapon: any) -> (boolean, string?))? = nil
local settings = {
	DefaultEntityDamage = 20,
	InvulnerabilityTime = 0.5,
	FriendlyFire = false,
	DespawnKilledEntities = true,
}

local Combat = {
	Name = "Combat",
	Dependencies = { "PlayerManager", "RemoteManager" },
	OptionalDependencies = { "Entities", "AI", "Inventory", "Roles" },
	SettingsSchema = Schema.Record({
		DefaultEntityDamage = Schema.Number({ Optional = true, Min = 0, Max = 100000 }),
		InvulnerabilityTime = Schema.Number({ Optional = true, Min = 0, Max = 60 }),
		FriendlyFire = Schema.Boolean({ Optional = true }),
		DespawnKilledEntities = Schema.Boolean({ Optional = true }),
		Weapons = Schema.Map(
			Schema.String({ MinLength = 1, MaxLength = 64 }),
			Schema.Record({
				Damage = Schema.Number({ Optional = true, Min = 0, Max = 100000 }),
				Stun = Schema.Number({ Optional = true, Min = 0, Max = 60 }),
				Range = Schema.Number({ Optional = true, Min = 1, Max = 1000 }),
				Cooldown = Schema.Number({ Optional = true, Min = 0, Max = 3600 }),
				Item = Schema.String({ Optional = true, MinLength = 1 }),
				ConsumeItem = Schema.Boolean({ Optional = true }),
			}),
			{ Optional = true }
		),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

local function humanoidOf(player: Player): Humanoid?
	local character = player.Character
	return if character then character:FindFirstChildOfClass("Humanoid") else nil
end

local function rootOf(model: Instance?): BasePart?
	if not model then
		return nil
	end
	local root = if model:IsA("Model") then (model :: Model).PrimaryPart else nil
	root = root or model:FindFirstChild("HumanoidRootPart") :: BasePart?
	if root and root:IsA("BasePart") then
		return root
	end
	return if model:IsA("BasePart") then model :: BasePart else nil
end

local function isPlayer(target: any): boolean
	return typeof(target) == "Instance" and (target :: Instance):IsA("Player")
end

function Combat.SetClock(_self: any, newClock: () -> number)
	clock = newClock
end

function Combat.GetHealth(_self: any, target: any): number?
	if isPlayer(target) then
		local humanoid = humanoidOf(target)
		return if humanoid then humanoid.Health else nil
	end
	if type(target) == "table" and target.Data then
		return target.Data.Health
	end
	return nil
end

function Combat.IsDead(_self: any, player: Player): boolean
	if dead[player] then
		return true
	end
	local humanoid = humanoidOf(player)
	return humanoid == nil or humanoid.Health <= 0
end

local function damagePlayer(player: Player, amount: number, source: any): (boolean, string?)
	local moduleContext = ctx()
	if not moduleContext.GetModule("PlayerManager"):IsActive(player) then
		return false, "NotTracked"
	end
	local humanoid = humanoidOf(player)
	if not humanoid then
		return false, "NoCharacter"
	end
	if humanoid.Health <= 0 or dead[player] then
		return false, "Dead"
	end
	local lethal = humanoid.Health - amount <= 0
	if lethal and lethalHandler and lethalHandler(player, source) then
		-- e.g. Coop downs the player instead; the handler set their health.
		moduleContext.Events:Publish("Combat.Damaged", player, amount, source)
		return true
	end
	humanoid.Health = math.max(0, humanoid.Health - amount)
	moduleContext.Events:Publish("Combat.Damaged", player, amount, source)
	if humanoid.Health <= 0 then
		dead[player] = true
		moduleContext.Events:Publish("Combat.PlayerDied", player, source)
	end
	return true
end

--[[
	Lets one module intercept lethal damage to players (Coop uses it for
	downed states). The handler returns true if it handled the hit; the
	player is then not killed. Pass nil to remove it.
]]
-- Extra weapon rule run after the item check (e.g. Equipment: the weapon must be held).
function Combat.SetWeaponCheck(
	_self: any,
	check: ((player: Player, weaponId: string, weapon: any) -> (boolean, string?))?
)
	weaponCheck = check
end

function Combat.SetLethalHandler(_self: any, handler: ((player: Player, source: any) -> boolean)?)
	assert(handler == nil or lethalHandler == nil, "A lethal handler is already set")
	lethalHandler = handler
end

-- Kills a player now, bypassing the lethal handler and invulnerability.
function Combat.Kill(_self: any, player: Player, source: any?): boolean
	local humanoid = humanoidOf(player)
	if not humanoid or humanoid.Health <= 0 or dead[player] then
		return false
	end
	humanoid.Health = 0
	dead[player] = true
	ctx().Events:Publish("Combat.PlayerDied", player, source)
	return true
end

local function damageEntity(entity: any, amount: number, source: any): (boolean, string?)
	if not entity.Alive then
		return false, "Dead"
	end
	if entity.Data.Health == nil then
		return false, "NoHealth"
	end
	local moduleContext = ctx()
	entity.Data.Health = math.max(0, entity.Data.Health - amount)
	entity.Model:SetAttribute("HK_Health", entity.Data.Health)
	moduleContext.Events:Publish("Combat.Damaged", entity, amount, source)
	if entity.Data.Health <= 0 then
		moduleContext.Events:Publish("Combat.EntityKilled", entity, source)
		if settings.DespawnKilledEntities and moduleContext.HasModule("Entities") then
			moduleContext.GetModule("Entities"):Despawn(entity)
		end
	end
	return true
end

-- Deals damage to a Player or an Entity. Respects the invulnerability window.
function Combat.Damage(_self: any, target: any, amount: number, source: any?): (boolean, string?)
	assert(context, "Combat is not running")
	assert(type(amount) == "number" and amount >= 0 and amount == amount, "Damage amount must be a number >= 0")
	local now = clock()
	local last = lastHit[target]
	if last and now - last < settings.InvulnerabilityTime then
		return false, "Invulnerable"
	end
	local ok, reason
	if isPlayer(target) then
		ok, reason = damagePlayer(target, amount, source)
	elseif type(target) == "table" and target.Model then
		ok, reason = damageEntity(target, amount, source)
	else
		return false, "NoTarget"
	end
	if ok then
		lastHit[target] = now
	end
	return ok, reason
end

function Combat.Heal(_self: any, player: Player, amount: number): (boolean, string?)
	local humanoid = humanoidOf(player)
	if not humanoid then
		return false, "NoCharacter"
	end
	if humanoid.Health <= 0 or dead[player] then
		return false, "Dead"
	end
	humanoid.Health = math.min(humanoid.MaxHealth, humanoid.Health + amount)
	ctx().Events:Publish("Combat.Healed", player, amount)
	return true
end

function Combat.Stun(_self: any, entity: any, seconds: number): boolean
	local moduleContext = ctx()
	if not moduleContext.HasModule("AI") then
		return false
	end
	return moduleContext.GetModule("AI"):Stun(entity, seconds)
end

local function resolveTarget(instance: Instance?): any?
	if typeof(instance) ~= "Instance" then
		return nil
	end
	local moduleContext = ctx()
	local node: Instance? = instance
	while node and node ~= workspace do
		if moduleContext.HasModule("Entities") then
			local entity = moduleContext.GetModule("Entities"):GetByModel(node)
			if entity then
				return entity
			end
		end
		if node:IsA("Model") then
			local Players = game:GetService("Players")
			local player = Players:GetPlayerFromCharacter(node)
			if player then
				return player
			end
		end
		node = node.Parent
	end
	return nil
end

function Combat.UseWeapon(_self: any, player: Player, weaponId: string, targetInstance: Instance?): (boolean, string?)
	assert(context, "Combat is not running")
	local moduleContext = ctx()
	if not moduleContext.GetModule("PlayerManager"):IsActive(player) then
		return false, "NotTracked"
	end
	if Combat.IsDead(Combat, player) then
		return false, "Dead"
	end
	local weapon = weapons[weaponId]
	if not weapon then
		return false, "UnknownWeapon"
	end
	local inventory = if weapon.Item and moduleContext.HasModule("Inventory")
		then moduleContext.GetModule("Inventory")
		else nil
	if inventory and not inventory:Has(player, weapon.Item) then
		return false, "NoItem"
	end
	if weaponCheck then
		local allowed, reason = weaponCheck(player, weaponId, weapon)
		if not allowed then
			return false, reason or "Refused"
		end
	end
	local now = clock()
	local uses = lastUse[player] or {}
	lastUse[player] = uses
	if uses[weaponId] and now - uses[weaponId] < (weapon.Cooldown or 0) then
		return false, "Cooldown"
	end

	local target = resolveTarget(targetInstance)
	if targetInstance ~= nil and target == nil then
		return false, "NoTarget"
	end
	if target ~= nil then
		if isPlayer(target) and not settings.FriendlyFire then
			local roles = if moduleContext.HasModule("Roles") then moduleContext.GetModule("Roles") else nil
			if not roles or not roles:AreEnemies(player, target) then
				return false, "FriendlyFire"
			end
		end
		if target == player then
			return false, "NoTarget"
		end
		local own = rootOf(player.Character)
		local other = if isPlayer(target) then rootOf(target.Character) else rootOf(target.Model)
		if not own or not other then
			return false, "NoCharacter"
		end
		if (own.Position - other.Position).Magnitude > (weapon.Range or 10) then
			return false, "OutOfRange"
		end
	end

	uses[weaponId] = now
	if inventory and weapon.ConsumeItem then
		inventory:Remove(player, weapon.Item, 1)
	end
	if target ~= nil then
		if (weapon.Damage or 0) > 0 then
			Combat.Damage(Combat, target, weapon.Damage :: number, player)
		end
		if (weapon.Stun or 0) > 0 and not isPlayer(target) then
			Combat.Stun(Combat, target, weapon.Stun :: number)
		end
	end
	moduleContext.Events:Publish("Combat.WeaponUsed", player, weaponId, target)
	return true
end

local function onEntitySpawned(entity: any)
	local health = entity.Config.Health
	if type(health) == "number" and health > 0 then
		entity.Data.Health = health
		entity.Data.MaxHealth = health
		entity.Model:SetAttribute("HK_Health", health)
	end
end

function Combat.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	local s = moduleContext.Settings
	weapons = s.Weapons or {}
	settings.DefaultEntityDamage = s.DefaultEntityDamage or 20
	settings.InvulnerabilityTime = s.InvulnerabilityTime or 0.5
	settings.FriendlyFire = s.FriendlyFire == true
	settings.DespawnKilledEntities = s.DespawnKilledEntities ~= false
	lastHit = {}
	lastUse = {}
	dead = {}
	lethalHandler = nil
	weaponCheck = nil

	local remotes = moduleContext.GetModule("RemoteManager")
	remotes:DeclareEvent("Combat.UseWeapon", {
		ClientCanFire = true,
		Args = {
			Schema.String({ MinLength = 1, MaxLength = 64 }),
			Schema.Instance({ Optional = true }),
		},
		RateLimit = { Rate = 5, Burst = 8 },
	})
	remotes:OnServerEvent("Combat.UseWeapon", function(player: Player, weaponId: string, target: Instance?)
		Combat.UseWeapon(Combat, player, weaponId, target)
	end)

	local events = moduleContext.Events
	moduleContext.Trove:Add(events:Subscribe("Entity.Spawned", onEntitySpawned))
	moduleContext.Trove:Add(events:Subscribe("AI.Attack", function(entity: any, player: Player)
		local damage = entity.Config.Damage
		if type(damage) ~= "number" then
			damage = settings.DefaultEntityDamage
		end
		Combat.Damage(Combat, player, damage, entity)
	end))
	moduleContext.Trove:Add(events:Subscribe("Player.CharacterAdded", function(player: Player)
		dead[player] = nil
		lastHit[player] = nil
	end))
	moduleContext.Trove:Add(events:Subscribe("Player.Leaving", function(player: Player)
		dead[player] = nil
		lastHit[player] = nil
		lastUse[player] = nil
	end))
	moduleContext.Trove:Add(events:Subscribe("Entity.Despawned", function(entity: any)
		lastHit[entity] = nil
	end))
end

function Combat.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	if moduleContext.HasModule("Entities") then
		for _, entity in moduleContext.GetModule("Entities"):GetAll() do
			if entity.Data.Health == nil then
				onEntitySpawned(entity)
			end
		end
	end
end

function Combat.Destroy(_self: any)
	lastHit = {}
	lastUse = {}
	dead = {}
	context = nil
end

return Combat
