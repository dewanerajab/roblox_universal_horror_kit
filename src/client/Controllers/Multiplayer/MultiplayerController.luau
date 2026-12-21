--!strict
--[[
	MultiplayerController (client)
	Client side of the Phase 5 multiplayer modules. Stores what the server
	sends in the client StateManager (display-only copies) and offers request
	helpers. The server checks every request.

	State keys:
		Round.State      { Phase, TimeLeft, Round, Winner, Reason }   (Round.Update)
		Spectator.State  { Spectating, Targets }                      (Spectator.Update)
	Roles, PlayerSync values and spectating flags are Player attributes
	(HK_Role, HK_Team, HK_<SyncKey>, HK_Spectating); downed state is the
	character attribute HK_Downed / HK_ReviveProgress.

	Requests (return false when the server module is disabled):
		controller:SetSync(key, value)    -> PlayerSync.Set (e.g. SetSync("Ready", true))
		controller:Revive(targetPlayer)   -> Coop.Revive
		controller:CancelRevive()         -> Coop.CancelRevive
		controller:MonsterAttack(target)  -> Asymmetric.Attack
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CoreTypes = require(ReplicatedStorage.HorrorKit.Types.CoreTypes)

local context: CoreTypes.ModuleContext? = nil

local STATE_REMOTES: { [string]: string } = {
	["Round.Update"] = "Round.State",
	["Spectator.Update"] = "Spectator.State",
}

local MultiplayerController = {
	Name = "MultiplayerController",
	Dependencies = { "RemoteClient" },
}

local function fire(name: string, ...: any): boolean
	if not context then
		return false
	end
	local remotes = context.GetModule("RemoteClient")
	if not remotes:Has(name) then
		return false
	end
	remotes:Fire(name, ...)
	return true
end

function MultiplayerController.SetSync(_self: any, key: string, value: any): boolean
	return fire("PlayerSync.Set", key, value)
end

function MultiplayerController.Revive(_self: any, target: Player): boolean
	return fire("Coop.Revive", target)
end

function MultiplayerController.CancelRevive(_self: any): boolean
	return fire("Coop.CancelRevive")
end

function MultiplayerController.MonsterAttack(_self: any, target: Instance): boolean
	return fire("Asymmetric.Attack", target)
end

function MultiplayerController.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	local remotes = moduleContext.GetModule("RemoteClient")
	for remoteName, stateKey in STATE_REMOTES do
		if remotes:Has(remoteName) then
			moduleContext.Trove:Add(remotes:On(remoteName, function(value: any)
				if type(value) == "table" then
					moduleContext.State:Set(stateKey, value)
				end
			end))
		end
	end
end

function MultiplayerController.Destroy(_self: any)
	context = nil
end

return MultiplayerController
