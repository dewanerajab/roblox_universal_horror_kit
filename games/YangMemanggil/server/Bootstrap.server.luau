--!strict
--[[
	Bootstrap (server) of YANG MEMANGGIL
	Builds the greybox test map unless the place already has one, then boots
	HorrorKit with this game's profile and modules.
]]

local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local GameProfile = require(script.Parent.GameProfile)
local TestMap = require(script.Parent.TestMap)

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
