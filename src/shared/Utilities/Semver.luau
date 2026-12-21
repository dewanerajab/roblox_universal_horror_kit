--!strict
--[[
	Semver
	Minimal semantic-version parsing and compatibility checks, used to verify
	that a GameProfile targets a compatible framework version.

	Supported range forms for Semver.Satisfies:
		"1.2.3"   exact version
		"^1.2.3"  same major (or same minor when major is 0), and >= 1.2.3
		"~1.2.3"  same major.minor, and >= 1.2.3
		">=1.2.3" at least this version
		"*"       any version
]]

export type Version = {
	Major: number,
	Minor: number,
	Patch: number,
}

local Semver = {}

-- Parses "MAJOR.MINOR.PATCH" (minor and patch optional). Returns nil if invalid.
function Semver.Parse(text: string): Version?
	if type(text) ~= "string" then
		return nil
	end
	local major, minor, patch = string.match(text, "^(%d+)%.?(%d*)%.?(%d*)$")
	if not major then
		return nil
	end
	return {
		Major = tonumber(major) :: number,
		Minor = tonumber(minor) or 0,
		Patch = tonumber(patch) or 0,
	}
end

-- Returns -1, 0 or 1.
function Semver.Compare(a: Version, b: Version): number
	if a.Major ~= b.Major then
		return if a.Major < b.Major then -1 else 1
	end
	if a.Minor ~= b.Minor then
		return if a.Minor < b.Minor then -1 else 1
	end
	if a.Patch ~= b.Patch then
		return if a.Patch < b.Patch then -1 else 1
	end
	return 0
end

function Semver.IsValidRange(range: string): boolean
	if range == "*" then
		return true
	end
	local operator = string.match(range, "^([%^~>=]*)") or ""
	if operator ~= "" and operator ~= "^" and operator ~= "~" and operator ~= ">=" then
		return false
	end
	return Semver.Parse(string.sub(range, #operator + 1)) ~= nil
end

-- True when `versionText` satisfies `range`.
function Semver.Satisfies(versionText: string, range: string): boolean
	local version = Semver.Parse(versionText)
	if not version then
		return false
	end
	if range == "*" then
		return true
	end
	local operator = string.match(range, "^([%^~>=]*)") or ""
	local target = Semver.Parse(string.sub(range, #operator + 1))
	if not target then
		return false
	end
	local comparison = Semver.Compare(version, target)
	if operator == "" then
		return comparison == 0
	elseif operator == ">=" then
		return comparison >= 0
	elseif operator == "~" then
		return comparison >= 0 and version.Major == target.Major and version.Minor == target.Minor
	elseif operator == "^" then
		if comparison < 0 or version.Major ~= target.Major then
			return false
		end
		if target.Major == 0 then
			return version.Minor == target.Minor
		end
		return true
	end
	return false
end

return table.freeze(Semver)
