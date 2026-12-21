--!strict
--[[
	RemoteClient (client, built-in controller, enabled by default)
	Client side of RemoteManager. Controllers use it instead of touching
	RemoteEvents directly (Dependencies = { "RemoteClient" }):

		local remotes = context.GetModule("RemoteClient")
		remotes:Fire("Interaction.Request", door)
		context.Trove:Add(remotes:On("Interaction.Result", function(instance, ok, reason) end))
		local ok, result = remotes:Invoke("Shop.GetPrices")

	Everything sent from here is re-validated by the server. The client is
	never trusted; this module only makes the calls convenient and safe
	(unknown remote names error early, Invoke never throws).
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local Constants = require(HorrorKit.Constants.Constants)
local CoreTypes = require(HorrorKit.Types.CoreTypes)

local folder: Instance? = nil

local RemoteClient = {
	Name = "RemoteClient",
	EnabledByDefault = true,
}

local function getRemote(name: string): Instance
	local remotes = folder
	assert(remotes, "RemoteClient is not running")
	local remote = remotes:FindFirstChild(name)
	if not remote then
		error("Remote '" .. tostring(name) .. "' is not declared by the server", 3)
	end
	return remote
end

function RemoteClient.Init(_self: any, context: CoreTypes.ModuleContext)
	-- ClientBoot starts after the server reports ready, and the server creates
	-- the remotes folder during its Init, so a short wait is enough.
	folder = ReplicatedStorage:WaitForChild(Constants.Runtime.RemotesFolderName, 10)
	if not folder then
		error("Remotes folder not found; is RemoteManager disabled on the server?")
	end
	context.Logger:Debug("RemoteClient ready with %d remotes", #(folder :: Instance):GetChildren())
end

function RemoteClient.Destroy(_self: any)
	folder = nil
end

function RemoteClient.Has(_self: any, name: string): boolean
	return folder ~= nil and (folder :: Instance):FindFirstChild(name) ~= nil
end

function RemoteClient.Fire(_self: any, name: string, ...: any)
	local remote = getRemote(name)
	assert(remote:IsA("RemoteEvent"), "Remote '" .. name .. "' is not a RemoteEvent");
	(remote :: RemoteEvent):FireServer(...)
end

-- Listens to server -> client events. Returns the connection (add it to your Trove).
function RemoteClient.On(_self: any, name: string, handler: (...any) -> ()): RBXScriptConnection
	local remote = getRemote(name)
	assert(remote:IsA("RemoteEvent"), "Remote '" .. name .. "' is not a RemoteEvent")
	return (remote :: RemoteEvent).OnClientEvent:Connect(handler)
end

-- Invokes a server function. Returns (true, ...results) or (false, errorMessage).
function RemoteClient.Invoke(_self: any, name: string, ...: any): (boolean, ...any)
	local remote = getRemote(name)
	assert(remote:IsA("RemoteFunction"), "Remote '" .. name .. "' is not a RemoteFunction")
	return pcall((remote :: RemoteFunction).InvokeServer, remote :: RemoteFunction, ...)
end

return RemoteClient
