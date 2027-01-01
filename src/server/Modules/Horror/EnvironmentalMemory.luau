--!strict
--[[
	EnvironmentalMemory (server, opt-in: Modules = { EnvironmentalMemory = true,
	Proximity = true, Unseen = true })
	Rooms that are different when the players come back. The kit counts visits
	to each HK_Zone; while the room is empty and nobody is looking, it prepares
	what the next visit will find.

	Each zone has a Mode. "Shared" (default): one count for the team, and the
	room really changes, the same for everybody. "Player" (needs Perception):
	every player has their own count and sees their own version of the room.

		ModuleSettings = {
			EnvironmentalMemory = {
				MinStay = 5,    -- seconds somebody must stay for a visit to count
				MinAway = 20,   -- seconds the room must be empty before it changes
				Zones = {
					Bedroom = { -- HK_Id of the zone; Mode, MinStay and MinAway may be set here too
						Stages = {
							{ Visit = 2, Changes = {
								{ Kind = "Move", Object = "Chair", To = "ChairByDoor" },
							} },
							{ Visit = 3, OnReturn = "Whisper", Changes = {
								{ Kind = "Show", Object = "Writing" },
								{ Kind = "LightOff", Object = "Lamp" },
							} },
						},
					},
				},
			},
		}

	Visit = 2 is what the players find when they come in for the second time.
	OnReturn names an EventDirector event, run when the first player comes back
	in; its info.Player is that player.

	Changes:
		Move      Object goes to the place of the HK_ChangeTarget named To
		Show      an object with HK_Hidden = true appears (writing, footprints)
		Hide      Object disappears, with its collision, lights and effects
		LightOn, LightOff   every light inside Object

	A change waits while anyone is in the room or can see the object (for
	lights also the middle of the room). If the players return first, it
	happens the next time the room is empty; a later stage replaces a waiting
	change of the same kind for the same object.

	Map: HK_Zone with HK_Id (several parts with the same HK_Id form one room),
	HK_ChangeObject with HK_Id, HK_ChangeTarget with HK_Id. Targets are hidden
	when the game starts.

	In a Shared zone a visit belongs to the whole team: it ends when everybody has
	left. In a Player zone only that player counts, teammates inside do not
	matter, and the change is a look only (see Perception): use it for things
	that do not block the way. Do not use one object in zones of both modes.

	Visits are not saved. When the session ends, everything goes back to the start
	(ResetOnSessionEnd, default true).

	Settings: Zones, MinStay (5), MinAway (20), Interval (0.5),
	          ResetOnSessionEnd (true), AutoTick (true)
	API: GetVisits(zoneId, player?) --> number (player for a Player zone), IsOccupied(zoneId) --> boolean, Reset(),
	     SetClock(fn), Tick()
	Events (player is set at the end only for Player zones, except in Returned):
	        Memory.Visited(zoneId, visit, player?)   somebody stayed long enough
	        Memory.Returned(zoneId, visit, player)   first one back in the room
	        Memory.Changed(zoneId, visit, kind, objectId, player?)
	                 for a Player zone: sent to the player, who may still have to look away
	        Memory.Reset()
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local Constants = require(HorrorKit.Constants.Constants)
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)
local Scenery = require(script.Parent.Parent.Parent.Core.Scenery)

type Change = { Kind: string, Object: string, To: string?, Points: { Vector3 }? }
type Stage = { Visit: number, OnReturn: string?, Changes: { Change }? }
type ZoneConfig = { Mode: string?, MinStay: number?, MinAway: number?, Stages: { Stage } }
type Room = {
	Id: string,
	Player: Player?, -- whose room this is, in a Player zone
	MinStay: number,
	MinAway: number,
	Stages: { Stage },
	Visits: number,
	Counted: boolean, -- the visit going on now is in Visits
	Since: { [Player]: number }, -- who is inside, since when
	EmptySince: number?,
	Expecting: boolean, -- the next one in is coming back
}

local KINDS = { "Move", "Show", "Hide", "LightOn", "LightOff" }
local LAYER = "EnvironmentalMemory"

local context: CoreTypes.ModuleContext? = nil
local zones: { [string]: ZoneConfig } = {}
local zoneIds: { string } = {}
local rooms: { Room } = {}
local seen: { [Player]: { Change } } = {} -- what Player zones have changed for each player
local homes: { [PVInstance]: CFrame } = {}
local waitingIds: { [string]: boolean } = {}
local clock: () -> number = os.clock

local seconds = Schema.Number({ Optional = true, Min = 0, Max = 3600 })

local EnvironmentalMemory = {
	Name = "EnvironmentalMemory",
	Dependencies = { "PlayerManager", "MapRegistry", "Proximity", "Unseen" },
	OptionalDependencies = { "EventDirector", "DynamicEvents", "Perception", "Interaction", "SessionManager" },
	SettingsSchema = Schema.Record({
		MinStay = seconds,
		MinAway = seconds,
		Interval = Schema.Number({ Optional = true, Min = 0.1, Max = 10 }),
		ResetOnSessionEnd = Schema.Boolean({ Optional = true }),
		AutoTick = Schema.Boolean({ Optional = true }),
		Zones = Schema.Map(
			Schema.String({ MinLength = 1, MaxLength = 64 }),
			Schema.Record({
				Mode = Schema.Enum({ "Shared", "Player" }, { Optional = true }),
				MinStay = seconds,
				MinAway = seconds,
				Stages = Schema.Array(Schema.Record({
					Visit = Schema.Number({ Integer = true, Min = 2, Max = 1000 }),
					OnReturn = Schema.String({ Optional = true, MinLength = 1, MaxLength = 64 }),
					Changes = Schema.Array(
						Schema.Record({
							Kind = Schema.Enum(KINDS),
							Object = Schema.String({ MinLength = 1, MaxLength = 64 }),
							To = Schema.String({ Optional = true, MinLength = 1, MaxLength = 64 }),
						}, {
							Check = function(change)
								return if (change.Kind == "Move") == (change.To ~= nil)
									then nil
									else "Move needs To, other kinds must not have it"
							end,
						}),
						{ Optional = true }
					),
				})),
			}),
			{ Optional = true }
		),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	assert(context, "EnvironmentalMemory is not running")
	return context
end

local function get(name: string): any
	return ctx().GetModule(name)
end

-- For tests: replace the clock.
function EnvironmentalMemory.SetClock(_self: any, newClock: () -> number)
	clock = newClock
end

local function find(zoneId: string, player: Player?): Room?
	for _, room in rooms do
		if room.Id == zoneId and room.Player == player then
			return room
		end
	end
	return nil
end

function EnvironmentalMemory.GetVisits(_self: any, zoneId: string, player: Player?): number
	local room = find(zoneId, player)
	return if room then room.Visits else 0
end

-- True while a living player is inside.
function EnvironmentalMemory.IsOccupied(_self: any, zoneId: string): boolean
	local proximity = get("Proximity")
	for _, player in get("PlayerManager"):GetPlayers() do
		if proximity:IsInZone(player, zoneId) then
			return true
		end
	end
	return false
end

-- Stages ------------------------------------------------------------------------

local function zoneCentres(zoneId: string): { Vector3 }
	local result: { Vector3 } = {}
	for _, zone in get("MapRegistry"):GetAll("Zone") do
		if zone.Id == zoneId then
			table.insert(result, (zone.Instance :: BasePart).Position)
		end
	end
	return result
end

local function prepareChange(room: Room, visit: number, change: Change)
	local map = get("MapRegistry")
	local found = map:GetById("ChangeObject", change.Object)
	local target = change.To and map:GetById("ChangeTarget", change.To)
	if not found or (change.To and not target) then
		ctx().Logger:Warn(
			"Zone '%s': no %s named '%s' on the map",
			room.Id,
			if found then Constants.Tags.ChangeTarget else Constants.Tags.ChangeObject,
			if found then change.To :: string else change.Object
		)
		return
	end
	local object: PVInstance = found.Instance
	local to: CFrame? = if target then map:GetCFrame(target) else nil
	local function apply()
		if change.Kind == "Move" then
			if not homes[object] then
				homes[object] = object:GetPivot()
			end
			object:PivotTo(to :: CFrame)
		elseif change.Kind == "Show" then
			Scenery.Show(ctx(), object)
		elseif change.Kind == "Hide" then
			Scenery.Hide(ctx(), object)
		else
			Scenery.SwitchLights(ctx(), object, change.Kind == "LightOn")
		end
	end
	local unseen = get("Unseen")
	local id = string.format("Memory/%s/%s", change.Object, Scenery.Aspect[change.Kind])
	unseen:Cancel(id)
	waitingIds[id] = true
	unseen:Change(id, object, apply, {
		To = to,
		Points = if Scenery.Aspect[change.Kind] == "Light" then zoneCentres(room.Id) else nil,
		When = function()
			return not EnvironmentalMemory.IsOccupied(EnvironmentalMemory, room.Id)
		end,
		OnApplied = function()
			waitingIds[id] = nil
			ctx().Events:Publish("Memory.Changed", room.Id, visit, change.Kind, change.Object)
		end,
	})
end

-- The player's own version of the room: everything so far, the latest change last.
local function prepareForPlayer(player: Player, room: Room, visit: number, changes: { Change })
	local list: { Change } = seen[player] or {}
	seen[player] = list
	for _, change in changes do
		for index, earlier in list do
			if earlier.Object == change.Object and Scenery.Aspect[earlier.Kind] == Scenery.Aspect[change.Kind] then
				table.remove(list, index)
				break
			end
		end
		table.insert(list, {
			Kind = change.Kind,
			Object = change.Object,
			To = change.To,
			Points = if Scenery.Aspect[change.Kind] == "Light" then zoneCentres(room.Id) else nil,
		})
	end
	get("Perception"):SetLayer(player, LAYER, table.clone(list))
	for _, change in changes do
		ctx().Events:Publish("Memory.Changed", room.Id, visit, change.Kind, change.Object, player)
	end
end

local function prepare(room: Room, visit: number)
	for _, stage in room.Stages do
		if stage.Visit == visit then
			local changes: { Change } = stage.Changes or {}
			if room.Player then
				if #changes > 0 then
					prepareForPlayer(room.Player, room, visit, changes)
				end
				continue
			end
			for _, change in changes do
				prepareChange(room, visit, change)
			end
		end
	end
end

local function welcomeBack(room: Room, player: Player)
	local visit = room.Visits + 1
	ctx().Events:Publish("Memory.Returned", room.Id, visit, player)
	for _, stage in room.Stages do
		if stage.Visit == visit and stage.OnReturn and ctx().HasModule("EventDirector") then
			local ok, reason =
				get("EventDirector"):Trigger(stage.OnReturn, { Player = player, Source = "EnvironmentalMemory" })
			if not ok then
				ctx().Logger:Debug("Zone '%s': event '%s' did not run (%s)", room.Id, stage.OnReturn, tostring(reason))
			end
		end
	end
end

local function update(room: Room, now: number)
	local proximity = get("Proximity")
	local inside: { [Player]: number } = {}
	local first: Player? = nil
	local stayed = false
	for _, player in get("PlayerManager"):GetPlayers() do
		if (not room.Player or room.Player == player) and proximity:IsInZone(player, room.Id) then
			local since = room.Since[player] or now
			inside[player] = since
			first = first or player
			stayed = stayed or now - since >= room.MinStay
		end
	end
	room.Since = inside
	if first then
		room.EmptySince = nil
		if room.Expecting then
			room.Expecting = false
			welcomeBack(room, first)
		end
		if stayed and not room.Counted then
			room.Counted = true
			room.Visits += 1
			ctx().Events:Publish("Memory.Visited", room.Id, room.Visits, room.Player)
		end
		return
	end
	local since = room.EmptySince or now
	room.EmptySince = since
	if room.Counted and now - since >= room.MinAway then
		room.Counted = false
		room.Expecting = true
		prepare(room, room.Visits + 1)
	end
end

-- One check of every room. Called automatically unless AutoTick is false.
function EnvironmentalMemory.Tick(_self: any)
	local now = clock()
	for _, room in rooms do
		update(room, now)
	end
end

-- Forgets every visit and puts everything back as it was at the start.
function EnvironmentalMemory.Reset(_self: any)
	local unseen = get("Unseen")
	for id in waitingIds do
		unseen:Cancel(id)
	end
	waitingIds = {}
	Scenery.ResetLights(ctx())
	for object, home in homes do
		object:PivotTo(home)
	end
	homes = {}
	for _, object in get("MapRegistry"):GetAll("ChangeObject") do
		if object.Instance:GetAttribute("HK_Hidden") == true then
			Scenery.Hide(ctx(), object.Instance)
		else
			Scenery.Show(ctx(), object.Instance)
		end
	end
	for player in seen do
		get("Perception"):SetLayer(player, LAYER, nil)
	end
	seen = {}
	for _, room in rooms do
		room.Visits = 0
		room.Counted = false
		room.Since = {}
		room.EmptySince = nil
		room.Expecting = false
	end
	ctx().Events:Publish("Memory.Reset")
end

-- Lifecycle ---------------------------------------------------------------------

-- Mistakes a designer would otherwise only notice as "nothing happens".
local function checkMap()
	local map = get("MapRegistry")
	local logger = ctx().Logger
	for _, id in zoneIds do
		if not map:GetById("Zone", id) then
			logger:Warn("Zone '%s' is configured but no %s has that HK_Id", id, Constants.Tags.Zone)
		end
		for _, stage in zones[id].Stages do
			if stage.OnReturn and not ctx().HasModule("EventDirector") then
				logger:Warn("Zone '%s': OnReturn needs the EventDirector module", id)
			end
			Scenery.Check(ctx(), string.format("Zone '%s'", id), stage.Changes or {} :: any)
		end
	end
end

local function addRoom(id: string, player: Player?)
	local zone, s = zones[id], ctx().Settings
	table.insert(rooms, {
		Id = id,
		Player = player,
		MinStay = zone.MinStay or s.MinStay or 5,
		MinAway = zone.MinAway or s.MinAway or 20,
		Stages = zone.Stages,
		Visits = 0,
		Counted = false,
		Since = {},
		EmptySince = nil,
		Expecting = false,
	})
end

function EnvironmentalMemory.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	local s = moduleContext.Settings
	zones = s.Zones or {}
	zoneIds, rooms, homes, seen, waitingIds = {}, {}, {}, {}, {}
	for id in zones do
		table.insert(zoneIds, id)
	end
	table.sort(zoneIds)
	local personal: { string } = {}
	for _, id in zoneIds do
		if zones[id].Mode == "Player" then
			if not moduleContext.HasModule("Perception") then
				error("Zone '" .. id .. '\': Mode = "Player" needs the Perception module')
			end
			table.insert(personal, id)
		else
			addRoom(id)
		end
	end
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Joined", function(player: Player)
		for _, id in personal do
			addRoom(id, player)
		end
	end))
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Leaving", function(player: Player)
		seen[player] = nil
		for index = #rooms, 1, -1 do
			if rooms[index].Player == player then
				table.remove(rooms, index)
			end
		end
	end))
	if s.ResetOnSessionEnd ~= false then
		moduleContext.Trove:Add(moduleContext.Events:Subscribe("Session.Ended", function()
			EnvironmentalMemory.Reset(EnvironmentalMemory)
		end))
	end
end

function EnvironmentalMemory.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	Scenery.Start(moduleContext)
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Map.ObjectRemoved", function(object: any)
		if not object.Instance:IsDescendantOf(workspace) then
			homes[object.Instance] = nil
		end
	end))
	checkMap()
	if moduleContext.Settings.AutoTick ~= false then
		moduleContext.Trove:Add(task.spawn(function()
			while true do
				task.wait(moduleContext.Settings.Interval or 0.5)
				EnvironmentalMemory.Tick(EnvironmentalMemory)
			end
		end))
	end
end

function EnvironmentalMemory.Destroy(_self: any)
	zoneIds, rooms, homes, seen, waitingIds = {}, {}, {}, {}, {}
	context = nil
end

return EnvironmentalMemory
