--!strict
--[[
	InteractiveFog
	Fog around every player that reacts to their bodies. Public API:

		local Fog = require(ReplicatedStorage.HorrorKit.Systems.InteractiveFog)
		Fog:Start({ Preset = "Graveyard" })
		Fog:SetMode("FullBody")
		Fog:SetDensity(0.8)

	The same API works on both sides:
	  Server  settings apply to every client, including players who join later
	  Client  settings apply to this client only, until the server changes them

	Setters return true, or false and a message when the value is not valid.
	Every client draws the fog of every player it can see (FogController).
]]

local RunService = game:GetService("RunService")

local FogConfig = require(script.FogConfig)
local FogController = require(script.FogController)
local FogNetworking = require(script.FogNetworking)
local FogPresets = require(script.FogPresets)

export type Config = FogConfig.Config
export type Stats = FogController.Stats

local InteractiveFog = {}
InteractiveFog.Mode = FogConfig.Mode

local isServer = RunService:IsServer()
local running = false
local resets = 0
local config: FogConfig.Config = FogConfig.Defaults
local startConfig: FogConfig.Config = FogConfig.Defaults
local controller: FogController.Controller? = nil
local stopKeeping: (() -> ())? = nil
local observing: (() -> ())? = nil

-- Makes the world match `running` and `config`.
local function apply()
	if isServer then
		local keep = running and config.KeepCharactersLoaded
		if keep and not stopKeeping then
			stopKeeping = FogNetworking.KeepCharactersLoaded()
		elseif not keep and stopKeeping then
			stopKeeping()
			stopKeeping = nil
		end
		FogNetworking.Publish({ Running = running, Resets = resets, Config = config })
		return
	end
	if running then
		if controller then
			controller:Configure(config)
		else
			controller = FogController.new(config)
		end
	elseif controller then
		controller:Destroy()
		controller = nil
	end
end

-- { Preset = name?, ...config fields } on top of `base`.
local function resolve(base: FogConfig.Config, options: { [string]: any }?): (FogConfig.Config?, string?)
	local overrides = table.clone(options or {})
	local presetName = overrides.Preset
	overrides.Preset = nil
	if presetName ~= nil then
		local preset = FogPresets[presetName]
		if not preset then
			return nil, "unknown preset '" .. tostring(presetName) .. "'"
		end
		local merged, message = FogConfig.Merge(base, preset :: any)
		if not merged then
			return nil, message
		end
		base = merged
	end
	return FogConfig.Merge(base, overrides)
end

local function change(options: { [string]: any }): (boolean, string?)
	local merged, message = resolve(config, options)
	if not merged then
		return false, message
	end
	config = merged
	if running then
		apply()
	end
	return true, nil
end

--[[
	Starts the fog. Options: any field of FogConfig plus Preset; everything left
	out uses the defaults. Calling it while running applies the new options.
	Without options, settings made before Start are kept.
]]
function InteractiveFog.Start(_self: any, options: { [string]: any }?): (boolean, string?)
	if options then
		local merged, message = resolve(FogConfig.Defaults, options)
		if not merged then
			return false, message
		end
		config = merged
		startConfig = merged
	elseif not running then
		startConfig = config
	end
	running = true
	apply()
	return true, nil
end

-- Removes all fog and stops all work. Settings are kept for the next Start.
function InteractiveFog.Stop(_self: any)
	if running then
		running = false
		apply()
	end
end

-- "Ground" or "FullBody".
function InteractiveFog.SetMode(_self: any, mode: string): (boolean, string?)
	return change({ FogMode = mode })
end

-- 0 (invisible) to 1 (thickest).
function InteractiveFog.SetDensity(_self: any, value: number): (boolean, string?)
	return change({ Density = value })
end

-- Studs around each character, 4 to 40.
function InteractiveFog.SetRadius(_self: any, value: number): (boolean, string?)
	return change({ FogRadius = value })
end

-- Fades the fog in or out. Unlike Stop, the emitter pool stays ready.
function InteractiveFog.SetEnabled(_self: any, enabled: boolean): (boolean, string?)
	return change({ Enabled = enabled })
end

function InteractiveFog.ApplyPreset(_self: any, name: string): (boolean, string?)
	if type(name) ~= "string" then
		return false, "preset name must be a string"
	end
	return change({ Preset = name })
end

-- Any other fields of FogConfig at once.
function InteractiveFog.Configure(_self: any, options: { [string]: any }): (boolean, string?)
	return change(options)
end

-- Returns to the settings given to Start and calms all disturbed fog.
function InteractiveFog.Reset(_self: any)
	config = startConfig
	resets += 1
	if running then
		apply()
		if controller then
			controller:Reset()
		end
	end
end

function InteractiveFog.IsRunning(_self: any): boolean
	return running
end

function InteractiveFog.GetConfig(_self: any): FogConfig.Config
	return config
end

function InteractiveFog.GetPresetNames(_self: any): { string }
	local names: { string } = {}
	for name in FogPresets do
		table.insert(names, name)
	end
	table.sort(names)
	return names
end

-- Client only: numbers for debugging and performance checks. nil when not running.
function InteractiveFog.GetStats(_self: any): FogController.Stats?
	return if controller then controller:GetStats() else nil
end

--[[
	Client only: follow the settings the server publishes. The HorrorKit client
	calls this by itself (InteractiveFogController); call it yourself only when
	you use this folder without the rest of HorrorKit. Returns a stop function.
]]
function InteractiveFog.FollowServer(_self: any): () -> ()
	assert(not isServer, "FollowServer is for clients")
	if observing then
		return observing
	end
	local seenResets: number? = nil
	local disconnect = FogNetworking.Observe(function(state)
		config = state.Config
		startConfig = state.Config
		running = state.Running
		apply()
		if controller and seenResets and seenResets ~= state.Resets then
			controller:Reset()
		end
		seenResets = state.Resets
	end)
	local function stop()
		disconnect()
		observing = nil
	end
	observing = stop
	return stop
end

return table.freeze(InteractiveFog)
