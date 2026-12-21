--!strict
--[[
	Inventory (server, opt-in: Modules = { Inventory = true })
	Per-player item counts, kept only on the server. Each player receives a
	copy of their own inventory ("Inventory.Update"(items)) after every change.

		ModuleSettings = {
			Inventory = {
				Slots = 8,                                -- stacks a player can carry
				Items = {
					Key = { Name = "Rusty key", MaxStack = 1 },
					Battery = { Name = "Battery", MaxStack = 4, Usable = true },
					Note = { Name = "Torn note", MaxStack = 10 },
				},
				StartingItems = { Battery = 1 },
			},
		}

	An item of count N takes ceil(N / MaxStack) slots. Only configured items
	can be given.

	Using items: a module registers what an item does; the client asks with
	"Inventory.Use"(itemId). One item is consumed when the handler does not
	return false (Consume = false in the item keeps it).
		inventory:RegisterUse("Battery", function(player, itemId) ... end)

	Pickups in the map (needs Interaction): a part with
	  - HK_Interactable, HK_Action = "PickupItem"
	  - HK_ItemSpawn, HK_ItemId = "Key", optional HK_Count, HK_Chance
	is given to the player who interacts and then destroyed. At Start, each
	pickup with HK_Chance < 1 is kept only with that chance.

	API: Give(player, id, count?) --> (ok, reason?), Remove(player, id, count?) --> ok,
	     Has(player, id, count?), Count(player, id), GetItems(player), Clear(player),
	     CanFit(player, id, count?), RegisterUse(id, fn), Use(player, id) --> (ok, reason?),
	     GetDefinition(id), SetRandom(fn() -> 0..1)
	Reasons: UnknownItem, NotTracked, Full, NotUsable, NoItem, HandlerError, Refused
	Events: Inventory.ItemAdded(player, id, count), Inventory.ItemRemoved(player, id, count),
	        Inventory.ItemUsed(player, id)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)

export type ItemDefinition = {
	Name: string?,
	MaxStack: number?,
	Usable: boolean?,
	Consume: boolean?,
}

local context: CoreTypes.ModuleContext? = nil
local definitions: { [string]: ItemDefinition } = {}
local inventories: { [Player]: { [string]: number } } = {}
local useHandlers: { [string]: (player: Player, itemId: string) -> ...any } = {}
local slots = 8
local startingItems: { [string]: number } = {}
local random: () -> number = math.random

local Inventory = {
	Name = "Inventory",
	Dependencies = { "PlayerManager", "RemoteManager", "MapRegistry" },
	OptionalDependencies = { "Interaction" },
	SettingsSchema = Schema.Record({
		Slots = Schema.Number({ Optional = true, Integer = true, Min = 1, Max = 200 }),
		Items = Schema.Map(
			Schema.String({ MinLength = 1, MaxLength = 64 }),
			Schema.Record({
				Name = Schema.String({ Optional = true, MaxLength = 100 }),
				MaxStack = Schema.Number({ Optional = true, Integer = true, Min = 1, Max = 999 }),
				Usable = Schema.Boolean({ Optional = true }),
				Consume = Schema.Boolean({ Optional = true }),
			}),
			{ Optional = true }
		),
		StartingItems = Schema.Map(
			Schema.String({ MinLength = 1 }),
			Schema.Number({ Integer = true, Min = 1, Max = 999 }),
			{ Optional = true }
		),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

local function stackSize(id: string): number
	local definition = definitions[id]
	return (definition and definition.MaxStack) or 1
end

local function usedSlots(items: { [string]: number }, overrideId: string?, overrideCount: number?): number
	local used = 0
	for id, count in items do
		if id ~= overrideId then
			used += math.ceil(count / stackSize(id))
		end
	end
	if overrideId and overrideCount and overrideCount > 0 then
		used += math.ceil(overrideCount / stackSize(overrideId))
	end
	return used
end

local function sync(player: Player)
	local items = inventories[player]
	if items then
		ctx().GetModule("RemoteManager"):FireClient("Inventory.Update", player, table.clone(items))
	end
end

function Inventory.SetRandom(_self: any, fn: () -> number)
	random = fn
end

function Inventory.GetDefinition(_self: any, id: string): ItemDefinition?
	return definitions[id]
end

function Inventory.Count(_self: any, player: Player, id: string): number
	local items = inventories[player]
	return (items and items[id]) or 0
end

function Inventory.Has(_self: any, player: Player, id: string, count: number?): boolean
	return Inventory.Count(Inventory, player, id) >= (count or 1)
end

function Inventory.GetItems(_self: any, player: Player): { [string]: number }
	return table.clone(inventories[player] or {})
end

function Inventory.CanFit(_self: any, player: Player, id: string, count: number?): (boolean, string?)
	if not definitions[id] then
		return false, "UnknownItem"
	end
	local items = inventories[player]
	if not items then
		return false, "NotTracked"
	end
	local total = (items[id] or 0) + (count or 1)
	if usedSlots(items, id, total) > slots then
		return false, "Full"
	end
	return true
end

function Inventory.Give(_self: any, player: Player, id: string, count: number?): (boolean, string?)
	assert(context, "Inventory is not running")
	local amount = count or 1
	assert(type(amount) == "number" and amount >= 1 and amount % 1 == 0, "Item count must be a positive integer")
	local ok, reason = Inventory.CanFit(Inventory, player, id, amount)
	if not ok then
		return false, reason
	end
	local items = inventories[player]
	items[id] = (items[id] or 0) + amount
	ctx().Events:Publish("Inventory.ItemAdded", player, id, amount)
	sync(player)
	return true
end

function Inventory.Remove(_self: any, player: Player, id: string, count: number?): boolean
	local amount = count or 1
	local items = inventories[player]
	if not items or (items[id] or 0) < amount then
		return false
	end
	local left = (items[id] :: number) - amount
	if left > 0 then
		items[id] = left
	else
		(items :: any)[id] = nil
	end
	ctx().Events:Publish("Inventory.ItemRemoved", player, id, amount)
	sync(player)
	return true
end

function Inventory.Clear(_self: any, player: Player)
	if inventories[player] then
		inventories[player] = {}
		sync(player)
	end
end

function Inventory.RegisterUse(_self: any, id: string, handler: (player: Player, itemId: string) -> ...any)
	assert(type(handler) == "function", "RegisterUse needs a handler function")
	assert(useHandlers[id] == nil, "Item '" .. tostring(id) .. "' already has a use handler")
	useHandlers[id] = handler
end

function Inventory.Use(_self: any, player: Player, id: string): (boolean, string?)
	assert(context, "Inventory is not running")
	local definition = definitions[id]
	if not definition then
		return false, "UnknownItem"
	end
	if not inventories[player] then
		return false, "NotTracked"
	end
	local handler = useHandlers[id]
	if not definition.Usable or not handler then
		return false, "NotUsable"
	end
	if not Inventory.Has(Inventory, player, id) then
		return false, "NoItem"
	end
	local ok, result = xpcall(handler, debug.traceback, player, id)
	if not ok then
		ctx().Logger:Error("Use handler for '%s' failed: %s", id, tostring(result))
		return false, "HandlerError"
	end
	if result == false then
		return false, "Refused"
	end
	if definition.Consume ~= false then
		Inventory.Remove(Inventory, player, id, 1)
	end
	ctx().Events:Publish("Inventory.ItemUsed", player, id)
	return true
end

local function pickupItem(object: any): (string?, number)
	local map = ctx().GetModule("MapRegistry")
	local spawn = map:Find(object.Instance, "ItemSpawn")
	if not spawn then
		return nil, 0
	end
	return spawn.Instance:GetAttribute("HK_ItemId"), spawn.Instance:GetAttribute("HK_Count") or 1
end

local function registerPickups(moduleContext: CoreTypes.ModuleContext)
	local interaction = moduleContext.GetModule("Interaction")
	interaction:RegisterAction("PickupItem", {
		CanInteract = function(player: Player, object: any): (boolean, string?)
			local id, count = pickupItem(object)
			if not id then
				return false, "NoItem"
			end
			return Inventory.CanFit(Inventory, player, id, count)
		end,
		Handler = function(player: Player, object: any)
			local id, count = pickupItem(object)
			if id and Inventory.Give(Inventory, player, id, count) then
				object.Instance:Destroy()
			end
		end,
	})
end

function Inventory.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	local s = moduleContext.Settings
	definitions = s.Items or {}
	slots = s.Slots or 8
	startingItems = s.StartingItems or {}
	inventories = {}
	useHandlers = {}
	for id in startingItems do
		if not definitions[id] then
			error("StartingItems." .. id .. " is not a configured item")
		end
	end

	local remotes = moduleContext.GetModule("RemoteManager")
	remotes:DeclareEvent("Inventory.Update")
	remotes:DeclareEvent("Inventory.Use", {
		ClientCanFire = true,
		Args = { Schema.String({ MinLength = 1, MaxLength = 64 }) },
		RateLimit = { Rate = 4, Burst = 6 },
	})
	remotes:OnServerEvent("Inventory.Use", function(player: Player, id: string)
		Inventory.Use(Inventory, player, id)
	end)

	local events = moduleContext.Events
	moduleContext.Trove:Add(events:Subscribe("Player.Joined", function(player: Player)
		inventories[player] = {}
		for id, count in startingItems do
			Inventory.Give(Inventory, player, id, count)
		end
		sync(player)
	end))
	moduleContext.Trove:Add(events:Subscribe("Player.Leaving", function(player: Player)
		inventories[player] = nil
	end))
	if moduleContext.HasModule("Interaction") then
		registerPickups(moduleContext)
	end
end

function Inventory.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	local map = moduleContext.GetModule("MapRegistry")
	for _, object in map:GetAll("ItemSpawn") do
		local id = object.Instance:GetAttribute("HK_ItemId")
		if id and not definitions[id] then
			moduleContext.Logger:Warn("%s has unknown HK_ItemId '%s'", object.Instance:GetFullName(), tostring(id))
		end
		local pickup = map:Find(object.Instance, "Interactable")
		local isPickup = pickup ~= nil and pickup.Instance:GetAttribute("HK_Action") == "PickupItem"
		local chance = object.Instance:GetAttribute("HK_Chance")
		if isPickup and chance and chance < 1 and random() >= chance then
			object.Instance:Destroy()
		end
	end
end

function Inventory.Destroy(_self: any)
	inventories = {}
	useHandlers = {}
	context = nil
end

return Inventory
