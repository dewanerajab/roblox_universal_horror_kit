--!strict
--[[
	ServerBoot
	Boots HorrorKit on the server. Bootstrap.server.luau calls Run(); tests
	call it with their own profile and module container.

	Steps:
	  1. Validate the GameProfile. An invalid profile stops the boot with every
	     validation error listed (nothing is half-started).
	  2. Create the Logger and ConfigManager from the profile.
	  3. Register built-in services (Core/Services), then discover and
	     register modules from the Modules container.
	  4. Start the Kernel (dependency resolution, Init, Start).
	  5. Publish the runtime handshake for clients (RuntimePublisher).
	  6. Bind Kernel:Stop to server shutdown.
]]

local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local ConfigManager = require(HorrorKit.Core.ConfigManager)
local Constants = require(HorrorKit.Constants.Constants)
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Kernel = require(HorrorKit.Core.Kernel)
local Logger = require(HorrorKit.Core.Logger)
local ModuleLoader = require(HorrorKit.Core.ModuleLoader)
local RuntimePublisher = require(script.Parent.RuntimePublisher)

export type Options = {
	Profile: { [string]: any },
	ModulesContainer: Instance?,
	-- Extra modules registered in addition to the container (tests, plugins).
	Modules: { CoreTypes.ModuleDefinition }?,
	-- Register the built-in services in Core/Services (default true).
	IncludeServices: boolean?,
	RuntimeParent: Instance?,
	Logger: Logger.Logger?,
	EncodeJson: ((value: any) -> string)?,
	BindToClose: ((callback: () -> ()) -> ())?,
}

export type BootResult = {
	Kernel: Kernel.Kernel,
	Config: ConfigManager.ConfigManager,
	Report: CoreTypes.KernelReport,
	LoadErrors: { string },
	RuntimeFolder: Folder,
}

local ServerBoot = {}

function ServerBoot.Run(options: Options): BootResult
	local valid, errors = ConfigManager.Validate(options.Profile)
	if not valid then
		error(
			string.format(
				"[%s] GameProfile is invalid; server not started:\n  %s",
				Constants.FRAMEWORK_NAME,
				table.concat(errors, "\n  ")
			),
			0
		)
	end
	local config = ConfigManager.new(options.Profile)

	local logger: Logger.Logger = options.Logger or Logger.new({ Level = config:Get("Logging.Level") })
	local bootLog = logger:Scope("ServerBoot")
	bootLog:Info(
		"HorrorKit %s booting profile '%s' (%s)",
		Constants.FRAMEWORK_VERSION,
		config:Get("Name"),
		config:Get("GameMode")
	)

	local kernel = Kernel.new({
		Environment = Constants.Environment.Server,
		Config = config,
		Logger = logger,
	})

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
	-- Built-in services (PlayerManager, SessionManager, RemoteManager, MapRegistry).
	if options.IncludeServices ~= false then
		loadContainer(script.Parent.Services)
	end
	if options.ModulesContainer then
		loadContainer(options.ModulesContainer)
	end
	local extraModules: { CoreTypes.ModuleDefinition } = options.Modules or {}
	for _, definition in extraModules do
		kernel:RegisterModule(definition)
	end

	local report = kernel:Start()
	for _, message in loadErrors do
		table.insert(report.Errors, message)
	end
	if #loadErrors > 0 then
		report.Success = false
	end

	local encode = options.EncodeJson or function(value: any): string
		return HttpService:JSONEncode(value)
	end
	local runtimeFolder = RuntimePublisher.Publish(
		options.RuntimeParent or ReplicatedStorage,
		config,
		kernel:GetState() == Constants.KernelState.Running,
		encode
	)

	local bindToClose = options.BindToClose or function(callback: () -> ())
		game:BindToClose(callback)
	end
	bindToClose(function()
		kernel:Stop()
	end)

	return {
		Kernel = kernel,
		Config = config,
		Report = report,
		LoadErrors = loadErrors,
		RuntimeFolder = runtimeFolder,
	}
end

return table.freeze(ServerBoot)
