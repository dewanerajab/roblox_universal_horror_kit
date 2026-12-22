-- Integration tests: server boot, client handshake, shutdown, multi-module flow.
-- These run the real Bootstrap scripts and Core modules against a fake
-- DataModel built from the Rojo sourcemap.
local task = require("@lune/task")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	local function silentLogger(runtime)
		local Logger = runtime:require("ReplicatedStorage.HorrorKit.Core.Logger")
		local logger = Logger.new({ Level = "Debug", UseDefaultSink = false })
		local records = {}
		logger:AddSink(function(record)
			table.insert(records, record)
		end)
		return logger, records
	end

	describe("Server bootstrap", function()
		it("Bootstrap.server boots the default profile and publishes the runtime folder", function()
			local runtime = t.newRuntime()
			runtime:runScript("ServerScriptService.HorrorKitServer.Bootstrap")
			local folder = runtime:find("ReplicatedStorage.HorrorKitRuntime")
			expect(folder:GetAttribute("HK_Ready")).toBe(true)
			expect(folder:GetAttribute("HK_FrameworkVersion")).toBe("1.1.1")
			local public = runtime.services.HttpService:JSONDecode(folder:GetAttribute("HK_PublicConfig"))
			expect(public.Name).toBe("HorrorKit Default")
			expect(public.GameMode).toBe("SinglePlayer")
			expect(#runtime.closeCallbacks).toBe(1)
		end)

		it("refuses to boot with an invalid profile", function()
			local runtime = t.newRuntime()
			local ServerBoot = runtime:require("ServerScriptService.HorrorKitServer.Core.ServerBoot")
			expect(function()
				ServerBoot.Run({ Profile = { Name = "", Version = "x" }, BindToClose = function() end })
			end).toThrow("GameProfile is invalid; server not started")
			expect(runtime.game.ReplicatedStorage:FindFirstChild("HorrorKitRuntime")).toBeNil()
		end)

		it("never publishes server-only settings", function()
			local runtime = t.newRuntime()
			local logger = silentLogger(runtime)
			local ServerBoot = runtime:require("ServerScriptService.HorrorKitServer.Core.ServerBoot")
			local result = ServerBoot.Run({
				Profile = {
					Name = "Secret Test",
					Version = "1.0.0",
					ModuleSettings = { AI = { SpawnSeed = 987654 } },
					Public = { ShowTimer = true },
				},
				Logger = logger,
				BindToClose = function() end,
			})
			local raw = result.RuntimeFolder:GetAttribute("HK_PublicConfig")
			expect(string.find(raw, "987654", 1, true)).toBeNil()
			expect(raw).toContain("ShowTimer")
		end)

		it("registers modules from a container and stops them on server close", function()
			local runtime = t.newRuntime()
			local logger = silentLogger(runtime)
			local FakeInstance = require("../TestUtils/FakeInstance")
			local container = FakeInstance.new("Folder", "Modules")
			local alpha = FakeInstance.new("ModuleScript", "Alpha")
			alpha._FilePath = "tests/Fixtures/Modules/Alpha.luau"
			alpha.Parent = container
			local beta = FakeInstance.new("ModuleScript", "Beta")
			beta._FilePath = "tests/Fixtures/Modules/Beta.luau"
			beta.Parent = container

			local ServerBoot = runtime:require("ServerScriptService.HorrorKitServer.Core.ServerBoot")
			local result = ServerBoot.Run({
				Profile = { Name = "X", Version = "1.0.0", Modules = { Alpha = true, Beta = true } },
				ModulesContainer = container,
				IncludeServices = false,
				Logger = logger,
			})
			expect(result.Report.Success).toBe(true)
			expect(result.Report.Order).toEqual({ "Alpha", "Beta" })
			runtime:close()
			expect(result.Kernel:GetState()).toBe("Stopped")
			expect(result.Kernel:GetModuleState("Beta")).toBe("Destroyed")
		end)

		it("marks the runtime not ready when the kernel aborts", function()
			local runtime = t.newRuntime()
			local logger = silentLogger(runtime)
			local ServerBoot = runtime:require("ServerScriptService.HorrorKitServer.Core.ServerBoot")
			local result = ServerBoot.Run({
				Profile = { Name = "X", Version = "1.0.0", FailurePolicy = "Abort", Modules = { Bad = true } },
				Modules = {
					{
						Name = "Bad",
						Init = function()
							error("cannot init")
						end,
					},
				},
				Logger = logger,
				BindToClose = function() end,
			})
			expect(result.Report.State).toBe("Failed")
			expect(result.RuntimeFolder:GetAttribute("HK_Ready")).toBe(false)
		end)
	end)

	describe("Client bootstrap", function()
		it("Bootstrap.client starts after the server is ready", function()
			local runtime = t.newRuntime()
			runtime:runScript("ServerScriptService.HorrorKitServer.Bootstrap")
			expect(function()
				runtime:runScript("StarterPlayer.StarterPlayerScripts.HorrorKitClient.Bootstrap")
			end).never_toThrow()
		end)

		it("receives the public config and starts client controllers", function()
			local runtime = t.newRuntime()
			local logger = silentLogger(runtime)
			runtime:runScript("ServerScriptService.HorrorKitServer.Bootstrap")
			local ClientBoot = runtime:require("StarterPlayer.StarterPlayerScripts.HorrorKitClient.ClientBoot")
			local result = ClientBoot.Run({ Logger = logger, Timeout = 1 })
			expect(result.Success).toBe(true)
			expect(result.PublicConfig.Name).toBe("HorrorKit Default")
			expect(result.Kernel.Environment).toBe("Client")
			expect(result.Kernel.State:Get(ClientBoot.PUBLIC_CONFIG_KEY).GameMode).toBe("SinglePlayer")
		end)

		it("waits for the server to become ready", function()
			local runtime = t.newRuntime()
			local logger = silentLogger(runtime)
			local ClientBoot = runtime:require("StarterPlayer.StarterPlayerScripts.HorrorKitClient.ClientBoot")
			task.delay(0.15, function()
				runtime:runScript("ServerScriptService.HorrorKitServer.Bootstrap")
			end)
			local result = ClientBoot.Run({ Logger = logger, Timeout = 2 })
			expect(result.Success).toBe(true)
		end)

		it("times out instead of waiting forever", function()
			local runtime = t.newRuntime()
			local logger, records = silentLogger(runtime)
			local ClientBoot = runtime:require("StarterPlayer.StarterPlayerScripts.HorrorKitClient.ClientBoot")
			local started = os.clock()
			local result = ClientBoot.Run({ Logger = logger, Timeout = 0.2 })
			expect(result.Success).toBe(false)
			expect(result.Error).toContain("not found after")
			expect(os.clock() - started < 2).toBe(true)
			expect(records[#records].Level).toBe("Error")
		end)

		it("times out when the folder exists but the server never becomes ready", function()
			local runtime = t.newRuntime()
			local logger = silentLogger(runtime)
			local folder = runtime.Instance.new("Folder", runtime.game.ReplicatedStorage)
			folder.Name = "HorrorKitRuntime"
			folder:SetAttribute("HK_Ready", false)
			local ClientBoot = runtime:require("StarterPlayer.StarterPlayerScripts.HorrorKitClient.ClientBoot")
			local result = ClientBoot.Run({ Logger = logger, Timeout = 0.2 })
			expect(result.Success).toBe(false)
			expect(result.Error).toContain("did not report ready")
		end)
	end)

	describe("Module composition", function()
		it("independent modules cooperate through events and state only", function()
			local runtime = t.newRuntime()
			local logger = silentLogger(runtime)
			local Kernel = runtime:require("ReplicatedStorage.HorrorKit.Core.Kernel")
			local ConfigManager = runtime:require("ReplicatedStorage.HorrorKit.Core.ConfigManager")
			local config = ConfigManager.new({
				Name = "Composition",
				Version = "1.0.0",
				Modules = { Sanity = true, Fear = true, Jumpscare = true },
				ModuleSettings = { Fear = { Threshold = 50 } },
			})
			local kernel = Kernel.new({ Config = config, Logger = logger, Environment = "Test" })

			local scares = {}
			kernel:RegisterModule({
				Name = "Fear",
				Init = function(self, context)
					self.threshold = context.Settings.Threshold
					context.Trove:Add(context.Events:Subscribe("Fear.Add", function(player, amount)
						local value = context.State:Update("Fear." .. player, function(current)
							return math.clamp((current or 0) + amount, 0, 100)
						end)
						if value >= self.threshold then
							context.Events:Publish("Fear.ThresholdReached", player, value)
						end
					end))
				end,
			})
			kernel:RegisterModule({
				Name = "Sanity",
				Dependencies = { "Fear" },
				Init = function(_, context)
					context.Trove:Add(context.State.Changed:Connect(function(key, value)
						local player = string.match(key, "^Fear%.(.+)$")
						if player then
							context.State:Set("Sanity." .. player, 100 - value)
						end
					end))
				end,
			})
			kernel:RegisterModule({
				Name = "Jumpscare",
				OptionalDependencies = { "Fear" },
				Init = function(_, context)
					context.Trove:Add(context.Events:Subscribe("Fear.ThresholdReached", function(player)
						table.insert(scares, player)
					end))
				end,
			})

			local report = kernel:Start()
			expect(report.Success).toBe(true)
			kernel.Events:Publish("Fear.Add", "P1", 30)
			kernel.Events:Publish("Fear.Add", "P1", 30)
			expect(kernel.State:Get("Fear.P1")).toBe(60)
			expect(kernel.State:Get("Sanity.P1")).toBe(40)
			expect(scares).toEqual({ "P1" })

			local events = kernel.Events
			expect(events:GetSubscriberCount("Fear.Add")).toBe(1)
			kernel:Stop()
			expect(kernel:GetState()).toBe("Stopped")
		end)
	end)
end
