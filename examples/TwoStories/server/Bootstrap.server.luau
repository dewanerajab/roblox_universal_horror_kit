--!strict
-- Builds the example cabin and boots HorrorKit with the example profile.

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
	warn("[TwoStoriesDemo] Started with problems:\n  " .. table.concat(result.Report.Errors, "\n  "))
	return
end
local events = result.Kernel.Events

-- So that the Output window shows what the modules do. Players do not see this.
for _, name in
	{
		"Suspense.PhaseChanged",
		"Perception.Assigned",
		"Narrative.ClueFound",
		"Narrative.Conflict",
		"Narrative.Collected",
		"Narrative.Concluded",
	}
do
	events:Subscribe(name, function(...)
		print("[Demo]", name, ...)
	end)
end

-- With everything read, the players say what happened here.
events:Subscribe("Narrative.Collected", function(name: string)
	if name == "Everything" then
		task.delay(8, function()
			result.Kernel:GetModule("Narrative"):OpenChoice()
		end)
	end
end)
