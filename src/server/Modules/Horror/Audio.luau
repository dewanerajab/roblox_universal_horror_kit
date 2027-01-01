--!strict
--[[
	Audio (server, opt-in: Modules = { Audio = true })
	Horror audio driven by the server from a sound library in the profile:

		ModuleSettings = {
			Audio = {
				Sounds = {
					Heartbeat = { SoundId = "rbxassetid://1", Volume = 0.6, Looped = true },
					Scream = { SoundId = "rbxassetid://2", Volume = 1, RollOffMaxDistance = 80 },
				},
			},
		}

	Three ways to play:
		audio:PlayAt(key, instanceOrPosition)  3D sound in the world, heard by everyone nearby
		audio:PlayFor(player, key)             only this player hears it (AudioController plays it)
		audio:PlayGlobal(key)                  everyone hears it (server Sound in SoundService)
		audio:SetAmbient(key | nil)            one global looping ambience; nil stops it
		audio:Hush(player, seconds, level?)    that ambience goes quiet for one player, then returns

	RollOffMinDistance, RollOffMaxDistance and RollOffMode (an Enum.RollOffMode
	name) shape 3D sounds. With Roblox's default mode a sound never becomes
	fully silent; use "InverseTapered" to make it end at RollOffMaxDistance.

	Equalizer = { Low, Mid, High } (dB, -80 to 10) shapes a sound. Phone speakers
	play almost nothing below 500 Hz: for a sound that has to be noticed there,
	cut Low and raise Mid and High instead of the volume alone.

	audio:Release(sound) ends a sound from PlayAt or PlayGlobal early.

	Unknown keys return false and log a warning. Sound instances created by
	the server are cleaned up shortly after they finish (non-looped), so that
	clients hear them to the end, or on shutdown.
	Events: Audio.Played(key, mode)
	Remotes to the client: Audio.Play(key, sound), Audio.Hush(seconds, level)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)

type SoundDefinition = {
	SoundId: string,
	Volume: number?,
	PlaybackSpeed: number?,
	Looped: boolean?,
	RollOffMinDistance: number?,
	RollOffMaxDistance: number?,
	RollOffMode: string?,
	Equalizer: { Low: number?, Mid: number?, High: number? }?,
}

-- Seconds a finished sound stays. Clients start it later than the server does, and
-- a knock of half a second was gone before they had heard it.
local LINGER = 2

local context: CoreTypes.ModuleContext? = nil
local sounds: { [string]: SoundDefinition } = {}
local ambient: Sound? = nil
local ambientKey: string? = nil

local Audio = {
	Name = "Audio",
	Dependencies = { "RemoteManager" },
	SettingsSchema = Schema.Record({
		Sounds = Schema.Map(
			Schema.String({ MinLength = 1, MaxLength = 64 }),
			Schema.Record({
				SoundId = Schema.String({ Pattern = "^rbxassetid://%d+$" }),
				Volume = Schema.Number({ Optional = true, Min = 0, Max = 10 }),
				PlaybackSpeed = Schema.Number({ Optional = true, Min = 0.1, Max = 10 }),
				Looped = Schema.Boolean({ Optional = true }),
				RollOffMinDistance = Schema.Number({ Optional = true, Min = 0, Max = 10000 }),
				RollOffMaxDistance = Schema.Number({ Optional = true, Min = 1, Max = 10000 }),
				RollOffMode = Schema.Enum(
					{ "Inverse", "InverseTapered", "Linear", "LinearSquare" },
					{ Optional = true }
				),
				Equalizer = Schema.Record({
					Low = Schema.Number({ Optional = true, Min = -80, Max = 10 }),
					Mid = Schema.Number({ Optional = true, Min = -80, Max = 10 }),
					High = Schema.Number({ Optional = true, Min = -80, Max = 10 }),
				}, { Optional = true }),
			}),
			{ Optional = true }
		),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

local function lookup(key: string): SoundDefinition?
	local definition = sounds[key]
	if not definition and context then
		ctx().Logger:Warn("Unknown sound '%s'", tostring(key))
	end
	return definition
end

-- owned: released together with the sound when it ends (PlayAt's anchor part).
local function makeSound(key: string, definition: SoundDefinition, parent: Instance, owned: Instance?): Sound
	local sound = Instance.new("Sound")
	sound.Name = "HK_" .. key
	sound.SoundId = definition.SoundId
	sound.Volume = definition.Volume or 0.5
	sound.PlaybackSpeed = definition.PlaybackSpeed or 1
	sound.Looped = definition.Looped == true
	if definition.RollOffMode then
		sound.RollOffMode = (Enum.RollOffMode :: any)[definition.RollOffMode]
	end
	if definition.RollOffMinDistance then
		sound.RollOffMinDistance = definition.RollOffMinDistance
	end
	if definition.RollOffMaxDistance then
		sound.RollOffMaxDistance = definition.RollOffMaxDistance
	end
	local shape = definition.Equalizer
	if shape then
		local equalizer = Instance.new("EqualizerSoundEffect")
		equalizer.LowGain = shape.Low or 0
		equalizer.MidGain = shape.Mid or 0
		equalizer.HighGain = shape.High or 0
		equalizer.Parent = sound
	end
	sound.Parent = parent
	if not sound.Looped then
		local trove = ctx().Trove
		sound.Ended:Once(function()
			task.delay(LINGER, function()
				trove:Remove(sound)
				if owned then
					trove:Remove(owned)
				end
			end)
		end)
	end
	ctx().Trove:Add(sound)
	return sound
end

function Audio.Has(_self: any, key: string): boolean
	return sounds[key] ~= nil
end

-- Plays a 3D sound at a BasePart/Attachment, or at a position (a temporary anchor part).
function Audio.PlayAt(_self: any, key: string, target: Instance | Vector3): Sound?
	local definition = lookup(key)
	if not definition then
		return nil
	end
	local parent: Instance
	local owned: Instance? = nil
	if typeof(target) == "Vector3" then
		local anchor = Instance.new("Part")
		anchor.Name = "HK_SoundAnchor"
		anchor.Anchored = true
		anchor.CanCollide = false
		anchor.Transparency = 1
		anchor.Size = Vector3.new(0.2, 0.2, 0.2)
		anchor.Position = target :: Vector3
		anchor.Parent = workspace
		ctx().Trove:Add(anchor)
		parent, owned = anchor, anchor
	else
		parent = target :: Instance
	end
	local sound = makeSound(key, definition, parent, owned)
	sound:Play()
	ctx().Events:Publish("Audio.Played", key, "At")
	return sound
end

-- Ends a sound at once, also a looped one, and removes the anchor PlayAt made for it.
function Audio.Release(_self: any, sound: Sound)
	local anchor = sound.Parent
	sound:Stop()
	ctx().Trove:Remove(sound)
	if anchor and anchor.Name == "HK_SoundAnchor" then
		ctx().Trove:Remove(anchor)
	end
end

function Audio.PlayFor(_self: any, player: Player, key: string): boolean
	local definition = lookup(key)
	if not definition then
		return false
	end
	ctx().GetModule("RemoteManager"):FireClient("Audio.Play", player, key, definition)
	ctx().Events:Publish("Audio.Played", key, "Player")
	return true
end

function Audio.PlayGlobal(_self: any, key: string): Sound?
	local definition = lookup(key)
	if not definition then
		return nil
	end
	local sound = makeSound(key, definition, SoundService)
	sound:Play()
	ctx().Events:Publish("Audio.Played", key, "Global")
	return sound
end

-- Replaces the global ambience. nil stops it. Returns true on success.
function Audio.SetAmbient(_self: any, key: string?): boolean
	if key == ambientKey then
		return true
	end
	if ambient then
		ambient:Stop()
		ambient:Destroy()
		ambient = nil
		ambientKey = nil
	end
	if key == nil then
		return true
	end
	local definition = lookup(key)
	if not definition then
		return false
	end
	local looped = table.clone(definition)
	looped.Looped = true
	local sound = makeSound(key, looped, SoundService)
	sound:SetAttribute("HK_AmbientVolume", sound.Volume) -- AudioController returns to it after a hush
	sound:Play()
	ambient = sound
	ambientKey = key
	ctx().Events:Publish("Audio.Played", key, "Ambient")
	return true
end

-- Fades the ambience to level (0 to 1 of its volume, default 0) for one player.
function Audio.Hush(_self: any, player: Player, seconds: number, level: number?)
	ctx().GetModule("RemoteManager"):FireClient("Audio.Hush", player, seconds, math.clamp(level or 0, 0, 1))
end

function Audio.GetAmbient(_self: any): string?
	return ambientKey
end

function Audio.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	sounds = moduleContext.Settings.Sounds or {}
	ambient = nil
	ambientKey = nil
	moduleContext.GetModule("RemoteManager"):DeclareEvent("Audio.Play")
	moduleContext.GetModule("RemoteManager"):DeclareEvent("Audio.Hush")
end

function Audio.Destroy(_self: any)
	ambient = nil
	ambientKey = nil
	context = nil
end

return Audio
