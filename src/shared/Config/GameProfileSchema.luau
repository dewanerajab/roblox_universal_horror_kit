--!strict
--[[
	GameProfileSchema
	The shape every GameProfile must have after defaults are merged.
	See docs/GameProfile.md for a field-by-field reference.
]]

local Constants = require(script.Parent.Parent.Constants.Constants)
local Schema = require(script.Parent.Parent.Utilities.Schema)
local Semver = require(script.Parent.Parent.Utilities.Semver)

local function enumValues(enum: { [string]: any }): { any }
	local values = {}
	for _, value in enum do
		table.insert(values, value)
	end
	table.sort(values)
	return values
end

local MODULE_NAME_PATTERN = "^[%a][%w_]*$"

local function isPrimitive(value: any): string?
	local kind = type(value)
	if kind == "string" or kind == "number" or kind == "boolean" then
		return nil
	end
	return "public values must be string, number or boolean"
end

local function checkPhases(value: any): string?
	local transitions = value.Transitions
	if type(transitions) ~= "table" or transitions[value.Initial] == nil then
		return "Initial must name a state in Transitions"
	end
	for from, targets in transitions do
		for _, target in targets do
			if transitions[target] == nil then
				return string.format(
					"transition %s -> %s targets an undeclared state",
					tostring(from),
					tostring(target)
				)
			end
		end
	end
	return nil
end

local GameProfileSchema = Schema.Record({
	Name = Schema.String({ MinLength = 1, MaxLength = 100 }),
	Version = Schema.String({
		Check = function(value)
			return if Semver.Parse(value) then nil else "must be a version like 1.0.0"
		end,
	}),
	FrameworkVersion = Schema.String({
		Check = function(value)
			if not Semver.IsValidRange(value) then
				return "must be a version range like ^0.1.0"
			end
			if not Semver.Satisfies(Constants.FRAMEWORK_VERSION, value) then
				return string.format(
					"profile requires framework %s but this is HorrorKit %s",
					value,
					Constants.FRAMEWORK_VERSION
				)
			end
			return nil
		end,
	}),
	GameMode = Schema.Enum(enumValues(Constants.GameMode)),
	FailurePolicy = Schema.Enum(enumValues(Constants.FailurePolicy)),
	Modules = Schema.Map(Schema.String({ Pattern = MODULE_NAME_PATTERN }), Schema.Boolean()),
	ModuleSettings = Schema.Map(
		Schema.String({ Pattern = MODULE_NAME_PATTERN }),
		Schema.Any({
			Check = function(value)
				return if type(value) == "table" then nil else "module settings must be a table"
			end,
		})
	),
	Settings = Schema.Record({
		MaxPlayers = Schema.Number({ Integer = true, Min = 1, Max = 200 }),
		Difficulty = Schema.Enum(enumValues(Constants.Difficulty)),
	}, { AllowExtra = true }),
	Gameplay = Schema.Record({}, { AllowExtra = true }),
	Horror = Schema.Record({}, { AllowExtra = true }),
	Multiplayer = Schema.Record({}, { AllowExtra = true }),
	Logging = Schema.Record({
		Level = Schema.Enum({ "Debug", "Info", "Warn", "Error", "None" }),
	}),
	-- Values listed here (and only these) are sent to clients.
	Public = Schema.Map(Schema.String({ MinLength = 1 }), Schema.Any({ Check = isPrimitive })),
	Phases = Schema.Record({
		Initial = Schema.String(),
		Transitions = Schema.Map(Schema.String(), Schema.Array(Schema.String())),
	}, { Optional = true, Check = checkPhases }),
})

return GameProfileSchema
