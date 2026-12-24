--!strict
--[[
	InteractiveFogController (client)
	Draws the Interactive Fog with the settings the server publishes. Does
	nothing until the server starts the fog.

	For changes on this client only (for example a graphics menu):
		local Fog = require(ReplicatedStorage.HorrorKit.Systems.InteractiveFog)
		Fog:SetDensity(0.3)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Fog = require(HorrorKit.Systems.InteractiveFog)

local InteractiveFogController = {
	Name = "InteractiveFogController",
	EnabledByDefault = true,
}

function InteractiveFogController.Start(_self: any, context: CoreTypes.ModuleContext)
	-- The headless tests run client controllers inside the server's DataModel.
	if RunService:IsClient() then
		context.Trove:Add(Fog:FollowServer())
	end
end

function InteractiveFogController.Stop(_self: any)
	if RunService:IsClient() then
		Fog:Stop()
	end
end

return InteractiveFogController
