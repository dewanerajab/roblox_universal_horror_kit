--!strict
--[[
	Quirks
	What is wrong with somebody who only looks like a teammate. Used by Mimic
	for doubles and impostors, on the server and on the client.

	Movement:
	  LateHead      the head follows the player seconds too late
	  Halting       stops in the middle of a walk, several times
	  Still         does not breathe or shift while standing
	Position:
	  Tilted        leans, as if gravity were slightly off
	  FacesAway     stands with its back turned
	  TooClose      comes much nearer than a person would
	Behaviour:
	  Stare         its eyes never leave the player, further than a neck turns
	  Copy          repeats the player's steps and turns with a delay
	  Unresponsive  says nothing and does not turn when the player comes near

	Level runs from 0 (subtle) to 1 (obvious). It sets how many quirks there
	are (1 to 3), which ones are allowed yet, and how strong each one is.
	Pick always returns at least one, so that a careful player has a chance;
	an empty result means that none of the allowed quirks suits the action.

		Quirks.Pick(rng, 0.5, "Approach")           --> { LateHead = 1, TooClose = 2.75 }
		Quirks.Pick(rng, 0, "Stand", { "Tilted" })  --> { Tilted = 4 }

	A Brain decides where a double wants to go and which way it faces. The
	caller moves it: the client in a straight line, the server through AI.

		local brain = Quirks.NewBrain({ Action, Quirks, To, StopDistance?, FollowDistance? })
		local step = brain:Step(dt, feet, playerCFrame)
		step.Goal      where to walk now, or nil to stand
		step.Look      flat direction to face, or nil to keep facing the same way
		step.Settled   true once it has arrived where it wanted to be
]]

local Rng = require(script.Parent.Rng)

export type Action = "Stand" | "Approach" | "Follow"
export type Set = { [string]: number }
type Quirk = {
	From: number, -- lowest level
	Subtle: number,
	Obvious: number,
	Not: { string }?, -- contradicts
	Actions: { string }?, -- default all
}
type Sample = { Time: number, At: CFrame }

local QUIRKS: { [string]: Quirk } = {
	LateHead = { From = 0, Subtle = 0.4, Obvious = 1.6, Not = { "Stare", "Unresponsive", "Copy", "FacesAway" } }, -- seconds
	Halting = { From = 0, Subtle = 0.4, Obvious = 1.6 }, -- seconds
	Still = { From = 0, Subtle = 1, Obvious = 1, Not = { "Copy" } },
	Unresponsive = { From = 0.1, Subtle = 1, Obvious = 1, Not = { "LateHead", "Stare", "Copy" } },
	Tilted = { From = 0.25, Subtle = 4, Obvious = 14 }, -- degrees
	FacesAway = { From = 0.3, Subtle = 100, Obvious = 180, Not = { "LateHead", "Copy" } }, -- degrees
	Stare = { From = 0.4, Subtle = 90, Obvious = 170, Not = { "LateHead", "Unresponsive" } }, -- degrees
	Copy = {
		From = 0.4,
		Subtle = 2,
		Obvious = 0.8, -- seconds
		Not = { "LateHead", "Still", "Unresponsive", "FacesAway" },
		Actions = { "Stand", "Approach" },
	},
	TooClose = { From = 0.5, Subtle = 3.5, Obvious = 2, Actions = { "Approach", "Follow" } }, -- studs
}

local ARRIVED = 1.5 -- studs
local FIRST_HALT = 2.5 -- studs walked before the first stop
local COPY_RANGE = 20 -- studs it may copy its way from where it stood
local COPY_STEP = 0.4 -- studs; smaller steps are not worth walking

local Quirks = {}

Quirks.Names = {} :: { string }
for name in QUIRKS do
	table.insert(Quirks.Names, name)
end
table.sort(Quirks.Names)
table.freeze(Quirks.Names)
Quirks.Actions = table.freeze({ "Stand", "Approach", "Follow" })

local function suits(name: string, action: string): boolean
	local actions = QUIRKS[name].Actions
	return actions == nil or table.find(actions, action) ~= nil
end

function Quirks.Amount(name: string, level: number): number
	local quirk = QUIRKS[name]
	return quirk.Subtle + (quirk.Obvious - quirk.Subtle) * math.clamp(level, 0, 1)
end

-- True if any of the allowed quirks (default all) can show during the action.
function Quirks.CanPick(action: string, allowed: { string }?): boolean
	for _, name in allowed or Quirks.Names do
		if suits(name, action) then
			return true
		end
	end
	return false
end

