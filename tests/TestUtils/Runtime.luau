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
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")
local task = require("@lune/task")

local FakeInstance = require("./FakeInstance")

local Runtime = {}
Runtime.__index = Runtime

local SOURCEMAP_PATH = "sourcemap.json"

-- Lune 0.10.4 mirrors CFrame.lookAt for some directions; Roblox does not.
function Runtime.lookAt(from, to)
	local direction = (to - from).Unit
	local yaw = math.atan2(-direction.X, -direction.Z)
	return roblox.CFrame.new(from)
		* roblox.CFrame.Angles(0, yaw, 0)
		* roblox.CFrame.Angles(math.asin(math.clamp(direction.Y, -1, 1)), 0, 0)
end
local CFrameGlobal = table.freeze(setmetatable({ lookAt = Runtime.lookAt }, { __index = roblox.CFrame }))

local cachedSourcemaps = {}

local function loadSourcemap(path)
	if not cachedSourcemaps[path] then
		if not fs.isFile(path) then
			error(path .. " not found. Run tools/Scripts/test.sh (it runs rojo sourcemap first).")
		end
		cachedSourcemaps[path] = serde.decode("json", fs.readFile(path))
	end
	return cachedSourcemaps[path]
end

-- File paths in a sourcemap are relative to its project folder.
local function sourcePath(node, folder)
	for _, path in node.filePaths or {} do
		if string.match(path, "%.luau?$") then
			return folder .. path
		end
	end
	return nil
end

local function build(node, parent, folder)
	local instance = FakeInstance.new(node.className, node.name)
	local path = sourcePath(node, folder)
	if path then
		instance._FilePath = path
	end
	instance.Parent = parent
	for _, child in node.children or {} do
		build(child, instance, folder)
	end
	return instance
end

--[[
	Creates a fresh runtime.
	options.Environment: "Server" (default) or "Client", controls RunService.
	options.Sourcemap: another project's sourcemap, e.g. a game under games/.
	options.Geometry: true makes workspace:Raycast hit the parts in the workspace
	(boxes only); otherwise it returns nil unless runtime.raycastHandler is set.
]]
function Runtime.new(options)
	options = options or {}
	local self = setmetatable({}, Runtime)
	self._cache = {}
	self._loading = {}
	self.closeCallbacks = {}
	self.environment = options.Environment or "Server"
	self._options = options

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
	game.JobId = options.JobId or "test-job"
	-- A public server; a reserved server has an id and owner 0.
	game.PrivateServerId = options.PrivateServerId or ""
	game.PrivateServerOwnerId = 0

	local sourcemapPath = options.Sourcemap or SOURCEMAP_PATH
	local folder = string.match(sourcemapPath, "^(.*/)") or ""
	for _, child in loadSourcemap(sourcemapPath).children or {} do
		build(child, game, folder)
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

	services.UserInputService = FakeInstance.new("UserInputService", "UserInputService")
	services.UserInputService.InputBegan = FakeInstance.makeSignal()

	local workspace = FakeInstance.new("Workspace", "Workspace")
	workspace.Parent = game
	services.Workspace = workspace

	self.game = game
	self.services = services
	self.workspace = workspace
	self.localPlayer = nil
	self.network = { toClients = {}, toServer = {} }
	self._playerIds = 0

	self.moves = {}
	self.soundsPlayed = {}
	self.tweens = {}
	self.raycastHandler = nil

	self:_installPlayers()
	self:_installCollectionService()
	self:_installWorldServices()

	self.Instance = table.freeze({
		new = function(className, parent)
			local instance = runtime:_newInstance(className)
			if parent then
				instance.Parent = parent
			end
			return instance
		end,
	})
	return self
end

-- Network copy: tables are deep-copied, functions dropped, like Roblox remotes.
local function networkCopy(value, seen)
	local kind = type(value)
	if kind == "function" or kind == "thread" then
		return nil
	end
	if kind ~= "table" or FakeInstance.is(value) then
		return value
	end
	seen = seen or {}
	if seen[value] then
		error("Remote payload contains a cyclic table", 0)
	end
	seen[value] = true
	local result = {}
	for key, inner in value do
		result[networkCopy(key, seen)] = networkCopy(inner, seen)
	end
	seen[value] = nil
	return result
