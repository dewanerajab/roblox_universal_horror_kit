--!strict
--[[
	Village (YANG MEMANGGIL): the empty settlement reacts, and makes sound.

	- After a chalk row is recorded, one closed door in that row stands open,
	  but only once nobody is looking at it. The creak comes from behind.
	- After the second and the fourth row, a raincoat hangs somewhere else.
	- Wooden floors creak under players; everyone nearby hears it.
	- Now and then the wooden bell of a recorded, empty row is struck.
	- A quiet insect ambience for everyone. Chapter1 hushes it for one player
	  just before that player's own encounter.

	Map: parts tagged YM_Change, with attributes
		YM_To: CFrame      where the part ends up
		YM_Row: number     moves after this row; with several, one is picked
		YM_After: number   or: moves after this many rows
		YM_Sound: string?  Audio key played at the part

	Settings (optional): BellMin = 60, BellMax = 130 (seconds between bells),
	CreakMin = 6, CreakMax = 14 (studs walked between creaks), Seed, AutoTick.
]]

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Rng = require(HorrorKit.Utilities.Rng)
local Schema = require(HorrorKit.Utilities.Schema)

type Step = { Position: Vector3, Left: number }
type Knock = { At: number, Part: BasePart }

local TAG = "YM_Change"
local CHANGE_DELAY = 3
local HEAR_CHANGE = 90
local BELL_NEAR, BELL_FAR = 45, 170
local KNOCKS, KNOCK_GAP = 3, 0.8
local CREAKS = { "Creak1", "Creak2", "Creak3" }

local context: CoreTypes.ModuleContext? = nil
local doneRows: { number } = {}
local steps: { [Player]: Step } = {}
local knocks: { Knock } = {}
local nextBell = math.huge
local rng = Rng.new(1)
local clock: () -> number = os.clock
local settings = { BellMin = 60, BellMax = 130, CreakMin = 6, CreakMax = 14 }

local Village = {
	Name = "Village",
	Dependencies = { "PlayerManager", "Proximity", "Unseen", "Audio", "Journal" },
	SettingsSchema = Schema.Record({
		BellMin = Schema.Number({ Optional = true, Min = 1, Max = 3600 }),
		BellMax = Schema.Number({ Optional = true, Min = 1, Max = 3600 }),
		CreakMin = Schema.Number({ Optional = true, Min = 1, Max = 1000 }),
		CreakMax = Schema.Number({ Optional = true, Min = 1, Max = 1000 }),
		Seed = Schema.Number({ Optional = true, Integer = true }),
		AutoTick = Schema.Boolean({ Optional = true }),
	}),
}

local function get(name: string): any
	assert(context, "Village is not running")
	return context.GetModule(name)
end

local function between(low: number, high: number): number
	return low + rng:NextNumber() * math.max(high - low, 0)
end

function Village.SetClock(_self: any, newClock: () -> number)
	clock = newClock
end

local function changes(attribute: string, value: number): { BasePart }
	local result: { BasePart } = {}
	for _, item in CollectionService:GetTagged(TAG) do
		if item:IsA("BasePart") and item:IsDescendantOf(Workspace) and item:GetAttribute(attribute) == value then
			table.insert(result, item)
		end
	end
	return result
end

local function change(id: string, part: BasePart?)
	local to = part and part:GetAttribute("YM_To")
	if not part or typeof(to) ~= "CFrame" then
		return
	end
	local key = part:GetAttribute("YM_Sound")
	get("Unseen"):Move(id, part, to, {
		Delay = CHANGE_DELAY,
		MaxDistance = if key then HEAR_CHANGE else nil, -- a sound needs somebody to hear it
		OnApplied = function()
			if type(key) == "string" then
				get("Audio"):PlayAt(key, part)
			end
		end,
	})
end

local function onEntryAdded(id: string)
	local row = tonumber(string.match(id, "^Row(%d)$"))
	if not row or table.find(doneRows, row) then
		return
	end
	table.insert(doneRows, row)
	change("Row" .. row, rng:Pick(changes("YM_Row", row)))
	change("After" .. #doneRows, rng:Pick(changes("YM_After", #doneRows)))
	if #doneRows == 1 then
		nextBell = clock() + between(settings.BellMin, settings.BellMax)
	end
end

local function tickSteps(player: Player)
	local proximity = get("Proximity")
	local position = proximity:GetPosition(player)
	if not position then
		steps[player] = nil
		return
	end
	local step = steps[player]
	if not step then
		steps[player] = { Position = position, Left = between(settings.CreakMin, settings.CreakMax) }
		return
	end
	local moved = (position - step.Position) * Vector3.new(1, 0, 1)
	step.Position = position
	if moved.Magnitude < 0.2 then
		return
	end
	local under = proximity:Raycast(position, Vector3.new(0, -6, 0))
	if not under or under.Instance.Material ~= Enum.Material.Wood then
		return
	end
	step.Left -= moved.Magnitude
	if step.Left <= 0 then
		step.Left = between(settings.CreakMin, settings.CreakMax)
		get("Audio"):PlayAt(rng:Pick(CREAKS), under.Instance)
	end
end

-- A recorded row with nobody close, but with somebody near enough to hear it.
local function pickBell(): BasePart?
	local options: { BasePart } = {}
	local occupied: { [string]: boolean } = {}
	for _, player in get("PlayerManager"):GetPlayers() do
		local zone = get("Proximity"):GetZone(player)
		if zone then
			occupied[zone] = true
		end
	end
	for _, row in doneRows do
		if occupied["deret" .. row] then
			continue
		end
		for _, part in changes("YM_Row", row) do
			local nearest = math.huge
			for _, player in get("PlayerManager"):GetPlayers() do
				local position = get("Proximity"):GetPosition(player)
				if position then
					nearest = math.min(nearest, (position - part.Position).Magnitude)
				end
			end
			if nearest >= BELL_NEAR and nearest <= BELL_FAR then
				table.insert(options, part)
			end
		end
	end
	return rng:Pick(options)
end

function Village.Tick(_self: any)
	local now = clock()
	for _, player in get("PlayerManager"):GetPlayers() do
		tickSteps(player)
	end
	if now >= nextBell then
		nextBell = now + between(settings.BellMin, settings.BellMax)
		local part = pickBell()
		if part then
			for index = 0, KNOCKS - 1 do
				table.insert(knocks, { At = now + index * KNOCK_GAP, Part = part })
			end
		end
	end
	for index = #knocks, 1, -1 do
		local knock = knocks[index]
		if now >= knock.At then
			table.remove(knocks, index)
			get("Audio"):PlayAt("Bell", knock.Part)
		end
	end
end

function Village.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	doneRows = {}
	steps = {}
	knocks = {}
	nextBell = math.huge
	local s = moduleContext.Settings
	settings = {
		BellMin = s.BellMin or 60,
		BellMax = s.BellMax or 130,
		CreakMin = s.CreakMin or 6,
		CreakMax = s.CreakMax or 14,
	}
	rng = Rng.new(s.Seed)
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Journal.EntryAdded", onEntryAdded))
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Leaving", function(player: Player)
		steps[player] = nil
	end))
end

function Village.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	get("Audio"):SetAmbient("Forest")
	if moduleContext.Settings.AutoTick ~= false then
		moduleContext.Trove:Add(task.spawn(function()
			while true do
				task.wait(0.25)
				Village.Tick(Village)
			end
		end))
	end
end

function Village.Destroy(_self: any)
	doneRows = {}
	steps = {}
	knocks = {}
	context = nil
end

return Village