function Quirks.Pick(rng: Rng.Rng, level: number, action: string, allowed: { string }?): Set
	local ready: { string } = {}
	local none: { string } = {}
	local earliest: string? = nil
	for _, name in allowed or Quirks.Names do
		if suits(name, action) then
			if QUIRKS[name].From <= level then
				table.insert(ready, name)
			end
			if not earliest or QUIRKS[name].From < QUIRKS[earliest].From then
				earliest = name
			end
		end
	end
	if #ready == 0 and earliest then
		table.insert(ready, earliest)
	end
	rng:Shuffle(ready)
	local set: Set = {}
	local left = 1 + math.floor(math.clamp(level, 0, 1) * 2)
	for _, name in ready do
		local fits = left > 0
		for _, other in QUIRKS[name].Not or none do
			fits = fits and set[other] == nil
		end
		if fits then
			set[name] = Quirks.Amount(name, level)
			left -= 1
		end
	end
	return set
end

-- Brain ---------------------------------------------------------------------

export type BrainOptions = {
	Action: string,
	Quirks: Set,
	To: Vector3, -- where it walks first
	StopDistance: number?,
	FollowDistance: number?,
	Seed: number?,
}
export type Step = { Goal: Vector3?, Look: Vector3?, Settled: boolean }

local Brain = {}
Brain.__index = Brain

local function flat(offset: Vector3): Vector3
	return Vector3.new(offset.X, 0, offset.Z)
end

local function unit(offset: Vector3): Vector3?
	local level = flat(offset)
	return if level.Magnitude > 0.01 then level.Unit else nil
end

local function turned(direction: Vector3, degrees: number): Vector3
	return CFrame.Angles(0, math.rad(degrees), 0):VectorToWorldSpace(direction)
end

function Quirks.NewBrain(options: BrainOptions)
	return setmetatable({
		_action = options.Action,
		_quirks = options.Quirks,
		_to = options.To,
		_stop = options.Quirks.TooClose or options.StopDistance or 5.5,
		_follow = options.Quirks.TooClose or options.FollowDistance or 12,
		_rng = Rng.new(options.Seed or 1),
		_time = 0,
		_arrived = false,
		_settled = false,
		_walking = false, -- follow only
		_last = nil :: Vector3?,
		_walked = 0,
		_nextHalt = FIRST_HALT,
		_halt = 0,
		_away = nil :: Vector3?,
		_samples = {} :: { Sample },
		_from = nil :: { Feet: Vector3, At: CFrame }?,
	}, Brain)
end
export type Brain = typeof(Quirks.NewBrain({ Action = "Stand", Quirks = {} :: Set, To = Vector3.zero }))

-- Where the player was `delay` seconds ago.
local function past(self: Brain, delay: number): CFrame
	local samples = self._samples
	while #samples > 1 and samples[2].Time <= self._time - delay do
		table.remove(samples, 1)
	end
	return samples[1].At
end

local function wanted(self: Brain, feet: Vector3, player: CFrame): Vector3?
	if not self._arrived then
		if flat(self._to - feet).Magnitude > ARRIVED then
			return self._to
		end
		self._arrived = true
	end
	local distance = flat(player.Position - feet).Magnitude
	if self._action == "Follow" then
		self._settled = true
		self._walking = distance > self._follow + (if self._walking then 0 else 4)
		return if self._walking then player.Position else nil
	end
	if not self._settled then
		if self._action == "Approach" and distance > self._stop then
			return player.Position
		end
		self._settled = true
	end
	return nil
end

function Brain.Step(self: Brain, dt: number, feet: Vector3, player: CFrame): Step
	self._time += dt
	table.insert(self._samples, { Time = self._time, At = player })
	local quirks = self._quirks
	local old = past(self, quirks.Copy or 0)

	local goal = wanted(self, feet, player)
	local look: Vector3? = nil
	if goal then
		look = unit(goal - feet)
	elseif self._settled and quirks.Copy then
		local from = self._from
		if not from then
			from = { Feet = feet, At = old }
			self._from = from
		end
		local origin = from :: { Feet: Vector3, At: CFrame }
		local moved = flat(old.Position - origin.At.Position)
		if moved.Magnitude > COPY_RANGE then
			moved = moved.Unit * COPY_RANGE
		end
		local spot = origin.Feet + moved
		if flat(spot - feet).Magnitude > COPY_STEP then
			goal = spot
		end
		look = unit(old.LookVector)
	elseif quirks.FacesAway then
		-- Once: it does not keep turning its back to somebody who walks around it.
		local towards = unit(player.Position - feet)
		if not self._away and towards then
			self._away = turned(towards, quirks.FacesAway)
		end
		look = self._away
	elseif not quirks.Unresponsive then
		look = unit(player.Position - feet)
	end
	if goal and not quirks.Copy then
		self._away = nil
	end

	local last = self._last
	self._last = feet
	if quirks.Halting then
		if self._halt > 0 then
			self._halt -= dt
			return { Goal = nil, Look = nil, Settled = self._settled }
		elseif goal and last then
			self._walked += flat(feet - last).Magnitude
			if self._walked >= self._nextHalt then
				self._walked = 0
				self._nextHalt = 5 + self._rng:NextNumber() * 5
				self._halt = quirks.Halting
			end
		end
	end
	return { Goal = goal, Look = look, Settled = self._settled }
end

return Quirks