end

local function copyArgs(...)
	local args = table.pack(...)
	for index = 1, args.n do
		args[index] = networkCopy(args[index])
	end
	return args
end

function Runtime:_newInstance(className)
	local instance = self:_createInstance(className)
	FakeInstance.setFactory(instance, function(name)
		return self:_newInstance(name)
	end)
	return instance
end

function Runtime:_createInstance(className)
	local runtime = self
	if className == "Humanoid" then
		local humanoid
		humanoid = FakeInstance.new("Humanoid", "Humanoid", {
			MoveTo = function(_, position)
				humanoid._moveTarget = position
				table.insert(runtime.moves, { humanoid = humanoid, target = position })
			end,
		})
		humanoid.Health = 100
		humanoid.MaxHealth = 100
		humanoid.WalkSpeed = 16
		humanoid.MoveDirection = roblox.Vector3.new(0, 0, 0)
		humanoid.JumpHeight = 7.2
		humanoid.JumpPower = 50
		humanoid.HipHeight = 2
		humanoid.RigType = roblox.Enum.HumanoidRigType.R15
		humanoid.Jump = false
		return humanoid
	elseif className == "Sound" then
		local sound
		sound = FakeInstance.new("Sound", "Sound", {
			Play = function()
				sound.IsPlaying = true
				sound._plays += 1
				table.insert(runtime.soundsPlayed, sound)
			end,
			Stop = function()
				sound.IsPlaying = false
			end,
		})
		sound._plays = 0
		sound.IsPlaying = false
		sound.Volume = 0.5
		sound.PlaybackSpeed = 1
		sound.Looped = false
		sound.Ended = FakeInstance.makeSignal()
		return sound
	elseif className == "RemoteEvent" then
		local remote
		remote = FakeInstance.new("RemoteEvent", "RemoteEvent", {
			FireClient = function(_, player, ...)
				local args = copyArgs(...)
				table.insert(runtime.network.toClients, { remote = remote.Name, player = player, args = args })
				if player == runtime.localPlayer then
					remote.OnClientEvent:Fire(table.unpack(args, 1, args.n))
				end
			end,
			FireAllClients = function(_, ...)
				local args = copyArgs(...)
				table.insert(runtime.network.toClients, { remote = remote.Name, player = "all", args = args })
				if runtime.localPlayer then
					remote.OnClientEvent:Fire(table.unpack(args, 1, args.n))
				end
			end,
			FireServer = function(_, ...)
				assert(runtime.localPlayer, "FireServer needs runtime.localPlayer")
				local args = copyArgs(...)
				table.insert(runtime.network.toServer, { remote = remote.Name, args = args })
				remote.OnServerEvent:Fire(runtime.localPlayer, table.unpack(args, 1, args.n))
			end,
		})
		remote.OnServerEvent = FakeInstance.makeSignal()
		remote.OnClientEvent = FakeInstance.makeSignal()
		return remote
	elseif className == "RemoteFunction" then
		local remote
		remote = FakeInstance.new("RemoteFunction", "RemoteFunction", {
			InvokeServer = function(_, ...)
				assert(runtime.localPlayer, "InvokeServer needs runtime.localPlayer")
				local callback = remote.OnServerInvoke
				assert(callback, "OnServerInvoke is not set")
				local args = copyArgs(...)
				local results = copyArgs(callback(runtime.localPlayer, table.unpack(args, 1, args.n)))
				return table.unpack(results, 1, results.n)
			end,
		})
		return remote
	elseif className == "Part" or className == "MeshPart" then
		local part
		part = FakeInstance.new(className, className, {
			SetNetworkOwner = function(_, owner)
				part._networkOwner = owner or "server"
			end,
		})
		FakeInstance.addMethods(part, {
			GetPivot = function()
				return part.CFrame
			end,
			PivotTo = function(_, cframe)
				part.CFrame = cframe
			end,
		})
		part.Position = roblox.Vector3.new(0, 0, 0)
		part.CFrame = roblox.CFrame.new()
		part.Size = roblox.Vector3.new(2, 2, 1)
		part.Touched = FakeInstance.makeSignal()
		part.Anchored = false
		part.Transparency = 0
		part.CanQuery = true
		part.CanCollide = true
		part.CanTouch = true
		return part
	elseif className == "Model" then
		local model
		model = FakeInstance.new("Model", "Model", {
			-- Axis-aligned to the world; enough for parts that are not turned.
			GetBoundingBox = function()
				local low, high
				for _, descendant in model:GetDescendants() do
					if descendant:IsA("BasePart") then
						local a = descendant.CFrame.Position - descendant.Size / 2
						local b = descendant.CFrame.Position + descendant.Size / 2
						low = if low then low:Min(a) else a
						high = if high then high:Max(b) else b
					end
				end
				if not low then
					return model._pivot, roblox.Vector3.new(0, 0, 0)
				end
				return roblox.CFrame.new((low + high) / 2), high - low
			end,
			GetPivot = function()
				return model._pivot or roblox.CFrame.new()
			end,
			PivotTo = function(_, cframe)
				local old = model._pivot
				model._pivot = cframe
				-- Parts keep their offset from the pivot; the root sits on it.
				for _, descendant in model:GetDescendants() do
					if descendant:IsA("BasePart") then
						if descendant.Name == "HumanoidRootPart" then
							descendant.Position = cframe.Position
							descendant.CFrame = cframe
						else
							local moved = cframe * old:Inverse() * descendant.CFrame
							descendant.CFrame = moved
							descendant.Position = moved.Position
						end
					end
				end
			end,
		})
		model._pivot = roblox.CFrame.new()
		model.Archivable = true
		return model
	elseif className == "TextButton" then
		local button = FakeInstance.new("TextButton")
		button.Activated = FakeInstance.makeSignal()
		return button
	elseif className == "Attachment" then
		local attachment = FakeInstance.new("Attachment")
		attachment.WorldPosition = roblox.Vector3.new(0, 0, 0)
		return attachment
	elseif className == "PointLight" or className == "SpotLight" then
		local light = FakeInstance.new(className, className)
		light.Enabled = true
		light.Brightness = 1
		return light
	elseif className == "ProximityPrompt" then
		local prompt = FakeInstance.new("ProximityPrompt")
		prompt.Triggered = FakeInstance.makeSignal()
		return prompt
	end
	return FakeInstance.new(className)
