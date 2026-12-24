--!strict
-- Interactive Fog demo: the server starts the fog for everyone.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Fog = require(ReplicatedStorage.HorrorKit.Systems.InteractiveFog)

local ok, message = Fog:Start({ Preset = "Graveyard" })
if not ok then
	warn("[FogDemo] " .. tostring(message))
end
