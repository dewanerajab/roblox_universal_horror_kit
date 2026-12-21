-- Unit tests: Logger, EventManager, StateManager, ConfigManager
return function(t)
	local describe, it, expect = t.describe, t.it, t.expect
	local runtime = t.newRuntime()
	local Logger = runtime:require("ReplicatedStorage.HorrorKit.Core.Logger")
	local EventManager = runtime:require("ReplicatedStorage.HorrorKit.Core.EventManager")
	local StateManager = runtime:require("ReplicatedStorage.HorrorKit.Core.StateManager")
	local ConfigManager = runtime:require("ReplicatedStorage.HorrorKit.Core.ConfigManager")

	local function memoryLogger(level)
		local logger = Logger.new({ Level = level or "Debug", UseDefaultSink = false })
		local records = {}
		logger:AddSink(function(record)
			table.insert(records, record)
		end)
		return logger, records
	end

	describe("Logger", function()
		it("filters by level and formats arguments", function()
			local logger, records = memoryLogger("Info")
			local scoped = logger:Scope("Test")
			scoped:Debug("hidden")
			scoped:Info("count=%d", 3)
			scoped:Warn("careful")
			expect(#records).toBe(2)
			expect(records[1].Message).toBe("count=3")
			expect(records[1].Scope).toBe("Test")
			expect(records[2].Level).toBe("Warn")
		end)

		it("shares level changes across scopes", function()
			local logger, records = memoryLogger("Error")
			local scoped = logger:Scope("A")
			scoped:Info("no")
			logger:SetLevel("Debug")
			scoped:Debug("yes")
			expect(#records).toBe(1)
			expect(scoped:GetLevel()).toBe("Debug")
		end)

		it("never throws on bad format strings or failing sinks", function()
			local logger, records = memoryLogger()
			logger:AddSink(function()
				error("sink failure")
			end)
			expect(function()
				logger:Info("%d apples", "not a number")
			end).never_toThrow()
			expect(records[1].Message).toContain("apples")
		end)

		it("rejects unknown levels", function()
			expect(function()
				Logger.new({ Level = "Loud" })
			end).toThrow("Unknown log level")
		end)
	end)

	describe("EventManager", function()
		it("publishes to subscribers", function()
			local events = EventManager.new()
			local got = nil
			events:Subscribe("Door.Opened", function(door, who)
				got = door .. ":" .. who
			end)
			events:Publish("Door.Opened", "D1", "P1")
			expect(got).toBe("D1:P1")
			expect(events:GetSubscriberCount("Door.Opened")).toBe(1)
		end)

		it("validates event names", function()
			local events = EventManager.new()
			expect(function()
				events:Publish("nodot", 1)
			end).toThrow("invalid event name")
			expect(EventManager.IsValidName("Fear.Changed")).toBe(true)
			expect(EventManager.IsValidName("Fear.")).toBe(false)
		end)

		it("enforces declarations in strict mode", function()
			local events = EventManager.new({ Strict = true })
			expect(function()
				events:Subscribe("Typo.Event", function() end)
			end).toThrow("was not declared")
			events:Declare("Real.Event")
			expect(function()
				events:Subscribe("Real.Event", function() end)
			end).never_toThrow()
		end)

		it("logs subscriber errors without stopping other subscribers", function()
			local logger, records = memoryLogger()
			local events = EventManager.new({ Logger = logger })
			local second = false
			events:Subscribe("A.B", function()
				error("listener exploded")
			end)
			events:Subscribe("A.B", function()
				second = true
			end)
			events:Publish("A.B")
			expect(second).toBe(true)
			expect(records[1].Level).toBe("Error")
			expect(records[1].Message).toContain("listener exploded")
		end)

		it("Once and Destroy release subscribers", function()
			local events = EventManager.new()
			local calls = 0
			events:Once("A.B", function()
				calls += 1
			end)
			events:Publish("A.B")
			events:Publish("A.B")
			expect(calls).toBe(1)
			events:Subscribe("A.C", function() end)
			events:Destroy()
			expect(function()
				events:Publish("A.C")
			end).toThrow("destroyed")
		end)
	end)

	describe("StateManager", function()
		it("stores values and notifies only on change", function()
			local state = StateManager.new()
			local keyChanges, allChanges = {}, 0
			state:OnChanged("Round.Time", function(new, old)
				table.insert(keyChanges, tostring(old) .. ">" .. tostring(new))
			end)
			state.Changed:Connect(function()
				allChanges += 1
			end)
			state:Set("Round.Time", 10)
			state:Set("Round.Time", 10)
			state:Update("Round.Time", function(v)
				return v - 1
			end)
			expect(state:Get("Round.Time")).toBe(9)
			expect(keyChanges).toEqual({ "nil>10", "10>9" })
			expect(allChanges).toBe(2)
			expect(state:Snapshot()).toEqual({ ["Round.Time"] = 9 })
		end)

		it("controls the game phase with the default transitions", function()
			local state = StateManager.new()
			local phases = {}
			state.PhaseChanged:Connect(function(new)
				table.insert(phases, new)
			end)
			expect(state:GetPhase()).toBe("Initializing")
			expect(state:SetPhase("Lobby")).toBe(true)
			local ok, reason = state:SetPhase("Ended")
			expect(ok).toBe(false)
			expect(reason).toContain("not allowed")
			expect(state:SetPhase("InProgress")).toBe(true)
			expect(phases).toEqual({ "Lobby", "InProgress" })
		end)

		it("accepts custom phases", function()
			local state = StateManager.new({
				Phases = { Initial = "Day", Transitions = { Day = { "Night" }, Night = { "Day" } } },
			})
			expect(state:GetPhase()).toBe("Day")
			expect(state:SetPhase("Night")).toBe(true)
		end)

		it("rejects invalid keys", function()
			local state = StateManager.new()
			expect(function()
				state:Set("", 1)
			end).toThrow("non-empty string")
		end)
	end)

	describe("ConfigManager", function()
		local minimal = { Name = "Test Game", Version = "1.0.0" }

		it("applies defaults and validates a minimal profile", function()
			local ok, errors = ConfigManager.Validate(minimal)
			expect(ok).toBe(true)
			expect(#errors).toBe(0)
			local config = ConfigManager.new(minimal)
			expect(config:Get("GameMode")).toBe("SinglePlayer")
			expect(config:Get("Settings.MaxPlayers")).toBe(1)
			expect(config:Get("Logging.Level")).toBe("Info")
		end)

		it("reports every invalid field", function()
			local ok, errors = ConfigManager.Validate({
				Name = "",
				Version = "abc",
				GameMode = "Battle",
				Modules = { AI = "yes" },
				Settings = { MaxPlayers = 0 },
				Public = { Secret = { nested = true } },
				Unknown = 1,
			})
			expect(ok).toBe(false)
			local joined = table.concat(errors, "\n")
			expect(joined).toContain("Name: must be at least 1 characters")
			expect(joined).toContain("Version: must be a version")
			expect(joined).toContain("GameMode: must be one of")
			expect(joined).toContain("Modules.AI: expected boolean")
			expect(joined).toContain("Settings.MaxPlayers: must be >= 1")
			expect(joined).toContain("Public.Secret: public values must be")
			expect(joined).toContain("Unknown: unknown field")
		end)

		it("rejects an incompatible framework version", function()
			local ok, errors = ConfigManager.Validate({ Name = "X", Version = "1.0.0", FrameworkVersion = "^2.0.0" })
			expect(ok).toBe(false)
			expect(errors[1]).toContain("profile requires framework ^2.0.0")
		end)

		it("rejects bad phase definitions", function()
			local ok, errors = ConfigManager.Validate({
				Name = "X",
				Version = "1.0.0",
				Phases = { Initial = "A", Transitions = { A = { "B" } } },
			})
			expect(ok).toBe(false)
			expect(table.concat(errors)).toContain("undeclared state")
		end)

		it("errors on creation with an invalid profile", function()
			expect(function()
				ConfigManager.new({ Name = 5 })
			end).toThrow("Invalid GameProfile")
		end)

		it("is immutable after creation", function()
			local config = ConfigManager.new({ Name = "X", Version = "1.0.0", Settings = { MaxPlayers = 4 } })
			expect(function()
				config:GetProfile().Settings.MaxPlayers = 99
			end).toThrow()
			expect(config:Get("Settings.MaxPlayers")).toBe(4)
		end)

		it("resolves module flags and settings", function()
			local config = ConfigManager.new({
				Name = "X",
				Version = "1.0.0",
				Modules = { Inventory = true, Combat = false },
				ModuleSettings = { Inventory = { Slots = 6 } },
			})
			expect(config:IsModuleEnabled("Inventory")).toBe(true)
			expect(config:IsModuleEnabled("Combat", true)).toBe(false)
			expect(config:IsModuleEnabled("Unlisted")).toBe(false)
			expect(config:IsModuleEnabled("Unlisted", true)).toBe(true)
			expect(config:GetModuleSettings("Inventory").Slots).toBe(6)
			expect(next(config:GetModuleSettings("Other"))).toBeNil()
			expect(config:GetListedModules()).toEqual({ "Combat", "Inventory" })
		end)

		it("exposes only public fields to clients", function()
			local config = ConfigManager.new({
				Name = "X",
				Version = "1.0.0",
				ModuleSettings = { AI = { SecretSeed = 1234 } },
				Public = { ShowTimer = true },
			})
			local public = config:GetPublicConfig()
			expect(public).toEqual({
				Name = "X",
				Version = "1.0.0",
				GameMode = "SinglePlayer",
				MaxPlayers = 1,
				Difficulty = "Normal",
				Public = { ShowTimer = true },
			})
		end)
	end)
end
