--!strict
--[[
	Checkpoint (server, opt-in: Modules = { Checkpoint = true })
	Saved respawn points. A player who reaches a checkpoint respawns there
	instead of at a normal spawn point.

	Map: a part tagged HK_Checkpoint (HK_Id names it; optional HK_Order and
	HK_Group). It is reached by touching it (TouchToActivate) or, with
	Interaction enabled and the part also tagged HK_Interactable with
	HK_Action = "Checkpoint", by interacting.

		ModuleSettings = {
			Checkpoint = {
				Mode = "Player",          -- "Player": each player has their own | "Shared": one for everyone
				OnlyForward = true,       -- a checkpoint with a lower HK_Order never replaces a higher one
				TouchToActivate = true,
				HeightOffset = 3,         -- studs above the checkpoint
				ResetOnSessionEnd = true, -- forget checkpoints when the session ends
			},
		}

	Respawning: with the Spawn module enabled, Checkpoint becomes Spawn's
	override (Spawn:SetOverride), so Spawn places the character. Without
	Spawn, Checkpoint places characters itself on every respawn.

	API: Set(player?, id) --> (ok, reason?)  (player is ignored in Shared mode),
	     Get(player) --> id?, GetCFrame(player) --> CFrame?, Clear(player?),
	     Respawn(player), GetAll() --> { MapObject }
	Reasons: UnknownCheckpoint, Disabled, NotTracked, Behind, Same
	Events: Checkpoint.Reached(player?, id, object), Checkpoint.Cleared(player?)
	Remote to the owner (everyone in Shared mode): Checkpoint.Update(id?)
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)
local CharacterPlacement = require(script.Parent.Parent.Parent.Core.CharacterPlacement)

local context: CoreTypes.ModuleContext? = nil
local saved: { [Player]: string } = {}
local sharedId: string? = nil
local touchDebounce: { [Instance]: { [Player]: number } } = {}
local cfg = { Mode = "Player", OnlyForward = true, TouchToActivate = true, HeightOffset = 3, ResetOnSessionEnd = true }

local Checkpoint = {
	Name = "Checkpoint",
	Dependencies = { "PlayerManager", "MapRegistry", "RemoteManager" },
	OptionalDependencies = { "Spawn", "Interaction", "SessionManager" },
	SettingsSchema = Schema.Record({
		Mode = Schema.Enum({ "Player", "Shared" }, { Optional = true }),
		OnlyForward = Schema.Boolean({ Optional = true }),
		TouchToActivate = Schema.Boolean({ Optional = true }),
		HeightOffset = Schema.Number({ Optional = true, Min = 0, Max = 100 }),
		ResetOnSessionEnd = Schema.Boolean({ Optional = true }),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

local function map(): any
	return ctx().GetModule("MapRegistry")
end

local function order(object: any): number
	local value = object.Instance:GetAttribute("HK_Order")
	return if type(value) == "number" then value else 0
end

local function current(player: Player?): string?
	if cfg.Mode == "Shared" then
		return sharedId
	end
	return if player then saved[player] else nil
end

local function send(player: Player?)
	local remotes = ctx().GetModule("RemoteManager")
	if cfg.Mode == "Shared" then
		remotes:FireAllClients("Checkpoint.Update", sharedId)
	elseif player then
		remotes:FireClient("Checkpoint.Update", player, saved[player])
	end
end

function Checkpoint.GetAll(_self: any): { any }
	return map():GetAll("Checkpoint")
end

function Checkpoint.Get(_self: any, player: Player): string?
	return current(player)
end

function Checkpoint.GetCFrame(_self: any, player: Player): CFrame?
	local id = current(player)
	local object = id and map():GetById("Checkpoint", id)
	local cframe = object and map():GetCFrame(object)
	if not cframe then
		return nil
	end
	return cframe + Vector3.new(0, cfg.HeightOffset, 0)
end

function Checkpoint.Set(_self: any, player: Player?, id: string): (boolean, string?)
	assert(context, "Checkpoint is not running")
	local object = map():GetById("Checkpoint", id)
	if not object then
		return false, "UnknownCheckpoint"
	end
	if not map():IsEnabled(object) then
		return false, "Disabled"
	end
	if cfg.Mode == "Player" and (not player or not ctx().GetModule("PlayerManager"):IsActive(player)) then
		return false, "NotTracked"
	end
	local previousId = current(player)
	if previousId == id then
		return false, "Same"
	end
	if cfg.OnlyForward and previousId then
		local previous = map():GetById("Checkpoint", previousId)
		if previous and order(previous) > order(object) then
			return false, "Behind"
		end
	end
	if cfg.Mode == "Shared" then
		sharedId = id
	else
		saved[player :: Player] = id
	end
	ctx().Events:Publish("Checkpoint.Reached", player, id, object)
	send(player)
	return true
end

function Checkpoint.Clear(_self: any, player: Player?)
	if cfg.Mode == "Shared" then
		sharedId = nil
	elseif player then
		saved[player] = nil
	else
		saved = {}
	end
	ctx().Events:Publish("Checkpoint.Cleared", player)
	if player or cfg.Mode == "Shared" then
		send(player)
	else
		for _, each in ctx().GetModule("PlayerManager"):GetPlayers() do
			send(each)
		end
	end
end

function Checkpoint.Respawn(_self: any, player: Player)
	player:LoadCharacterAsync()
end

local function watch(object: any)
	local instance = object.Instance
	if not cfg.TouchToActivate or not instance:IsA("BasePart") then
		return
	end
	ctx().Trove:Add((instance :: BasePart).Touched:Connect(function(hit: BasePart)
		local character = hit.Parent
		local player = character and Players:GetPlayerFromCharacter(character)
		if not player then
			return
		end
		local perPlayer = touchDebounce[instance] or {}
		touchDebounce[instance] = perPlayer
		local now = os.clock()
		if perPlayer[player] and now - perPlayer[player] < 1 then
			return
		end
		perPlayer[player] = now
		Checkpoint.Set(Checkpoint, player, object.Id)
	end))
end

function Checkpoint.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	saved = {}
	sharedId = nil
	touchDebounce = {}
	local s = moduleContext.Settings
	cfg.Mode = s.Mode or "Player"
	cfg.OnlyForward = s.OnlyForward ~= false
	cfg.TouchToActivate = s.TouchToActivate ~= false
	cfg.HeightOffset = s.HeightOffset or 3
	cfg.ResetOnSessionEnd = s.ResetOnSessionEnd ~= false

	moduleContext.GetModule("RemoteManager"):DeclareEvent("Checkpoint.Update")
	if moduleContext.HasModule("Interaction") then
		moduleContext.GetModule("Interaction"):RegisterAction("Checkpoint", {
			Handler = function(player: Player, object: any)
				local checkpoint = map():Find(object.Instance, "Checkpoint")
				if checkpoint then
					Checkpoint.Set(Checkpoint, player, checkpoint.Id)
				end
			end,
		})
	end
	local function resolve(player: Player): CFrame?
		return Checkpoint.GetCFrame(Checkpoint, player)
	end
	if moduleContext.HasModule("Spawn") then
		moduleContext.GetModule("Spawn"):SetOverride(resolve)
	else
		moduleContext.Trove:Add(
			moduleContext.Events:Subscribe("Player.CharacterAdded", function(player: Player, character: Model)
				CharacterPlacement.RunWhenPlaced(character, function()
					local cframe = if context then resolve(player) else nil
					if cframe then
						character:PivotTo(cframe)
					end
				end)
			end)
		)
	end
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Session.Ended", function()
		if cfg.ResetOnSessionEnd then
			Checkpoint.Clear(Checkpoint)
		end
	end))
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Leaving", function(player: Player)
		saved[player] = nil
		for _, perPlayer in touchDebounce do
			perPlayer[player] = nil
		end
	end))
end

function Checkpoint.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	for _, object in map():GetAll("Checkpoint") do
		watch(object)
	end
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Map.ObjectAdded", function(object: any)
		if object.Kind == "Checkpoint" then
			watch(object)
		end
	end))
end

function Checkpoint.Destroy(_self: any)
	if context and context.HasModule("Spawn") then
		context.GetModule("Spawn"):SetOverride(nil)
	end
	saved = {}
	sharedId = nil
	touchDebounce = {}
	context = nil
end

return Checkpoint
