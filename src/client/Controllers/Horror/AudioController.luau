--!strict
--[[
	AudioController (client)
	Plays sounds the server sends to this player only (Audio:PlayFor on the
	server -> Audio.Play(key, definition)). Sounds play locally in SoundService
	and are destroyed when they end. Also published on the client EventManager
	as Audio.Play(key, definition).

	Audio.Hush(seconds, level) fades the server's ambience down on this client
	only, and back up after that many seconds. A newer hush replaces an older one.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local CoreTypes = require(ReplicatedStorage.HorrorKit.Types.CoreTypes)

local FADE_OUT, FADE_IN = 1.5, 5

local AudioController = {
	Name = "AudioController",
	Dependencies = { "RemoteClient" },
}

-- level: share of each ambience's own volume.
local function fadeAmbience(level: number, seconds: number)
	for _, sound in SoundService:GetChildren() do
		local volume = sound:GetAttribute("HK_AmbientVolume")
		if type(volume) == "number" then
			TweenService:Create(sound, TweenInfo.new(seconds), { Volume = volume * level }):Play()
		end
	end
end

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
		local shape = definition.Equalizer
		if type(shape) == "table" then
			local equalizer = Instance.new("EqualizerSoundEffect")
			equalizer.LowGain = if type(shape.Low) == "number" then shape.Low else 0
			equalizer.MidGain = if type(shape.Mid) == "number" then shape.Mid else 0
			equalizer.HighGain = if type(shape.High) == "number" then shape.High else 0
			equalizer.Parent = sound
		end
		sound.Parent = SoundService
		sound.Ended:Once(function()
			sound:Destroy()
		end)
		sound:Play()
		context.Events:Publish("Audio.Play", key, definition)
	end))
	local hushId = 0
	context.Trove:Add(remotes:On("Audio.Hush", function(seconds: any, level: any)
		if type(seconds) ~= "number" or type(level) ~= "number" then
			return
		end
		hushId += 1
		local id = hushId
		fadeAmbience(level, FADE_OUT)
		task.delay(seconds, function()
			if hushId == id then
				fadeAmbience(1, FADE_IN)
			end
		end)
	end))
end

return AudioController
