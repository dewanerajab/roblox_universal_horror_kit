--!strict
--[[
	Equipment (server, opt-in: Modules = { Equipment = true }, needs Inventory)
	Equip slots for items the player owns. The server decides what is
	equipped; the client only asks.

		ModuleSettings = {
			Equipment = {
				Slots = { "Hand", "Back" },
				ToolFolder = "HorrorKitTools",   -- ServerStorage folder with held models / Tools
				RequireEquippedWeapons = true,   -- Combat weapons listed below only work while equipped
				Items = {
					Pipe = { Slot = "Hand", Tool = "PipeTool", Weapons = { "Pipe" } },
					Shotgun = { Slot = "Hand", Tool = "ShotgunTool", Weapons = { "Shotgun" } },
					Lantern = { Slot = "Back", Tool = "LanternProp", Attributes = { CarriesLantern = true } }, -- read by your scripts
				},
			},
		}

	Each Items key must also be an Inventory item. Equipping needs the item
	in the inventory; when the last one is removed it is unequipped. Equipping
	into a full slot replaces what was there.

	While equipped: the character gets the attribute HK_Equipped_<Slot> =
	itemId and the item's Attributes; a clone of Tool (any Instance in
	ServerStorage[ToolFolder]) is parented to the character. Everything is
	applied again after a respawn. Note: Roblox lets clients unequip a Tool
	instance on their own; the server state here stays the source of truth.

	With Combat and RequireEquippedWeapons, a weapon listed in some item's
	Weapons can only be used while one of those items is equipped (reason
	"NotEquipped").

	API: Equip(player, itemId) --> (ok, reason?), Unequip(player, slot, reason?) --> ok,
	     GetEquipped(player) --> { [slot]: itemId }, GetItemIn(player, slot), IsEquipped(player, itemId),
	     GetSlot(itemId)
	Reasons: UnknownItem, NoItem, NotTracked, UnknownSlot, Empty
	Events: Equipment.Equipped(player, itemId, slot), Equipment.Unequipped(player, itemId, slot, reason)
	Remotes: Equipment.Equip(itemId), Equipment.Unequip(slot) from the owner;
	         Equipment.Update({ [slot]: itemId }) to the owner
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)

type ItemConfig = {
	Slot: string,
	Tool: string?,
	Weapons: { string }?,
	Attributes: { [string]: any }?,
}

local context: CoreTypes.ModuleContext? = nil
local slots: { string } = {}
local items: { [string]: ItemConfig } = {}
local toolFolderName = "HorrorKitTools"
local requireEquipped = true
local equipped: { [Player]: { [string]: string } } = {}
local tools: { [Player]: { [string]: Instance } } = {}
local weaponItems: { [string]: { string } } = {}

