--[[
	Runtime
	Runs HorrorKit source files, unmodified, under Lune.

	It reads the Rojo sourcemap (sourcemap.json, produced by
	`rojo sourcemap default.project.json`) and builds a fake DataModel of
	FakeInstances with the same tree Rojo would create in Studio. Each
	ModuleScript remembers its file path; `require(moduleScript)` loads that
	file with `script`, `require`, `game`, `Instance` and `task` injected, the
	same globals the code sees inside Roblox.

	Each Runtime has its own module cache, so tests do not share state.

	Usage:
		local runtime = Runtime.new()
		local Kernel = runtime:require("ReplicatedStorage.HorrorKit.Core.Kernel")
		runtime:runScript("ServerScriptService.HorrorKitServer.Bootstrap")
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local serde = require("@lune/serde")
local task = require("@lune/task")

local FakeInstance = require("./FakeInstance")

local Runtime = {}
Runtime.__index = Runtime

local SOURCEMAP_PATH = "sourcemap.json"

local cachedSourcemap

local function loadSourcemap()
	if not cachedSourcemap then
		if not fs.isFile(SOURCEMAP_PATH) then
			error("sourcemap.json not found. Run tools/Scripts/test.sh (it runs rojo sourcemap first).")
		end
		cachedSourcemap = serde.decode("json", fs.readFile(SOURCEMAP_PATH))
	end
	return cachedSourcemap
end

local function sourcePath(node)
	for _, path in node.filePaths or {} do
		if string.match(path, "%.luau?$") then
			return path
		end
	end
	return nil
end

local function build(node, parent)
	local instance = FakeInstance.new(node.className, node.name)
	local path = sourcePath(node)
	if path then
		instance._FilePath = path
	end
	instance.Parent = parent
	for _, child in node.children or {} do
		build(child, instance)
	end
	return instance
end

--[[
	Creates a fresh runtime.
	options.Environment: "Server" (default) or "Client", controls RunService.
]]
function Runtime.new(options)
	options = options or {}
	local self = setmetatable({}, Runtime)
	self._cache = {}
	self._loading = {}
	self.closeCallbacks = {}
	self.environment = options.Environment or "Server"

	local services = {}
	local runtime = self

	local game
	game = FakeInstance.new("DataModel", "Game", {
		GetService = function(_, name)
			local service = services[name] or game:FindFirstChild(name)
			if not service then
				error("Runtime: service '" .. tostring(name) .. "' is not modelled in tests", 2)
			end
			return service
		end,
		BindToClose = function(_, callback)
			table.insert(runtime.closeCallbacks, callback)
		end,
		IsLoaded = function()
			return true
		end,
	})
	game.Loaded = FakeInstance.makeSignal()

	local sourcemap = loadSourcemap()
	for _, child in sourcemap.children or {} do
		build(child, game)
	end

	local httpService = FakeInstance.new("HttpService", "HttpService", {
		JSONEncode = function(_, value)
			return serde.encode("json", value)
		end,
		JSONDecode = function(_, text)
			return serde.decode("json", text)
		end,
	})
	services.HttpService = httpService

	local isServer = self.environment == "Server"
	services.RunService = FakeInstance.new("RunService", "RunService", {
		IsServer = function()
			return isServer
		end,
		IsClient = function()
			return not isServer
		end,
		IsStudio = function()
			return false
		end,
	})

	self.game = game
	self.services = services
	self.Instance = table.freeze({
		new = function(className, parent)
			local instance = FakeInstance.new(className)
			if parent then
				instance.Parent = parent
			end
			return instance
		end,
	})
	return self
end

-- Finds an instance by dotted path from the DataModel, e.g. "ReplicatedStorage.HorrorKit.Core".
function Runtime:find(path)
	local current = self.game
	for segment in string.gmatch(path, "[^%.]+") do
		current = current:FindFirstChild(segment)
		if not current then
			error("Runtime:find could not resolve '" .. path .. "' at '" .. segment .. "'", 2)
		end
	end
	return current
end

function Runtime:_environment(scriptInstance)
	local runtime = self
	return {
		script = scriptInstance,
		game = self.game,
		workspace = nil,
		Instance = self.Instance,
		task = task,
		require = function(target)
			return runtime:requireInstance(target)
		end,
	}
end

function Runtime:_load(instance)
	local path = instance._FilePath
	local source = fs.readFile(path)
	local chunk = luau.load(source, {
		debugName = path,
		environment = self:_environment(instance),
	})
	return chunk
end

-- Roblox-style require of a ModuleScript FakeInstance. Results are cached.
function Runtime:requireInstance(target)
	if not FakeInstance.is(target) or not target:IsA("ModuleScript") then
		error("Attempted to call require with invalid argument(s).", 2)
	end
	local cached = self._cache[target]
	if cached then
		return cached.value
	end
	if self._loading[target] then
		error("Requested module was required recursively: " .. target:GetFullName(), 2)
	end
	self._loading[target] = true
	local ok, result = pcall(function()
		local results = table.pack(self:_load(target)())
		if results.n ~= 1 then
			error("Module code did not return exactly one value: " .. target:GetFullName(), 0)
		end
		return results[1]
	end)
	self._loading[target] = nil
	if not ok then
		error(result, 0)
	end
	self._cache[target] = { value = result }
	return result
end

-- require by dotted DataModel path.
function Runtime:require(path)
	return self:requireInstance(self:find(path))
end

-- Runs a Script or LocalScript by dotted path, like Roblox would at startup.
function Runtime:runScript(path)
	local instance = self:find(path)
	if not (instance:IsA("Script") or instance:IsA("LocalScript")) then
		error(path .. " is not a Script or LocalScript", 2)
	end
	return self:_load(instance)()
end

-- Simulates server shutdown: runs every BindToClose callback.
function Runtime:close()
	for _, callback in self.closeCallbacks do
		callback()
	end
end

return Runtime
