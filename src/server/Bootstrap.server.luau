--!strict
--[[
	Bootstrap (server)
	The only server Script in HorrorKit. Everything else is a ModuleScript.
]]

local ServerBoot = require(script.Parent.Core.ServerBoot)
local ActiveProfile = require(script.Parent.Profiles.ActiveProfile)

local result = ServerBoot.Run({
	Profile = ActiveProfile,
	ModulesContainer = script.Parent:FindFirstChild("Modules"),
})

if not result.Report.Success then
	warn("[HorrorKit] Server started with problems:\n  " .. table.concat(result.Report.Errors, "\n  "))
end