local Equipment = {
	Name = "Equipment",
	Dependencies = { "PlayerManager", "RemoteManager", "Inventory" },
	OptionalDependencies = { "Combat" },
	SettingsSchema = Schema.Record({
		Slots = Schema.Array(Schema.String({ MinLength = 1, MaxLength = 32 }), { Optional = true }),
		ToolFolder = Schema.String({ Optional = true, MinLength = 1 }),
		RequireEquippedWeapons = Schema.Boolean({ Optional = true }),
		Items = Schema.Map(
			Schema.String({ MinLength = 1, MaxLength = 64 }),
			Schema.Record({
				Slot = Schema.String({ MinLength = 1, MaxLength = 32 }),
				Tool = Schema.String({ Optional = true, MinLength = 1 }),
				Weapons = Schema.Array(Schema.String({ MinLength = 1 }), { Optional = true }),
				Attributes = Schema.Map(
					Schema.String({ MinLength = 1, MaxLength = 64 }),
					Schema.Any(),
					{ Optional = true }
				),
			}),
			{ Optional = true }
		),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

local function send(player: Player)
	ctx().GetModule("RemoteManager"):FireClient("Equipment.Update", player, table.clone(equipped[player] or {}))
end

-- Puts the visible parts of an equipped item on the current character.
local function applyVisuals(player: Player, slot: string, itemId: string)
	local character = player.Character
	if not character then
		return
	end
	local config = items[itemId]
	character:SetAttribute("HK_Equipped_" .. slot, itemId)
	for name, value in (config.Attributes or {}) :: { [string]: any } do
		character:SetAttribute(name, value)
	end
	if config.Tool then
		local folder = ServerStorage:FindFirstChild(toolFolderName)
		local template = folder and folder:FindFirstChild(config.Tool)
		if template then
			local clone = template:Clone()
			clone:SetAttribute("HK_EquipmentSlot", slot)
			clone.Parent = character
			local perPlayer = tools[player] or {}
			tools[player] = perPlayer
			perPlayer[slot] = clone
		else
			ctx().Logger:Warn(
				"Equipment '%s': tool '%s' not found in ServerStorage.%s",
				itemId,
				config.Tool,
				toolFolderName
			)
		end
	end
end

local function removeVisuals(player: Player, slot: string, itemId: string)
	local character = player.Character
	if character then
		character:SetAttribute("HK_Equipped_" .. slot, nil)
		for name in (items[itemId].Attributes or {}) :: { [string]: any } do
			character:SetAttribute(name, nil)
		end
	end
	local perPlayer = tools[player]
	if perPlayer and perPlayer[slot] then
		perPlayer[slot]:Destroy()
		perPlayer[slot] = nil
	end
end

function Equipment.GetSlot(_self: any, itemId: string): string?
	local config = items[itemId]
	return config and config.Slot
end

function Equipment.GetEquipped(_self: any, player: Player): { [string]: string }
	return table.clone(equipped[player] or {})
end

function Equipment.GetItemIn(_self: any, player: Player, slot: string): string?
	local perPlayer = equipped[player]
	return perPlayer and perPlayer[slot]
end

function Equipment.IsEquipped(_self: any, player: Player, itemId: string): boolean
	local config = items[itemId]
	local perPlayer = equipped[player]
	return config ~= nil and perPlayer ~= nil and perPlayer[config.Slot] == itemId
end

function Equipment.Unequip(_self: any, player: Player, slot: string, reason: string?): (boolean, string?)
	if not table.find(slots, slot) then
		return false, "UnknownSlot"
	end
	local perPlayer = equipped[player]
	local itemId = perPlayer and perPlayer[slot]
	if not itemId then
		return false, "Empty"
	end
	(perPlayer :: any)[slot] = nil
	removeVisuals(player, slot, itemId)
	ctx().Events:Publish("Equipment.Unequipped", player, itemId, slot, reason or "Unequipped")
	send(player)
	return true
end

function Equipment.Equip(_self: any, player: Player, itemId: string): (boolean, string?)
	assert(context, "Equipment is not running")
	local config = items[itemId]
	if not config then
		return false, "UnknownItem"
	end
	if not ctx().GetModule("PlayerManager"):IsActive(player) then
		return false, "NotTracked"
	end
	if not ctx().GetModule("Inventory"):Has(player, itemId) then
		return false, "NoItem"
	end
	local perPlayer = equipped[player] or {}
	equipped[player] = perPlayer
	if perPlayer[config.Slot] == itemId then
		return true
	end
	if perPlayer[config.Slot] then
		Equipment.Unequip(Equipment, player, config.Slot, "Replaced")
	end
	perPlayer[config.Slot] = itemId
	applyVisuals(player, config.Slot, itemId)
	ctx().Events:Publish("Equipment.Equipped", player, itemId, config.Slot)
	send(player)
	return true
end

function Equipment.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	local s = moduleContext.Settings
	slots = table.clone(s.Slots or { "Hand" })
	items = s.Items or {}
	toolFolderName = s.ToolFolder or "HorrorKitTools"
	requireEquipped = s.RequireEquippedWeapons ~= false
	equipped = {}
	tools = {}
	weaponItems = {}
	for itemId, config in items do
		if not table.find(slots, config.Slot) then
			error(string.format("Equipment item '%s' uses unknown slot '%s'", itemId, config.Slot))
		end
		for _, weaponId in (config.Weapons or {}) :: { string } do
			local list = weaponItems[weaponId] or {}
			weaponItems[weaponId] = list
			table.insert(list, itemId)
		end
	end

	local remotes = moduleContext.GetModule("RemoteManager")
	remotes:DeclareEvent("Equipment.Update")
	remotes:DeclareEvent("Equipment.Equip", {
		ClientCanFire = true,
		Args = { Schema.String({ MinLength = 1, MaxLength = 64 }) },
		RateLimit = { Rate = 4, Burst = 6 },
	})
	remotes:DeclareEvent("Equipment.Unequip", {
		ClientCanFire = true,
		Args = { Schema.String({ MinLength = 1, MaxLength = 32 }) },
		RateLimit = { Rate = 4, Burst = 6 },
	})
	remotes:OnServerEvent("Equipment.Equip", function(player: Player, itemId: string)
		Equipment.Equip(Equipment, player, itemId)
	end)
	remotes:OnServerEvent("Equipment.Unequip", function(player: Player, slot: string)
		Equipment.Unequip(Equipment, player, slot)
	end)

	if requireEquipped and moduleContext.HasModule("Combat") then
		moduleContext.GetModule("Combat"):SetWeaponCheck(function(player: Player, weaponId: string)
			local needed = weaponItems[weaponId]
			if not needed then
				return true
			end
			for _, itemId in needed do
				if Equipment.IsEquipped(Equipment, player, itemId) then
					return true
				end
			end
			return false, "NotEquipped"
		end)
	end

	local events = moduleContext.Events
	moduleContext.Trove:Add(events:Subscribe("Inventory.ItemRemoved", function(player: Player, itemId: string)
		local config = items[itemId]
		if config and Equipment.IsEquipped(Equipment, player, itemId) then
			if ctx().GetModule("Inventory"):Count(player, itemId) == 0 then
				Equipment.Unequip(Equipment, player, config.Slot, "ItemRemoved")
			end
		end
	end))
	moduleContext.Trove:Add(events:Subscribe("Player.CharacterAdded", function(player: Player)
		local perPlayer = equipped[player]
		if not perPlayer then
			return
		end
		tools[player] = {}
		for slot, itemId in perPlayer do
			applyVisuals(player, slot, itemId)
		end
	end))
	moduleContext.Trove:Add(events:Subscribe("Player.Leaving", function(player: Player)
		equipped[player] = nil
		tools[player] = nil
	end))
end

function Equipment.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	local inventory = moduleContext.GetModule("Inventory")
	for itemId in items do
		if not inventory:GetDefinition(itemId) then
			error(string.format("Equipment item '%s' is not an Inventory item", itemId))
		end
	end
end

function Equipment.Destroy(_self: any)
	if context and context.HasModule("Combat") then
		context.GetModule("Combat"):SetWeaponCheck(nil)
	end
	for player, perPlayer in tools do
		for _, tool in perPlayer do
			tool:Destroy()
		end
		tools[player] = nil
	end
	equipped = {}
	context = nil
end

return Equipment
