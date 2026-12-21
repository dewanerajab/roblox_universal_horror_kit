--!strict
--[[
	Bootstrap (client)
	The only client LocalScript in HorrorKit.
]]

-- Wait for the initial replication snapshot so ReplicatedStorage.HorrorKit
-- exists before any framework module is required.
if not game:IsLoaded() then
	game.Loaded:Wait()
end

local ClientBoot = require(script.Parent.ClientBoot)

local result = ClientBoot.Run({
	ControllersContainer = script.Parent:FindFirstChild("Controllers"),
})

if not result.Success then
	warn("[HorrorKit] Client started with problems: " .. tostring(result.Error))
end
