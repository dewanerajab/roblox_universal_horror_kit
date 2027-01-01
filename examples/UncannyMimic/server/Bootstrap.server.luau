--!strict
--[[
	Every few seconds each player meets a double: twice one that only they see,
	then an impostor that attacks. It looks like a teammate who is far away and
	out of sight, or like the player themselves when there is none. The Output
	window says what is wrong with it.
]]

local Players = game:GetService("Players")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local GameProfile = require(script.Parent.GameProfile)
local Map = require(script.Parent.Map)

local PAUSE = 6 -- seconds between tries

Map.Build(Workspace)

local HorrorKitServer = ServerScriptService.HorrorKitServer
local result = require(HorrorKitServer.Core.ServerBoot).Run({
	Profile = GameProfile,
	ModulesContainer = HorrorKitServer.Modules,
})
if not result.Report.Success then
	warn("[UncannyMimicDemo] Started with problems:\n  " .. table.concat(result.Report.Errors, "\n  "))
	return
end

local mimic = result.Kernel:GetModule("Mimic")
for _, name in { "Mimic.Shown", "Mimic.Exposed", "Mimic.Ended" } do
	result.Kernel.Events:Subscribe(name, function(...)
		print("[Demo]", name, ...)
	end)
end

local function meet(player: Player, attack: boolean): boolean
	local options = { Behavior = if attack then "Attack" else "Interact", Line = "Kamu dari mana saja?" }
	for _, other in Players:GetPlayers() do
		if other ~= player then
			local ok, _, quirks = mimic:ShowDouble(player, other, options)
			if ok then
				print("[Demo] quirks:", quirks)
				return true
			end
		end
	end
	local ok, reason, quirks = mimic:ShowDouble(player, player, {
		Behavior = options.Behavior,
		Line = options.Line,
		Dress = function() end, -- no real one to keep away from
	})
	print("[Demo]", if ok then "quirks:" else "no double:", if ok then quirks else reason)
	return ok
end

local met: { [Player]: number } = {}
Players.PlayerRemoving:Connect(function(player)
	met[player] = nil
end)
while true do
	task.wait(PAUSE)
	for _, player in Players:GetPlayers() do
		if not mimic:IsActive(player) then
			local count = (met[player] or 0) + 1
			if meet(player, count % 3 == 0) then
				met[player] = count
			end
		end
	end
end
