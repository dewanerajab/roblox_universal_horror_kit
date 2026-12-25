--!strict
--[[
	FogPresets
	Named looks for Interactive Fog, used by ApplyPreset(name). Each preset sets
	the same look fields, so switching from any preset to any other always gives
	the same result. Performance fields (MaximumActiveEmitters, UpdateInterval,
	DistanceQuality, MobileQuality) and Enabled are never touched by a preset.

	The colours are fairly dark on purpose. In a dark scene a light grey is several
	times brighter than the ground and makes players look like white clumps.
]]

export type Preset = {
	FogMode: string,
	FogRadius: number,
	Density: number,
	ParticleLifetime: number,
	ParticleSpeed: number,
	RecoverySpeed: number,
	InteractionSensitivity: number,
	Color: { number },
	LightInfluence: number,
}

local FogPresets: { [string]: Preset } = {
	-- Thin mist around the ankles that closes quickly.
	GroundMist = {
		FogMode = "Ground",
		FogRadius = 13,
		Density = 0.4,
		ParticleLifetime = 3.5,
		ParticleSpeed = 0.45,
		RecoverySpeed = 0.9,
		InteractionSensitivity = 1.1,
		Color = { 134, 140, 146 },
		LightInfluence = 1,
	},
	-- Cold, knee-deep fog with a long visible trail.
	Graveyard = {
		FogMode = "Ground",
		FogRadius = 14,
		Density = 0.75,
		ParticleLifetime = 4.5,
		ParticleSpeed = 0.3,
		RecoverySpeed = 0.45,
		InteractionSensitivity = 1.2,
		Color = { 110, 118, 126 },
		LightInfluence = 1,
	},
	-- Heavy greenish ground fog that moves slowly.
	Swamp = {
		FogMode = "Ground",
		FogRadius = 14,
		Density = 0.85,
		ParticleLifetime = 5,
		ParticleSpeed = 0.2,
		RecoverySpeed = 0.35,
		InteractionSensitivity = 0.9,
		Color = { 98, 110, 90 },
		LightInfluence = 1,
	},
	-- Light haze around the whole body.
	Haze = {
		FogMode = "FullBody",
		FogRadius = 14,
		Density = 0.4,
		ParticleLifetime = 4,
		ParticleSpeed = 0.4,
		RecoverySpeed = 0.7,
		InteractionSensitivity = 1,
		Color = { 130, 134, 140 },
		LightInfluence = 1,
	},
	-- Thick fog around the whole body.
	DenseFog = {
		FogMode = "FullBody",
		FogRadius = 14,
		Density = 0.85,
		ParticleLifetime = 5,
		ParticleSpeed = 0.3,
		RecoverySpeed = 0.5,
		InteractionSensitivity = 1.2,
		Color = { 114, 119, 125 },
		LightInfluence = 1,
	},
}

for _, preset in FogPresets do
	table.freeze(preset.Color)
	table.freeze(preset)
end

return table.freeze(FogPresets)
