--!strict
--[[
	EnvironmentalMemory (server, opt-in: Modules = { EnvironmentalMemory = true,
	Proximity = true, Unseen = true })
	Rooms that are different when the players come back. The kit counts visits
	to each HK_Zone; while the room is empty and nobody is looking, it prepares
	what the next visit will find. Every player sees the same room.

		ModuleSettings = {
			EnvironmentalMemory = {
				MinStay = 5,    -- seconds somebody must stay for a visit to count
				MinAway = 20,   -- seconds the room must be empty before it changes
				Zones = {
					Bedroom = { -- HK_Id of the zone; MinStay and MinAway may be set here too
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
		Move      Object goes to the place of the HK_MemoryTarget named To
		Show      an object with HK_Hidden = true appears (writing, footprints)
		Hide      Object disappears, with its collision, lights and effects
		LightOn, LightOff   every light inside Object

	A change waits while anyone is in the room or can see the object (for
	lights also the middle of the room). If the players return first, it
	happens the next time the room is empty; a later stage replaces a waiting
	change of the same kind for the same object.

	Map: HK_Zone with HK_Id (several parts with the same HK_Id form one room),
	HK_MemoryObject with HK_Id, HK_MemoryTarget with HK_Id. Targets are hidden
	when the game starts.

	A visit belongs to the whole team: it ends when everybody has left. Visits
	are not saved. When the session ends, everything goes back to the start
	(ResetOnSessionEnd, default true).

	Settings: Zones, MinStay (5), MinAway (20), Interval (0.5),
	          ResetOnSessionEnd (true), AutoTick (true)
	API: GetVisits(zoneId) --> number, IsOccupied(zoneId) --> boolean, Reset(),
	     SetClock(fn), Tick()
	Events: Memory.Visited(zoneId, visit)            somebody stayed long enough
	        Memory.Returned(zoneId, visit, player)   first one back in the room
	        Memory.Changed(zoneId, visit, kind, objectId)
	        Memory.Reset()
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local Constants = require(HorrorKit.Constants.Constants)
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)

type Change = { Kind: string, Object: string, To: string? }
type Stage = { Visit: number, OnReturn: string?, Changes: { Change }? }
type ZoneConfig = { MinStay: number?, MinAway: number?, Stages: { Stage } }
type Room = {
	Id: string,
	MinStay: number,
	MinAway: number,
	Stages: { Stage },
	Visits: number,
	Counted: boolean, -- the visit going on now is in Visits
	Since: { [Player]: number }, -- who is inside, since when
	EmptySince: number?,
	Expecting: boolean, -- the next one in is coming back
}
type Look = { [Instance]: { [string]: any } }

-- What each change touches: a later change of the same kind replaces a waiting one.
local ASPECT: { [string]: string } =
	{ Move = "Place", Show = "Look", Hide = "Look", LightOn = "Light", LightOff = "Light" }
local KINDS = { "Move", "Show", "Hide", "LightOn", "LightOff" }
-- Moving or hiding one of these could leave the players stuck.
local NEEDED = { "Exit", "Objective", "Puzzle", "ItemSpawn", "EvidenceSpot", "Checkpoint", "PlayerSpawn" }
local SWITCHED = {
	"Light",
	"LayerCollector",
	"ParticleEmitter",
	"Beam",
	"Trail",
	"Fire",
	"Smoke",
	"Sparkles",
	"Highlight",
	"ProximityPrompt",
}

local context: CoreTypes.ModuleContext? = nil
local rooms: { Room } = {}
local homes: { [PVInstance]: CFrame } = {}
local looks: { [Instance]: Look } = {} -- hidden objects, and how they looked
local lights: { [Light]: boolean } = {} -- lights that were changed, and how they began
local waitingIds: { [string]: boolean } = {}
local clock: () -> number = os.clock

local seconds = Schema.Number({ Optional = true, Min = 0, Max = 3600 })

local EnvironmentalMemory = {
	Name = "EnvironmentalMemory",
	Dependencies = { "PlayerManager", "MapRegistry", "Proximity", "Unseen" },
	OptionalDependencies = { "EventDirector", "DynamicEvents", "Interaction", "SessionManager" },
	SettingsSchema = Schema.Record({
		MinStay = seconds,
		MinAway = seconds,
		Interval = Schema.Number({ Optional = true, Min = 0.1, Max = 10 }),
		ResetOnSessionEnd = Schema.Boolean({ Optional = true }),
		AutoTick = Schema.Boolean({ Optional = true }),
		Zones = Schema.Map(
			Schema.String({ MinLength = 1, MaxLength = 64 }),
			Schema.Record({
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

local function find(zoneId: string): Room?
	for _, room in rooms do
		if room.Id == zoneId then
			return room
		end
	end
	return nil
end

function EnvironmentalMemory.GetVisits(_self: any, zoneId: string): number
	local room = find(zoneId)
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

-- Lights ------------------------------------------------------------------------

-- An outage or flicker puts lights back afterwards, so DynamicEvents has to know.
local function setLight(light: Light, enabled: boolean)
	if ctx().HasModule("DynamicEvents") then
		get("DynamicEvents"):SetLight(light, enabled)
	else
		light.Enabled = enabled
	end
end

local function isOn(light: Light): boolean
	if ctx().HasModule("DynamicEvents") then
		return get("DynamicEvents"):GetLight(light)
	end
	return light.Enabled
end

-- How something looked before it was hidden, or nil while it is not hidden.
local function hiddenLook(item: Instance): { [string]: any }?
	for _, look in looks do
		if look[item] then
			return look[item]
		end
	end
	return nil
end

local function switch(object: Instance, enabled: boolean)
	for _, item in object:GetDescendants() do
		if item:IsA("Light") then
			local look = hiddenLook(item)
			if lights[item] == nil then
				lights[item] = if look then look.Enabled else isOn(item)
			end
			if look then
				look.Enabled = enabled -- seen once the object is shown again
			else
				setLight(item, enabled)
			end
		end
	end
end

-- Showing and hiding ------------------------------------------------------------

local function isSwitched(item: Instance): boolean
	for _, className in SWITCHED do
		if item:IsA(className) then
			return true
		end
	end
	return false
end

local function hide(object: Instance)
	if looks[object] then
		return
	end
	local look: Look = {}
	looks[object] = look
	local items = object:GetDescendants()
	table.insert(items, object)
	for _, item in items do
		if item:IsA("BasePart") then
			look[item] = {
				Transparency = item.Transparency,
				CanCollide = item.CanCollide,
				CanTouch = item.CanTouch,
				CanQuery = item.CanQuery,
			}
			item.Transparency = 1
			item.CanCollide = false
			item.CanTouch = false
			item.CanQuery = false
		elseif item:IsA("Decal") then
			look[item] = { Transparency = item.Transparency }
			item.Transparency = 1
		elseif item:IsA("Light") then
			look[item] = { Enabled = isOn(item) }
			setLight(item, false)
		elseif isSwitched(item) then
			look[item] = { Enabled = (item :: any).Enabled }
			(item :: any).Enabled = false
		end
	end
end

local function show(object: Instance)
	local look = looks[object]
	if not look then
		return
	end
	looks[object] = nil
	for item, properties in look do
		if item:IsA("Light") then
			setLight(item, properties.Enabled)
		else
			for name, value in properties do
				(item :: any)[name] = value
			end
		end
	end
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
	local found = map:GetById("MemoryObject", change.Object)
	local target = change.To and map:GetById("MemoryTarget", change.To)
	if not found or (change.To and not target) then
		ctx().Logger:Warn(
			"Zone '%s': no %s named '%s' on the map",
			room.Id,
			if found then Constants.Tags.MemoryTarget else Constants.Tags.MemoryObject,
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
			show(object)
		elseif change.Kind == "Hide" then
			hide(object)
		else
			switch(object, change.Kind == "LightOn")
		end
	end
	local unseen = get("Unseen")
	local id = string.format("Memory/%s/%s", change.Object, ASPECT[change.Kind])
	unseen:Cancel(id)
	waitingIds[id] = true
	unseen:Change(id, object, apply, {
		To = to,
		Points = if ASPECT[change.Kind] == "Light" then zoneCentres(room.Id) else nil,
		When = function()
			return not EnvironmentalMemory.IsOccupied(EnvironmentalMemory, room.Id)
		end,
		OnApplied = function()
			waitingIds[id] = nil
			ctx().Events:Publish("Memory.Changed", room.Id, visit, change.Kind, change.Object)
		end,
	})
end

local function prepare(room: Room, visit: number)
	for _, stage in room.Stages do
		if stage.Visit == visit then
			local changes: { Change } = stage.Changes or {}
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
		if proximity:IsInZone(player, room.Id) then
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
			ctx().Events:Publish("Memory.Visited", room.Id, room.Visits)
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
	for light, enabled in lights do
		local look = hiddenLook(light)
		if look then
			look.Enabled = enabled
		else
			setLight(light, enabled)
		end
	end
	lights = {}
	for object, home in homes do
		object:PivotTo(home)
	end
	homes = {}
	for _, object in get("MapRegistry"):GetAll("MemoryObject") do
		if object.Instance:GetAttribute("HK_Hidden") == true then
			hide(object.Instance)
		else
			show(object.Instance)
		end
	end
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

local function hideAtStart(object: any)
	local isTarget = object.Kind == "MemoryTarget"
	if isTarget or (object.Kind == "MemoryObject" and object.Instance:GetAttribute("HK_Hidden") == true) then
		hide(object.Instance)
	end
end

-- Mistakes a designer would otherwise only notice as "nothing happens".
local function checkMap()
	local map = get("MapRegistry")
	local logger = ctx().Logger
	local director = ctx().HasModule("EventDirector")
	for _, room in rooms do
		if not map:GetById("Zone", room.Id) then
			logger:Warn("Zone '%s' is configured but no %s has that HK_Id", room.Id, Constants.Tags.Zone)
		end
		for _, stage in room.Stages do
			if stage.OnReturn and not director then
				logger:Warn("Zone '%s': OnReturn needs the EventDirector module", room.Id)
			end
			local changes: { Change } = stage.Changes or {}
			for _, change in changes do
				local object = map:GetById("MemoryObject", change.Object)
				if not object then
					logger:Warn("Zone '%s': no %s named '%s'", room.Id, Constants.Tags.MemoryObject, change.Object)
					continue
				end
				if change.To and not map:GetById("MemoryTarget", change.To) then
					logger:Warn("Zone '%s': no %s named '%s'", room.Id, Constants.Tags.MemoryTarget, change.To)
				end
				if change.Kind ~= "Move" and change.Kind ~= "Hide" then
					continue
				end
				local items = object.Instance:GetDescendants()
				table.insert(items, object.Instance)
				for _, kind in NEEDED do
					for _, item in items do
						if map:Find(item, kind) then
							logger:Warn(
								"Zone '%s': %s of '%s' also affects an %s; players could get stuck",
								room.Id,
								change.Kind,
								change.Object,
								(Constants.Tags :: any)[kind]
							)
							break
						end
					end
				end
			end
		end
	end
end

function EnvironmentalMemory.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	local s = moduleContext.Settings
	rooms, homes, looks, lights, waitingIds = {}, {}, {}, {}, {}
	for id, zone in (s.Zones or {}) :: { [string]: ZoneConfig } do
		table.insert(rooms, {
			Id = id,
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
	table.sort(rooms, function(a, b)
		return a.Id < b.Id
	end)
	if s.ResetOnSessionEnd ~= false then
		moduleContext.Trove:Add(moduleContext.Events:Subscribe("Session.Ended", function()
			EnvironmentalMemory.Reset(EnvironmentalMemory)
		end))
	end
end

function EnvironmentalMemory.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	local map = moduleContext.GetModule("MapRegistry")
	for _, kind in { "MemoryObject", "MemoryTarget" } do
		for _, object in map:GetAll(kind) do
			hideAtStart(object)
		end
	end
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Map.ObjectAdded", hideAtStart))
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Map.ObjectRemoved", function(object: any)
		if not object.Instance:IsDescendantOf(workspace) then
			looks[object.Instance] = nil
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
	rooms, homes, looks, lights, waitingIds = {}, {}, {}, {}, {}
	context = nil
end

return EnvironmentalMemory
