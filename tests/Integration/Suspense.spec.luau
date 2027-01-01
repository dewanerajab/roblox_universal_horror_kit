-- Suspense with the real EventDirector, Encounters, Traces, Fear, Entities, Objectives and Atmosphere.
local roblox = require("@lune/roblox")
local Vector3 = roblox.Vector3
local CFrame = roblox.CFrame

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	local function boot(settings, modules, moduleSettings)
		local runtime = t.newRuntime({})
		local folder = runtime.Instance.new("Folder")
		folder.Name = "HorrorKitEntities"
		folder.Parent = runtime.services.ServerStorage
		local model = runtime.Instance.new("Model")
		model.Name = "Monster"
		local root = runtime.Instance.new("Part")
		root.Name = "HumanoidRootPart"
		root.Parent = model
		runtime.Instance.new("Humanoid").Parent = model
		model.Parent = folder

		local enabled = { Suspense = true, EventDirector = true, Encounters = true }
		for _, name in modules or {} do
			enabled[name] = true
		end
		local all = { AutoTick = false, Seed = 4, BuildTime = 80, ReliefTime = 30, PeakDelay = 2 }
		for key, value in settings or {} do
			all[key] = value
		end
		local every = {
			Suspense = all,
			EventDirector = { AutoTick = false, Interval = 5, Events = { Small = {}, Big = { Weight = 0 } } },
			Encounters = { AutoTick = false },
			Fear = { AutoTick = false },
			Entities = { Types = { Monster = { Template = "Monster" } } },
			Proximity = { AutoTick = false },
			Traces = { AutoTick = false },
			Objectives = {
				List = { { Id = "A", Text = "A" }, { Id = "B", Text = "B" }, { Id = "C", Text = "C", Optional = true } },
			},
			Atmosphere = { Presets = { Dark = { Brightness = 0 }, Dusk = { Brightness = 1 } } },
		}
		for key, value in moduleSettings or {} do
			every[key] = value
		end
		for name in every do
			if not enabled[name] then
				every[name] = nil
			end
		end
		local env = { runtime = runtime, warnings = "", phases = {}, ran = {} }
		local logger = runtime:require("ReplicatedStorage.HorrorKit.Core.Logger").new({ UseDefaultSink = false })
		logger:AddSink(function(record)
			if record.Level == "Warn" then
				env.warnings ..= record.Message .. "\n"
			end
		end)
		local result = runtime:require("ServerScriptService.HorrorKitServer.Core.ServerBoot").Run({
			Profile = { Name = "Suspense", Version = "1.0.0", Modules = enabled, ModuleSettings = every },
			ModulesContainer = runtime:find("ServerScriptService.HorrorKitServer.Modules"),
			Logger = logger,
		})
		expect(result.Report.Failed).toEqual({})
		function env.get(name)
			return result.Kernel:GetModule(name)
		end
		env.suspense = env.get("Suspense")
		local director = env.get("EventDirector")
		for _, name in { "Small", "Big" } do
			director:RegisterEvent(name, function()
				table.insert(env.ran, name)
			end)
		end
		result.Kernel.Events:Subscribe("Suspense.PhaseChanged", function(phase, previous, reason)
			table.insert(env.phases, { phase, previous, reason })
		end)
		env.publish = function(...)
			result.Kernel.Events:Publish(...)
		end
		env.player = runtime:addPlayer({ Name = "Citra" })
		runtime:placeCharacter(env.player, Vector3.new(0, 3, 0))
		-- Runs until the limit, or until the phase changes; returns the seconds.
		function env.pass(limit, untilChange)
			local before = #env.phases
			for step = 1, limit * 2 do
				env.suspense:Tick(0.5)
				director:Tick(0.5)
				if untilChange and #env.phases > before then
					return step / 2
				end
			end
			return limit
		end
		function env.last()
			return env.phases[#env.phases]
		end
		return env
	end

	describe("Suspense", function()
		it("builds, peaks with an event, and lets the players rest", function()
			local env = boot({ PeakEvents = { { Event = "Big" } } })
			local director = env.get("EventDirector")
			expect(env.suspense:GetPhase()).toBe("Build")
			env.pass(40)
			expect(director:GetTension() > 38 and director:GetTension() < 42).toBe(true)
			expect(env.get("Encounters"):GetPressure() > 0.3).toBe(true)
			local built = 40 + env.pass(60, true)
			expect(built > 78 and built < 82).toBe(true)
			expect(env.last()).toEqual({ "Peak", "Build", "Tension" })
			env.pass(3)
			expect(env.ran[#env.ran]).toBe("Big")
			local small = #env.ran
			expect(small > 5).toBe(true) -- the director went on meanwhile
			expect(3 + env.pass(60, true)).toBe(10) -- MinPeak, as it had its moment
			expect(env.last()).toEqual({ "Relief", "Peak", "Done" })
			small = #env.ran
			expect(director:IsPaused()).toBe(true)
			expect(env.get("Encounters"):IsPaused()).toBe(true)
			env.pass(29)
			expect(#env.ran).toBe(small) -- nothing happened in the relief
			expect(env.pass(60, true)).toBe(1)
			expect(env.suspense:GetTension() < 10).toBe(true)
			expect(env.last()).toEqual({ "Build", "Relief", "Rested" })
			expect(director:IsPaused()).toBe(false)
		end)

		it("a peak in which nothing happens still ends", function()
			local env = boot()
			env.pass(100, true)
			expect(env.pass(100, true)).toBe(40)
			expect(env.last()[1]).toBe("Relief")
		end)

		it("a chase is a peak at once, and lasts as long as the chase", function()
			local env = boot({}, { "Entities" })
			local entity = env.get("Entities"):Spawn("Monster", CFrame.new(0, 3, 50))
			env.pass(5)
			env.get("Entities"):SetState(entity, "Chase")
			env.pass(1)
			expect(env.last()).toEqual({ "Peak", "Build", "Chase" })
			expect(env.suspense:GetTension() >= 80).toBe(true)
			env.pass(100)
			expect(env.suspense:GetPhase()).toBe("Peak")
			env.get("Entities"):SetState(entity, "Search")
			env.pass(1)
			expect(env.suspense:GetPhase()).toBe("Relief")
			env.get("Entities"):SetState(entity, "Chase") -- also out of a relief
			env.pass(1)
			expect(env.suspense:GetPhase()).toBe("Peak")
			expect(env.get("EventDirector"):IsPaused()).toBe(false)
		end)

		it("is slower for frightened players, and rests the overwhelmed", function()
			local function timeTo(fear)
				local env = boot({}, { "Fear" })
				env.get("Fear"):Set(env.player, fear)
				return env.pass(400, true), env.last()
			end
			local calm = timeTo(0)
			local afraid = timeTo(60)
			expect(calm < 60).toBe(true)
			expect(afraid > 95 and afraid < 120).toBe(true)
			local overwhelmed, phase = timeTo(95)
			expect(overwhelmed).toBe(10)
			expect(phase).toEqual({ "Relief", "Build", "Overwhelmed" })
		end)

		it("quickens as the game goes on", function()
			local env = boot({}, { "Objectives" })
			expect(env.suspense:GetProgress()).toBe(0)
			env.get("Objectives"):Complete("A")
			expect(env.suspense:GetProgress()).toBe(0.5)
			env.get("Objectives"):Complete("B")
			expect(env.pass(100, true)).toBe(40)
			env.suspense:SetProgress(0.25)
			expect(env.suspense:GetProgress()).toBe(0.25)

			local timed = boot({ SessionLength = 100 })
			timed.pass(50)
			expect(timed.suspense:GetProgress()).toBe(0.5)
			timed.publish("Session.Started")
			expect(timed.suspense:GetProgress()).toBe(0)
			expect(timed.suspense:GetTension()).toBe(0)
		end)

		it("keeps peak events for later in the game", function()
			local env = boot({ PeakEvents = { { Event = "Big", MinProgress = 0.5 } } })
			env.suspense:SetPhase("Peak")
			env.pass(5)
			expect(table.find(env.ran, "Big")).toBeNil()
			env.suspense:SetProgress(0.6)
			env.suspense:SetPhase("Peak")
			env.pass(5)
			expect(table.find(env.ran, "Big")).toBeTruthy()
		end)

		it("reacts to what happens, but not in a relief", function()
			local env = boot({ Stimuli = { ["Custom.Scare"] = 30, ["Jumpscare.Triggered"] = 0 } })
			env.publish("Custom.Scare")
			env.publish("Jumpscare.Triggered", env.player, "X")
			expect(env.suspense:GetTension()).toBe(30)
			env.publish("Combat.Damaged", { Id = 1 }, 5) -- a monster
			expect(env.suspense:GetTension()).toBe(30)
			env.publish("Combat.Damaged", env.player, 5)
			expect(env.suspense:GetTension()).toBe(40)
			env.suspense:SetPhase("Relief")
			env.pass(10)
			env.publish("Custom.Scare")
			expect(env.suspense:GetTension() < 10).toBe(true)
		end)

		it("changes the mood with the phase, quiets the traces, and lets go when switched off", function()
			local env = boot(
				{ Phases = { Peak = { Preset = "Dark" }, Relief = { Preset = "Dusk" } } },
				{ "Atmosphere", "Traces", "Proximity" }
			)
			env.suspense:SetPhase("Peak")
			expect(env.get("Atmosphere"):GetPreset()).toBe("Dark")
			expect(env.get("Traces"):IsEnabled()).toBe(true)
			env.suspense:SetPhase("Relief")
			expect(env.get("Atmosphere"):GetPreset()).toBe("Dusk")
			expect(env.get("Traces"):IsEnabled()).toBe(false)
			env.suspense:SetEnabled(false)
			expect(env.get("Traces"):IsEnabled()).toBe(true)
			expect(env.get("EventDirector"):IsPaused()).toBe(false)
			env.pass(100)
			expect(env.suspense:GetPhase()).toBe("Relief")
			env.get("Traces"):SetEnabled(false) -- the game's own choice is kept
			env.suspense:SetEnabled(true)
			env.suspense:SetPhase("Build")
			expect(env.get("Traces"):IsEnabled()).toBe(false)
		end)

		it("warns about names that do not exist", function()
			local env = boot({
				PeakEvents = { { Event = "Missing" } },
				Phases = { Peak = { Preset = "Nope", Ambient = "Silence" } },
			}, { "Atmosphere" })
			for _, expected in { "event 'Missing'", "preset 'Nope'", "sound 'Silence'" } do
				expect(env.warnings).toContain(expected)
			end
		end)
	end)
end
