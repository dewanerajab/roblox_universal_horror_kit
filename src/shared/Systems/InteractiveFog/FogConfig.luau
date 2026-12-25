--!strict
--[[
	FogConfig
	Single place for every Interactive Fog setting: defaults, validation and
	merging. Values are plain numbers, strings, booleans and arrays, so the same
	table can live in a GameProfile and be replicated as JSON.
	Every field is documented in README.md.
]]

local HorrorKit = script.Parent.Parent.Parent
local Schema = require(HorrorKit.Utilities.Schema)
local TableUtil = require(HorrorKit.Utilities.TableUtil)

export type WakeLayout = {
	Rate: number, -- wisps per second per side at 16 studs/s
	Size: number,
	Opacity: number,
	Height: number, -- studs above the feet
}

export type ModeLayout = {
	Spacing: number, -- studs between puffs
	Heights: { number }, -- one layer of puffs per entry, studs above the ground
	SizeMin: number,
	SizeMax: number,
	Opacity: number, -- opacity of one particle at Density 1
	ParticlesPerPuff: number,
	BodyReach: number, -- how far from the body's surface the fog reacts
	LimbReach: number,
	Limbs: { string }, -- character parts that also push the fog (R15 and R6 names)
	MaxDisplacement: number, -- studs a puff can be pushed away from its home
	Wake: WakeLayout,
}

export type QualityTier = {
	MaxDistance: number, -- camera distance up to which this tier applies
	Stride: number, -- 1 = every cell, 2 = every second cell with larger puffs
	RadiusScale: number,
	SizeScale: number, -- larger puffs overlap more and look smoother from afar; opacity is adjusted
	OpacityScale: number, -- opacity at MaxDistance; blends in between, so far fog is not a pale patch
	Brightness: number, -- multiplies Color, so far fog sinks into the dark
	UpdateEvery: number, -- simulate a puff every N fog updates
	MaxLayers: number,
	Limbs: boolean,
	Wake: boolean,
}

export type Config = {
	Enabled: boolean,
	FogMode: string,
	FogRadius: number,
	Density: number,
	ParticleLifetime: number,
	ParticleSpeed: number,
	RecoverySpeed: number,
	InteractionSensitivity: number,
	MaximumActiveEmitters: number,
	UpdateInterval: number,
	DistanceQuality: { QualityTier },
	MobileQuality: number,
	KeepCharactersLoaded: boolean,
	Color: { number },
	LightInfluence: number,
	Texture: string,
	Modes: { [string]: ModeLayout },
}

local FogConfig = {}

FogConfig.Mode = table.freeze({ Ground = "Ground", FullBody = "FullBody" })

-- Longest history the simulation keeps, so the largest allowed UpdateEvery.
FogConfig.MAX_UPDATE_EVERY = 6

FogConfig.Defaults = TableUtil.DeepFreeze({
	Enabled = true,
	FogMode = "Ground",
	FogRadius = 14,
	Density = 0.6,
	ParticleLifetime = 4,
	ParticleSpeed = 0.35,
	RecoverySpeed = 0.6,
	InteractionSensitivity = 1,
	MaximumActiveEmitters = 140,
	UpdateInterval = 1 / 30,
	DistanceQuality = {
		{
			MaxDistance = 70,
			Stride = 1,
			RadiusScale = 1,
			SizeScale = 1,
			OpacityScale = 0.7,
			Brightness = 1,
			UpdateEvery = 1,
			MaxLayers = 3,
			Limbs = true,
			Wake = true,
		},
		{
			MaxDistance = 150,
			Stride = 1,
			RadiusScale = 1,
			SizeScale = 1.4,
			OpacityScale = 0.6,
			Brightness = 0.85,
			UpdateEvery = 2,
			MaxLayers = 3,
			Limbs = false,
			Wake = false,
		},
		{
			MaxDistance = 300,
			Stride = 1,
			RadiusScale = 0.9,
			SizeScale = 1.4,
			OpacityScale = 0.5,
			Brightness = 0.75,
			UpdateEvery = 4,
			MaxLayers = 2,
			Limbs = false,
			Wake = false,
		},
	},
	MobileQuality = 0.55,
	KeepCharactersLoaded = false,
	-- Made for dark scenes; a bright map can use a lighter grey.
	Color = { 128, 133, 139 },
	LightInfluence = 1,
	-- Ships with every Roblox client (the texture of the built-in Smoke object).
	Texture = "rbxasset://textures/particles/smoke_main.dds",
	Modes = {
		Ground = {
			Spacing = 4,
			Heights = { 1.3 },
			SizeMin = 4.2,
			SizeMax = 6,
			Opacity = 0.5,
			ParticlesPerPuff = 2.5,
			BodyReach = 3.6,
			LimbReach = 2.6,
			Limbs = { "LeftFoot", "RightFoot", "Left Leg", "Right Leg" },
			MaxDisplacement = 4,
			Wake = { Rate = 7, Size = 1.6, Opacity = 0.4, Height = 0.7 },
		},
		FullBody = {
			Spacing = 5.2,
			Heights = { 2, 5.1 },
			SizeMin = 5.2,
			SizeMax = 7,
			Opacity = 0.5,
			ParticlesPerPuff = 2,
			BodyReach = 4.5,
			LimbReach = 2.8,
			Limbs = { "LeftHand", "RightHand", "Left Arm", "Right Arm" },
			MaxDisplacement = 5,
			Wake = { Rate = 9, Size = 2.4, Opacity = 0.32, Height = 2.8 },
		},
	},
}) :: Config

