--!strict
--[[
	SpectatorController (client)
	Moves the local camera between the players the server says this player
	may watch (Spectator.Update). Only the camera changes; nothing is sent
	back to the server.

		controller:Next() / controller:Previous()   cycle targets
		controller:GetTarget()                       current target or nil
	Client event: Spectator.TargetChanged(player?)
	When spectating ends, the camera returns to the local character.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

local CoreTypes = require(ReplicatedStorage.HorrorKit.Types.CoreTypes)

local context: CoreTypes.ModuleContext? = nil
local spectating = false
local targets: { Player } = {}
local index = 0

local SpectatorController = {
	Name = "SpectatorController",
	Dependencies = { "RemoteClient" },
}

local function humanoidOf(player: Player?): Humanoid?
	local character = player and player.Character
	return if character then character:FindFirstChildOfClass("Humanoid") else nil
end

local function focus(player: Player?)
	local camera = workspace.CurrentCamera
	local subject = humanoidOf(player) or humanoidOf(Players.LocalPlayer)
	if camera and subject then
		camera.CameraSubject = subject
	end
	if context then
		context.Events:Publish("Spectator.TargetChanged", player)
	end
end

function SpectatorController.GetTarget(_self: any): Player?
	return if spectating then targets[index] else nil
end

local function step(delta: number)
	if not spectating or #targets == 0 then
		return
	end
	index = (index - 1 + delta) % #targets + 1
	focus(targets[index])
end

function SpectatorController.Next(_self: any)
	step(1)
end

function SpectatorController.Previous(_self: any)
	step(-1)
end

local function onUpdate(update: any)
	if type(update) ~= "table" then
		return
	end
	local current = SpectatorController.GetTarget(SpectatorController)
	spectating = update.Spectating == true
	targets = {}
	for _, player in (if type(update.Targets) == "table" then update.Targets else {}) :: { any } do
		if typeof(player) == "Instance" and player:IsA("Player") then
			table.insert(targets, player)
		end
	end
	if not spectating then
		index = 0
		focus(nil)
		return
	end
	-- Keep watching the same player when still allowed, otherwise the first one.
	index = (current and table.find(targets, current)) or (if #targets > 0 then 1 else 0)
	focus(targets[index])
end

function SpectatorController.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	spectating = false
	targets = {}
	index = 0
	local remotes = moduleContext.GetModule("RemoteClient")
	if remotes:Has("Spectator.Update") then
		moduleContext.Trove:Add(remotes:On("Spectator.Update", onUpdate))
	end
end

function SpectatorController.Destroy(_self: any)
	context = nil
end

return SpectatorController
