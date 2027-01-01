-- Anticipation with the real EventDirector, Audio, Radio, Proximity and Unseen and a manual clock.
local roblox = require("@lune/roblox")
local Vector3 = roblox.Vector3
local CFrame = roblox.CFrame

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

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

	local BELL = { Kind = "Sound", Sound = "Bell", Group = "Well", StopsAt = 25, Duration = 20 }

	local function boot(cues, settings)
		local runtime = t.newRuntime({ Geometry = true })
		part(runtime, Vector3.new(400, 2, 400), Vector3.new(0, -1, 0))
		part(runtime, Vector3.new(1, 1, 1), Vector3.new(60, 3, 0), "HK_CuePoint", { HK_Group = "Well" })
		part(runtime, Vector3.new(1, 1, 1), Vector3.new(300, 3, 0), "HK_CuePoint", { HK_Group = "Well" })
		part(runtime, Vector3.new(4, 8, 1), Vector3.new(0, 4, 40), "HK_ChangeObject", { HK_Id = "Door" })
		part(runtime, Vector3.new(4, 8, 1), Vector3.new(4, 4, 40), "HK_ChangeTarget", { HK_Id = "DoorOpen" })
		local Logger = runtime:require("ReplicatedStorage.HorrorKit.Core.Logger")
		local logs = {}
		local logger = Logger.new({ UseDefaultSink = false })
		logger:AddSink(function(record)
			table.insert(logs, record)
		end)
		local env = { runtime = runtime, now = 0, logs = logs, ran = {} }
		local modules = {
			EventDirector = true,
			Anticipation = true,
			Proximity = true,
			Unseen = true,
			Audio = true,
			Radio = true,
		}
		local all = { AutoTick = false, Seed = 5, Cues = cues }
		for key, value in settings or {} do
			all[key] = value
		end
		local result = runtime:require("ServerScriptService.HorrorKitServer.Core.ServerBoot").Run({
			Profile = {
				Name = "Anticipation",
				Version = "1.0.0",
				Modules = modules,
				ModuleSettings = {
					Anticipation = all,
					EventDirector = { AutoTick = false, Events = { Shock = { Weight = 0 }, Rare = { Once = true } } },
					Proximity = { AutoTick = false },
					Unseen = { AutoTick = false },
					Audio = { Sounds = { Bell = { SoundId = "rbxassetid://1", Looped = true } } },
				},
			},
			ModulesContainer = runtime:find("ServerScriptService.HorrorKitServer.Modules"),
			Logger = logger,
		})
		env.report = result.Report
		if result.Report.Failed.Anticipation then
			return env
		end
		function env.get(name)
			return result.Kernel:GetModule(name)
		end
		env.module = env.get("Anticipation")
		for _, name in { "Anticipation", "Unseen" } do
			env.get(name):SetClock(function()
				return env.now
			end)
		end
		for _, name in { "Shock", "Rare" } do
			env.get("EventDirector"):RegisterEvent(name, function(info)
				table.insert(env.ran, { Name = name, Player = info.Player })
			end)
		end
		env.events = {}
		for _, name in { "Started", "Reacted", "Waiting", "Resolved" } do
			result.Kernel.Events:Subscribe("Anticipation." .. name, function(...)
				table.insert(env.events, { name = name, args = table.pack(...) })
			end)
		end
		function env.last(name)
			for index = #env.events, 1, -1 do
				if env.events[index].name == name then
					return env.events[index].args
				end
			end
			return nil
		end
		function env.pass(seconds)
			for _ = 1, seconds * 2 do
				env.now += 0.5
				env.module:Tick()
				env.get("Unseen"):Tick()
			end
		end
		env.publish = function(...)
			result.Kernel.Events:Publish(...)
		end
		env.player = runtime:addPlayer({ Name = "Citra", Local = true })
		runtime:placeCharacter(env.player, Vector3.new(0, 3, 0))
		return env
	end

	local function bell(results, extra)
		local cue = { Cue = BELL, MinWait = 10, MaxWait = 12, Results = results }
		for key, value in extra or {} do
			cue[key] = value
		end
		return { Bell = cue }
	end

	describe("Anticipation", function()
		it("sounds from a place in range, waits in silence, then something happens", function()
			local env = boot(bell({ Shock = { Event = "Shock" } }))
			expect(env.module:Run("Bell", env.player)).toBe(true)
			expect(env.last("Started")[3]).toBe(Vector3.new(60, 3, 0)) -- the other one is too far away
			local sound = env.runtime.soundsPlayed[1]
			expect(sound.IsPlaying).toBe(true)
			env.pass(19)
			expect(sound.IsPlaying).toBe(true)
			env.pass(1)
			expect(sound:IsDestroyed()).toBe(true)
			expect(env.runtime.workspace:FindFirstChild("HK_SoundAnchor")).toBeNil()
			env.pass(9)
			expect(#env.ran).toBe(0)
			env.pass(3)
			expect(#env.ran).toBe(1)
			expect(env.ran[1].Player).toBe(env.player)
			expect(env.last("Resolved")[2]).toBe("Shock")
			expect(env.module:IsRunning("Bell")).toBe(false)
			expect(env.last("Reacted")).toBeNil()
		end)

		it("falls silent when somebody comes close to the source", function()
			local env = boot(bell({ Nothing = {} }))
			env.module:Run("Bell")
			env.pass(2)
			env.runtime:placeCharacter(env.player, Vector3.new(30, 3, 0))
			env.pass(1)
			expect(env.runtime.soundsPlayed[1].IsPlaying).toBe(true)
			env.runtime:placeCharacter(env.player, Vector3.new(36, 3, 0))
			env.pass(0.5)
			expect(env.runtime.soundsPlayed[1].IsPlaying).toBe(false)
			expect(env.last("Reacted")[2]).toBe(env.player)
			expect(env.module:IsRunning("Bell")).toBe(true) -- the wait goes on
		end)

		it("is never false more than MaxFalse times in a row", function()
			local env =
				boot(bell({ Shock = { Event = "Shock", Weight = 0.01 }, Nothing = { Weight = 100 } }), { MaxFalse = 2 })
			local row, longest, real = 0, 0, 0
			for _ = 1, 15 do
				expect(env.module:Run("Bell")).toBe(true)
				env.pass(33)
				local happened = env.last("Resolved")[4]
				row = if happened then 0 else row + 1
				real += if happened then 1 else 0
				longest = math.max(longest, row)
				expect(env.module:GetFalseCount("Bell")).toBe(row)
			end
			expect(longest).toBe(2)
			expect(real >= 4).toBe(true)
			expect(#env.ran).toBe(real)
		end)

		it("makes a small change unseen, and takes it back when the session ends", function()
			local env = boot(bell({ Door = { Changes = { { Kind = "Move", Object = "Door", To = "DoorOpen" } } } }))
			local door = env.get("MapRegistry"):GetById("ChangeObject", "Door").Instance
			env.runtime:placeCharacter(env.player, Vector3.new(0, 3, 0))
			local root = env.player.Character.HumanoidRootPart
			root.CFrame = t.Runtime.lookAt(Vector3.new(0, 3, 0), Vector3.new(0, 3, 40)) -- watches the door
			env.module:Run("Bell")
			env.pass(40)
			expect(env.last("Resolved")[2]).toBe("Door")
			expect(door.CFrame.Position.X).toBe(0)
			root.CFrame = t.Runtime.lookAt(Vector3.new(0, 3, 0), Vector3.new(0, 3, -40))
			env.pass(1)
			expect(door.CFrame.Position.X).toBe(4)
			env.publish("Session.Ended")
			expect(door.CFrame.Position.X).toBe(0)
		end)

		it("picks another result when one cannot happen", function()
			local env =
				boot(bell({ Rare = { Event = "Rare", Weight = 100 }, Shock = { Event = "Shock", Weight = 0.01 } }))
			for _ = 1, 2 do
				env.module:Run("Bell")
				env.pass(33)
			end
			expect(env.ran[1].Name).toBe("Rare")
			expect(env.ran[2].Name).toBe("Shock")
		end)

		it("warns over the radio, or with an event, and runs as a director event", function()
			local env = boot({
				Warning = {
					Cue = { Kind = "Radio", Text = "Jangan ke sumur.", From = "Posko" },
					MinWait = 1,
					MaxWait = 1,
					Results = { Nothing = {} },
				},
				Lights = {
					Cue = { Kind = "Event", Event = "Shock" },
					MinWait = 1,
					MaxWait = 1,
					Results = { Nothing = {} },
				},
			})
			local director = env.get("EventDirector")
			expect(director:Trigger("Warning", { Player = env.player })).toBe(true)
			local message = env.runtime.network.toClients[#env.runtime.network.toClients]
			expect(message.remote).toBe("Radio.Message")
			expect(message.args[1].Text).toBe("Jangan ke sumur.")
			expect(select(2, env.module:Run("Lights"))).toBe("Busy") -- one sign at a time
			env.pass(2)
			expect(env.module:Run("Lights")).toBe(true)
			expect(env.ran[1].Name).toBe("Shock")
		end)

		it("gives reasons, and goes on with somebody else", function()
			local env = boot(bell({ Shock = { Event = "Shock" } }))
			expect(select(2, env.module:Run("Nope"))).toBe("Unknown")
			env.runtime:placeCharacter(env.player, Vector3.new(0, 3, 150))
			expect(select(2, env.module:Run("Bell"))).toBe("NoPlace")
			env.runtime:placeCharacter(env.player, Vector3.new(0, 3, 0))
			local other = env.runtime:addPlayer({ Name = "Bima" })
			env.runtime:placeCharacter(other, Vector3.new(5, 3, 0))
			env.module:Run("Bell", env.player)
			env.runtime:removePlayer(env.player)
			env.pass(33)
			expect(env.ran[1].Player).toBe(other)
			env.module:Run("Bell")
			env.module:Cancel("Bell")
			expect(env.runtime.soundsPlayed[2].IsPlaying).toBe(false)
			env.runtime:removePlayer(other)
			expect(select(2, env.module:Run("Bell"))).toBe("NoPlayer")
		end)

		it("finds mistakes in the settings", function()
			local function failure(cues)
				return boot(cues).report.Failed.Anticipation
			end
			expect(failure({ A = { Cue = { Kind = "Radio", Text = "x" }, Results = {} } })).toContain("needs From")
			expect(failure(bell({ Again = { Event = "Bell" } }))).toContain("same cue")
			expect(failure(bell({ Nothing = {} }, { MinWait = 90 }))).toContain("MinWait")
			local env = boot({
				A = { Cue = { Kind = "Sound", Sound = "Missing", Group = "Nowhere" }, Results = { Nothing = {} } },
				B = { Cue = { Kind = "Event", Event = "Missing" }, Results = { X = { Event = "Missing" } } },
			})
			local text = ""
			for _, record in env.logs do
				if record.Level == "Warn" then
					text ..= record.Message .. "\n"
				end
			end
			for _, expected in
				{ "unknown sound", "group 'Nowhere'", "nothing ever comes", "registered the event 'Missing'" }
			do
				expect(text).toContain(expected)
			end
		end)
	end)
end
