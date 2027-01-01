--!strict
--[[
	StartMode
	What this server runs: "Lobby" or a chapter ("Chapter1"). The lobby and
	Chapter 1 share one place for now: a public server is a lobby, a private
	server created by the lobby's teleport is the chapter.

	In Studio, servers have no private server id. There the order is:
	the attribute StartIn on ServerScriptService.YangMemanggil (set it to
	"Chapter1" to test the chapter directly), then the teleport data of the
	first player, then "Lobby".
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local WAIT = 10

local StartMode = {}

local function fromTeleport(): string?
	local deadline = os.clock() + WAIT
	while #Players:GetPlayers() == 0 and os.clock() < deadline do
		task.wait(0.1)
	end
	local player = Players:GetPlayers()[1]
	if not player then
		return nil
	end
	local data = player:GetJoinData().TeleportData
	local chapter = if type(data) == "table" then (data :: any).Chapter else nil
	return if type(chapter) == "string" then chapter else nil
end

function StartMode.Get(): string
	if RunService:IsStudio() then
		local forced = script.Parent:GetAttribute("StartIn")
		if type(forced) == "string" and forced ~= "" then
			return forced
		end
		return fromTeleport() or "Lobby"
	end
	-- Reserved servers have an id but no owner; bought private servers have both.
	if game.PrivateServerId ~= "" and game.PrivateServerOwnerId == 0 then
		return "Chapter1"
	end
	return "Lobby"
end

return table.freeze(StartMode)