end

function Runtime:_installWorldServices()
	local runtime = self
	local lighting = FakeInstance.new("Lighting", "Lighting")
	lighting.ClockTime = 14
	lighting.Brightness = 2
	lighting.FogStart = 0
	lighting.FogEnd = 100000
	lighting.FogColor = roblox.Color3.new(0.75, 0.75, 0.75)
	lighting.Ambient = roblox.Color3.new(0, 0, 0)
	lighting.OutdoorAmbient = roblox.Color3.new(0.5, 0.5, 0.5)
	lighting.ExposureCompensation = 0
	lighting.Parent = self.game
	self.services.Lighting = lighting

	local soundService = FakeInstance.new("SoundService", "SoundService")
	soundService.Parent = self.game
	self.services.SoundService = soundService

	local serverStorage = FakeInstance.new("ServerStorage", "ServerStorage")
	serverStorage.Parent = self.game
	self.services.ServerStorage = serverStorage

	-- Only the failure signal; tests that teleport give PlaceTravel a transport.
	local teleportService = FakeInstance.new("TeleportService", "TeleportService")
	teleportService.TeleportInitFailed = FakeInstance.makeSignal()
	self.services.TeleportService = teleportService

	-- Tweens apply their goals immediately when played.
	self.services.TweenService = FakeInstance.new("TweenService", "TweenService", {
		Create = function(_, instance, info, goals)
			local tween = { Completed = FakeInstance.makeSignal(), Instance = instance, Info = info, Goals = goals }
			function tween.Play()
				for key, value in goals do
					instance[key] = value
				end
				table.insert(runtime.tweens, tween)
				tween.Completed:Fire()
			end
			function tween.Cancel() end
			function tween.Destroy() end
			return setmetatable(tween, {
				__index = function(_, key)
					if key == "Play" or key == "Cancel" or key == "Destroy" then
						return function()
							tween[key]()
						end
					end
					return nil
				end,
			})
		end,
	})

	-- DataStores: runtime.dataStores[name][key] holds saved values (deep
	-- copies, like Roblox). Pass options.DataStores to share them between
	-- runtimes (two servers). runtime.dataStoreFailures makes the next N calls error.
	self.dataStores = self._options.DataStores or {}
	self.dataStoreFailures = 0
	self.dataStoreCalls = 0
	local function copy(value)
		return if type(value) == "table" then networkCopy(value) else value
	end
	local function storeFor(name)
		local data = runtime.dataStores[name] or {}
		runtime.dataStores[name] = data
		local function call()
			runtime.dataStoreCalls += 1
			if runtime.dataStoreFailures > 0 then
				runtime.dataStoreFailures -= 1
				error("simulated DataStore failure")
			end
		end
		return FakeInstance.new("DataStore", name, {
			GetAsync = function(_, key)
				call()
				return copy(data[key])
			end,
			SetAsync = function(_, key, value)
				call()
				data[key] = copy(value)
			end,
			UpdateAsync = function(_, key, transform)
				call()
				local result = transform(copy(data[key]))
				if result ~= nil then
					data[key] = copy(result)
				end
				return copy(result)
			end,
		})
	end
	-- PathfindingService: straight 3-waypoint paths unless runtime.pathHandler(start, goal)
	-- returns a list of positions (or nil for "no path").
	self.pathsComputed = 0
	-- runtime.chat.Open: the chat window can be read; Messages: system messages shown.
	local chat = { Open = true, Messages = {} }
	self.chat = chat
	self.services.StarterGui = FakeInstance.new("StarterGui", "StarterGui", {
		GetCoreGuiEnabled = function()
			return true
		end,
		GetCore = function(_, name)
			assert(name == "ChatActive", "Runtime: GetCore(" .. tostring(name) .. ") is not modelled")
			return chat.Open
		end,
	})
	self.services.TextChatService = FakeInstance.new("TextChatService", "TextChatService", {
		CanUserChatAsync = function()
			return true
		end,
	})
	local channels = FakeInstance.new("Folder", "TextChannels")
	channels.Parent = self.services.TextChatService
	FakeInstance.new("TextChannel", "RBXGeneral", {
		DisplaySystemMessage = function(_, text)
			table.insert(chat.Messages, text)
		end,
	}).Parent =
		channels

	self.services.PathfindingService = FakeInstance.new("PathfindingService", "PathfindingService", {
		CreatePath = function(_, params)
			local path =
				{ Params = params, Status = roblox.Enum.PathStatus.NoPath, Blocked = FakeInstance.makeSignal() }
			local waypoints = {}
			function path.ComputeAsync(_, start, goal)
				runtime.pathsComputed += 1
				local points
				if runtime.pathHandler then
					points = runtime.pathHandler(start, goal)
				else
					points = { start, start:Lerp(goal, 0.5), goal }
				end
				waypoints = {}
				if points then
					for _, position in points do
						table.insert(waypoints, { Position = position, Action = roblox.Enum.PathWaypointAction.Walk })
					end
					path.Status = roblox.Enum.PathStatus.Success
				else
					path.Status = roblox.Enum.PathStatus.NoPath
				end
			end
			function path.GetWaypoints()
				return waypoints
			end
			return path
		end,
	})
	self.services.DataStoreService = FakeInstance.new("DataStoreService", "DataStoreService", {
		GetDataStore = function(_, name)
			return storeFor(name)
		end,
	})

	local workspaceMethods = {
		Raycast = function(_, origin, direction, params)
			if runtime.raycastHandler then
				return runtime.raycastHandler(origin, direction, params)
			end
			if runtime._options.Geometry then
				return runtime:_raycastParts(origin, direction, params)
			end
			return nil
		end,
		-- Compares the box around each part, so a turned part counts as bigger.
		GetPartBoundsInBox = function(workspace, cframe, size)
			local found = {}
			for _, part in workspace:GetDescendants() do
				if part:IsA("BasePart") and part.CanQuery then
					local apart = false
					local offset = part.CFrame.Position - cframe.Position
					for _, axis in { "X", "Y", "Z" } do
						local half = part.Size / 2
						local reach = math.abs(part.CFrame.RightVector[axis]) * half.X
							+ math.abs(part.CFrame.UpVector[axis]) * half.Y
							+ math.abs(part.CFrame.LookVector[axis]) * half.Z
						apart = apart or math.abs(offset[axis]) >= reach + size[axis] / 2
					end
					if not apart then
						table.insert(found, part)
					end
				end
			end
			return found
		end,
	}
	FakeInstance.addMethods(self.workspace, workspaceMethods)
	local camera = FakeInstance.new("Camera", "Camera")
	camera.CameraType = roblox.Enum.CameraType.Custom
	camera.CFrame = roblox.CFrame.new()
	camera.FieldOfView = 70
	camera.ViewportSize = roblox.Vector2.new(1920, 1080)
	camera.CameraSubject = nil
	camera.Parent = self.workspace
	self.workspace.CurrentCamera = camera
