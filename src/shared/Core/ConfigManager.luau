--!strict
--[[
	ConfigManager
	Single source of truth for configuration. Takes a GameProfile, merges it
	over FrameworkDefaults, validates it against GameProfileSchema and stores a
	deep-frozen copy. Nothing can change configuration after creation.

	The server owns the full profile. Clients only ever receive the result of
	GetPublicConfig(), which contains a fixed set of safe fields plus whatever
	the profile lists under `Public`.

	Usage:
		local config = ConfigManager.new(profile)          -- errors if invalid
		local ok, errors = ConfigManager.Validate(profile) -- check without creating
		config:Get("Settings.MaxPlayers")                  --> 4
		config:IsModuleEnabled("Inventory")                --> true
		config:GetModuleSettings("Inventory")              --> { SlotCount = 6 }
]]

local FrameworkDefaults = require(script.Parent.Parent.Config.FrameworkDefaults)
local GameProfileSchema = require(script.Parent.Parent.Config.GameProfileSchema)
local Schema = require(script.Parent.Parent.Utilities.Schema)
local TableUtil = require(script.Parent.Parent.Utilities.TableUtil)

local EMPTY = table.freeze({})

local ConfigManager = {}
ConfigManager.__index = ConfigManager

type ConfigManagerData = {
	_profile: { [string]: any },
}

export type ConfigManager = typeof(setmetatable({} :: ConfigManagerData, ConfigManager))

-- Returns the profile with defaults applied (not validated, not frozen).
function ConfigManager.ApplyDefaults(profile: { [string]: any }): { [string]: any }
	return TableUtil.DeepMerge(FrameworkDefaults :: any, profile)
end

--[[
	Validates a raw profile (defaults are applied first).
	Returns (true, {}) or (false, errors).
]]
function ConfigManager.Validate(profile: any): (boolean, { string })
	if type(profile) ~= "table" then
		return false, { "<root>: GameProfile must be a table" }
	end
	return Schema.Validate(GameProfileSchema, ConfigManager.ApplyDefaults(profile))
end

-- Creates a ConfigManager. Errors with every validation problem if invalid.
function ConfigManager.new(profile: { [string]: any }): ConfigManager
	local ok, errors = ConfigManager.Validate(profile)
	if not ok then
		error("Invalid GameProfile:\n  " .. table.concat(errors, "\n  "), 2)
	end
	local merged = TableUtil.DeepFreeze(ConfigManager.ApplyDefaults(profile))
	return setmetatable({ _profile = merged } :: ConfigManagerData, ConfigManager)
end

-- Reads a value by dotted path. Tables returned are frozen.
function ConfigManager.Get(self: ConfigManager, path: string): any
	return TableUtil.GetPath(self._profile, path)
end

-- The whole frozen profile. Server-side use only; never send it to clients.
function ConfigManager.GetProfile(self: ConfigManager): { [string]: any }
	return self._profile
end

--[[
	Whether a module should run. A module listed in Modules uses that value.
	A module the profile does not mention uses `default` (false if omitted),
	so modules are opt-in unless their definition sets EnabledByDefault.
]]
function ConfigManager.IsModuleEnabled(self: ConfigManager, name: string, default: boolean?): boolean
	local value = self._profile.Modules[name]
	if value == nil then
		return default == true
	end
	return value == true
end

function ConfigManager.IsModuleListed(self: ConfigManager, name: string): boolean
	return self._profile.Modules[name] ~= nil
end

-- Names the profile mentions under Modules, sorted.
function ConfigManager.GetListedModules(self: ConfigManager): { string }
	return TableUtil.SortedKeys(self._profile.Modules)
end

-- Frozen settings table for a module, or an empty frozen table.
function ConfigManager.GetModuleSettings(self: ConfigManager, name: string): { [string]: any }
	return self._profile.ModuleSettings[name] or EMPTY
end

--[[
	The subset of configuration that is safe to send to clients: identity,
	game mode, player limit, difficulty, and the profile's `Public` table.
	Returns a new, unfrozen table.
]]
function ConfigManager.GetPublicConfig(self: ConfigManager): { [string]: any }
	local profile = self._profile
	return {
		Name = profile.Name,
		Version = profile.Version,
		GameMode = profile.GameMode,
		MaxPlayers = profile.Settings.MaxPlayers,
		Difficulty = profile.Settings.Difficulty,
		Public = table.clone(profile.Public),
	}
end

return ConfigManager
