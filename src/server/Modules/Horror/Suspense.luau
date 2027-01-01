--!strict
--[[
	Suspense (server, opt-in: Modules = { Suspense = true })
	The rhythm behind the other horror modules. Tension (0 to 100) goes round
	in three phases, so that horror is neither flat nor endless:

		Build   small things; tension rises. Slower for players who are already
		        afraid, faster for calm ones and for those cut off from the rest
		Peak    begins at PeakAt, or with a chase. One of PeakEvents happens,
		        and it lasts while anybody is being chased
		Relief  almost nothing happens, so that players breathe and the next
		        build works again. Players who are overwhelmed get here early

	The further the game is, the quicker the build and the shorter the relief.

		ModuleSettings = {
			Suspense = {
				BuildTime = 180, ReliefTime = 50,
				PeakEvents = {
					{ Event = "PowerOutage" },
					{ Event = "Ambush", MinProgress = 0.4, Weight = 2 },
				},
				Phases = {
					Build = { Ambient = "Wind" },
					Peak = { Preset = "Dark", Transition = 4 },
					Relief = { Preset = "Dusk", Transition = 10 },
				},
			},
		}

	What it reads, each only if that module is enabled:
		Fear, or else Sanity  how afraid the players are (average, 0 to 100)
		Entities              is anybody chased or attacked
		Proximity             is anybody separated from the others
		Objectives            the share completed is the progress
		events                see Stimuli

	What it drives:
		EventDirector  GetTension returns this tension (MinTension, MaxTension)
		Encounters     a build adds pressure, so the gap between them is shorter
		both           hold back in Relief; so do Traces
		Atmosphere, Audio  Preset and Ambient per phase

	Settings: BuildTime (180) and ReliefTime (50) at the start of the game,
	PeakAt (80), MinPeak (10), MaxPeak (40) seconds, PeakDelay (8, the longest
	wait for a PeakEvent), OverwhelmedAt (85) for OverwhelmedTime (10) seconds,
	PeakEvents, Phases, SessionLength (optional seconds: time counts as progress
	too), Stimuli ({ [event name] = tension }, replaces the defaults one by
	one; 0 turns one off), Enabled (true), Seed, AutoTick

	It reads what happens in the game, not what players feel. The numbers need
	a playtest.

	API: GetTension(), GetPhase(), GetProgress(), SetProgress(0..1 | nil) (nil:
	     work it out), AddTension(amount), SetPhase(phase), SetEnabled(bool),
	     IsEnabled(), Reset(), Tick(dt)
	Event: Suspense.PhaseChanged(phase, previous?, reason) with the reasons Start,
	       Tension, Chase, Done, Overwhelmed, Rested, Manual
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Rng = require(HorrorKit.Utilities.Rng)
local Schema = require(HorrorKit.Utilities.Schema)

type PeakEvent = { Event: string, Weight: number?, MinProgress: number? }
type Look = { Preset: string?, Transition: number?, Ambient: string? }

local STIMULI: { [string]: number } = {
	["Jumpscare.Triggered"] = 15,
	["Encounters.Started"] = 15,
	["Anticipation.Started"] = 8,
	["Mimic.Exposed"] = 20,
	["Combat.Damaged"] = 10,
	["Coop.Downed"] = 20,
}
-- One of these means that the peak has had its moment.
local MOMENTS = { "Jumpscare.Triggered", "Encounters.Started", "Mimic.Exposed", "Coop.Downed" }
local PHASES = { "Build", "Peak", "Relief" }
local SEPARATED_RATE = 1.25
local QUICKEST_BUILD, SHORTEST_RELIEF = 0.5, 0.6 -- at the end of the game
local RELIEF_TENSION = 5
local FALL_TIME = 6 -- seconds for tension to fall in a relief
local PRESSURE = 1 / 100 -- encounter pressure per point of tension built

local DEFAULTS: { [string]: number } = {
	BuildTime = 180,
	ReliefTime = 50,
	PeakAt = 80,
	MinPeak = 10,
	MaxPeak = 40,
	PeakDelay = 8,
	OverwhelmedAt = 85,
	OverwhelmedTime = 10,
}

local context: CoreTypes.ModuleContext? = nil
local enabled = true
local phase: string = "Build"
local phaseTime = 0
local playTime = 0
local tension = 0
local overwhelmed = 0
local hadMoment = false
local eventAt: number? = nil -- when the peak's event is due, in phaseTime
local fixedProgress: number? = nil
local tracesWereOn = false
local holding = false
local rng = Rng.new(1)
local cfg = table.clone(DEFAULTS)

local seconds = Schema.Number({ Optional = true, Min = 0, Max = 36000 })
local share = Schema.Number({ Optional = true, Min = 0, Max = 100 })
local look = Schema.Record({
	Preset = Schema.String({ Optional = true, MinLength = 1, MaxLength = 64 }),
	Transition = Schema.Number({ Optional = true, Min = 0, Max = 600 }),
	Ambient = Schema.String({ Optional = true, MinLength = 1, MaxLength = 64 }),
}, { Optional = true })

local Suspense = {
	Name = "Suspense",
	Dependencies = { "PlayerManager" },
	OptionalDependencies = {
		"EventDirector",
		"Encounters",
		"Traces",
		"Atmosphere",
		"Audio",
		"Fear",
		"Sanity",
		"Entities",
		"Proximity",
		"Objectives",
		"SessionManager",
	},
	SettingsSchema = Schema.Record({
		BuildTime = Schema.Number({ Optional = true, Min = 1, Max = 36000 }),
		ReliefTime = Schema.Number({ Optional = true, Min = 1, Max = 36000 }),
		PeakAt = Schema.Number({ Optional = true, Min = 10, Max = 100 }),
		MinPeak = seconds,
		MaxPeak = seconds,
		PeakDelay = seconds,
		OverwhelmedAt = share,
		OverwhelmedTime = seconds,
		SessionLength = Schema.Number({ Optional = true, Min = 1, Max = 86400 }),
		PeakEvents = Schema.Array(
			Schema.Record({
				Event = Schema.String({ MinLength = 1, MaxLength = 64 }),
				Weight = Schema.Number({ Optional = true, Min = 0, Max = 1000 }),
				MinProgress = Schema.Number({ Optional = true, Min = 0, Max = 1 }),
			}),
			{ Optional = true }
		),
		Phases = Schema.Record({ Build = look, Peak = look, Relief = look }, { Optional = true }),
		Stimuli = Schema.Map(
			Schema.String({ MinLength = 1, MaxLength = 64 }),
			Schema.Number({ Min = 0, Max = 100 }),
			{ Optional = true }
		),
		Enabled = Schema.Boolean({ Optional = true }),
		Seed = Schema.Number({ Optional = true, Integer = true }),
		AutoTick = Schema.Boolean({ Optional = true }),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	assert(context, "Suspense is not running")
	return context
end

local function module(name: string): any?
	return if ctx().HasModule(name) then ctx().GetModule(name) else nil
end

-- What it reads -------------------------------------------------------------------

-- Average fear from 0 to 100, or nil when no module measures it.
local function getFear(): number?
	local fear = module("Fear")
	if fear then
		return fear:GetAverage() / fear.Meter.Max * 100
	end
	local sanity = module("Sanity")
	if sanity and #sanity:GetPlayers() > 0 then
		return 100 - sanity:GetAverage() / sanity.Meter.Max * 100
	end
	return nil
end

local function isChased(): boolean
	local entities = module("Entities")
	for _, entity in if entities then entities:GetAll() else {} do
		local state = entity.State:GetState()
		if state == "Chase" or state == "Attack" then
			return true
		end
	end
	return false
end

local function isSeparated(): boolean
	local proximity = module("Proximity")
	if not proximity then
		return false
	end
	for _, player in ctx().GetModule("PlayerManager"):GetPlayers() do
		if proximity:IsSeparated(player) then
			return true
		end
	end
	return false
end

function Suspense.GetProgress(_self: any): number
	if fixedProgress then
		return fixedProgress
	end
	local done = 0
	local objectives = module("Objectives")
	if objectives then
		local total, completed = 0, 0
		for _, objective in objectives:GetAll() do
			if not objective.Optional then
				total += 1
				completed += if objective.Status == "Completed" then 1 else 0
			end
		end
		done = if total > 0 then completed / total else 0
	end
	local length = ctx().Settings.SessionLength
	return math.clamp(math.max(done, if length then playTime / length else 0), 0, 1)
end

-- What it drives ------------------------------------------------------------------

-- In a relief the other modules start nothing by themselves.
local function hold(value: boolean)
	if holding == value then
		return
	end
	holding = value
	for _, name in { "EventDirector", "Encounters" } do
		local target = module(name)
		if target then
			target:SetPaused(value)
		end
	end
	local traces = module("Traces")
	if traces then
		if value then
			tracesWereOn = traces:IsEnabled()
			traces:SetEnabled(false)
		elseif tracesWereOn then
			traces:SetEnabled(true)
		end
	end
end

local function dress()
	local looks: { [string]: Look } = ctx().Settings.Phases or {}
	local wanted = looks[phase]
	if not wanted then
		return
	end
	local atmosphere, audio = module("Atmosphere"), module("Audio")
	if wanted.Preset and atmosphere then
		atmosphere:SetPreset(wanted.Preset, wanted.Transition or 5)
	end
	if wanted.Ambient and audio then
		audio:SetAmbient(wanted.Ambient)
	end
end

local function enter(newPhase: string, reason: string)
	local previous = phase
	phase = newPhase
	phaseTime = 0
	overwhelmed = 0
	hadMoment = reason == "Chase"
	eventAt = nil
	if newPhase == "Peak" then
		tension = math.max(tension, cfg.PeakAt)
		if reason ~= "Chase" then
			eventAt = rng:NextNumber() * cfg.PeakDelay
		end
	end
	hold(newPhase == "Relief")
	dress()
	ctx().Events:Publish("Suspense.PhaseChanged", newPhase, if reason == "Start" then nil else previous, reason)
end

local function runPeakEvent()
	local director = module("EventDirector")
	local events: { PeakEvent } = ctx().Settings.PeakEvents or {}
	if not director then
		return
	end
	local progress = Suspense.GetProgress(Suspense)
	local weights: { [string]: number } = {}
	for _, item in events do
		if progress >= (item.MinProgress or 0) then
			weights[item.Event] = item.Weight or 1
		end
	end
	local picked = rng:Weighted(weights)
	while picked do
		if director:Trigger(picked, { Source = "Suspense" }) then
			hadMoment = true
			return
		end
		weights[picked] = nil
		picked = rng:Weighted(weights)
	end
end

-- Phases --------------------------------------------------------------------------

local function build(dt: number, progress: number)
	local fear = getFear()
	local rate = cfg.PeakAt / (cfg.BuildTime * (1 - (1 - QUICKEST_BUILD) * progress))
	if fear then
		rate *= math.clamp(1.5 - fear / 80, 0.25, 1.5)
	end
	if isSeparated() then
		rate *= SEPARATED_RATE
	end
	tension += rate * dt
	local encounters = module("Encounters")
	if encounters then
		encounters:AddPressure(rate * dt * PRESSURE)
	end
	overwhelmed = if fear and fear >= cfg.OverwhelmedAt then overwhelmed + dt else 0
	if overwhelmed > 0 and overwhelmed >= cfg.OverwhelmedTime then
		enter("Relief", "Overwhelmed")
	elseif tension >= cfg.PeakAt then
		enter("Peak", "Tension")
	end
end

local function peak(chased: boolean)
	if eventAt and phaseTime >= eventAt then
		eventAt = nil
		runPeakEvent()
	end
	if not chased and phaseTime >= cfg.MinPeak and not eventAt and (hadMoment or phaseTime >= cfg.MaxPeak) then
		enter("Relief", "Done")
	end
end

local function relief(dt: number, progress: number)
	tension = math.max(RELIEF_TENSION, tension - 100 / FALL_TIME * dt)
	if phaseTime >= cfg.ReliefTime * (1 - (1 - SHORTEST_RELIEF) * progress) then
		enter("Build", "Rested")
	end
end

function Suspense.Tick(_self: any, dt: number)
	if not enabled or #ctx().GetModule("PlayerManager"):GetPlayers() == 0 then
		return
	end
	phaseTime += dt
	playTime += dt
	local progress = Suspense.GetProgress(Suspense)
	local chased = isChased()
	if phase == "Peak" then
		hadMoment = hadMoment or chased
		peak(chased)
	elseif chased then
		enter("Peak", "Chase")
	elseif phase == "Build" then
		build(dt, progress)
	else
		relief(dt, progress)
	end
	tension = math.clamp(tension, 0, 100)
end

function Suspense.GetTension(_self: any): number
	return tension
end

function Suspense.GetPhase(_self: any): string
	return phase
end

function Suspense.SetProgress(_self: any, progress: number?)
	fixedProgress = if progress then math.clamp(progress, 0, 1) else nil
end

-- Something frightening happened. A relief stays a relief, whatever happens in it.
function Suspense.AddTension(_self: any, amount: number)
	if enabled and phase ~= "Relief" then
		tension = math.clamp(tension + amount, 0, 100)
	end
end

function Suspense.SetPhase(_self: any, newPhase: string)
	assert(table.find(PHASES, newPhase), "Phase is Build, Peak or Relief")
	if newPhase == "Build" then
		tension = math.min(tension, cfg.PeakAt / 2)
	end
	enter(newPhase, "Manual")
end

function Suspense.Reset(_self: any)
	tension = 0
	playTime = 0
	fixedProgress = nil
	enter("Build", "Start")
end

-- Off: tension stays as it is, and nothing is held back any more.
function Suspense.SetEnabled(_self: any, value: boolean)
	enabled = value
	hold(value and phase == "Relief")
end

function Suspense.IsEnabled(_self: any): boolean
	return enabled
end

-- Lifecycle -----------------------------------------------------------------------

function Suspense.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	local s: { [string]: any } = moduleContext.Settings
	for name, default in DEFAULTS do
		cfg[name] = s[name] or default
	end
	assert(cfg.MinPeak <= cfg.MaxPeak, "Suspense: MinPeak must not exceed MaxPeak")
	enabled = s.Enabled ~= false
	holding = false
	rng = Rng.new(s.Seed)

	local stimuli = table.clone(STIMULI)
	local changed: { [string]: number } = s.Stimuli or {}
	for name, amount in changed do
		stimuli[name] = amount
	end
	local trove, events = moduleContext.Trove, moduleContext.Events
	for name, amount in stimuli do
		trove:Add(events:Subscribe(name, function(target: any)
			-- Hitting a monster is not frightening, being hit is.
			if name ~= "Combat.Damaged" or moduleContext.GetModule("PlayerManager"):IsActive(target) then
				Suspense.AddTension(Suspense, amount)
			end
		end))
	end
	for _, name in MOMENTS do
		trove:Add(events:Subscribe(name, function()
			hadMoment = true
		end))
	end
	trove:Add(events:Subscribe("Session.Started", function()
		Suspense.Reset(Suspense)
	end))
	trove:Add(events:Subscribe("Session.Ended", function()
		Suspense.Reset(Suspense)
	end))
end

function Suspense.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	local director = module("EventDirector")
	if director then
		director:SetTensionProvider(function()
			return tension
		end)
	end
	local logger = moduleContext.Logger
	for _, item in moduleContext.Settings.PeakEvents or {} :: { PeakEvent } do
		if not director then
			logger:Warn("PeakEvents need the EventDirector module")
			break
		elseif not director:HasEvent(item.Event) then
			logger:Warn("PeakEvents: no module registered the event '%s'", item.Event)
		end
	end
	local atmosphere, audio = module("Atmosphere"), module("Audio")
	for name, wanted in moduleContext.Settings.Phases or {} :: { [string]: Look } do
		if wanted.Preset and not (atmosphere and atmosphere:HasPreset(wanted.Preset)) then
			logger:Warn("Phase '%s': Atmosphere has no preset '%s'", name, wanted.Preset)
		end
		if wanted.Ambient and not (audio and audio:Has(wanted.Ambient)) then
			logger:Warn("Phase '%s': Audio has no sound '%s'", name, wanted.Ambient)
		end
	end
	Suspense.Reset(Suspense)
	if moduleContext.Settings.AutoTick ~= false then
		moduleContext.Trove:Add(task.spawn(function()
			while true do
				Suspense.Tick(Suspense, task.wait(0.5))
			end
		end))
	end
end

function Suspense.Destroy(_self: any)
	context = nil
end

return Suspense
