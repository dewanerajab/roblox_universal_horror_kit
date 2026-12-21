-- Unit tests: Kernel lifecycle, dependency handling, failure policies, cleanup
local task = require("@lune/task")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect
	local runtime = t.newRuntime()
	local Kernel = runtime:require("ReplicatedStorage.HorrorKit.Core.Kernel")
	local Logger = runtime:require("ReplicatedStorage.HorrorKit.Core.Logger")
	local ConfigManager = runtime:require("ReplicatedStorage.HorrorKit.Core.ConfigManager")
	local Schema = runtime:require("ReplicatedStorage.HorrorKit.Utilities.Schema")

	local function newKernel(options)
		options = options or {}
		local logger = Logger.new({ Level = "Debug", UseDefaultSink = false })
		local records = {}
		logger:AddSink(function(record)
			table.insert(records, record)
		end)
		options.Logger = logger
		options.Environment = options.Environment or "Test"
		return Kernel.new(options), records
	end

	-- A module that appends every lifecycle call to `log`.
	local function tracked(log, name, extra)
		local definition = {
			Name = name,
			Init = function(self, context)
				table.insert(log, name .. ".Init")
				self.context = context
			end,
			Start = function()
				table.insert(log, name .. ".Start")
			end,
			Stop = function()
				table.insert(log, name .. ".Stop")
			end,
			Destroy = function()
				table.insert(log, name .. ".Destroy")
			end,
		}
		for key, value in extra or {} do
			definition[key] = value
		end
		return definition
	end

	describe("Kernel lifecycle", function()
		it("runs Init for all, then Start for all, in dependency order", function()
			local log = {}
			local kernel = newKernel()
			kernel:RegisterModule(tracked(log, "Fear", { Dependencies = { "Sanity" } }))
			kernel:RegisterModule(tracked(log, "Sanity"))
			local report = kernel:Start()
			expect(report.Success).toBe(true)
			expect(report.Order).toEqual({ "Sanity", "Fear" })
			expect(log).toEqual({ "Sanity.Init", "Fear.Init", "Sanity.Start", "Fear.Start" })
			expect(kernel:GetState()).toBe("Running")
			expect(kernel:GetModuleState("Fear")).toBe("Started")
		end)

		it("stops and destroys in reverse order", function()
			local log = {}
			local kernel = newKernel()
			kernel:RegisterModule(tracked(log, "A"))
			kernel:RegisterModule(tracked(log, "B", { Dependencies = { "A" } }))
			kernel:Start()
			table.clear(log)
			local errors = kernel:Stop()
			expect(#errors).toBe(0)
			expect(log).toEqual({ "B.Stop", "A.Stop", "B.Destroy", "A.Destroy" })
			expect(kernel:GetModuleState("A")).toBe("Destroyed")
			expect(kernel:GetState()).toBe("Stopped")
		end)

		it("prevents double start, late registration and double stop", function()
			local log = {}
			local kernel, records = newKernel()
			kernel:RegisterModule(tracked(log, "A"))
			local first = kernel:Start()
			local second = kernel:Start()
			expect(second == first).toBe(true)
			expect(#log).toBe(2)
			local warned = false
			for _, record in records do
				if string.find(record.Message, "more than once", 1, true) then
					warned = true
				end
			end
			expect(warned).toBe(true)
			expect(function()
				kernel:RegisterModule({ Name = "Late" })
			end).toThrow("after the Kernel has started")
			kernel:Stop()
			expect(#kernel:Stop()).toBe(0)
			expect(log).toEqual({ "A.Init", "A.Start", "A.Stop", "A.Destroy" })
		end)

		it("errors when Start is re-entered from a module", function()
			local kernel = newKernel()
			local caught = nil
			kernel:RegisterModule({
				Name = "Evil",
				Init = function()
					local ok, err = pcall(function()
						kernel:Start()
					end)
					caught = if ok then nil else err
				end,
			})
			kernel:Start()
			expect(tostring(caught)).toContain("already starting")
		end)

		it("rejects duplicate module names", function()
			local kernel = newKernel()
			kernel:RegisterModule({ Name = "A" })
			expect(function()
				kernel:RegisterModule({ Name = "A" })
			end).toThrow("already registered")
		end)

		it("publishes state changes and kernel events", function()
			local kernel = newKernel()
			local changes, started = {}, nil
			kernel.Events:Subscribe("Kernel.ModuleStateChanged", function(name, new)
				table.insert(changes, name .. ":" .. new)
			end)
			kernel.Events:Subscribe("Kernel.Started", function(report)
				started = report
			end)
			kernel:RegisterModule({ Name = "A" })
			kernel:Start()
			expect(changes).toEqual({ "A:Initializing", "A:Initialized", "A:Starting", "A:Started" })
			expect(started.Success).toBe(true)
		end)
	end)

	describe("Kernel module context", function()
		it("gives each module scoped services and declared dependencies only", function()
			local kernel = newKernel()
			local seen = {}
			kernel:RegisterModule({ Name = "Sanity", Value = 42 })
			kernel:RegisterModule({ Name = "Other" })
			kernel:RegisterModule({
				Name = "Fear",
				Dependencies = { "Sanity" },
				OptionalDependencies = { "Audio" },
				Init = function(_, context)
					seen.name = context.Name
					seen.env = context.Environment
					seen.scope = context.Logger:GetScope()
					seen.sanity = context.GetModule("Sanity").Value
					seen.hasAudio = context.HasModule("Audio")
					seen.audio = context.GetModule("Audio")
					seen.undeclared = select(2, pcall(context.GetModule, "Other"))
					seen.frozen = table.isfrozen(context)
				end,
			})
			kernel:Start()
			expect(seen.name).toBe("Fear")
			expect(seen.env).toBe("Test")
			expect(seen.scope).toBe("Fear")
			expect(seen.sanity).toBe(42)
			expect(seen.hasAudio).toBe(false)
			expect(seen.audio).toBeNil()
			expect(tostring(seen.undeclared)).toContain("without declaring it as a dependency")
			expect(seen.frozen).toBe(true)
		end)

		it("cleans each module Trove after Destroy", function()
			local kernel = newKernel()
			local signalFired = 0
			local cleaned = false
			kernel:RegisterModule({
				Name = "A",
				Init = function(_, context)
					context.Trove:Add(context.Events:Subscribe("Test.Ping", function()
						signalFired += 1
					end))
					context.Trove:Add(function()
						cleaned = true
					end)
				end,
			})
			kernel:Start()
			kernel.Events:Publish("Test.Ping")
			local events = kernel.Events
			expect(events:GetSubscriberCount("Test.Ping")).toBe(1)
			kernel:Stop()
			expect(cleaned).toBe(true)
			expect(signalFired).toBe(1)
		end)

		it("passes validated module settings from the GameProfile", function()
			local config = ConfigManager.new({
				Name = "X",
				Version = "1.0.0",
				Modules = { Inventory = true },
				ModuleSettings = { Inventory = { Slots = 6 } },
			})
			local kernel = newKernel({ Config = config })
			local slots = nil
			kernel:RegisterModule({
				Name = "Inventory",
				SettingsSchema = Schema.Record({ Slots = Schema.Number({ Integer = true, Min = 1 }) }),
				Init = function(_, context)
					slots = context.Settings.Slots
				end,
			})
			local report = kernel:Start()
			expect(report.Success).toBe(true)
			expect(slots).toBe(6)
		end)

		it("fails a module whose settings do not match its schema", function()
			local config = ConfigManager.new({
				Name = "X",
				Version = "1.0.0",
				Modules = { Inventory = true, Shop = true },
				ModuleSettings = { Inventory = { Slots = -1 } },
			})
			local kernel = newKernel({ Config = config })
			kernel:RegisterModule({
				Name = "Inventory",
				SettingsSchema = Schema.Record({ Slots = Schema.Number({ Min = 1 }) }),
			})
			kernel:RegisterModule({ Name = "Shop", Dependencies = { "Inventory" } })
			local report = kernel:Start()
			expect(report.Success).toBe(false)
			expect(report.Failed.Inventory).toContain("ModuleSettings.Inventory.Slots: must be >= 1")
			expect(report.Skipped.Shop).toContain("dependency 'Inventory' failed")
		end)
	end)

	describe("Kernel enabling and dependencies", function()
		it("uses the GameProfile to enable modules (opt-in)", function()
			local config = ConfigManager.new({
				Name = "X",
				Version = "1.0.0",
				Modules = { AI = true, Combat = false, Typo = true },
			})
			local kernel = newKernel({ Config = config })
			kernel:RegisterModule({ Name = "AI" })
			kernel:RegisterModule({ Name = "Combat" })
			kernel:RegisterModule({ Name = "Unlisted" })
			kernel:RegisterModule({ Name = "AlwaysOn", EnabledByDefault = true })
			local report = kernel:Start()
			expect(report.Started).toEqual({ "AI", "AlwaysOn" })
			expect(report.Disabled).toEqual({ "Combat", "Unlisted" })
			expect(report.UnknownProfileModules).toEqual({ "Typo" })
			expect(kernel:GetModuleState("Combat")).toBe("Disabled")
		end)

		it("without a config, runs modules unless EnabledByDefault is false", function()
			local kernel = newKernel()
			kernel:RegisterModule({ Name = "A" })
			kernel:RegisterModule({ Name = "B", EnabledByDefault = false })
			local report = kernel:Start()
			expect(report.Started).toEqual({ "A" })
			expect(report.Disabled).toEqual({ "B" })
		end)

		it("skips dependents of disabled modules without failing", function()
			local kernel = newKernel({
				IsModuleEnabled = function(definition)
					return definition.Name ~= "Sanity"
				end,
			})
			kernel:RegisterModule({ Name = "Sanity" })
			kernel:RegisterModule({ Name = "Hallucination", Dependencies = { "Sanity" } })
			local report = kernel:Start()
			expect(report.Success).toBe(true)
			expect(report.Skipped.Hallucination).toContain("disabled module 'Sanity'")
			expect(kernel:GetModuleState("Hallucination")).toBe("Skipped")
		end)

		it("reports missing dependencies as errors", function()
			local kernel = newKernel()
			kernel:RegisterModule({ Name = "A", Dependencies = { "Ghost" } })
			kernel:RegisterModule({ Name = "B" })
			local report = kernel:Start()
			expect(report.Success).toBe(false)
			expect(report.Started).toEqual({ "B" })
			expect(report.Errors[1]).toContain("missing module 'Ghost'")
		end)

		it("reports circular dependencies and keeps unrelated modules running", function()
			local kernel = newKernel()
			kernel:RegisterModule({ Name = "A", Dependencies = { "B" } })
			kernel:RegisterModule({ Name = "B", Dependencies = { "A" } })
			kernel:RegisterModule({ Name = "C" })
			local report = kernel:Start()
			expect(report.Success).toBe(false)
			expect(report.Started).toEqual({ "C" })
			expect(report.Errors[1]).toContain("Circular dependency: A -> B -> A")
			expect(kernel:GetModuleState("A")).toBe("Skipped")
		end)
	end)

	describe("Kernel failure handling", function()
		it("Isolate: a failing Init skips its dependents, others continue", function()
			local log = {}
			local kernel = newKernel({ FailurePolicy = "Isolate" })
			kernel:RegisterModule(tracked(log, "Base", {
				Init = function()
					error("init exploded")
				end,
			}))
			kernel:RegisterModule(tracked(log, "Child", { Dependencies = { "Base" } }))
			kernel:RegisterModule(tracked(log, "Free"))
			local report = kernel:Start()
			expect(report.Success).toBe(false)
			expect(report.State).toBe("Running")
			expect(report.Failed.Base).toContain("init exploded")
			expect(report.Skipped.Child).toContain("dependency 'Base' failed")
			expect(report.Started).toEqual({ "Free" })
			expect(log).toEqual({ "Free.Init", "Free.Start" })
			expect(kernel:GetModuleState("Base")).toBe("Failed")
		end)

		it("Isolate: a failing Start destroys itself and initialized dependents", function()
			local log = {}
			local kernel = newKernel()
			kernel:RegisterModule(tracked(log, "Base", {
				Start = function()
					error("start exploded")
				end,
			}))
			kernel:RegisterModule(tracked(log, "Child", { Dependencies = { "Base" } }))
			local report = kernel:Start()
			expect(report.Failed.Base).toContain("start exploded")
			expect(report.Skipped.Child).toContain("dependency 'Base' failed")
			expect(log).toEqual({ "Base.Init", "Child.Init", "Base.Destroy", "Child.Destroy" })
			kernel:Stop()
			expect(#log).toBe(4) -- nothing is stopped or destroyed twice
		end)

		it("Abort: tears down everything already initialized", function()
			local log = {}
			local kernel = newKernel({ FailurePolicy = "Abort" })
			kernel:RegisterModule(tracked(log, "First"))
			kernel:RegisterModule(tracked(log, "Second", {
				Init = function()
					error("abort please")
				end,
			}))
			kernel:RegisterModule(tracked(log, "Third"))
			local report = kernel:Start()
			expect(report.Success).toBe(false)
			expect(report.State).toBe("Failed")
			expect(kernel:GetState()).toBe("Failed")
			expect(log).toEqual({ "First.Init", "First.Destroy" })
			expect(kernel:GetModuleState("Third")).toBe("Registered")
			expect(#report.Started).toBe(0)
		end)

		it("Abort during Start stops started modules first", function()
			local log = {}
			local kernel = newKernel({ FailurePolicy = "Abort" })
			kernel:RegisterModule(tracked(log, "First"))
			kernel:RegisterModule(tracked(log, "Second", {
				Start = function()
					error("late failure")
				end,
			}))
			kernel:Start()
			expect(log).toEqual({
				"First.Init",
				"Second.Init",
				"First.Start",
				"Second.Destroy",
				"First.Stop",
				"First.Destroy",
			})
		end)

		it("collects Stop and Destroy errors without stopping shutdown", function()
			local log = {}
			local kernel = newKernel()
			kernel:RegisterModule(tracked(log, "A"))
			kernel:RegisterModule(tracked(log, "B", {
				Stop = function()
					error("stop failed")
				end,
				Destroy = function()
					error("destroy failed")
				end,
			}))
			kernel:Start()
			table.clear(log)
			local errors = kernel:Stop()
			expect(#errors).toBe(2)
			expect(log).toEqual({ "A.Stop", "A.Destroy" })
			expect(kernel:GetModuleState("B")).toBe("Destroyed")
		end)

		it("warns about slow lifecycle calls", function()
			local kernel, records = newKernel({ SlowCallWarning = 0.01 })
			kernel:RegisterModule({
				Name = "Slow",
				Init = function()
					task.wait(0.05)
				end,
			})
			kernel:Start()
			local warned = false
			for _, record in records do
				if string.find(record.Message, "Slow.Init has been running", 1, true) then
					warned = true
				end
			end
			expect(warned).toBe(true)
		end)
	end)
end
