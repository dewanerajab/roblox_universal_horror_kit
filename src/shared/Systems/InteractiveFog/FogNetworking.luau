--!strict
--[[
	FogNetworking
	Everything that crosses the server/client border, and it is very little:
	the current settings, stored as one JSON attribute on an object in
	ReplicatedStorage. It replicates only when settings change, late joiners
	receive it automatically, and there are no RemoteEvents.

	Character movement is not sent: Roblox replicates it already (see
	FogCharacters). KeepCharactersLoaded optionally tells StreamingEnabled to
	keep player characters on every client.
]]

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local FogConfig = require(script.Parent.FogConfig)

export type State = {
	Running: boolean,
	Resets: number, -- increases when the server calls Reset
	Config: FogConfig.Config,
}

local FogNetworking = {}
FogNetworking.STATE_NAME = "HorrorKitFogState"
FogNetworking.STATE_ATTRIBUTE = "HK_FogState"

-- Server: publishes the settings to every client.
function FogNetworking.Publish(state: State)
	local holder = ReplicatedStorage:FindFirstChild(FogNetworking.STATE_NAME)
	if not holder then
		local created = Instance.new("Configuration")
		created.Name = FogNetworking.STATE_NAME
		created:SetAttribute(FogNetworking.STATE_ATTRIBUTE, HttpService:JSONEncode(state))
		created.Parent = ReplicatedStorage
		return
	end
	holder:SetAttribute(FogNetworking.STATE_ATTRIBUTE, HttpService:JSONEncode(state))
end

local function decode(holder: Instance): State?
	local text = holder:GetAttribute(FogNetworking.STATE_ATTRIBUTE)
	if type(text) ~= "string" then
		return nil
	end
	local ok, value = pcall(function(): any
		return HttpService:JSONDecode(text)
	end)
	if not ok or type(value) ~= "table" or type(value.Config) ~= "table" then
		return nil
	end
	local config = FogConfig.Merge(FogConfig.Defaults, value.Config)
	if not config then
		return nil
	end
	return {
		Running = value.Running == true,
		Resets = if type(value.Resets) == "number" then value.Resets else 0,
		Config = config,
	}
end

-- Client: calls the callback now (if the server published settings) and on every change.
function FogNetworking.Observe(callback: (state: State) -> ()): () -> ()
	local connections: { RBXScriptConnection } = {}
	local attached: Instance? = nil

	local function attach(holder: Instance)
		if attached or holder.Name ~= FogNetworking.STATE_NAME then
			return
		end
		attached = holder
		local function update()
			local state = decode(holder)
			if state then
				callback(state)
			end
		end
		table.insert(connections, holder:GetAttributeChangedSignal(FogNetworking.STATE_ATTRIBUTE):Connect(update))
		update()
	end

	table.insert(connections, ReplicatedStorage.ChildAdded:Connect(attach))
	local existing = ReplicatedStorage:FindFirstChild(FogNetworking.STATE_NAME)
	if existing then
		attach(existing)
	end
	return function()
		for _, connection in connections do
			connection:Disconnect()
		end
		table.clear(connections)
	end
end

--[[
	Server: makes current and future characters persistent for streaming, so a
	distant player is never streamed out on other clients. Returns a function
	that restores the previous mode.
]]
function FogNetworking.KeepCharactersLoaded(): () -> ()
	local connections: { [Player]: RBXScriptConnection } = {}
	local previous: { [Model]: Enum.ModelStreamingMode } = {}

	local function onCharacter(character: Model)
		for model in previous do
			if model.Parent == nil then
				previous[model] = nil
			end
		end
		previous[character] = character.ModelStreamingMode
		character.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
	end
	local function onPlayer(player: Player)
		connections[player] = player.CharacterAdded:Connect(onCharacter)
		if player.Character then
			onCharacter(player.Character)
		end
	end
	local added = Players.PlayerAdded:Connect(onPlayer)
	local removing = Players.PlayerRemoving:Connect(function(player: Player)
		if connections[player] then
			connections[player]:Disconnect()
			connections[player] = nil
		end
	end)
	for _, player in Players:GetPlayers() do
		if not connections[player] then
			onPlayer(player)
		end
	end
	return function()
		added:Disconnect()
		removing:Disconnect()
		for _, connection in connections do
			connection:Disconnect()
		end
		table.clear(connections)
		for model, mode in previous do
			model.ModelStreamingMode = mode
		end
		table.clear(previous)
	end
end

return table.freeze(FogNetworking)