local function number(min: number, max: number, integer: boolean?): Schema.SchemaNode
	return Schema.Number({ Min = min, Max = max, Integer = integer })
end

local layoutSchema = Schema.Record({
	Spacing = number(2, 20),
	Heights = Schema.Array(number(0, 20), { MaxLength = 5 }),
	SizeMin = number(0.5, 20),
	SizeMax = number(0.5, 20),
	Opacity = number(0, 1),
	ParticlesPerPuff = number(1, 12),
	BodyReach = number(0.5, 15),
	LimbReach = number(0.5, 10),
	Limbs = Schema.Array(Schema.String({ MinLength = 1, MaxLength = 64 }), { MaxLength = 12 }),
	MaxDisplacement = number(0.5, 15),
	Wake = Schema.Record({
		Rate = number(0, 40),
		Size = number(0.2, 10),
		Opacity = number(0, 1),
		Height = number(0, 10),
	}),
}, {
	Check = function(layout)
		if
			type(layout.SizeMin) == "number"
			and type(layout.SizeMax) == "number"
			and layout.SizeMin > layout.SizeMax
		then
			return "SizeMin must be <= SizeMax"
		end
		return nil
	end,
})

local fields: { [string]: Schema.SchemaNode } = {
	Enabled = Schema.Boolean(),
	FogMode = Schema.Enum({ "Ground", "FullBody" }),
	FogRadius = number(4, 40),
	Density = number(0, 1),
	ParticleLifetime = number(1, 15),
	ParticleSpeed = number(0, 5),
	RecoverySpeed = number(0.05, 5),
	InteractionSensitivity = number(0, 3),
	MaximumActiveEmitters = number(8, 400, true),
	UpdateInterval = number(0, 0.2),
	DistanceQuality = Schema.Array(
		Schema.Record({
			MaxDistance = number(1, 2000),
			Stride = number(1, 4, true),
			RadiusScale = number(0.1, 1),
			SizeScale = number(0.5, 3),
			OpacityScale = number(0, 1),
			Brightness = number(0, 1),
			UpdateEvery = number(1, FogConfig.MAX_UPDATE_EVERY, true),
			MaxLayers = number(1, 5, true),
			Limbs = Schema.Boolean(),
			Wake = Schema.Boolean(),
		}),
		{
			MaxLength = 6,
			Check = function(tiers)
				if #tiers == 0 then
					return "needs at least one tier"
				end
				for index = 2, #tiers do
					local previous, current = tiers[index - 1], tiers[index]
					if type(previous) ~= "table" or type(current) ~= "table" then
						return nil -- already reported by the item schema
					end
					local a, b = previous.MaxDistance, current.MaxDistance
					if type(a) == "number" and type(b) == "number" and a >= b then
						return "MaxDistance must increase from tier to tier"
					end
				end
				return nil
			end,
		}
	),
	MobileQuality = number(0.1, 1),
	KeepCharactersLoaded = Schema.Boolean(),
	Color = Schema.Array(number(0, 255), {
		Check = function(value)
			return if #value == 3 then nil else "colour must be { R, G, B }"
		end,
	}),
	LightInfluence = number(0, 1),
	Texture = Schema.String({ MinLength = 1, MaxLength = 200 }),
	Modes = Schema.Record({ Ground = layoutSchema, FullBody = layoutSchema }),
}

local configSchema = Schema.Record(fields)

-- Merges `overrides` over `base`. Returns nil and a message when the result is invalid.
function FogConfig.Merge(base: Config, overrides: { [string]: any }?): (Config?, string?)
	local merged: any = TableUtil.DeepMerge(base :: any, overrides)
	-- DeepMerge keeps the base for an empty table, but Limbs = {} means "no limbs".
	local modes = overrides and overrides.Modes
	if type(modes) == "table" then
		for name, layout in modes do
			if type(layout) == "table" and type(layout.Limbs) == "table" and next(layout.Limbs) == nil then
				merged.Modes[name].Limbs = {}
			end
		end
	end
	local ok, errors = Schema.Validate(configSchema, merged)
	if not ok then
		return nil, table.concat(errors, "; ")
	end
	return TableUtil.DeepFreeze(merged) :: Config, nil
end

function FogConfig.GetLayout(config: Config): ModeLayout
	return config.Modes[config.FogMode]
end

return table.freeze(FogConfig)
