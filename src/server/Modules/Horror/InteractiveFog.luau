--!strict
--[[
	InteractiveFog (server, opt-in: Modules = { InteractiveFog = true })
	Connects the Interactive Fog system (shared/Systems/InteractiveFog) to the
	HorrorKit lifecycle. The server only publishes settings; all fog is drawn
	by the clients.

		ModuleSettings = {
			InteractiveFog = { Preset = "Graveyard", FogRadius = 18 },
		}

	Settings: Preset plus any field of FogConfig (README.md of the system).
	API: SetMode, SetDensity, SetRadius, SetEnabled, ApplyPreset, Configure,
	Reset. The settings apply to every player.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Fog = require(HorrorKit.Systems.InteractiveFog)

local InteractiveFog = {
	Name = "InteractiveFog",
}

function InteractiveFog.Start(_self: any, context: CoreTypes.ModuleContext)
	local ok, message = Fog:Start(context.Settings)
	if not ok then
		error("Invalid InteractiveFog settings: " .. tostring(message))
	end
end

function InteractiveFog.Stop(_self: any)
	Fog:Stop()
end

function InteractiveFog.SetMode(_self: any, mode: string): (boolean, string?)
	return Fog:SetMode(mode)
end

function InteractiveFog.SetDensity(_self: any, value: number): (boolean, string?)
	return Fog:SetDensity(value)
end

function InteractiveFog.SetRadius(_self: any, value: number): (boolean, string?)
	return Fog:SetRadius(value)
end

function InteractiveFog.SetEnabled(_self: any, enabled: boolean): (boolean, string?)
	return Fog:SetEnabled(enabled)
end

function InteractiveFog.ApplyPreset(_self: any, name: string): (boolean, string?)
	return Fog:ApplyPreset(name)
end

function InteractiveFog.Configure(_self: any, options: { [string]: any }): (boolean, string?)
	return Fog:Configure(options)
end

function InteractiveFog.Reset(_self: any)
	Fog:Reset()
end

return InteractiveFog
