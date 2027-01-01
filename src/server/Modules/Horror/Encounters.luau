--!strict
--[[
	Encounters (server, opt-in: Modules = { Encounters = true })
	Decides when a rare, personal encounter happens and to whom. Unlike
	EventDirector, an encounter that turns out to be impossible costs nothing:
	caps and gaps are used up only when it really happened.

	Game modules register encounters in Init (Dependencies = { "Encounters" }):

		encounters:Register("DelayedMessage", {
			CanRun = function(player) return proximity:IsSeparated(player) end,
			Run = function(player, resolve)
				return radio:Send({ ... })      -- true: happened, false: cancelled
			end,
			Weight = 2, MaxPerPlayer = 1, MaxPerTeam = 2,
		})

	Run may return "Pending" and call resolve(happened) later, for example
	when the client reports that the player saw a figure. While pending, the
	encounter counts against caps and gaps; resolve(false) gives them back.
	Unanswered encounters count as happened after PendingTime.

	Definition fields: Run (required), CanRun, Weight (default 1),
		MaxPerPlayer, MaxPerTeam (default unlimited), PlayerGap (seconds
		between two of this encounter for one player), GapJitter (random extra
		seconds on PlayerGap), Ambient (default false).
	An Ambient encounter ignores the team gap and the MaxPerPlayer setting and
	does not count towards them; only its own limits apply.

	Settings (ModuleSettings.Encounters):
		Enabled       start enabled (default true); SetEnabled changes it
		MaxPerPlayer  non-ambient encounters per player and session (default 2)
		TeamGap       seconds between non-ambient encounters (default 240)
		StartDelay    seconds after enabling before the first one (default 60)
		RetryDelay    seconds before a cancelled encounter is retried for the
		              same player (default 15)
		PendingTime   seconds (default 90)
		Interval      seconds between checks (default 2)
		Limits        { [name] = { Weight, MaxPerPlayer, MaxPerTeam, PlayerGap,
		              GapJitter } } overriding what the game module registered
		Seed, AutoTick

	Pressure: AddPressure(0..1) shortens the team gap, at full pressure to
	half. It never raises a cap, and is spent by the next encounter.

	Counts are kept per UserId, so rejoining does not reset them.

	API: Register(name, definition), SetEnabled(bool), IsEnabled(),
	     SetPaused(bool) (no automatic encounters for now; unlike SetEnabled,
	     StartDelay does not begin again), IsPaused(),
	     Trigger(name, player) --> (ok, reason?)  (checks every rule except timing)
	     AddPressure(amount), GetPressure(), GetCount(player, name?),
	     GetTeamCount(name), Reset(), SetClock(fn), Tick()
	Reasons: Unknown, Disabled, NotActive, PlayerCap, TeamCap, Busy,
	         NotPossible, Cancelled, Error
	Events: Encounters.Started(name, player)   when it really happened
	        Encounters.Skipped(name, player, reason)  Run gave up or resolve(false)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Rng = require(HorrorKit.Utilities.Rng)
local Schema = require(HorrorKit.Utilities.Schema)

export type Definition = {
	Run: (player: Player, resolve: (happened: boolean) -> ()) -> boolean | string,
	CanRun: ((player: Player) -> boolean)?,
	Weight: number?,
	MaxPerPlayer: number?,
	MaxPerTeam: number?,
	PlayerGap: number?,
	GapJitter: number?,
	Ambient: boolean?,
}

type Pending = { Name: string, Player: Player, UserId: number, Since: number, PreviousTeamAt: number, Pressure: number }

local context: CoreTypes.ModuleContext? = nil
local definitions: { [string]: Definition } = {}
local counts: { [number]: { [string]: number } } = {}
local teamCounts: { [string]: number } = {}
local readyAt: { [number]: { [string]: number } } = {}
local pending: { Pending } = {}
local lastTeamAt = 0
local enabledAt = 0
local enabled = false
local paused = false
local pressure = 0
local rng = Rng.new(1)
local clock: () -> number = os.clock
local settings = {
	MaxPerPlayer = 2,
	TeamGap = 240,
	StartDelay = 60,
	RetryDelay = 15,
	PendingTime = 90,
	Interval = 2,
}

local LIMITS = Schema.Record({
	Weight = Schema.Number({ Optional = true, Min = 0, Max = 1000 }),
	MaxPerPlayer = Schema.Number({ Optional = true, Integer = true, Min = 0, Max = 1000 }),
	MaxPerTeam = Schema.Number({ Optional = true, Integer = true, Min = 0, Max = 1000 }),
	PlayerGap = Schema.Number({ Optional = true, Min = 0, Max = 86400 }),
	GapJitter = Schema.Number({ Optional = true, Min = 0, Max = 86400 }),
})

local Encounters = {
	Name = "Encounters",
	Dependencies = { "PlayerManager" },
	SettingsSchema = Schema.Record({
		Enabled = Schema.Boolean({ Optional = true }),
		MaxPerPlayer = Schema.Number({ Optional = true, Integer = true, Min = 0, Max = 1000 }),
		TeamGap = Schema.Number({ Optional = true, Min = 0, Max = 86400 }),
		StartDelay = Schema.Number({ Optional = true, Min = 0, Max = 86400 }),
		RetryDelay = Schema.Number({ Optional = true, Min = 0, Max = 3600 }),
		PendingTime = Schema.Number({ Optional = true, Min = 1, Max = 3600 }),
		Interval = Schema.Number({ Optional = true, Min = 0.1, Max = 60 }),
		Limits = Schema.Map(Schema.String({ MinLength = 1, MaxLength = 64 }), LIMITS, { Optional = true }),
		Seed = Schema.Number({ Optional = true, Integer = true }),
		AutoTick = Schema.Boolean({ Optional = true }),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	assert(context, "Encounters is not running")
	return context
end

local function add(userId: number, name: string, amount: number)
	local mine = counts[userId] or {}
	counts[userId] = mine
	mine[name] = (mine[name] or 0) + amount
	teamCounts[name] = (teamCounts[name] or 0) + amount
end

local function holdBack(userId: number, name: string, seconds: number)
	local mine = readyAt[userId] or {}
	readyAt[userId] = mine
	mine[name] = clock() + seconds
end

-- For tests: replace the clock.
function Encounters.SetClock(_self: any, newClock: () -> number)
	clock = newClock
	enabledAt = newClock()
end

function Encounters.Register(_self: any, name: string, definition: Definition)
	assert(type(definition) == "table" and type(definition.Run) == "function", "Encounter needs a Run function")
	assert(definitions[name] == nil, "Encounter '" .. name .. "' is already registered")
	local merged = table.clone(definition)
	local limits: any = ctx().Settings.Limits or {}
	local overrides: any = limits[name] or {}
	for key, value in overrides do
		(merged :: any)[key] = value
	end
	definitions[name] = merged
end

function Encounters.SetEnabled(_self: any, value: boolean)
	if value and not enabled then
		enabledAt = clock()
	end
	enabled = value
end

function Encounters.IsEnabled(_self: any): boolean
	return enabled
end

function Encounters.SetPaused(_self: any, value: boolean)
	paused = value
end

function Encounters.IsPaused(_self: any): boolean
	return paused
end

function Encounters.AddPressure(_self: any, amount: number)
	pressure = math.clamp(pressure + amount, 0, 1)
end

function Encounters.GetPressure(_self: any): number
	return pressure
end

-- Encounters the player had: of one name, or every non-ambient one.
function Encounters.GetCount(_self: any, player: Player, name: string?): number
	local mine: { [string]: number } = counts[player.UserId] or {}
	if name then
		return mine[name] or 0
	end
	local total = 0
	for key, count in mine do
		if definitions[key] and not definitions[key].Ambient then
			total += count
		end
	end
	return total
end

function Encounters.GetTeamCount(_self: any, name: string): number
	return teamCounts[name] or 0
end

function Encounters.Reset(_self: any)
	counts = {}
	teamCounts = {}
	readyAt = {}
	pending = {}
	lastTeamAt = -math.huge
	pressure = 0
	enabledAt = clock()
end

local function blockedReason(name: string, definition: Definition, player: Player): string?
	if not enabled then
		return "Disabled"
	end
	if not ctx().GetModule("PlayerManager"):IsActive(player) then
		return "NotActive"
	end
	if not definition.Ambient and Encounters.GetCount(Encounters, player) >= settings.MaxPerPlayer then
		return "PlayerCap"
	end
	if definition.MaxPerPlayer and Encounters.GetCount(Encounters, player, name) >= definition.MaxPerPlayer then
		return "PlayerCap"
	end
	if definition.MaxPerTeam and Encounters.GetTeamCount(Encounters, name) >= definition.MaxPerTeam then
		return "TeamCap"
	end
	for _, item in pending do
		-- A waiting glimpse must not hold back a personal encounter.
		if item.Player == player and definitions[item.Name].Ambient == definition.Ambient then
			return "Busy"
		end
	end
	if definition.CanRun then
		local ok, possible = pcall(definition.CanRun, player)
		if not ok then
			ctx().Logger:Error("Encounter '%s' CanRun failed: %s", name, tostring(possible))
			return "Error"
		end
		if not possible then
			return "NotPossible"
		end
	end
	return nil
end

local function settle(item: Pending, happened: boolean, reason: string?)
	local index = table.find(pending, item)
	if not index then
		return -- answered twice, or reset meanwhile
	end
	table.remove(pending, index)
	local definition = definitions[item.Name]
	if happened then
		local gap = (definition.PlayerGap or 0) + rng:NextNumber() * (definition.GapJitter or 0)
		holdBack(item.UserId, item.Name, gap)
		ctx().Events:Publish("Encounters.Started", item.Name, item.Player)
	else
		add(item.UserId, item.Name, -1)
		if not definition.Ambient then
			lastTeamAt = item.PreviousTeamAt
			pressure = math.max(pressure, item.Pressure)
		end
		holdBack(item.UserId, item.Name, settings.RetryDelay)
		ctx().Events:Publish("Encounters.Skipped", item.Name, item.Player, reason or "Cancelled")
	end
end

local function run(name: string, definition: Definition, player: Player): (boolean, string?)
	local item: Pending = {
		Name = name,
		Player = player,
		UserId = player.UserId,
		Since = clock(),
		PreviousTeamAt = lastTeamAt,
		Pressure = pressure,
	}
	table.insert(pending, item)
	add(player.UserId, name, 1)
	if not definition.Ambient then
		lastTeamAt = clock()
		pressure = 0
	end
	local ok, result = pcall(definition.Run, player, function(happened: boolean)
		settle(item, happened)
	end)
	if not ok then
		ctx().Logger:Error("Encounter '%s' failed: %s", name, tostring(result))
		settle(item, false, "Error")
		return false, "Error"
	end
	if result == "Pending" then
		return true, nil
	end
	settle(item, result == true)
	return result == true, if result == true then nil else "Cancelled"
end

-- Runs an encounter now if its rules allow it, ignoring only the gaps.
function Encounters.Trigger(_self: any, name: string, player: Player): (boolean, string?)
	local definition = definitions[name]
	if not definition then
		return false, "Unknown"
	end
	local reason = blockedReason(name, definition, player)
	if reason then
		return false, reason
	end
	return run(name, definition, player)
end

local function teamReady(now: number): boolean
	return now - lastTeamAt >= settings.TeamGap * (1 - 0.5 * pressure)
end

local function pick(ambient: boolean)
	local now = clock()
	local options: { [string]: { Name: string, Player: Player } } = {}
	local weights: { [string]: number } = {}
	for name, definition in definitions do
		if (definition.Ambient == true) == ambient then
			for _, player in ctx().GetModule("PlayerManager"):GetPlayers() do
				local mine = readyAt[player.UserId]
				local ready = if mine and mine[name] then mine[name] <= now else true
				if ready and not blockedReason(name, definition, player) then
					local key = name .. "/" .. player.UserId
					options[key] = { Name = name, Player = player }
					weights[key] = definition.Weight or 1
				end
			end
		end
	end
	local key = rng:Weighted(weights)
	if key then
		local option = options[key]
		run(option.Name, definitions[option.Name], option.Player)
	end
end

function Encounters.Tick(_self: any)
	local now = clock()
	for _, item in table.clone(pending) do
		if now - item.Since >= settings.PendingTime then
			settle(item, true)
		end
	end
	if not enabled or paused or now - enabledAt < settings.StartDelay then
		return
	end
	if teamReady(now) then
		pick(false)
	end
	pick(true)
end

function Encounters.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	definitions = {}
	local s = moduleContext.Settings
	settings = {
		MaxPerPlayer = s.MaxPerPlayer or 2,
		TeamGap = s.TeamGap or 240,
		StartDelay = s.StartDelay or 60,
		RetryDelay = s.RetryDelay or 15,
		PendingTime = s.PendingTime or 90,
		Interval = s.Interval or 2,
	}
	enabled = s.Enabled ~= false
	paused = false
	rng = Rng.new(s.Seed)
	Encounters.Reset(Encounters)
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Leaving", function(player: Player)
		for _, item in table.clone(pending) do
			if item.Player == player then
				settle(item, false, "NotActive")
			end
		end
	end))
end

function Encounters.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	if moduleContext.Settings.AutoTick ~= false then
		moduleContext.Trove:Add(task.spawn(function()
			while true do
				task.wait(settings.Interval)
				Encounters.Tick(Encounters)
			end
		end))
	end
end

function Encounters.Destroy(_self: any)
	definitions = {}
	pending = {}
	enabled = false
	context = nil
end

return Encounters
