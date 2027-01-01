--!strict
--[[
	Perception (server, opt-in: Modules = { Perception = true })
	The same object can look different to each player: one sees four people in
	the photograph, a teammate sees five. The server decides who sees which
	version; the client (PerceptionController) shows it, so nobody else knows.

		ModuleSettings = {
			Perception = {
				Sets = {
					FamilyPhoto = {
						Assign = "Split",
						Versions = {
							Four = {},        -- no changes: the object as it is on the map
							Five = { Changes = {
								{ Kind = "Texture", Object = "Photo", Value = "rbxassetid://1" },
							} },
						},
					},
					Blood = {
						Assign = "Sanity",
						Versions = {
							Clean = {},
							Stains = { MaxSanity = 40, Changes = { { Kind = "Show", Object = "Stains" } } },
						},
					},
				},
			},
		}

	Each player gets one version of every set. Assign:
		Split   (default) spread evenly, so two players see different versions
		Random  by Weight (default 1)
		Role    the version whose Roles contains the player's role (needs Roles)
		Sanity  the version with the lowest MaxSanity the player is still under
		        (needs Sanity). It is left again at MaxSanity + 5
		Manual  the map as it is, until the game calls SetVersion
	With Role and Sanity, a version without Roles and MaxSanity is what everyone
	else sees; without such a version they see the map as it is.

	Changes, on objects tagged HK_ChangeObject with HK_Id:
		Move      to the HK_ChangeTarget named To (anchored parts)
		Show      an object with HK_Hidden = true     Hide
		LightOn, LightOff
		Text      Value in every TextLabel inside     Texture   Value on every Decal inside

	Only the look differs. The server, monsters and ray casts on the server keep
	the real object, so use this for things that do not decide where players can
	go or what they must do; the log warns about exits, objectives and so on. Do
	not change the same object with EnvironmentalMemory for everyone.

	A new version appears while the player does not see the object.

	API: HasVersion(set, version), GetVersion(player, set) --> version?, SetVersion(player, set, version?) --> (ok, reason?),
	     SetLayer(player, layer, changes?) (changes of another module; nil removes them),
	     Reshuffle() (new versions for Split and Random), SetSeed(seed)
	Reasons: UnknownSet, UnknownVersion, NotTracked
	Events (server only): Perception.Assigned(player, set, version?)
	Remote to the owner: Perception.View(changes, instant)
	Settings: Sets, Seed, ReshuffleOnSessionEnd (true)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Rng = require(HorrorKit.Utilities.Rng)
local Schema = require(HorrorKit.Utilities.Schema)
local Scenery = require(script.Parent.Parent.Parent.Core.Scenery)

export type Change = { Kind: string, Object: string, To: string?, Value: string?, Points: { Vector3 }? }
type Version = { Weight: number?, Roles: { string }?, MaxSanity: number?, Changes: { Change }? }
type SetConfig = { Assign: string?, Versions: { [string]: Version } }
type View = {
	Versions: { [string]: string }, -- set -> version
	Layers: { { Name: string, Changes: { Change } } },
}

local KINDS = { "Move", "Show", "Hide", "LightOn", "LightOff", "Text", "Texture" }
local SANITY_MARGIN = 5

local context: CoreTypes.ModuleContext? = nil
local sets: { [string]: SetConfig } = {}
local setNames: { string } = {}
local views: { [Player]: View } = {}
local rng = Rng.new(1)

local Perception = {
	Name = "Perception",
	Dependencies = { "PlayerManager", "MapRegistry", "RemoteManager" },
	OptionalDependencies = { "Roles", "Sanity", "DynamicEvents", "Interaction", "SessionManager" },
	SettingsSchema = Schema.Record({
		Seed = Schema.Number({ Optional = true, Integer = true }),
		ReshuffleOnSessionEnd = Schema.Boolean({ Optional = true }),
		Sets = Schema.Map(
			Schema.String({ MinLength = 1, MaxLength = 64 }),
			Schema.Record({
				Assign = Schema.Enum({ "Split", "Random", "Role", "Sanity", "Manual" }, { Optional = true }),
				Versions = Schema.Map(
					Schema.String({ MinLength = 1, MaxLength = 64 }),
					Schema.Record({
						Weight = Schema.Number({ Optional = true, Min = 0, Max = 1000 }),
						Roles = Schema.Array(Schema.String(), { Optional = true }),
						MaxSanity = Schema.Number({ Optional = true, Min = 0 }),
						Changes = Schema.Array(
							Schema.Record({
								Kind = Schema.Enum(KINDS),
								Object = Schema.String({ MinLength = 1, MaxLength = 64 }),
								To = Schema.String({ Optional = true, MinLength = 1, MaxLength = 64 }),
								Value = Schema.String({ Optional = true, MaxLength = 2000 }),
							}, {
								Check = function(change)
									if (change.Kind == "Move") ~= (change.To ~= nil) then
										return "Move needs To, other kinds must not have it"
									end
									local needsValue = change.Kind == "Text" or change.Kind == "Texture"
									return if needsValue == (change.Value ~= nil)
										then nil
										else "Text and Texture need Value, other kinds must not have it"
								end,
							}),
							{ Optional = true }
						),
					})
				),
			}),
			{ Optional = true }
		),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	assert(context, "Perception is not running")
	return context
end

function Perception.SetSeed(_self: any, seed: number)
	rng = Rng.new(seed)
end

-- What the client is told ---------------------------------------------------------

local function resolve(change: Change): { [string]: any }?
	local map = ctx().GetModule("MapRegistry")
	local message: { [string]: any } = {
		Kind = change.Kind,
		Object = change.Object,
		Value = change.Value,
		Points = change.Points,
	}
	if change.To then
		local object = map:GetById("ChangeObject", change.Object)
		local target = map:GetById("ChangeTarget", change.To)
		if not object or not target then
			return nil -- reported by Scenery.Check
		end
		message.Shift = map:GetCFrame(target) * object.Instance:GetPivot():Inverse()
	end
	return message
end

-- Sends the whole view: later layers win over earlier ones, layers over sets.
local function send(player: Player, instant: boolean)
	local view = views[player]
	local latest: { [string]: Change } = {}
	local order: { string } = {}
	local function add(changes: { Change })
		for _, change in changes do
			local key = change.Object .. "/" .. Scenery.Aspect[change.Kind]
			if not latest[key] then
				table.insert(order, key)
			end
			latest[key] = change
		end
	end
	for _, name in setNames do
		local version = view.Versions[name]
		add(if version then sets[name].Versions[version].Changes or {} else {})
	end
	for _, layer in view.Layers do
		add(layer.Changes)
	end
	local messages = {}
	for _, key in order do
		table.insert(messages, resolve(latest[key]))
	end
	ctx().GetModule("RemoteManager"):FireClient("Perception.View", player, messages, instant)
end

-- Choosing versions -----------------------------------------------------------------

local function versionNames(config: SetConfig): { string }
	local names = {}
	for name in config.Versions do
		table.insert(names, name)
	end
	table.sort(names)
	return names
end

local function leastSeen(setName: string, config: SetConfig, except: Player): string?
	local count: { [string]: number } = {}
	for other, view in views do
		local version = view.Versions[setName]
		if other ~= except and version then
			count[version] = (count[version] or 0) + 1
		end
	end
	local best: { string } = {}
	local fewest = math.huge
	for _, name in versionNames(config) do
		local seen = count[name] or 0
		if seen < fewest then
			best, fewest = { name }, seen
		elseif seen == fewest then
			table.insert(best, name)
		end
	end
	return rng:Pick(best)
end

local function choose(player: Player, setName: string, config: SetConfig): string?
	local assign = config.Assign or "Split"
	if assign == "Split" then
		return leastSeen(setName, config, player)
	elseif assign == "Random" then
		local weights: { [string]: number } = {}
		for name, version in config.Versions do
			weights[name] = version.Weight or 1
		end
		return rng:Weighted(weights)
	elseif assign == "Manual" then
		return nil
	end
	local names = versionNames(config)
	if assign == "Role" and ctx().HasModule("Roles") then
		local role = ctx().GetModule("Roles"):GetRole(player)
		for _, name in names do
			if role and table.find(config.Versions[name].Roles or {}, role) then
				return name
			end
		end
	elseif assign == "Sanity" and ctx().HasModule("Sanity") then
		local sanity = ctx().GetModule("Sanity"):Get(player)
		local current = views[player].Versions[setName]
		local best: string? = nil
		local lowest = math.huge
		for _, name in names do
			local limit = config.Versions[name].MaxSanity
			if sanity and limit and limit < lowest then
				if sanity <= limit + (if name == current then SANITY_MARGIN else 0) then
					best, lowest = name, limit
				end
			end
		end
		if best then
			return best
		end
	end
	for _, name in names do
		local version = config.Versions[name]
		if not version.Roles and not version.MaxSanity then
			return name
		end
	end
	return nil
end

-- Returns true when the player now has another version of the set.
local function assignSet(player: Player, setName: string, version: string?): boolean
	local view = views[player]
	if view.Versions[setName] == version then
		return false
	end
	view.Versions[setName] = version :: any
	ctx().Events:Publish("Perception.Assigned", player, setName, version)
	return true
end

-- Chooses again for every set with this Assign.
local function refresh(player: Player, assign: string)
	if not views[player] then
		return
	end
	local changed = false
	for _, name in setNames do
		if sets[name].Assign == assign then
			changed = assignSet(player, name, choose(player, name, sets[name])) or changed
		end
	end
	if changed then
		send(player, false)
	end
end

local function track(player: Player)
	views[player] = { Versions = {}, Layers = {} }
	for _, name in setNames do
		assignSet(player, name, choose(player, name, sets[name]))
	end
	if #setNames > 0 then
		send(player, true)
	end
end

-- API -------------------------------------------------------------------------------

function Perception.HasVersion(_self: any, setName: string, version: string): boolean
	return sets[setName] ~= nil and sets[setName].Versions[version] ~= nil
end

function Perception.GetVersion(_self: any, player: Player, setName: string): string?
	local view = views[player]
	return if view then view.Versions[setName] else nil
end

-- Without a version the player sees the map as it is.
function Perception.SetVersion(_self: any, player: Player, setName: string, version: string?): (boolean, string?)
	local config = sets[setName]
	if not config then
		return false, "UnknownSet"
	elseif version and not config.Versions[version] then
		return false, "UnknownVersion"
	elseif not views[player] then
		return false, "NotTracked"
	end
	if assignSet(player, setName, version) then
		send(player, false)
	end
	return true
end

function Perception.SetLayer(_self: any, player: Player, name: string, changes: { Change }?): (boolean, string?)
	local view = views[player]
	if not view then
		return false, "NotTracked"
	end
	for index, layer in view.Layers do
		if layer.Name == name then
			table.remove(view.Layers, index)
			break
		end
	end
	if changes then
		table.insert(view.Layers, { Name = name, Changes = changes })
	end
	send(player, false)
	return true
end

function Perception.Reshuffle(_self: any)
	for _, view in views do
		for _, name in setNames do
			local assign = sets[name].Assign or "Split"
			if assign == "Split" or assign == "Random" then
				view.Versions[name] = nil
			end
		end
	end
	for _, player in ctx().GetModule("PlayerManager"):GetPlayers() do
		local view = views[player]
		if view then
			for _, name in setNames do
				if not view.Versions[name] then
					assignSet(player, name, choose(player, name, sets[name]))
				end
			end
			send(player, false)
		end
	end
end

-- Lifecycle -------------------------------------------------------------------------

function Perception.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	local s = moduleContext.Settings
	sets = s.Sets or {}
	setNames = {}
	views = {}
	rng = Rng.new(s.Seed or os.time())
	for name, config in sets do
		table.insert(setNames, name)
		local needed = if config.Assign == "Role" then "Roles" elseif config.Assign == "Sanity" then "Sanity" else nil
		if needed and not moduleContext.HasModule(needed) then
			moduleContext.Logger:Warn("Set '%s': Assign = '%s' needs the %s module", name, config.Assign, needed)
		end
	end
	table.sort(setNames)
	moduleContext.GetModule("RemoteManager"):DeclareEvent("Perception.View")
	local events = moduleContext.Events
	local trove = moduleContext.Trove
	trove:Add(events:Subscribe("Player.Joined", track))
	trove:Add(events:Subscribe("Player.Leaving", function(player: Player)
		views[player] = nil
	end))
	trove:Add(events:Subscribe("Roles.Assigned", function(player: Player)
		refresh(player, "Role")
	end))
	trove:Add(events:Subscribe("Sanity.Changed", function(player: Player)
		refresh(player, "Sanity")
	end))
	if s.ReshuffleOnSessionEnd ~= false then
		trove:Add(events:Subscribe("Session.Ended", function()
			Perception.Reshuffle(Perception)
		end))
	end
end

function Perception.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	Scenery.Start(moduleContext)
	for _, name in setNames do
		for _, versionName in versionNames(sets[name]) do
			local changes: { Change } = sets[name].Versions[versionName].Changes or {}
			Scenery.Check(moduleContext, string.format("Set '%s', version '%s'", name, versionName), changes :: any)
		end
	end
end

function Perception.Destroy(_self: any)
	views = {}
	context = nil
end

return Perception
