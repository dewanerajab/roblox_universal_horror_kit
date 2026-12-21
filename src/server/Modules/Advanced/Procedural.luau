--!strict
--[[
	Procedural (server, opt-in: Modules = { Procedural = true })
	Grid-based level generation from room templates (Models in
	ServerStorage[RoomFolder], default "HorrorKitRooms").

		ModuleSettings = {
			Procedural = {
				CellSize = 60,                -- studs per grid cell (rooms are built to fit one cell)
				MinRooms = 6, MaxRooms = 12,
				Seed = 1234,                  -- optional; same seed = same layout
				StartRoom = "Entrance",
				EndRoom = "Exit",             -- optional, placed at the deepest open exit
				Rooms = {
					Hallway = { Exits = { "N", "S" }, Weight = 3 },
					Corner = { Exits = { "N", "E" }, Weight = 2 },
					Hub = { Exits = { "N", "E", "S", "W" }, Weight = 1, Max = 2 },
				},
				-- Start and End rooms need entries here too (their exits).
				GenerateOnStart = true,
				RegenerateEachRound = false,  -- new layout at every Round.Starting
			},
		}

	Directions are the template's own sides when built at rotation 0:
	N = -Z, E = +X, S = +Z, W = -X (the model pivot is the cell centre).
	Rooms are rotated in quarter turns to fit. Two neighbouring rooms are
	connected only where both have an exit facing each other.

	After placing a room, children named HK_Wall_<Dir> are removed where that
	side is connected and HK_Door_<Dir> where it is not (<Dir> is the
	template's own side). The room gets attributes HK_RoomTemplate, HK_Cell
	("x,z"), HK_Depth and HK_Connected (template sides, e.g. "N,S").
	Tagged parts inside rooms (spawns, items, hiding spots...) are picked up
	by MapRegistry like any other map object.

	API: Generate(seed?) --> (ok, layout | reason), GenerateLayout(seed) --> layout (no instances),
	     Clear(), GetLayout(), GetRoomAt(x, z), GetFolder()
	Reasons: NoTemplates, MissingTemplate, TooFewRooms
	Events: Procedural.Generated(layout), Procedural.Cleared()
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)
local Rng = require(HorrorKit.Utilities.Rng)

local DIRS = { "N", "E", "S", "W" }
local OFFSET: { [string]: { number } } = { N = { 0, -1 }, E = { 1, 0 }, S = { 0, 1 }, W = { -1, 0 } }
local OPPOSITE: { [string]: string } = { N = "S", E = "W", S = "N", W = "E" }

export type PlacedRoom = {
	Template: string,
	X: number,
	Z: number,
	Rotation: number, -- quarter turns clockwise seen from above
	Depth: number,
	Exits: { [string]: boolean }, -- world directions
	Connected: { [string]: boolean }, -- world directions
}
export type Layout = { Seed: number, Rooms: { PlacedRoom }, EndPlaced: boolean }

local context: CoreTypes.ModuleContext? = nil
local cfg: { [string]: any } = {}
local layout: Layout? = nil
local folder: Folder? = nil

local Procedural = {
	Name = "Procedural",
	Dependencies = {},
	SettingsSchema = Schema.Record({
		RoomFolder = Schema.String({ Optional = true, MinLength = 1 }),
		OutputName = Schema.String({ Optional = true, MinLength = 1 }),
		CellSize = Schema.Number({ Optional = true, Min = 4, Max = 2048 }),
		MinRooms = Schema.Number({ Optional = true, Integer = true, Min = 1, Max = 1000 }),
		MaxRooms = Schema.Number({ Optional = true, Integer = true, Min = 1, Max = 1000 }),
		Seed = Schema.Number({ Optional = true, Integer = true }),
		StartRoom = Schema.String({ MinLength = 1 }),
		EndRoom = Schema.String({ Optional = true, MinLength = 1 }),
		GenerateOnStart = Schema.Boolean({ Optional = true }),
		RegenerateEachRound = Schema.Boolean({ Optional = true }),
		Rooms = Schema.Map(
			Schema.String({ MinLength = 1, MaxLength = 64 }),
			Schema.Record({
				Exits = Schema.Array(Schema.Enum(DIRS)),
				Weight = Schema.Number({ Optional = true, Min = 0, Max = 1000 }),
				Max = Schema.Number({ Optional = true, Integer = true, Min = 0 }),
			})
		),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

-- The world direction of a template side after `rotation` clockwise quarter turns.
local function rotate(dir: string, rotation: number): string
	local index = table.find(DIRS, dir) :: number
	return DIRS[(index - 1 + rotation) % 4 + 1]
end

local function worldExits(template: string, rotation: number): { [string]: boolean }
	local result = {}
	for _, dir in cfg.Rooms[template].Exits do
		result[rotate(dir, rotation)] = true
	end
	return result
end

local function key(x: number, z: number): string
	return x .. "," .. z
end

--[[
	Builds a layout without touching instances. Pure function of the seed
	and the settings, so it can be tested and previewed.
]]
function Procedural.GenerateLayout(_self: any, seed: number): Layout
	local rng = Rng.new(seed)
	local rooms: { PlacedRoom } = {}
	local cells: { [string]: PlacedRoom } = {}
	local counts: { [string]: number } = {}
	local target = rng:NextInteger(cfg.MinRooms, cfg.MaxRooms)

	local function place(template: string, x: number, z: number, rotation: number, depth: number): PlacedRoom
		local room: PlacedRoom = {
			Template = template,
			X = x,
			Z = z,
			Rotation = rotation,
			Depth = depth,
			Exits = worldExits(template, rotation),
			Connected = {},
		}
		table.insert(rooms, room)
		cells[key(x, z)] = room
		counts[template] = (counts[template] or 0) + 1
		for dir in room.Exits do
			local offset = OFFSET[dir]
			local neighbour = cells[key(x + offset[1], z + offset[2])]
			if neighbour and neighbour.Exits[OPPOSITE[dir]] then
				room.Connected[dir] = true
				neighbour.Connected[OPPOSITE[dir]] = true
			end
		end
		return room
	end

	-- Open exits whose neighbouring cell is still empty.
	local function frontier(): { { room: PlacedRoom, dir: string } }
		local result = {}
		for _, room in rooms do
			for _, dir in DIRS do
				local offset = OFFSET[dir]
				if room.Exits[dir] and not cells[key(room.X + offset[1], room.Z + offset[2])] then
					table.insert(result, { room = room, dir = dir })
				end
			end
		end
		return result
	end

	local function candidates(back: string, excluded: { [string]: boolean }): { { template: string, rotation: number } }
		local list = {}
		local names = {}
		for name in cfg.Rooms do
			table.insert(names, name)
		end
		table.sort(names)
		for _, name in names do
			local config = cfg.Rooms[name]
			local allowed = not excluded[name] and (config.Weight or 1) > 0
			if allowed and (config.Max == nil or (counts[name] or 0) < config.Max) then
				for rotation = 0, 3 do
					if worldExits(name, rotation)[back] then
						for _ = 1, math.max(1, math.floor((config.Weight or 1) * 10)) do
							table.insert(list, { template = name, rotation = rotation })
						end
					end
				end
			end
		end
		return list
	end

	place(cfg.StartRoom, 0, 0, 0, 0)
	local reserved = { [cfg.StartRoom] = true }
	if cfg.EndRoom then
		reserved[cfg.EndRoom] = true
	end
	local mainTarget = if cfg.EndRoom then target - 1 else target
	while #rooms < mainTarget do
		local open = frontier()
		if #open == 0 then
			break
		end
		local entry = rng:Pick(open) :: { room: PlacedRoom, dir: string }
		local offset = OFFSET[entry.dir]
		local options = candidates(OPPOSITE[entry.dir], reserved)
		if #options == 0 then
			break
		end
		local choice = rng:Pick(options) :: { template: string, rotation: number }
		place(
			choice.template,
			entry.room.X + offset[1],
			entry.room.Z + offset[2],
			choice.rotation,
			entry.room.Depth + 1
		)
	end

	local endPlaced = false
	if cfg.EndRoom then
		local open = frontier()
		table.sort(open, function(a, b)
			if a.room.Depth ~= b.room.Depth then
				return a.room.Depth > b.room.Depth
			end
			return key(a.room.X, a.room.Z) < key(b.room.X, b.room.Z)
		end)
		for _, entry in open do
			for rotation = 0, 3 do
				if worldExits(cfg.EndRoom, rotation)[OPPOSITE[entry.dir]] then
					local offset = OFFSET[entry.dir]
					place(
						cfg.EndRoom,
						entry.room.X + offset[1],
						entry.room.Z + offset[2],
						rotation,
						entry.room.Depth + 1
					)
					endPlaced = true
					break
				end
			end
			if endPlaced then
				break
			end
		end
	end
	return { Seed = seed, Rooms = rooms, EndPlaced = endPlaced }
end

local function templateSides(room: PlacedRoom): { [string]: boolean }
	-- Converts connected world directions back to the template's own sides.
	local sides = {}
	for _, dir in DIRS do
		if room.Connected[rotate(dir, room.Rotation)] then
			sides[dir] = true
		end
	end
	return sides
end

function Procedural.Clear(_self: any)
	if folder then
		folder:Destroy()
		folder = nil
	end
	if layout then
		layout = nil
		if context then
			ctx().Events:Publish("Procedural.Cleared")
		end
	end
end

function Procedural.Generate(_self: any, seed: number?): (boolean, any)
	assert(context, "Procedural is not running")
	local moduleContext = ctx()
	local source = ServerStorage:FindFirstChild(cfg.RoomFolder)
	if not source then
		return false, "NoTemplates"
	end
	for name in cfg.Rooms do
		local template = source:FindFirstChild(name)
		if not template or not template:IsA("Model") then
			moduleContext.Logger:Error("Room template '%s' is missing in ServerStorage.%s", name, cfg.RoomFolder)
			return false, "MissingTemplate"
		end
	end
	local baseSeed = seed or cfg.Seed or os.time()
	local result: Layout? = nil
	-- A layout can dead-end early; try a few derived seeds before giving up.
	for attempt = 0, 9 do
		local candidate = Procedural.GenerateLayout(Procedural, baseSeed + attempt * 7919)
		if #candidate.Rooms >= cfg.MinRooms and (not cfg.EndRoom or candidate.EndPlaced) then
			result = candidate
			break
		end
	end
	if not result then
		return false, "TooFewRooms"
	end

	Procedural.Clear(Procedural)
	local output = Instance.new("Folder")
	output.Name = cfg.OutputName
	for _, room in result.Rooms do
		local model = (source:FindFirstChild(room.Template) :: Model):Clone()
		model.Name = string.format("%s_%d_%d", room.Template, room.X, room.Z)
		local sides = templateSides(room)
		for _, dir in DIRS do
			local remove = model:FindFirstChild(if sides[dir] then "HK_Wall_" .. dir else "HK_Door_" .. dir)
			if remove then
				remove:Destroy()
			end
		end
		local connected = {}
		for _, dir in DIRS do
			if sides[dir] then
				table.insert(connected, dir)
			end
		end
		model:SetAttribute("HK_RoomTemplate", room.Template)
		model:SetAttribute("HK_Cell", key(room.X, room.Z))
		model:SetAttribute("HK_Depth", room.Depth)
		model:SetAttribute("HK_Connected", table.concat(connected, ","))
		model:PivotTo(
			CFrame.new(room.X * cfg.CellSize, 0, room.Z * cfg.CellSize)
				* CFrame.Angles(0, -room.Rotation * math.pi / 2, 0)
		)
		model.Parent = output
	end
	output.Parent = workspace
	folder = output
	layout = result
	moduleContext.Logger:Info("Generated %d rooms (seed %d)", #result.Rooms, result.Seed)
	moduleContext.Events:Publish("Procedural.Generated", result)
	return true, result
end

function Procedural.GetLayout(_self: any): Layout?
	return layout
end

function Procedural.GetFolder(_self: any): Folder?
	return folder
end

function Procedural.GetRoomAt(_self: any, x: number, z: number): PlacedRoom?
	if not layout then
		return nil
	end
	for _, room in layout.Rooms do
		if room.X == x and room.Z == z then
			return room
		end
	end
	return nil
end

function Procedural.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	local s = moduleContext.Settings
	cfg = {
		RoomFolder = s.RoomFolder or "HorrorKitRooms",
		OutputName = s.OutputName or "HorrorKitGenerated",
		CellSize = s.CellSize or 60,
		MinRooms = s.MinRooms or 6,
		MaxRooms = s.MaxRooms or 12,
		Seed = s.Seed,
		StartRoom = s.StartRoom,
		EndRoom = s.EndRoom,
		GenerateOnStart = s.GenerateOnStart ~= false,
		RegenerateEachRound = s.RegenerateEachRound == true,
		Rooms = s.Rooms,
	}
	if cfg.MinRooms > cfg.MaxRooms then
		error("MinRooms must not be greater than MaxRooms")
	end
	if not cfg.Rooms[cfg.StartRoom] then
		error("StartRoom '" .. cfg.StartRoom .. "' needs an entry in Rooms")
	end
	if cfg.EndRoom and not cfg.Rooms[cfg.EndRoom] then
		error("EndRoom '" .. cfg.EndRoom .. "' needs an entry in Rooms")
	end
	layout = nil
	folder = nil
	if cfg.RegenerateEachRound then
		moduleContext.Trove:Add(moduleContext.Events:Subscribe("Round.Starting", function()
			Procedural.Generate(Procedural)
		end))
	end
end

function Procedural.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	if cfg.GenerateOnStart then
		local ok, reason = Procedural.Generate(Procedural)
		if not ok then
			moduleContext.Logger:Error("Level generation failed: %s", tostring(reason))
		end
	end
end

function Procedural.Destroy(_self: any)
	Procedural.Clear(Procedural)
	context = nil
end

return Procedural
