--!strict
--[[
	Bootstrap (server) of YANG MEMANGGIL
	StartMode decides what this server runs. A lobby server is started by
	LobbyBoot. For a chapter it builds the greybox test map unless the place
	already has one, then boots HorrorKit with this game's profile and modules.
]]

local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local StartMode = require(script.Parent.StartMode)

if StartMode.Get() == "Lobby" then
	require(script.Parent.LobbyBoot).Run()
	return
end

local GameProfile = require(script.Parent.GameProfile)
local LobbyMap = require(script.Parent.LobbyMap)
local TestMap = require(script.Parent.TestMap)

-- The lobby's spawn points must not be used by the chapter.
local lobby = Workspace:FindFirstChild(LobbyMap.Name)
if lobby then
	lobby:Destroy()
end
if not Workspace:FindFirstChild(TestMap.Name) then
	TestMap.Build(Workspace)
end

local HorrorKitServer = ServerScriptService.HorrorKitServer
local ServerBoot = require(HorrorKitServer.Core.ServerBoot)

local result = ServerBoot.Run({
	Profile = GameProfile,
	ModulesContainer = HorrorKitServer.Modules,
	Modules = { require(script.Parent.Modules.Chapter1) :: any, require(script.Parent.Modules.Village) :: any },
})

if not result.Report.Success then
	warn("[YangMemanggil] Server started with problems:\n  " .. table.concat(result.Report.Errors, "\n  "))
end
