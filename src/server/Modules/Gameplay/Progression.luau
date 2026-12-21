--!strict
--[[
	Progression (server, opt-in: Modules = { Progression = true })
	Player XP, levels, unlocks and stats, with persistent storage.

		ModuleSettings = {
			Progression = {
				XPBase = 100, XPGrowth = 1.5, MaxLevel = 50,
				Unlocks = { { Level = 2, Id = "Flashlight" }, { Level = 5, Id = "Crowbar" } },
				Storage = "DataStore",          -- "DataStore" | "Memory" (default) | "None"
				DataStoreName = "HorrorKitProgression",
				AutoSaveInterval = 120,
			},
		}

	XP to go from level L to L+1 = floor(XPBase * XPGrowth^(L-1)).
	Reaching a level grants its Unlocks.

	Storage:
	  - DataStore: one key per player (KeyPrefix .. UserId), read and written
	    with UpdateAsync, retried MaxRetries times with RetryDelay backoff.
	    A session lock (JobId + time) stops two servers from editing the same
	    player at once; a lock older than LockTimeout seconds is taken over.
	    Data is saved on leave (releasing the lock), on AutoSaveInterval and
	    when the framework stops (game:BindToClose).
	  - Memory: kept in this server only (testing, single-session games).
	  - None: nothing is saved.
	  - Custom: progression:SetStore({ Load = fn(key) -> (ok, data?, reason?),
	    Save = fn(key, data, release) -> (ok, reason?) }) during Init of a
	    module that depends on Progression.
	If loading fails (including "Locked"), the player has no progression this
	session (calls return NotLoaded) and nothing is saved for them, so their
	stored data is never overwritten. Progression.LoadFailed tells the game,
	which may kick the player and ask them to rejoin.

	Data (version 1): { Version, Level, XP, TotalXP, Unlocks = { [id] = true }, Stats = { [name] = number } }

	API: AddXP(player, amount, reason?) --> (ok, levelsGained | reason), GetLevel, GetXP,
	     XPToNext(level), GetData(player) (copy), IsLoaded, HasUnlock, Unlock(player, id),
	     IncrementStat(player, name, n?), GetStat, Save(player, release?) --> (ok, reason?), SetStore(store)
	Events: Progression.Loaded(player, data), Progression.LoadFailed(player, reason),
	        Progression.XPAdded(player, amount, reason), Progression.LevelUp(player, level),
	        Progression.Unlocked(player, id), Progression.Saved(player), Progression.SaveFailed(player, reason)
	Remote to the owner: Progression.Update({ Level, XP, XPToNext, Unlocks })
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)
local TableUtil = require(HorrorKit.Utilities.TableUtil)

local DATA_VERSION = 1

export type Store = {
	Load: (key: string) -> (boolean, any?, string?),
	Save: (key: string, data: any, release: boolean) -> (boolean, string?),
}

local context: CoreTypes.ModuleContext? = nil
local store: Store? = nil
local customStore: Store? = nil
local loaded: { [Player]: any } = {}
local dirty: { [Player]: boolean } = {}
local cfg = {
	XPBase = 100,
	XPGrowth = 1.5,
	MaxLevel = 50,
	Storage = "Memory",
	DataStoreName = "HorrorKitProgression",
	KeyPrefix = "Player_",
	AutoSaveInterval = 120,
	MaxRetries = 3,
	RetryDelay = 1,
	LockTimeout = 600,
}
local unlocks: { { Level: number, Id: string } } = {}

local Progression = {
	Name = "Progression",
	Dependencies = { "PlayerManager", "RemoteManager" },
	SettingsSchema = Schema.Record({
		XPBase = Schema.Number({ Optional = true, Min = 1, Max = 1e9 }),
		XPGrowth = Schema.Number({ Optional = true, Min = 1, Max = 10 }),
		MaxLevel = Schema.Number({ Optional = true, Integer = true, Min = 1, Max = 10000 }),
		Unlocks = Schema.Array(
			Schema.Record({
				Level = Schema.Number({ Integer = true, Min = 1 }),
				Id = Schema.String({ MinLength = 1, MaxLength = 64 }),
			}),
			{ Optional = true }
		),
		Storage = Schema.Enum({ "DataStore", "Memory", "None" }, { Optional = true }),
		DataStoreName = Schema.String({ Optional = true, MinLength = 1, MaxLength = 50 }),
		KeyPrefix = Schema.String({ Optional = true, MaxLength = 20 }),
		AutoSaveInterval = Schema.Number({ Optional = true, Min = 0, Max = 3600 }),
		MaxRetries = Schema.Number({ Optional = true, Integer = true, Min = 1, Max = 10 }),
		RetryDelay = Schema.Number({ Optional = true, Min = 0, Max = 30 }),
		LockTimeout = Schema.Number({ Optional = true, Min = 0, Max = 86400 }),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

-- Stores ---------------------------------------------------------------------

local function memoryStore(): Store
	local data: { [string]: any } = {}
	return {
		Load = function(key: string)
			return true, TableUtil.DeepCopy(data[key])
		end,
		Save = function(key: string, value: any, _release: boolean)
			data[key] = TableUtil.DeepCopy(value)
			return true
		end,
	}
end

local function noneStore(): Store
	return {
		Load = function(_key: string)
			return true, nil
		end,
		Save = function(_key: string, _value: any, _release: boolean)
			return true
		end,
	}
end

local function retry<T>(attempt: () -> T): (boolean, any)
	local lastError: any = nil
	for index = 1, cfg.MaxRetries do
		local ok, result = pcall(attempt)
		if ok then
			return true, result
		end
		lastError = result
		ctx().Logger:Warn("DataStore call failed (%d/%d): %s", index, cfg.MaxRetries, tostring(result))
		if index < cfg.MaxRetries and cfg.RetryDelay > 0 then
			task.wait(cfg.RetryDelay * index)
		end
	end
	return false, lastError
end

local function dataStore(): Store
	local DataStoreService = game:GetService("DataStoreService")
	local ds = DataStoreService:GetDataStore(cfg.DataStoreName)
	local jobId = game.JobId

	local function lockedByOther(record: any): boolean
		local lock = type(record) == "table" and record.Lock
		return type(lock) == "table" and lock.JobId ~= jobId and os.time() - (lock.Time or 0) < cfg.LockTimeout
	end

	return {
		Load = function(key: string)
			for index = 1, cfg.MaxRetries do
				local result: any = nil
				local locked = false
				local ok, err = retry(function()
					return ds:UpdateAsync(key, function(old: any): any
						locked = lockedByOther(old)
						if locked then
							return nil
						end
						local record = if type(old) == "table" then old else {}
						record.Lock = { JobId = jobId, Time = os.time() }
						result = record.Data
						return record
					end)
				end)
				if not ok then
					return false, nil, tostring(err)
				end
				if not locked then
					return true, result
				end
				if index < cfg.MaxRetries and cfg.RetryDelay > 0 then
					task.wait(cfg.RetryDelay * index)
				end
			end
			return false, nil, "Locked"
		end,
		Save = function(key: string, value: any, release: boolean)
			local stolen = false
			local ok, err = retry(function()
				return ds:UpdateAsync(key, function(old: any): any
					if lockedByOther(old) then
						stolen = true
						return nil
					end
					return {
						Data = value,
						Lock = if release then nil else { JobId = jobId, Time = os.time() },
					}
				end)
			end)
			if not ok then
				return false, tostring(err)
			end
			if stolen then
				return false, "LockedByOtherServer"
			end
			return true
		end,
	}
end

-- Data -----------------------------------------------------------------------

local function migrate(data: any): any
	local record = if type(data) == "table" then data else {}
	record.Level = if type(record.Level) == "number" then record.Level else 1
	record.XP = if type(record.XP) == "number" then record.XP else 0
	record.TotalXP = if type(record.TotalXP) == "number" then record.TotalXP else record.XP
	record.Unlocks = if type(record.Unlocks) == "table" then record.Unlocks else {}
	record.Stats = if type(record.Stats) == "table" then record.Stats else {}
	record.Version = DATA_VERSION
	return record
end

local function keyFor(player: Player): string
	return cfg.KeyPrefix .. tostring(player.UserId)
end

function Progression.XPToNext(_self: any, level: number): number
	return math.floor(cfg.XPBase * cfg.XPGrowth ^ (level - 1))
end

local function sync(player: Player)
	local data = loaded[player]
	if not data then
		return
	end
	local list = {}
	for id in data.Unlocks do
		table.insert(list, id)
	end
	table.sort(list)
	ctx().GetModule("RemoteManager"):FireClient("Progression.Update", player, {
		Level = data.Level,
		XP = data.XP,
		XPToNext = if data.Level >= cfg.MaxLevel then 0 else Progression.XPToNext(Progression, data.Level),
		Unlocks = list,
	})
end

local function grant(player: Player, id: string): boolean
	local data = loaded[player]
	if not data or data.Unlocks[id] then
		return false
	end
	data.Unlocks[id] = true
	dirty[player] = true
	ctx().Events:Publish("Progression.Unlocked", player, id)
	return true
end

local function grantLevelUnlocks(player: Player)
	local data = loaded[player]
	for _, unlock in unlocks do
		if unlock.Level <= data.Level then
			grant(player, unlock.Id)
		end
	end
end

function Progression.SetStore(_self: any, newStore: Store)
	assert(
		type(newStore) == "table" and type(newStore.Load) == "function" and type(newStore.Save) == "function",
		"A store needs Load and Save functions"
	)
	customStore = newStore
	store = newStore
end

function Progression.IsLoaded(_self: any, player: Player): boolean
	return loaded[player] ~= nil
end

function Progression.GetData(_self: any, player: Player): any?
	local data = loaded[player]
	return if data then TableUtil.DeepCopy(data) else nil
end

function Progression.GetLevel(_self: any, player: Player): number?
	local data = loaded[player]
	return if data then data.Level else nil
end

function Progression.GetXP(_self: any, player: Player): number?
	local data = loaded[player]
	return if data then data.XP else nil
end

function Progression.AddXP(_self: any, player: Player, amount: number, reason: string?): (boolean, any)
	assert(
		type(amount) == "number" and amount >= 0 and amount == amount and amount < math.huge,
		"XP must be a number >= 0"
	)
	local data = loaded[player]
	if not data then
		return false, "NotLoaded"
	end
	local moduleContext = ctx()
	data.TotalXP += amount
	local gained = 0
	if data.Level < cfg.MaxLevel then
		data.XP += amount
		while data.Level < cfg.MaxLevel and data.XP >= Progression.XPToNext(Progression, data.Level) do
			data.XP -= Progression.XPToNext(Progression, data.Level)
			data.Level += 1
			gained += 1
			moduleContext.Events:Publish("Progression.LevelUp", player, data.Level)
		end
		if data.Level >= cfg.MaxLevel then
			data.XP = 0
		end
	end
	dirty[player] = true
	moduleContext.Events:Publish("Progression.XPAdded", player, amount, reason)
	if gained > 0 then
		grantLevelUnlocks(player)
	end
	sync(player)
	return true, gained
end

function Progression.HasUnlock(_self: any, player: Player, id: string): boolean
	local data = loaded[player]
	return data ~= nil and data.Unlocks[id] == true
end

function Progression.Unlock(_self: any, player: Player, id: string): boolean
	local ok = grant(player, id)
	if ok then
		sync(player)
	end
	return ok
end

function Progression.IncrementStat(_self: any, player: Player, name: string, amount: number?): number?
	local data = loaded[player]
	if not data then
		return nil
	end
	data.Stats[name] = (data.Stats[name] or 0) + (amount or 1)
	dirty[player] = true
	return data.Stats[name]
end

function Progression.GetStat(_self: any, player: Player, name: string): number
	local data = loaded[player]
	return (data and data.Stats[name]) or 0
end

function Progression.Save(_self: any, player: Player, release: boolean?): (boolean, string?)
	local data = loaded[player]
	if not data or not store then
		return false, "NotLoaded"
	end
	local ok, reason = (store :: Store).Save(keyFor(player), TableUtil.DeepCopy(data), release == true)
	local moduleContext = context
	if not moduleContext then
		return ok, reason
	end
	if ok then
		dirty[player] = nil
		moduleContext.Events:Publish("Progression.Saved", player)
	else
		moduleContext.Logger:Error("Saving progression for %s failed: %s", player.Name, tostring(reason))
		moduleContext.Events:Publish("Progression.SaveFailed", player, reason)
	end
	return ok, reason
end

local function load(player: Player)
	local moduleContext = ctx()
	local ok, data, reason = (store :: Store).Load(keyFor(player))
	if not moduleContext.GetModule("PlayerManager"):IsActive(player) then
		-- Left while loading: release the lock we may have taken.
		if ok then
			(store :: Store).Save(keyFor(player), migrate(data), true)
		end
		return
	end
	if not ok then
		moduleContext.Logger:Error("Loading progression for %s failed: %s", player.Name, tostring(reason))
		moduleContext.Events:Publish("Progression.LoadFailed", player, reason)
		return
	end
	loaded[player] = migrate(data)
	grantLevelUnlocks(player)
	moduleContext.Events:Publish("Progression.Loaded", player, TableUtil.DeepCopy(loaded[player]))
	sync(player)
end

function Progression.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	local s = moduleContext.Settings
	for key, default in
		{
			XPBase = 100,
			XPGrowth = 1.5,
			MaxLevel = 50,
			Storage = "Memory",
			DataStoreName = "HorrorKitProgression",
			KeyPrefix = "Player_",
			AutoSaveInterval = 120,
			MaxRetries = 3,
			RetryDelay = 1,
			LockTimeout = 600,
		} :: { [string]: any }
	do
		local value = s[key];
		(cfg :: any)[key] = if value == nil then default else value
	end
	unlocks = s.Unlocks or {}
	loaded = {}
	dirty = {}
	customStore = nil
	store = if cfg.Storage == "DataStore"
		then dataStore()
		elseif cfg.Storage == "None" then noneStore()
		else memoryStore()

	moduleContext.GetModule("RemoteManager"):DeclareEvent("Progression.Update")
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Joined", function(player: Player)
		task.spawn(load, player)
	end))
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Leaving", function(player: Player)
		if loaded[player] then
			Progression.Save(Progression, player, true)
		end
		loaded[player] = nil
		dirty[player] = nil
	end))
end

function Progression.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	if customStore then
		moduleContext.Logger:Info("Using a custom progression store")
	end
	if cfg.AutoSaveInterval > 0 and cfg.Storage ~= "None" then
		moduleContext.Trove:Add(task.spawn(function()
			while true do
				task.wait(cfg.AutoSaveInterval)
				for player in table.clone(dirty) do
					if loaded[player] then
						Progression.Save(Progression, player, false)
					end
				end
			end
		end))
	end
end

-- Runs on framework shutdown (game:BindToClose): save everyone and release locks.
function Progression.Stop(_self: any)
	for player in table.clone(loaded) do
		Progression.Save(Progression, player, true)
	end
end

function Progression.Destroy(_self: any)
	loaded = {}
	dirty = {}
	context = nil
end

return Progression