end

-- Nearest box hit by a ray. Like Roblox, a ray starting inside a part misses it.
function Runtime:_raycastParts(origin, direction, params)
	local nearest, hitPart = 1, nil
	for _, part in self.workspace:GetDescendants() do
		if part:IsA("BasePart") and part.CanQuery then
			local excluded = false
			for _, instance in params.FilterDescendantsInstances do
				if part == instance or part:IsDescendantOf(instance) then
					excluded = true
					break
				end
			end
			if not excluded then
				local from = part.CFrame:PointToObjectSpace(origin)
				local along = part.CFrame:VectorToObjectSpace(direction)
				local enter, leave = -math.huge, math.huge
				for _, axis in { "X", "Y", "Z" } do
					local half = part.Size[axis] / 2
					if math.abs(along[axis]) < 1e-6 then
						if math.abs(from[axis]) > half then
							enter = math.huge
						end
					else
						local a = (-half - from[axis]) / along[axis]
						local b = (half - from[axis]) / along[axis]
						enter, leave = math.max(enter, math.min(a, b)), math.min(leave, math.max(a, b))
					end
				end
				if enter >= 0 and enter <= leave and enter <= nearest then
					nearest, hitPart = enter, part
				end
			end
		end
	end
	if not hitPart then
		return nil
	end
	return { Instance = hitPart, Position = origin + direction * nearest, Distance = direction.Magnitude * nearest }
