--!strict
--[[
	Coop (server, opt-in: Modules = { Coop = true }, needs Combat)
	Downed and revive for co-op games. Lethal damage downs a player instead
	of killing them (Combat lethal handler). A downed player crawls
	(DownedWalkSpeed) and bleeds out after BleedOutTime unless a teammate
	revives them by staying within ReviveDistance for ReviveTime seconds.

	Rules:
	  - Lethal damage to a downed player kills them (FinishDowned, default true).
	  - After MaxDowns downs (0 = unlimited) the next lethal hit kills.
	  - Downed players are ignored by AI monsters when DownedIgnoredByAI.
	  - Only teammates revive (Roles teams; everyone when Roles is off).
	  - When every teammate of a team is downed or dead: Coop.TeamWiped(team).

	The character gets attributes HK_Downed (boolean) and HK_ReviveProgress (0..1).

	Requests: remote "Coop.Revive"(targetPlayer) and "Coop.CancelRevive"() from
	the reviver, or coop:StartRevive(reviver, target) on the server.

	API: IsDowned(player), Down(player, source?), StartRevive(reviver, target) --> (ok, reason?),
	     CancelRevive(target, reason?), Revive(target, reviver?), GetDowns(player), Tick(dt)
	Reasons: NotTracked, NotDowned, Downed, Dead, TooFar, NotTeammate, Busy, Self
	Events: Coop.Downed(player, source), Coop.ReviveStarted(target, reviver),
	        Coop.ReviveCancelled(target, reason), Coop.Revived(target, reviver),
	        Coop.BledOut(player), Coop.TeamWiped(team)
	Settings: BleedOutTime 30, ReviveTime 4, ReviveDistance 8, ReviveHealth 50,
	          DownedHealth 1, DownedWalkSpeed 4, NormalWalkSpeed 16, MaxDowns 0,
	          FinishDowned true, DownedIgnoredByAI true, AutoTick true
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)

type Downed = { bleed: number }
type Revive = { by: Player, progress: number }

local context: CoreTypes.ModuleContext? = nil
local downed: { [Player]: Downed } = {}
local reviving: { [Player]: Revive } = {}
local downs: { [Player]: number } = {}
local wiped: { [string]: boolean } = {}
local cfg: { [string]: any } = {}

local DEFAULTS: { [string]: any } = {
	BleedOutTime = 30,
	ReviveTime = 4,
	ReviveDistance = 8,
	ReviveHealth = 50,
	DownedHealth = 1,
	DownedWalkSpeed = 4,
	NormalWalkSpeed = 16,
	MaxDowns = 0,
	FinishDowned = true,
	DownedIgnoredByAI = true,
	AutoTick = true,
}

local Coop = {
	Name = "Coop",
	Dependencies = { "PlayerManager", "RemoteManager", "Combat" },
	OptionalDependencies = { "Roles", "AI" },
	SettingsSchema = Schema.Record({
		BleedOutTime = Schema.Number({ Optional = true, Min = 0, Max = 3600 }),
		ReviveTime = Schema.Number({ Optional = true, Min = 0, Max = 120 }),
		ReviveDistance = Schema.Number({ Optional = true, Min = 1, Max = 100 }),
		ReviveHealth = Schema.Number({ Optional = true, Min = 1 }),
		DownedHealth = Schema.Number({ Optional = true, Min = 0.01 }),
		DownedWalkSpeed = Schema.Number({ Optional = true, Min = 0, Max = 100 }),
		NormalWalkSpeed = Schema.Number({ Optional = true, Min = 0, Max = 1000 }),
		MaxDowns = Schema.Number({ Optional = true, Integer = true, Min = 0 }),
		FinishDowned = Schema.Boolean({ Optional = true }),
		DownedIgnoredByAI = Schema.Boolean({ Optional = true }),
		AutoTick = Schema.Boolean({ Optional = true }),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

local function humanoidOf(player: Player): Humanoid?
	local character = player.Character
	return if character then character:FindFirstChildOfClass("Humanoid") else nil
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function setAttribute(player: Player, name: string, value: any)
	local character = player.Character
	if character then
		character:SetAttribute(name, value)
	end
end

local function teamOf(player: Player): string
	local moduleContext = ctx()
	if moduleContext.HasModule("Roles") then
		return moduleContext.GetModule("Roles"):GetTeam(player) or "None"
	end
	return "All"
end

function Coop.IsDowned(_self: any, player: Player): boolean
	return downed[player] ~= nil
end

function Coop.GetDowns(_self: any, player: Player): number
	return downs[player] or 0
end

local function checkWipe(team: string)
	local moduleContext = ctx()
	local combat = moduleContext.GetModule("Combat")
	local members = 0
	for _, player in moduleContext.GetModule("PlayerManager"):GetPlayers() do
		if teamOf(player) == team then
			members += 1
			if not downed[player] and not combat:IsDead(player) then
				wiped[team] = nil
				return
			end
		end
	end
	if members > 0 and not wiped[team] then
		wiped[team] = true
		moduleContext.Events:Publish("Coop.TeamWiped", team)
	end
end

function Coop.CancelRevive(_self: any, target: Player, reason: string?): boolean
	local revive = reviving[target]
	if not revive then
		return false
	end
	reviving[target] = nil
	setAttribute(target, "HK_ReviveProgress", 0)
	ctx().Events:Publish("Coop.ReviveCancelled", target, reason or "Cancelled")
	return true
end

function Coop.Down(_self: any, player: Player, source: any?): boolean
	local humanoid = humanoidOf(player)
	if not humanoid or downed[player] then
		return false
	end
	downed[player] = { bleed = 0 }
	downs[player] = (downs[player] or 0) + 1
	humanoid.Health = cfg.DownedHealth
	humanoid.WalkSpeed = cfg.DownedWalkSpeed
	setAttribute(player, "HK_Downed", true)
	setAttribute(player, "HK_ReviveProgress", 0)
	-- A downed player cannot keep reviving someone else.
	for target, revive in table.clone(reviving) do
		if revive.by == player then
			Coop.CancelRevive(Coop, target, "ReviverDowned")
		end
	end
	ctx().Events:Publish("Coop.Downed", player, source)
	checkWipe(teamOf(player))
	return true
end

function Coop.Revive(_self: any, target: Player, reviver: Player?): boolean
	if not downed[target] then
		return false
	end
	downed[target] = nil
	reviving[target] = nil
	local humanoid = humanoidOf(target)
	if humanoid then
		humanoid.Health = math.min(humanoid.MaxHealth, cfg.ReviveHealth)
		humanoid.WalkSpeed = cfg.NormalWalkSpeed
	end
	setAttribute(target, "HK_Downed", false)
	setAttribute(target, "HK_ReviveProgress", 0)
	wiped[teamOf(target)] = nil
	ctx().Events:Publish("Coop.Revived", target, reviver)
	return true
end

local function canRevive(reviver: Player, target: Player): (boolean, string?)
	local moduleContext = ctx()
	local manager = moduleContext.GetModule("PlayerManager")
	if not manager:IsActive(reviver) or not manager:IsActive(target) then
		return false, "NotTracked"
	end
	if reviver == target then
		return false, "Self"
	end
	if not downed[target] then
		return false, "NotDowned"
	end
	if downed[reviver] then
		return false, "Downed"
	end
	if moduleContext.GetModule("Combat"):IsDead(reviver) then
		return false, "Dead"
	end
	if teamOf(reviver) ~= teamOf(target) then
		return false, "NotTeammate"
	end
	local a, b = rootOf(reviver), rootOf(target)
	if not a or not b or (a.Position - b.Position).Magnitude > cfg.ReviveDistance then
		return false, "TooFar"
	end
	return true
end

function Coop.StartRevive(_self: any, reviver: Player, target: Player): (boolean, string?)
	assert(context, "Coop is not running")
	local ok, reason = canRevive(reviver, target)
	if not ok then
		return false, reason
	end
	local current = reviving[target]
	if current and current.by ~= reviver then
		return false, "Busy"
	end
	if current then
		return true
	end
	reviving[target] = { by = reviver, progress = 0 }
	ctx().Events:Publish("Coop.ReviveStarted", target, reviver)
	if cfg.ReviveTime <= 0 then
		Coop.Revive(Coop, target, reviver)
	end
	return true
end

function Coop.Tick(_self: any, dt: number)
	local moduleContext = ctx()
	for target, revive in table.clone(reviving) do
		local ok, reason = canRevive(revive.by, target)
		if not ok then
			Coop.CancelRevive(Coop, target, reason)
			continue
		end
		revive.progress += dt
		setAttribute(target, "HK_ReviveProgress", math.min(1, revive.progress / math.max(cfg.ReviveTime, 0.001)))
		if revive.progress >= cfg.ReviveTime then
			Coop.Revive(Coop, target, revive.by)
		end
	end
	for player, state in table.clone(downed) do
		if not reviving[player] then
			state.bleed += dt
			if cfg.BleedOutTime > 0 and state.bleed >= cfg.BleedOutTime then
				downed[player] = nil
				setAttribute(player, "HK_Downed", false)
				moduleContext.Events:Publish("Coop.BledOut", player)
				moduleContext.GetModule("Combat"):Kill(player, "BledOut")
			end
		end
	end
end

local function lethal(player: Player, source: any): boolean
	if downed[player] then
		if cfg.FinishDowned then
			downed[player] = nil
			reviving[player] = nil
			setAttribute(player, "HK_Downed", false)
			-- Not handled: Combat kills the player (wipe checked on Combat.PlayerDied).
			return false
		end
		return true -- cannot be finished: stays downed
	end
	if cfg.MaxDowns > 0 and (downs[player] or 0) >= cfg.MaxDowns then
		return false
	end
	return Coop.Down(Coop, player, source)
end

function Coop.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	cfg = {}
	for key, default in DEFAULTS do
		local value = moduleContext.Settings[key]
		cfg[key] = if value == nil then default else value
	end
	downed, reviving, downs, wiped = {}, {}, {}, {}

	local combat = moduleContext.GetModule("Combat")
	combat:SetLethalHandler(lethal)
	moduleContext.Trove:Add(function()
		combat:SetLethalHandler(nil)
	end)

	local remotes = moduleContext.GetModule("RemoteManager")
	remotes:DeclareEvent("Coop.Revive", {
		ClientCanFire = true,
		Args = { Schema.Instance({ ClassName = "Player" }) },
		RateLimit = { Rate = 2, Burst = 4 },
	})
	remotes:DeclareEvent("Coop.CancelRevive", { ClientCanFire = true, RateLimit = { Rate = 2, Burst = 4 } })
	remotes:OnServerEvent("Coop.Revive", function(player: Player, target: Player)
		Coop.StartRevive(Coop, player, target)
	end)
	remotes:OnServerEvent("Coop.CancelRevive", function(player: Player)
		for target, revive in table.clone(reviving) do
			if revive.by == player then
				Coop.CancelRevive(Coop, target, "Cancelled")
			end
		end
	end)

	if moduleContext.HasModule("AI") and cfg.DownedIgnoredByAI then
		moduleContext.Trove:Add(moduleContext.GetModule("AI"):AddVisibilityFilter(function(_entity, player: Player)
			return downed[player] == nil
		end))
	end

	local events = moduleContext.Events
	local function forget(player: Player)
		downed[player] = nil
		reviving[player] = nil
		for target, revive in table.clone(reviving) do
			if revive.by == player then
				Coop.CancelRevive(Coop, target, "ReviverLeft")
			end
		end
	end
	moduleContext.Trove:Add(events:Subscribe("Player.Leaving", function(player: Player)
		forget(player)
		downs[player] = nil
	end))
	moduleContext.Trove:Add(events:Subscribe("Player.CharacterAdded", forget))
	moduleContext.Trove:Add(events:Subscribe("Combat.PlayerDied", function(player: Player)
		forget(player)
		checkWipe(teamOf(player))
	end))
	moduleContext.Trove:Add(events:Subscribe("Round.Started", function()
		downs = {}
		wiped = {}
	end))
end

function Coop.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	if cfg.AutoTick then
		moduleContext.Trove:Add(task.spawn(function()
			while true do
				Coop.Tick(Coop, task.wait(0.2))
			end
		end))
	end
end

function Coop.Destroy(_self: any)
	downed, reviving, downs, wiped = {}, {}, {}, {}
	context = nil
end

return Coop
