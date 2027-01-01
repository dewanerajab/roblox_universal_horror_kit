-- Traces with the real Audio, Proximity and Unseen and a manual clock.
local roblox = require("@lune/roblox")
local Vector3 = roblox.Vector3
local CFrame = roblox.CFrame

return function(t)
	local lookAt = t.Runtime.lookAt
	local describe, it, expect = t.describe, t.it, t.expect
	local FAR, NEAR, INSIDE = Vector3.new(0, 3, 80), Vector3.new(0, 3, 32), Vector3.new(0, 3, 0)

	local function part(runtime, size, position, tag, attributes)
		local p = runtime.Instance.new("Part")
		p.Size = size
		p.Position = position
		p.CFrame = CFrame.new(position)
		for key, value in attributes or {} do
			p:SetAttribute(key, value)
		end
		if tag then
			p:AddTag(tag)
		end
		p.Parent = runtime.workspace
		return p
	end

	-- A house (zone 30 x 30) around the origin; the player starts 80 studs away.
	local function boot(traces, settings)
		local runtime = t.newRuntime({ Geometry = true })
		part(runtime, Vector3.new(400, 2, 400), Vector3.new(0, -1, 0))
		part(runtime, Vector3.new(30, 12, 30), Vector3.new(0, 6, 0), "HK_Zone", { HK_Id = "House" })
		for _, x in { -40, 40 } do
			part(runtime, Vector3.new(1, 1, 1), Vector3.new(x, 3, 0), "HK_CuePoint", { HK_Group = "Woods" })
		end
		local lamp = part(runtime, Vector3.new(1, 1, 1), Vector3.new(0, 8, 0), "HK_ChangeObject", { HK_Id = "Lamp" })
		local light = runtime.Instance.new("PointLight")
		light.Enabled = true
		light.Parent = lamp
		for index = 1, 3 do
			part(
				runtime,
				Vector3.new(1, 0.1, 2),
				Vector3.new(0, 0.1, 50 - index * 5),
				"HK_ChangeObject",
				{ HK_Id = "Print" .. index, HK_Hidden = true }
			)
		end
		local Logger = runtime:require("ReplicatedStorage.HorrorKit.Core.Logger")
		local env = { runtime = runtime, now = 0, warnings = "", left = {}, vanished = {}, light = light }
		local logger = Logger.new({ UseDefaultSink = false })
		logger:AddSink(function(record)
			if record.Level == "Warn" then
				env.warnings ..= record.Message .. "\n"
			end
		end)
		local all = { AutoTick = false, Seed = 5, StartDelay = 5, Traces = traces }
		for key, value in settings or {} do
			all[key] = value
		end
		local result = runtime:require("ServerScriptService.HorrorKitServer.Core.ServerBoot").Run({
			Profile = {
				Name = "Traces",
				Version = "1.0.0",
				Modules = { Traces = true, Proximity = true, Unseen = true, Audio = true },
				ModuleSettings = {
					Traces = all,
					Proximity = { AutoTick = false },
					Unseen = { AutoTick = false },
					Audio = {
						Sounds = {
							Plates = { SoundId = "rbxassetid://1" },
							Hum = { SoundId = "rbxassetid://2", Looped = true },
						},
					},
				},
			},
			ModulesContainer = runtime:find("ServerScriptService.HorrorKitServer.Modules"),
			Logger = logger,
		})
		env.failure = result.Report.Failed.Traces
		if env.failure then
			return env
		end
		env.module = result.Kernel:GetModule("Traces")
		env.unseen = result.Kernel:GetModule("Unseen")
		for _, module in { env.module, env.unseen } do
			module:SetClock(function()
				return env.now
			end)
		end
		env.module:Reset() -- starts over with the clock of the test
		result.Kernel.Events:Subscribe("Traces.Left", function(...)
			table.insert(env.left, { ... })
		end)
		result.Kernel.Events:Subscribe("Traces.Vanished", function(...)
			table.insert(env.vanished, { ... })
		end)
		env.publish = function(...)
			result.Kernel.Events:Publish(...)
		end
		function env.pass(seconds)
			for _ = 1, seconds * 2 do
				env.now += 0.5
				env.module:Tick()
				env.unseen:Tick()
			end
		end
		env.player = runtime:addPlayer({ Name = "Citra" })
		function env.place(position, look)
			runtime:placeCharacter(env.player, position)
			env.player.Character.HumanoidRootPart.CFrame = lookAt(position, look or position + Vector3.new(0, 0, -10))
		end
		env.place(FAR)
		return env
	end

	describe("Traces", function()
		it("sounds in an empty house stop the moment somebody comes in", function()
			local env =
				boot({ House = { Kind = "Sound", Zone = "House", Sounds = { "Plates" }, MinGap = 10, MaxGap = 10 } })
			env.pass(4)
			expect(#env.left).toBe(0)
			env.pass(1)
			local sound = env.runtime.soundsPlayed[1]
			expect(sound.Parent.Position).toBe(Vector3.new(0, 6, 0))
			expect(env.left[1][3]).toBe("Plates")
			env.place(Vector3.new(0, 3, 14)) -- at the door
			env.pass(0.5)
			expect(sound:IsDestroyed()).toBe(true)
			expect(env.vanished[1][2]).toBe(env.player)
			env.pass(30)
			expect(#env.left).toBe(1) -- silent while somebody is inside
			env.place(FAR)
			env.pass(1)
			expect(#env.left).toBe(2)
			env.runtime.soundsPlayed[2].Ended:Fire()
			env.pass(5)
			expect(env.module:IsActive("House")).toBe(false)
			env.pass(6)
			expect(#env.left).toBe(3)
			expect(#env.vanished).toBe(1)
		end)

		it("a sound without a source is somewhere else when approached", function()
			local env = boot({
				Hum = { Kind = "Sound", Group = "Woods", Sounds = { "Hum" }, StopsAt = 30, MinGap = 2, MaxGap = 2 },
			})
			env.place(INSIDE) -- 40 studs from both places
			env.pass(5)
			local first = env.runtime.soundsPlayed[1].Parent.Position
			env.place(Vector3.new(first.X / 2, 3, 0))
			env.pass(0.5)
			expect(env.module:IsActive("Hum")).toBe(false)
			env.pass(3)
			local second = env.runtime.soundsPlayed[2].Parent.Position
			expect(second.X).toBe(-first.X)
			env.pass(12)
			expect(#env.vanished).toBe(1) -- the second ended by itself, after Duration
		end)

		it("a light goes out before anybody arrives, and returns once they are far", function()
			local env = boot({ Window = { Kind = "Light", Object = "Lamp", MinGap = 5, MaxGap = 5 } })
			expect(env.light.Enabled).toBe(false)
			env.pass(5)
			expect(env.light.Enabled).toBe(true)
			env.place(Vector3.new(0, 3, 40))
			env.pass(1)
			expect(env.light.Enabled).toBe(true)
			env.place(NEAR)
			env.pass(0.5)
			expect(env.light.Enabled).toBe(false)
			env.place(Vector3.new(0, 3, 50))
			env.pass(10)
			expect(env.light.Enabled).toBe(false) -- not far enough yet
			env.place(FAR)
			env.pass(0.5)
			expect(env.light.Enabled).toBe(true)
			env.module:SetEnabled(false)
			expect(env.light.Enabled).toBe(false)
			env.pass(20)
			expect(#env.left).toBe(2)
		end)

		it("marks appear one by one, in order, never in view", function()
			local env = boot({
				Prints = { Kind = "Marks", Objects = { "Print1", "Print2", "Print3" }, MinGap = 4, MaxGap = 4 },
			})
			env.pass(20) -- looking at them all the time
			expect(#env.left).toBe(0)
			env.place(FAR, FAR + Vector3.new(0, 0, 10))
			env.pass(1)
			expect(#env.left).toBe(1)
			env.pass(20)
			expect(#env.left).toBe(3)
			for index = 1, 3 do
				expect(env.left[index][3]).toBe("Print" .. index)
			end
			local map = env.runtime.workspace:GetChildren()
			local function hidden()
				local count = 0
				for _, item in map do
					if item:GetAttribute("HK_Hidden") and item.Transparency == 1 then
						count += 1
					end
				end
				return count
			end
			expect(hidden()).toBe(0)
			env.publish("Session.Ended")
			expect(hidden()).toBe(3)
			expect(env.module:GetTimes("Prints")).toBe(0)
		end)

		it("keeps to MaxTimes, and finds mistakes in the settings", function()
			local env = boot({ W = { Kind = "Light", Object = "Lamp", MinGap = 1, MaxGap = 1, MaxTimes = 1 } })
			env.pass(5)
			env.place(NEAR)
			env.pass(1)
			env.place(FAR)
			env.pass(10)
			expect(env.light.Enabled).toBe(false)
			expect(env.module:GetTimes("W")).toBe(1)

			expect(boot({ A = { Kind = "Sound", Sounds = { "Hum" } } }).failure).toContain("Zone or Group")
			expect(boot({ A = { Kind = "Marks" } }).failure).toContain("needs Objects")
			expect(boot({ A = { Kind = "Light", Object = "Lamp", OffAt = 70 } }).failure).toContain("OffAt")
			local text = boot({
				A = { Kind = "Sound", Zone = "Nowhere", Sounds = { "Missing" } },
				B = { Kind = "Marks", Objects = { "Lamp", "Gone" } },
			}).warnings
			for _, expected in { "'Nowhere'", "unknown sound 'Missing'", "'Lamp' needs HK_Hidden", "'Gone'" } do
				expect(text).toContain(expected)
			end
		end)

		it("the example in examples/EmptyHouse leaves its traces and signs without warnings", function()
			local runtime = t.newRuntime({ Geometry = true, Sourcemap = "examples/EmptyHouse/sourcemap.json" })
			runtime:require("ServerScriptService.Demo.Map").Build(runtime.workspace)
			local profile = runtime:require("ServerScriptService.Demo.GameProfile")
			for _, name in { "Proximity", "Unseen", "Traces", "Anticipation", "EventDirector", "DynamicEvents" } do
				profile.ModuleSettings[name] = profile.ModuleSettings[name] or {}
				profile.ModuleSettings[name].AutoTick = false
			end
			local warnings = {}
			local logger = runtime:require("ReplicatedStorage.HorrorKit.Core.Logger").new({ UseDefaultSink = false })
			logger:AddSink(function(record)
				if record.Level == "Warn" or record.Level == "Error" then
					table.insert(warnings, record.Message)
				end
			end)
			local kernel = runtime:require("ServerScriptService.HorrorKitServer.Core.ServerBoot").Run({
				Profile = profile,
				ModulesContainer = runtime:find("ServerScriptService.HorrorKitServer.Modules"),
				Logger = logger,
			}).Kernel
			local now = 0
			for _, name in { "Traces", "Anticipation", "Unseen" } do
				kernel:GetModule(name):SetClock(function()
					return now
				end)
			end
			kernel:GetModule("Traces"):Reset()
			local results = {}
			kernel.Events:Subscribe("Anticipation.Resolved", function(_, result)
				results[result] = true
			end)
			local player = runtime:addPlayer({ Name = "Citra" })
			local function pass(seconds)
				for _ = 1, seconds * 2 do
					now += 0.5
					for _, name in { "Traces", "Anticipation", "Unseen" } do
						kernel:GetModule(name):Tick()
					end
					for _, name in { "EventDirector", "DynamicEvents" } do
						kernel:GetModule(name):Tick(0.5)
					end
				end
			end
			runtime:placeCharacter(player, Vector3.new(0, 3, 10))
			player.Character.HumanoidRootPart.CFrame = lookAt(Vector3.new(0, 3, 10), Vector3.new(0, 3, 50))
			pass(400)
			local traces = kernel:GetModule("Traces")
			expect(traces:GetTimes("Prints")).toBe(6)
			expect(traces:IsActive("Window")).toBe(true)
			runtime:placeCharacter(player, Vector3.new(0, 3, -75))
			pass(1)
			expect(traces:IsActive("Window")).toBe(false)
			for _, name in { "Door", "Dark", "Nothing" } do
				expect(results[name]).toBe(true)
			end
			expect(warnings).toEqual({})
		end)
	end)
end
