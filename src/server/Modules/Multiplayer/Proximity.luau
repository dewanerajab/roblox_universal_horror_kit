--!strict
--[[
	Proximity (server, opt-in: Modules = { Proximity = true })
	Answers one question for other modules: who is with whom, and who can see
	whom. Samples every Interval seconds; everything is computed on the server
	from character positions.

	A player is separated when no living teammate is within the separation
	distance AND none is visible (clear line of sight within SightRange) for
	SeparationTime seconds. A player with no living teammate is never
	"separated": check GetNearest or PlayerManager:GetCount for solo play.

	Line of sight is a raycast between heads. Characters, HK_Zone volumes and
	parts at least SeeThrough transparent do not block it.

	Settings (ModuleSettings.Proximity):
		Interval            seconds between samples (default 0.5)
		SeparationDistance  studs (default 40)
		PairDistance        studs used while only two players live (default 30)
		SeparationTime      seconds (default 20)
		SightRange          studs (default 150)
		SeeThrough          transparency that does not block sight (default 0.7)
		HistoryTime         seconds of zone history kept (default 300)
		AutoTick            boolean (default true; tests set false)

	API:
		GetPosition(player) --> Vector3?      (nil while dead or without character)
		GetNearest(player) --> (Player?, distance)
		GetDistance(a, b) --> number?
		CanSee(a, b) --> boolean              (clear line within SightRange, any facing)
		IsClear(from, to) --> boolean         (nothing solid between two points)
		Raycast(from, direction) --> RaycastResult?  (same exclusions)
		IsSeparated(player), GetSeparatedTime(player)
		GetZone(player) --> zone id?          (smallest HK_Zone containing the player)
		IsInZone(player, zoneId) --> boolean  (also true inside a smaller zone within it)
		IsOccupied(zoneId) --> boolean        (any living player inside)
		GetNearestTo(position) --> (distance, player?)
		GetZoneLabel(zoneId) --> string
		GetZonesBetween(player, minAgo, maxAgo) --> { zone id }
			zones the player was in during that window, latest first,
			without the zone they are in now
		SetClock(fn), Tick()

	Events: Proximity.Separated(player), Proximity.Reunited(player),
	        Proximity.ZoneChanged(player, zoneId?, previousZoneId?)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)

type Visit = { Zone: string, From: number, To: number? }
type PlayerState = {
	Alone: number?, -- since when nobody has been near or visible
	Separated: boolean,
	Zone: string?,
	Visits: { Visit },
}

local HEAD_OFFSET = Vector3.new(0, 1.5, 0)
local MAX_SEE_THROUGH = 8

local context: CoreTypes.ModuleContext? = nil
local states: { [Player]: PlayerState } = {}
local clock: () -> number = os.clock
local settings = {
	Interval = 0.5,
	SeparationDistance = 40,
	PairDistance = 30,
	SeparationTime = 20,
	SightRange = 150,
	SeeThrough = 0.7,
	HistoryTime = 300,
}

local Proximity = {
	Name = "Proximity",
	Dependencies = { "PlayerManager", "MapRegistry" },
	SettingsSchema = Schema.Record({
		Interval = Schema.Number({ Optional = true, Min = 0.1, Max = 10 }),
		SeparationDistance = Schema.Number({ Optional = true, Min = 1, Max = 2000 }),
		PairDistance = Schema.Number({ Optional = true, Min = 1, Max = 2000 }),
		SeparationTime = Schema.Number({ Optional = true, Min = 0, Max = 3600 }),
		SightRange = Schema.Number({ Optional = true, Min = 1, Max = 5000 }),
		SeeThrough = Schema.Number({ Optional = true, Min = 0, Max = 1 }),
		HistoryTime = Schema.Number({ Optional = true, Min = 1, Max = 3600 }),
		AutoTick = Schema.Boolean({ Optional = true }),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	assert(context, "Proximity is not running")
	return context
end

local function players(): { Player }
	return ctx().GetModule("PlayerManager"):GetPlayers()
end

local function stateOf(player: Player): PlayerState
	local state = states[player]
	if not state then
		state = { Alone = nil, Separated = false, Zone = nil, Visits = {} }
		states[player] = state
	end
	return state
end

-- For tests: replace the clock.
function Proximity.SetClock(_self: any, newClock: () -> number)
	clock = newClock
end

function Proximity.GetPosition(_self: any, player: Player): Vector3?
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not humanoid or humanoid.Health <= 0 or not root or not root:IsA("BasePart") then
		return nil
	end
	return root.Position
end

function Proximity.Raycast(_self: any, from: Vector3, direction: Vector3): RaycastResult?
	local excluded: { Instance } = {}
	for _, player in players() do
		if player.Character then
			table.insert(excluded, player.Character)
		end
	end
	for _, zone in ctx().GetModule("MapRegistry"):GetAll("Zone") do
		table.insert(excluded, zone.Instance)
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	for _ = 1, MAX_SEE_THROUGH do
		params.FilterDescendantsInstances = excluded
		local hit = Workspace:Raycast(from, direction, params)
		if not hit then
			return nil
		end
		local part = hit.Instance
		if not part:IsA("Terrain") and part:IsA("BasePart") and part.Transparency >= settings.SeeThrough then
			table.insert(excluded, part)
		else
			return hit
		end
	end
	return nil
end

function Proximity.IsClear(_self: any, from: Vector3, to: Vector3): boolean
	return Proximity.Raycast(Proximity, from, to - from) == nil
end

function Proximity.GetDistance(_self: any, a: Player, b: Player): number?
	local from, to = Proximity.GetPosition(Proximity, a), Proximity.GetPosition(Proximity, b)
	return if from and to then (from - to).Magnitude else nil
end

function Proximity.CanSee(_self: any, a: Player, b: Player): boolean
	local from, to = Proximity.GetPosition(Proximity, a), Proximity.GetPosition(Proximity, b)
	if not from or not to or (from - to).Magnitude > settings.SightRange then
		return false
	end
	return Proximity.IsClear(Proximity, from + HEAD_OFFSET, to + HEAD_OFFSET)
end

function Proximity.GetNearest(_self: any, player: Player): (Player?, number)
	local nearest: Player? = nil
	local best = math.huge
	for _, other in players() do
		local distance = if other ~= player then Proximity.GetDistance(Proximity, player, other) else nil
		if distance and distance < best then
			nearest, best = other, distance
		end
	end
	return nearest, best
end

function Proximity.IsSeparated(_self: any, player: Player): boolean
	local state = states[player]
	return state ~= nil and state.Separated
end

-- Seconds since nobody was near or visible (0 while someone is).
function Proximity.GetSeparatedTime(_self: any, player: Player): number
	local state = states[player]
	return if state and state.Alone then clock() - state.Alone else 0
end

function Proximity.GetZone(_self: any, player: Player): string?
	local state = states[player]
	return if state then state.Zone else nil
end

function Proximity.GetZoneLabel(_self: any, zoneId: string): string
	local object = ctx().GetModule("MapRegistry"):GetById("Zone", zoneId)
	local label = object and object.Instance:GetAttribute("HK_Label")
	return if type(label) == "string" then label else zoneId
end

function Proximity.GetZonesBetween(_self: any, player: Player, minAgo: number, maxAgo: number): { string }
	local state = states[player]
	local result: { string } = {}
	if not state then
		return result
	end
	local now = clock()
	for index = #state.Visits, 1, -1 do
		local visit = state.Visits[index]
		local overlaps = visit.From <= now - minAgo and (visit.To or now) >= now - maxAgo
		if overlaps and visit.Zone ~= state.Zone and not table.find(result, visit.Zone) then
			table.insert(result, visit.Zone)
		end
	end
	return result
end

local function contains(part: BasePart, position: Vector3): boolean
	local offset = part.CFrame:PointToObjectSpace(position)
	local half = part.Size / 2
	return math.abs(offset.X) <= half.X and math.abs(offset.Y) <= half.Y and math.abs(offset.Z) <= half.Z
end

-- Several parts may share one HK_Id, for rooms that are not a box.
function Proximity.IsInZone(_self: any, player: Player, zoneId: string): boolean
	local position = Proximity.GetPosition(Proximity, player)
	if not position then
		return false
	end
	local map = ctx().GetModule("MapRegistry")
	for _, object in map:GetAll("Zone") do
		if object.Id == zoneId and map:IsEnabled(object) and contains(object.Instance :: BasePart, position) then
			return true
		end
	end
	return false
end

-- True while a living player is inside the zone.
function Proximity.IsOccupied(_self: any, zoneId: string): boolean
	for _, player in players() do
		if Proximity.IsInZone(Proximity, player, zoneId) then
			return true
		end
	end
	return false
end

-- Distance from a place to the nearest living player, and who that is.
function Proximity.GetNearestTo(_self: any, position: Vector3): (number, Player?)
	local best, who = math.huge, nil :: Player?
	for _, player in players() do
		local at = Proximity.GetPosition(Proximity, player)
		local away = if at then (at - position).Magnitude else math.huge
		if away < best then
			best, who = away, player
		end
	end
	return best, who
end

local function findZone(position: Vector3): string?
	local map = ctx().GetModule("MapRegistry")
	local found: string? = nil
	local smallest = math.huge
	for _, object in map:GetAll("Zone") do
		if map:IsEnabled(object) then
			local part = object.Instance :: BasePart
			local size = part.Size
			local volume = size.X * size.Y * size.Z
			if volume < smallest and contains(part, position) then
				found, smallest = object.Id, volume
			end
		end
	end
	return found
end

local function updateZone(player: Player, position: Vector3?, now: number)
	local state = stateOf(player)
	local zone = if position then findZone(position) else nil
	local previous = state.Zone
	while state.Visits[1] and state.Visits[1].To and state.Visits[1].To < now - settings.HistoryTime do
		table.remove(state.Visits, 1)
	end
	if zone == previous then
		return
	end
	local last = state.Visits[#state.Visits]
	if last and not last.To then
		last.To = now
	end
	if zone then
		table.insert(state.Visits, { Zone = zone, From = now, To = nil })
	end
	state.Zone = zone
	ctx().Events:Publish("Proximity.ZoneChanged", player, zone, previous)
end

-- One sample. Called automatically unless AutoTick is false.
function Proximity.Tick(_self: any)
	local events = ctx().Events
	local now = clock()
	local alive: { Player } = {}
	local together: { [Player]: boolean } = {}
	for _, player in players() do
		local position = Proximity.GetPosition(Proximity, player)
		updateZone(player, position, now)
		if position then
			table.insert(alive, player)
		end
	end
	local limit = if #alive == 2 then settings.PairDistance else settings.SeparationDistance
	for i, a in alive do
		for j = i + 1, #alive do
			local b = alive[j]
			if not (together[a] and together[b]) then
				local distance = Proximity.GetDistance(Proximity, a, b)
				if (distance and distance <= limit) or Proximity.CanSee(Proximity, a, b) then
					together[a], together[b] = true, true
				end
			end
		end
	end
	for _, player in players() do
		local state = stateOf(player)
		if #alive < 2 or not table.find(alive, player) then
			-- Dead or without teammates: forget quietly, nobody was met.
			state.Alone, state.Separated = nil, false
		elseif together[player] then
			local was = state.Separated
			state.Alone, state.Separated = nil, false
			if was then
				events:Publish("Proximity.Reunited", player)
			end
		else
			local since = state.Alone or now
			state.Alone = since
			if not state.Separated and now - since >= settings.SeparationTime then
				state.Separated = true
				events:Publish("Proximity.Separated", player)
			end
		end
	end
end

function Proximity.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	states = {}
	local s = moduleContext.Settings
	settings = {
		Interval = s.Interval or 0.5,
		SeparationDistance = s.SeparationDistance or 40,
		PairDistance = s.PairDistance or 30,
		SeparationTime = s.SeparationTime or 20,
		SightRange = s.SightRange or 150,
		SeeThrough = s.SeeThrough or 0.7,
		HistoryTime = s.HistoryTime or 300,
	}
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Leaving", function(player: Player)
		states[player] = nil
	end))
end

function Proximity.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	if moduleContext.Settings.AutoTick ~= false then
		moduleContext.Trove:Add(task.spawn(function()
			while true do
				task.wait(settings.Interval)
				Proximity.Tick(Proximity)
			end
		end))
	end
end

function Proximity.Destroy(_self: any)
	states = {}
	context = nil
end

return Proximity