end

function Runtime:_installPlayers()
	local players = FakeInstance.new("Players", "Players", {
		GetPlayers = function(service)
			local list = {}
			for _, child in service:GetChildren() do
				if child.ClassName == "Player" then
					table.insert(list, child)
				end
			end
			return list
		end,
		GetPlayerFromCharacter = function(service, character)
			for _, child in service:GetChildren() do
				if child.Character ~= nil and child.Character == character then
					return child
				end
			end
			return nil
		end,
		GetPlayerByUserId = function(service, userId)
			for _, child in service:GetChildren() do
				if child.UserId == userId then
					return child
				end
			end
			return nil
		end,
	})
	players.PlayerAdded = FakeInstance.makeSignal()
	players.PlayerRemoving = FakeInstance.makeSignal()
	players.Parent = self.game
	self.services.Players = players
	self.kicked = {}
end

--[[
	Adds a player as if they joined. Options: Name, UserId, Local (sets
	runtime.localPlayer and Players.LocalPlayer). Returns the Player.
]]
function Runtime:addPlayer(options)
	options = options or {}
	self._playerIds += 1
	local runtime = self
	local player
	player = FakeInstance.new("Player", options.Name or ("Player" .. self._playerIds), {
		Kick = function(_, message)
			table.insert(runtime.kicked, { player = player, message = message })
			runtime:removePlayer(player)
		end,
		LoadCharacterAsync = function()
			local character = runtime:_newInstance("Model")
			character.Name = player.Name
			local root = runtime:_newInstance("Part")
			root.Name = "HumanoidRootPart"
			root.Parent = character
			local humanoid = runtime:_newInstance("Humanoid")
			humanoid.Parent = character
			character.Parent = runtime.workspace
			player.Character = character
			player.CharacterAdded:Fire(character)
			return character
		end,
	})
	player.UserId = options.UserId or (1000 + self._playerIds)
	player.DisplayName = options.DisplayName or player.Name
	player.CharacterAdded = FakeInstance.makeSignal()
	local playerGui = FakeInstance.new("PlayerGui", "PlayerGui")
	playerGui.Parent = player
	if options.Local then
		self.localPlayer = player
		self.services.Players.LocalPlayer = player
	end
	player.Parent = self.services.Players
	self.services.Players.PlayerAdded:Fire(player)
	return player
