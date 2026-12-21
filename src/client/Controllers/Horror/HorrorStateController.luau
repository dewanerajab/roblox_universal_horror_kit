--!strict
--[[
	HorrorStateController (client)
	Receives this player's own meter values from the server (Fear.Update,
	Sanity.Update, and the Phase 4 survival meters Stamina.Update and
	Flashlight.Update) and stores them in the client StateManager, so UI and
	effects can bind to them without touching remotes:

		context.State:OnChanged("Fear.Value", function(value) ... end)
		context.State:Get("Sanity.Level") --> "Shaken"

	The values are display-only copies; the server stays authoritative.
	Remotes that the server did not declare (module disabled) are skipped.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CoreTypes = require(ReplicatedStorage.HorrorKit.Types.CoreTypes)

local METERS = { "Fear", "Sanity", "Stamina", "Flashlight" }

local HorrorStateController = {
	Name = "HorrorStateController",
	Dependencies = { "RemoteClient" },
}

function HorrorStateController.Init(_self: any, context: CoreTypes.ModuleContext)
	local remotes = context.GetModule("RemoteClient")
	for _, meter in METERS do
		local remoteName = meter .. ".Update"
		if remotes:Has(remoteName) then
			context.Trove:Add(remotes:On(remoteName, function(value: any, level: any)
				if type(value) == "number" then
					context.State:Set(meter .. ".Value", value)
				end
				if type(level) == "string" then
					context.State:Set(meter .. ".Level", level)
				end
			end))
		end
	end
end

return HorrorStateController
