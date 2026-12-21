--!strict
--[[
	RemoteManager (server, built-in, enabled by default)
	The only way HorrorKit modules talk to clients. Every remote is declared
	by the server with a payload schema and a rate limit; every client
	request is checked before a handler runs:

		1. sender is a tracked player (PlayerManager, when enabled)
		2. remote accepts client traffic (ClientCanFire / function)
		3. per-player rate limit (token bucket)
		4. argument count <= declared Args
		5. every argument matches its Schema
		6. handler runs protected; errors are logged, never sent to the client

	Rejected requests are dropped silently for the client and counted in
	GetStats(). The handler always receives the Player from Roblox, never a
	player passed in the payload.

	Remotes live in ReplicatedStorage.HorrorKitRemotes. Declare remotes in your
	module's Init; declarations lock when RemoteManager starts (after every
	Init), so remotes cannot be created later at runtime.

	Usage (Dependencies = { "RemoteManager" }):
		function Door:Init(context)
			local remotes = context.GetModule("RemoteManager")
			remotes:DeclareEvent("Door.Open", {
				ClientCanFire = true,
				Args = { Schema.Instance({ ClassName = "BasePart" }) },
				RateLimit = { Rate = 2, Burst = 4 },
			})
			remotes:OnServerEvent("Door.Open", function(player, door) ... end)
			remotes:DeclareEvent("Door.Opened") -- server -> client only
		end
		remotes:FireAllClients("Door.Opened", door)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local Constants = require(HorrorKit.Constants.Constants)
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local EventManager = require(HorrorKit.Core.EventManager)
local RateLimiter = require(HorrorKit.Utilities.RateLimiter)
local Schema = require(HorrorKit.Utilities.Schema)

export type RateLimitOptions = { Rate: number, Burst: number? }

export type EventOptions = {
	ClientCanFire: boolean?,
	Args: { Schema.SchemaNode }?,
	RateLimit: RateLimitOptions?,
}

export type FunctionOptions = {
	Args: { Schema.SchemaNode }?,
	RateLimit: RateLimitOptions?,
}

type Declaration = {
	Name: string,
	Kind: "Event" | "Function",
	ClientCanFire: boolean,
	Args: { Schema.SchemaNode },
	Limiter: RateLimiter.RateLimiter?,
	Instance: Instance,
	Handler: ((player: Player, ...any) -> ...any)?,
}

local DEFAULT_RATE: RateLimitOptions = { Rate = 10, Burst = 20 }

local context: CoreTypes.ModuleContext? = nil
local folder: Folder? = nil
local declarations: { [string]: Declaration } = {}
local locked = false
local stats: { [string]: number } = {}
local warned: { [string]: boolean } = {}

local RemoteManager = {
	Name = "RemoteManager",
	EnabledByDefault = true,
	OptionalDependencies = { "PlayerManager" },
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

local function count(reason: string)
	stats[reason] = (stats[reason] or 0) + 1
end

local function reject(declaration: Declaration, player: Player, reason: string, detail: string?)
	count(reason)
	local key = declaration.Name .. "|" .. tostring(player.UserId) .. "|" .. reason
	-- Warn once per player/remote/reason so a spamming client cannot flood the log.
	if not warned[key] then
		warned[key] = true
		ctx().Logger:Warn(
			"Rejected %s from %s: %s%s",
			declaration.Name,
			player.Name,
			reason,
			if detail then " (" .. detail .. ")" else ""
		)
	end
end

-- Runs the validation pipeline. Returns true when the request may proceed.
local function admit(declaration: Declaration, player: any, ...: any): boolean
	if typeof(player) ~= "Instance" or not player:IsA("Player") then
		count("InvalidSender")
		return false
	end
	local moduleContext = ctx()
	if moduleContext.HasModule("PlayerManager") and not moduleContext.GetModule("PlayerManager"):IsActive(player) then
		reject(declaration, player, "UntrackedPlayer")
		return false
	end
	if declaration.Kind == "Event" and not declaration.ClientCanFire then
		reject(declaration, player, "ClientNotAllowed")
		return false
	end
	local limiter = declaration.Limiter
	if limiter and not limiter:Check(player) then
		reject(declaration, player, "RateLimited")
		return false
	end
	local argCount = select("#", ...)
	if argCount > #declaration.Args then
		reject(declaration, player, "TooManyArguments", string.format("%d > %d", argCount, #declaration.Args))
		return false
	end
	for index, schema in declaration.Args do
		local ok, errors = Schema.Validate(schema, (select(index, ...)), "arg" .. index)
		if not ok then
			reject(declaration, player, "InvalidArguments", table.concat(errors, "; "))
			return false
		end
	end
	return true
end

local function declare(name: string, kind: "Event" | "Function", options: EventOptions?): Declaration
	assert(context and folder, "RemoteManager is not initialized")
	if locked then
		error("Remote '" .. name .. "' must be declared during Init (declarations are locked)", 3)
	end
	assert(EventManager.IsValidName(name), "Remote name must be 'Domain.Action', got " .. tostring(name))
	assert(declarations[name] == nil, "Remote '" .. name .. "' is already declared")
	local opts: EventOptions = options or {}
	local args: { Schema.SchemaNode } = opts.Args or {}
	local clientCanFire = kind == "Function" or opts.ClientCanFire == true
	local limiter: RateLimiter.RateLimiter? = nil
	if clientCanFire then
		local rate = opts.RateLimit or DEFAULT_RATE
		limiter = RateLimiter.new({ Rate = rate.Rate, Burst = rate.Burst })
	end
	local instance = Instance.new(if kind == "Event" then "RemoteEvent" else "RemoteFunction")
	instance.Name = name
	local declaration: Declaration = {
		Name = name,
		Kind = kind,
		ClientCanFire = clientCanFire,
		Args = args,
		Limiter = limiter,
		Instance = instance,
		Handler = nil,
	}
	declarations[name] = declaration

	if kind == "Event" then
		local remote = instance :: RemoteEvent
		ctx().Trove:Add(remote.OnServerEvent:Connect(function(player: Player, ...: any)
			if not admit(declaration, player, ...) then
				return
			end
			local handler = declaration.Handler
			if not handler then
				count("NoHandler")
				return
			end
			local ok, err = xpcall(handler, debug.traceback, player, ...)
			if not ok then
				count("HandlerError")
				ctx().Logger:Error("Handler for %s failed: %s", name, tostring(err))
			else
				count("Accepted")
			end
		end))
	else
		local remote = instance :: RemoteFunction
		remote.OnServerInvoke = function(player: Player, ...: any): ...any
			if not admit(declaration, player, ...) then
				return nil
			end
			local handler = declaration.Handler
			if not handler then
				count("NoHandler")
				return nil
			end
			local results = table.pack(xpcall(handler, debug.traceback, player, ...))
			if not results[1] then
				count("HandlerError")
				ctx().Logger:Error("Handler for %s failed: %s", name, tostring(results[2]))
				return nil
			end
			count("Accepted")
			return table.unpack(results, 2, results.n)
		end
	end
	instance.Parent = folder
	return declaration
end

function RemoteManager.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	declarations = {}
	locked = false
	stats = {}
	warned = {}
	local existing = ReplicatedStorage:FindFirstChild(Constants.Runtime.RemotesFolderName)
	if existing then
		existing:Destroy()
	end
	local newFolder = Instance.new("Folder")
	newFolder.Name = Constants.Runtime.RemotesFolderName
	newFolder.Parent = ReplicatedStorage
	folder = newFolder
	moduleContext.Trove:Add(newFolder)

	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Leaving", function(player: Player)
		for _, declaration in declarations do
			if declaration.Limiter then
				declaration.Limiter:Forget(player)
			end
		end
	end))
end

function RemoteManager.Start(_self: any, _moduleContext: CoreTypes.ModuleContext)
	locked = true
end

function RemoteManager.Destroy(_self: any)
	declarations = {}
	folder = nil
	context = nil
end

-- Declares a RemoteEvent. ClientCanFire = false (default) makes it server -> client only.
function RemoteManager.DeclareEvent(_self: any, name: string, options: EventOptions?)
	declare(name, "Event", options)
end

-- Declares a RemoteFunction the client may invoke. Server -> client invokes are not supported (unsafe).
function RemoteManager.DeclareFunction(_self: any, name: string, options: FunctionOptions?)
	declare(name, "Function", options :: any)
end

local function getDeclaration(name: string, kind: "Event" | "Function"): Declaration
	local declaration = declarations[name]
	if not declaration then
		error("Remote '" .. tostring(name) .. "' is not declared", 3)
	end
	if declaration.Kind ~= kind then
		error("Remote '" .. name .. "' is not a " .. kind, 3)
	end
	return declaration
end

-- Sets the handler for client -> server events. One handler per remote.
function RemoteManager.OnServerEvent(_self: any, name: string, handler: (player: Player, ...any) -> ())
	local declaration = getDeclaration(name, "Event")
	assert(declaration.ClientCanFire, "Remote '" .. name .. "' does not accept client events (set ClientCanFire)")
	assert(declaration.Handler == nil, "Remote '" .. name .. "' already has a handler")
	declaration.Handler = handler
end

-- Sets the handler for a RemoteFunction. Return values are sent to the client.
function RemoteManager.SetFunctionHandler(_self: any, name: string, handler: (player: Player, ...any) -> ...any)
	local declaration = getDeclaration(name, "Function")
	assert(declaration.Handler == nil, "Remote '" .. name .. "' already has a handler")
	declaration.Handler = handler
end

function RemoteManager.FireClient(_self: any, name: string, player: Player, ...: any)
	local declaration = getDeclaration(name, "Event");
	(declaration.Instance :: RemoteEvent):FireClient(player, ...)
end

function RemoteManager.FireClients(_self: any, name: string, players: { Player }, ...: any)
	local declaration = getDeclaration(name, "Event")
	for _, player in players do
		(declaration.Instance :: RemoteEvent):FireClient(player, ...)
	end
end

function RemoteManager.FireAllClients(_self: any, name: string, ...: any)
	local declaration = getDeclaration(name, "Event");
	(declaration.Instance :: RemoteEvent):FireAllClients(...)
end

function RemoteManager.IsDeclared(_self: any, name: string): boolean
	return declarations[name] ~= nil
end

-- Counters by outcome: Accepted, RateLimited, InvalidArguments, TooManyArguments,
-- ClientNotAllowed, UntrackedPlayer, InvalidSender, NoHandler, HandlerError.
function RemoteManager.GetStats(_self: any): { [string]: number }
	return table.clone(stats)
end

return RemoteManager