end

-- Places the player's character root at `position` (Vector3), creating the character if needed.
function Runtime:placeCharacter(player, position)
	if not player.Character then
		player:LoadCharacterAsync()
	end
	player.Character.HumanoidRootPart.Position = position
	player.Character:PivotTo(roblox.CFrame.new(position))
end

function Runtime:removePlayer(player)
	if player.Parent == nil then
		return
	end
	self.services.Players.PlayerRemoving:Fire(player)
	player.Parent = nil
end

function Runtime:_installCollectionService()
	local game = self.game
	local addedSignals, removedSignals = {}, {}
	local function signalFor(map, tag)
		if not map[tag] then
			map[tag] = FakeInstance.makeSignal()
		end
		return map[tag]
	end
	local function inGame(instance)
		return instance == game or instance:IsDescendantOf(game)
	end
	local function each(instance, callback)
		callback(instance)
		for _, descendant in instance:GetDescendants() do
			callback(descendant)
		end
	end

	FakeInstance.addHook(function(instance, oldParent, newParent, tag, added)
		if tag then
			if inGame(instance) then
				signalFor(if added then addedSignals else removedSignals, tag):Fire(instance)
			end
			return
		end
		local wasIn = oldParent ~= nil and inGame(oldParent)
		local isIn = newParent ~= nil and inGame(newParent)
		if wasIn == isIn then
			return
		end
		each(instance, function(item)
			for _, itemTag in item:GetTags() do
				signalFor(if isIn then addedSignals else removedSignals, itemTag):Fire(item)
			end
		end)
	end)

	local service = FakeInstance.new("CollectionService", "CollectionService", {
		GetTagged = function(_, tag)
			local result = {}
			for _, descendant in game:GetDescendants() do
				if descendant:HasTag(tag) then
					table.insert(result, descendant)
				end
			end
			return result
		end,
		GetInstanceAddedSignal = function(_, tag)
			return signalFor(addedSignals, tag)
		end,
		GetInstanceRemovedSignal = function(_, tag)
			return signalFor(removedSignals, tag)
		end,
		AddTag = function(_, instance, tag)
			instance:AddTag(tag)
		end,
		RemoveTag = function(_, instance, tag)
			instance:RemoveTag(tag)
		end,
		HasTag = function(_, instance, tag)
			return instance:HasTag(tag)
		end,
	})
	self.services.CollectionService = service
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
		workspace = self.workspace,
		Instance = self.Instance,
		Vector3 = roblox.Vector3,
		CFrame = CFrameGlobal,
		Color3 = roblox.Color3,
		UDim = roblox.UDim,
		UDim2 = roblox.UDim2,
		Vector2 = roblox.Vector2,
		Enum = roblox.Enum,
		TweenInfo = table.freeze({
			new = function(time, style, direction)
				return { Time = time or 1, EasingStyle = style, EasingDirection = direction }
			end,
		}),
		RaycastParams = table.freeze({
			new = function()
				return { FilterDescendantsInstances = {}, FilterType = nil, IgnoreWater = false }
			end,
		}),
		task = task,
		typeof = function(value)
			if FakeInstance.is(value) then
				return "Instance"
			end
			return typeof(value)
		end,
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
