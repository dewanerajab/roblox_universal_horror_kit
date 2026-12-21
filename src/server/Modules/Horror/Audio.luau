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

	Unknown keys return false and log a warning. Sound instances created by
	the server are cleaned up when they finish (non-looped) or on shutdown.
	Events: Audio.Played(key, mode)
	Remote to the client: Audio.Play(key, sound)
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
	RollOffMaxDistance: number?,
}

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
				RollOffMaxDistance = Schema.Number({ Optional = true, Min = 1, Max = 10000 }),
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

local function makeSound(key: string, definition: SoundDefinition, parent: Instance): Sound
	local sound = Instance.new("Sound")
	sound.Name = "HK_" .. key
	sound.SoundId = definition.SoundId
	sound.Volume = definition.Volume or 0.5
	sound.PlaybackSpeed = definition.PlaybackSpeed or 1
	sound.Looped = definition.Looped == true
	if definition.RollOffMaxDistance then
		sound.RollOffMaxDistance = definition.RollOffMaxDistance
	end
	sound.Parent = parent
	if not sound.Looped then
		sound.Ended:Once(function()
			sound:Destroy()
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
		parent = anchor
	else
		parent = target :: Instance
	end
	local sound = makeSound(key, definition, parent)
	sound:Play()
	ctx().Events:Publish("Audio.Played", key, "At")
	return sound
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
	sound:Play()
	ambient = sound
	ambientKey = key
	ctx().Events:Publish("Audio.Played", key, "Ambient")
	return true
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
end

function Audio.Destroy(_self: any)
	ambient = nil
	ambientKey = nil
	context = nil
end

return Audio
