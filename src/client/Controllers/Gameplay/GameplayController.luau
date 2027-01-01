--!strict
--[[
	GameplayController (client)
	Client side of the Phase 4 gameplay modules. Stores what the server sends
	in the client StateManager (display-only copies) and offers request
	helpers. The server checks every request; nothing here is authoritative.

	State keys:
		Inventory.Items    { [itemId] = count }        (Inventory.Update)
		Objectives.List    { {Id, Text, Progress, Required, Status, Optional} }
		Progression.Data   { Level, XP, XPToNext, Unlocks }
		Stealth.Hidden     boolean
		Journal.Entries    { {Id, Title, Text, Category} } in the order found
		Narrative.State    { Open, Theories? = { {Id, Title} }, Votes? = { [id] = number },
		                     Voted?, Players?, Ended, Result?, Correct?, Truth?, Conflicts? }
	Client events: Puzzle.Result(id, result), Puzzle.Solved(id)

	Requests (no-ops when the server module is disabled):
		controller:SetSprinting(bool)        -> Stamina.Sprint
		controller:SetFlashlight(bool)       -> Flashlight.Toggle
		controller:UseItem(itemId)           -> Inventory.Use
		controller:SubmitPuzzle(id, input)   -> Puzzle.Submit
		controller:UseWeapon(id, target?)    -> Combat.UseWeapon
		controller:ChooseTheory(id)          -> Narrative.Choose
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CoreTypes = require(ReplicatedStorage.HorrorKit.Types.CoreTypes)

local context: CoreTypes.ModuleContext? = nil

local STATE_REMOTES: { [string]: string } = {
	["Inventory.Update"] = "Inventory.Items",
	["Objectives.Update"] = "Objectives.List",
	["Progression.Update"] = "Progression.Data",
	["Stealth.Update"] = "Stealth.Hidden",
	["Journal.Update"] = "Journal.Entries",
	["Narrative.Update"] = "Narrative.State",
}

local GameplayController = {
	Name = "GameplayController",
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

function GameplayController.SetSprinting(_self: any, value: boolean): boolean
	return fire("Stamina.Sprint", value == true)
end

function GameplayController.SetFlashlight(_self: any, value: boolean): boolean
	return fire("Flashlight.Toggle", value == true)
end

function GameplayController.UseItem(_self: any, itemId: string): boolean
	return fire("Inventory.Use", itemId)
end

function GameplayController.SubmitPuzzle(_self: any, puzzleId: string, input: string): boolean
	return fire("Puzzle.Submit", puzzleId, input)
end

function GameplayController.UseWeapon(_self: any, weaponId: string, target: Instance?): boolean
	return fire("Combat.UseWeapon", weaponId, target)
end

function GameplayController.ChooseTheory(_self: any, theory: string): boolean
	return fire("Narrative.Choose", theory)
end

function GameplayController.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	local remotes = moduleContext.GetModule("RemoteClient")
	for remoteName, stateKey in STATE_REMOTES do
		if remotes:Has(remoteName) then
			moduleContext.Trove:Add(remotes:On(remoteName, function(value: any)
				moduleContext.State:Set(stateKey, value)
			end))
		end
	end
	for _, remoteName in { "Puzzle.Result", "Puzzle.Solved" } do
		if remotes:Has(remoteName) then
			moduleContext.Trove:Add(remotes:On(remoteName, function(...: any)
				moduleContext.Events:Publish(remoteName, ...)
			end))
		end
	end
end

function GameplayController.Destroy(_self: any)
	context = nil
end

return GameplayController
