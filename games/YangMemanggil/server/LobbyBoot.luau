--!strict
--[[
	LobbyBoot
	Starts a lobby server: the lobby map (built if the place has none), its
	light, and HorrorKit with LobbyProfile. Called by Bootstrap when StartMode
	is "Lobby".
]]

local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local LobbyMap = require(script.Parent.LobbyMap)
local LobbyProfile = require(script.Parent.LobbyProfile)

local LobbyBoot = {}

function LobbyBoot.Run(): any
	if not Workspace:FindFirstChild(LobbyMap.Name) then
		LobbyMap.Build(Workspace)
	end
	LobbyMap.ApplyLight()

	local HorrorKitServer = ServerScriptService.HorrorKitServer
	local result = require(HorrorKitServer.Core.ServerBoot).Run({
		Profile = LobbyProfile,
		ModulesContainer = HorrorKitServer.Modules,
		Modules = { require(script.Parent.Modules.Lobby) :: any },
	})
	if not result.Report.Success then
		warn("[YangMemanggil] Lobby started with problems:\n  " .. table.concat(result.Report.Errors, "\n  "))
	end
	return result
end

return table.freeze(LobbyBoot)
