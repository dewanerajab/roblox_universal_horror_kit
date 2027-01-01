--!strict
-- Builds the example rooms and boots HorrorKit with the example profile.

local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local GameProfile = require(script.Parent.GameProfile)
local Map = require(script.Parent.Map)

Map.Build(Workspace)

local HorrorKitServer = ServerScriptService.HorrorKitServer
local result = require(HorrorKitServer.Core.ServerBoot).Run({
	Profile = GameProfile,
	ModulesContainer = HorrorKitServer.Modules,
})
if not result.Report.Success then
	warn("[EnvironmentalMemoryDemo] Started with problems:\n  " .. table.concat(result.Report.Errors, "\n  "))
	return
end

-- So that the Output window shows what the module does.
for _, name in { "Memory.Visited", "Memory.Returned", "Memory.Changed", "Perception.Assigned" } do
	result.Kernel.Events:Subscribe(name, function(...)
		print("[Demo]", name, ...)
	end)
end
