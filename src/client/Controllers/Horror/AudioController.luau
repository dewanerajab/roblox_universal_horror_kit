--!strict
--[[
	AudioController (client)
	Plays sounds the server sends to this player only (Audio:PlayFor on the
	server -> Audio.Play(key, definition)). Sounds play locally in SoundService
	and are destroyed when they end. Also published on the client EventManager
	as Audio.Play(key, definition).
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")

local CoreTypes = require(ReplicatedStorage.HorrorKit.Types.CoreTypes)

local AudioController = {
	Name = "AudioController",
	Dependencies = { "RemoteClient" },
}

function AudioController.Init(_self: any, context: CoreTypes.ModuleContext)
	local remotes = context.GetModule("RemoteClient")
	if not remotes:Has("Audio.Play") then
		return
	end
	context.Trove:Add(remotes:On("Audio.Play", function(key: any, definition: any)
		if type(key) ~= "string" or type(definition) ~= "table" or type(definition.SoundId) ~= "string" then
			return
		end
		local sound = Instance.new("Sound")
		sound.Name = "HK_" .. key
		sound.SoundId = definition.SoundId
		sound.Volume = if type(definition.Volume) == "number" then definition.Volume else 0.5
		sound.PlaybackSpeed = if type(definition.PlaybackSpeed) == "number" then definition.PlaybackSpeed else 1
		sound.Parent = SoundService
		sound.Ended:Once(function()
			sound:Destroy()
		end)
		sound:Play()
		context.Events:Publish("Audio.Play", key, definition)
	end))
end

return AudioController
