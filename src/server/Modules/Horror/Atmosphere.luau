--!strict
--[[
	Atmosphere (server, opt-in: Modules = { Atmosphere = true })
	Named lighting/fog presets applied by the server (Lighting changes on the
	server replicate to every client), with optional tweened transitions.

		ModuleSettings = {
			Atmosphere = {
				DefaultPreset = "Dusk",
				Presets = {
					Dusk = { ClockTime = 18.5, Brightness = 1, FogEnd = 400, FogColor = { 40, 30, 50 } },
					Blackout = { ClockTime = 0, Brightness = 0, Ambient = { 5, 5, 10 }, FogEnd = 60 },
				},
			},
		}

	Colours are { R, G, B } with 0-255 values (profiles cannot hold Color3).
	Supported keys: ClockTime, Brightness, ExposureCompensation, FogStart,
	FogEnd, FogColor, Ambient, OutdoorAmbient.

	API:
		atmosphere:SetPreset(name, transitionSeconds?) --> (ok, reason?)
		atmosphere:GetPreset()
	Events: Atmosphere.PresetChanged(name, previous)
]]

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)

local NUMBER_KEYS = { "ClockTime", "Brightness", "ExposureCompensation", "FogStart", "FogEnd" }
local COLOR_KEYS = { "FogColor", "Ambient", "OutdoorAmbient" }

local channel = Schema.Number({ Min = 0, Max = 255 })
local colorSchema = Schema.Array(channel, {
	Optional = true,
	Check = function(value)
		return if #value == 3 then nil else "colour must be { R, G, B }"
	end,
})

local context: CoreTypes.ModuleContext? = nil
local presets: { [string]: { [string]: any } } = {}
local current: string? = nil
local activeTween: Tween? = nil

local Atmosphere = {
	Name = "Atmosphere",
	SettingsSchema = Schema.Record({
		DefaultPreset = Schema.String({ Optional = true }),
		Presets = Schema.Map(
			Schema.String({ MinLength = 1, MaxLength = 64 }),
			Schema.Record({
				ClockTime = Schema.Number({ Optional = true, Min = 0, Max = 24 }),
				Brightness = Schema.Number({ Optional = true, Min = 0, Max = 10 }),
				ExposureCompensation = Schema.Number({ Optional = true, Min = -5, Max = 5 }),
				FogStart = Schema.Number({ Optional = true, Min = 0 }),
				FogEnd = Schema.Number({ Optional = true, Min = 0 }),
				FogColor = colorSchema,
				Ambient = colorSchema,
				OutdoorAmbient = colorSchema,
			}),
			{ Optional = true }
		),
	}),
}

local function goalsFor(preset: { [string]: any }): { [string]: any }
	local goals: { [string]: any } = {}
	for _, key in NUMBER_KEYS do
		if preset[key] ~= nil then
			goals[key] = preset[key]
		end
	end
	for _, key in COLOR_KEYS do
		local rgb = preset[key]
		if rgb ~= nil then
			goals[key] = Color3.fromRGB(rgb[1], rgb[2], rgb[3])
		end
	end
	return goals
end

function Atmosphere.GetPreset(_self: any): string?
	return current
end

function Atmosphere.HasPreset(_self: any, name: string): boolean
	return presets[name] ~= nil
end

function Atmosphere.SetPreset(_self: any, name: string, transition: number?): (boolean, string?)
	assert(context, "Atmosphere is not running")
	local preset = presets[name]
	if not preset then
		return false, "UnknownPreset"
	end
	if activeTween then
		activeTween:Cancel()
		activeTween = nil
	end
	local goals = goalsFor(preset)
	if transition and transition > 0 then
		local tween = TweenService:Create(
			Lighting,
			TweenInfo.new(transition, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut),
			goals
		)
		activeTween = tween
		tween:Play()
	else
		for key, value in goals do
			(Lighting :: any)[key] = value
		end
	end
	local previous = current
	current = name
	context.Events:Publish("Atmosphere.PresetChanged", name, previous)
	return true
end

function Atmosphere.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	presets = moduleContext.Settings.Presets or {}
	current = nil
	activeTween = nil
	local default = moduleContext.Settings.DefaultPreset
	if default and not presets[default] then
		error("DefaultPreset '" .. default .. "' is not defined in Presets")
	end
end

function Atmosphere.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	local default = moduleContext.Settings.DefaultPreset
	if default then
		Atmosphere.SetPreset(Atmosphere, default)
	end
end

function Atmosphere.Destroy(_self: any)
	if activeTween then
		activeTween:Cancel()
	end
	activeTween = nil
	context = nil
end

return Atmosphere
