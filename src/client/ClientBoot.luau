--!strict
--[[
	ClientBoot
	Boots HorrorKit on a client:
	  1. Waits (with a timeout, never forever) for the server's runtime folder
	     and its HK_Ready attribute.
	  2. Decodes the public config the server published.
	  3. Starts a client Kernel with the controllers found in Controllers.

	The client never receives the full GameProfile. Controllers read the
	public config from context.State:Get("HorrorKit.PublicConfig").
	Client controllers present and predict; they are never the source of
	truth for gameplay (see docs/RemoteCommunication.md).
]]

local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- Bootstrap.client waits for game.Loaded before requiring this module, so the
-- initial ReplicatedStorage contents are guaranteed to exist here.
local HorrorKit = ReplicatedStorage.HorrorKit
local Constants = require(HorrorKit.Constants.Constants)
local Kernel = require(HorrorKit.Core.Kernel)
local Logger = require(HorrorKit.Core.Logger)
local ModuleLoader = require(HorrorKit.Core.ModuleLoader)

export type Options = {
	ControllersContainer: Instance?,
	RuntimeParent: Instance?,
	Timeout: number?,
	Logger: Logger.Logger?,
	DecodeJson: ((text: string) -> any)?,
	-- Register built-in controllers in HorrorKitClient.Core (default true).
	IncludeBuiltins: boolean?,
}

export type BootResult = {
	Success: boolean,
	Error: string?,
	Kernel: Kernel.Kernel?,
	PublicConfig: { [string]: any }?,
}

local PUBLIC_CONFIG_KEY = "HorrorKit.PublicConfig"

local ClientBoot = {}
ClientBoot.PUBLIC_CONFIG_KEY = PUBLIC_CONFIG_KEY

-- Waits until the attribute is truthy or the deadline passes.
local function waitForAttribute(instance: Instance, attribute: string, timeout: number): boolean
	if instance:GetAttribute(attribute) == true then
		return true
	end
	local deadline = os.clock() + timeout
	while os.clock() < deadline do
		task.wait(0.1)
		if instance:GetAttribute(attribute) == true then
			return true
		end
	end
	return false
end

function ClientBoot.Run(options: Options?): BootResult
	local opts: Options = options or {}
	local runtime = Constants.Runtime
	local timeout = opts.Timeout or runtime.ClientReadyTimeout
	local logger: Logger.Logger = opts.Logger or Logger.new()
	local bootLog = logger:Scope("ClientBoot")

	local parent = opts.RuntimeParent or ReplicatedStorage
	local folder = parent:WaitForChild(runtime.FolderName, timeout)
	if not folder then
		local message = string.format("Server runtime folder not found after %d seconds", timeout)
		bootLog:Error(message)
		return { Success = false, Error = message }
	end
	if not waitForAttribute(folder, runtime.ReadyAttribute, timeout) then
		local message = string.format("Server did not report ready within %d seconds", timeout)
		bootLog:Error(message)
		return { Success = false, Error = message }
	end

	local serverVersion = folder:GetAttribute(runtime.VersionAttribute)
	if serverVersion ~= Constants.FRAMEWORK_VERSION then
		bootLog:Warn("Server runs HorrorKit %s but client has %s", tostring(serverVersion), Constants.FRAMEWORK_VERSION)
	end

	local decode = opts.DecodeJson or function(text: string): any
		return HttpService:JSONDecode(text)
	end
	local rawConfig = folder:GetAttribute(runtime.PublicConfigAttribute)
	local ok, publicConfig = pcall(decode, if type(rawConfig) == "string" then rawConfig else "{}")
	if not ok or type(publicConfig) ~= "table" then
		local message = "Could not decode public config: " .. tostring(publicConfig)
		bootLog:Error(message)
		return { Success = false, Error = message }
	end

	local kernel = Kernel.new({
		Environment = Constants.Environment.Client,
		Logger = logger,
	})
	kernel.State:Set(PUBLIC_CONFIG_KEY, table.freeze(publicConfig))

	local loadErrors: { string } = {}
	local function loadContainer(container: Instance)
		local loaded = ModuleLoader.LoadFromContainer(container)
		for _, message in loaded.Errors do
			table.insert(loadErrors, message)
			bootLog:Error(message)
		end
		for _, definition in loaded.Definitions do
			kernel:RegisterModule(definition)
		end
	end
	-- Built-in client controllers (RemoteClient).
	if opts.IncludeBuiltins ~= false then
		loadContainer(script.Parent.Core)
	end
	if opts.ControllersContainer then
		loadContainer(opts.ControllersContainer)
	end

	local report = kernel:Start()
	for _, message in loadErrors do
		table.insert(report.Errors, message)
	end
	local success = report.Success and #loadErrors == 0
	return {
		Success = success,
		Error = if success then nil else table.concat(report.Errors, "; "),
		Kernel = kernel,
		PublicConfig = publicConfig,
	}
end

return table.freeze(ClientBoot)
