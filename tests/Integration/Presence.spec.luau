-- Proximity, Radio, Encounters, Journal, Unseen, Mimic and the MimicController.
local roblox = require("@lune/roblox")
local Vector3 = roblox.Vector3
local CFrame = roblox.CFrame

return function(t)
	local lookAt = t.Runtime.lookAt
	local describe, it, expect = t.describe, t.it, t.expect

	-- Boots with a manual clock: env.pass(seconds) moves it and ticks the modules.
	local function boot(profile, before, options)
		local runtime = t.newRuntime(options or { Geometry = true })
		for _, setup in before or {} do
			setup(runtime)
		end
		local Logger = runtime:require("ReplicatedStorage.HorrorKit.Core.Logger")
		local full = { Name = "Presence", Version = "1.0.0" }
		for key, value in profile do
			full[key] = value
		end
		local settings = full.ModuleSettings or {}
		full.ModuleSettings = settings
		for _, name in { "Proximity", "Encounters", "Mimic", "Unseen" } do
			settings[name] = settings[name] or {}
			settings[name].AutoTick = false
			if name ~= "Proximity" and name ~= "Unseen" then
				settings[name].Seed = settings[name].Seed or 7
			end
		end
		local result = runtime:require("ServerScriptService.HorrorKitServer.Core.ServerBoot").Run({
			Profile = full,
			ModulesContainer = runtime:find("ServerScriptService.HorrorKitServer.Modules"),
			Logger = Logger.new({ UseDefaultSink = false }),
		})
		local env = { runtime = runtime, report = result.Report, events = {}, now = 1000 }
		local ticking = {}
		for _, name in { "Proximity", "Encounters", "Mimic", "Unseen" } do
			if full.Modules[name] then
				local module = result.Kernel:GetModule(name)
				module:SetClock(function()
					return env.now
				end)
				table.insert(ticking, module)
			end
		end
		function env.get(name)
			return result.Kernel:GetModule(name)
		end
		function env.pass(seconds, step)
			step = step or 1
			for _ = 1, math.ceil(seconds / step) do
				env.now += step
				for _, module in ticking do
					module:Tick()
				end
			end
		end
		function env.record(name)
			result.Kernel.Events:Subscribe(name, function(...)
				table.insert(env.events, { name = name, args = table.pack(...) })
			end)
		end
		function env.all(name)
			local found = {}
			for _, event in env.events do
				if event.name == name then
					table.insert(found, event.args)
				end
			end
			return found
		end
		function env.sent(remote)
			local found = {}
			for _, message in runtime.network.toClients do
				if message.remote == remote then
					table.insert(found, message)
				end
			end
			return found
		end
		function env.client()
			local client = runtime:require("StarterPlayer.StarterPlayerScripts.HorrorKitClient.ClientBoot").Run({
				Logger = Logger.new({ UseDefaultSink = false }),
				Timeout = 1,
				ControllersContainer = runtime:find("StarterPlayer.StarterPlayerScripts.HorrorKitClient.Controllers"),
			})
			assert(client.Success, client.Error)
			return client.Kernel
		end
		function env.player(name, position, isLocal)
			local player = runtime:addPlayer({ Name = name, Local = isLocal })
			if position then
				runtime:placeCharacter(player, position)
			end
			return player
		end
		return env
	end

	local function part(runtime, name, size, position, tag, attributes)
		local p = runtime.Instance.new("Part")
		p.Name = name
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

	local function ground(runtime)
		part(runtime, "Ground", Vector3.new(400, 2, 400), Vector3.new(0, -1, 0))
	end

	describe("Proximity", function()
		local profile = { Modules = { Proximity = true } }

		it("separates only players who are far away and out of sight for long enough", function()
			local env = boot(profile, {
				function(runtime)
					part(runtime, "Wall", Vector3.new(2, 40, 200), Vector3.new(50, 10, 0))
				end,
			})
			env.record("Proximity.Separated")
			env.record("Proximity.Reunited")
			local a = env.player("A", Vector3.new(0, 3, 0))
			local b = env.player("B", Vector3.new(10, 3, 0))
			local c = env.player("C", Vector3.new(100, 3, 0))
			local proximity = env.get("Proximity")
			env.pass(19)
			expect(proximity:IsSeparated(c)).toBe(false)
			env.pass(3)
			expect(proximity:IsSeparated(c)).toBe(true)
			expect(proximity:IsSeparated(a)).toBe(false) -- b is near
			expect(#env.all("Proximity.Separated")).toBe(1)
			expect(proximity:CanSee(a, c)).toBe(false)

			-- Far but in plain view counts as together.
			env.runtime.workspace.Wall.Transparency = 1
			env.pass(1)
			expect(proximity:CanSee(a, c)).toBe(true)
			expect(proximity:IsSeparated(c)).toBe(false)
			expect(env.all("Proximity.Reunited")[1][1]).toBe(c)

			local nearest, distance = proximity:GetNearest(a)
			expect(nearest).toBe(b)
			expect(distance).toBe(10)
		end)

		it("uses the shorter distance for pairs and never separates a lone player", function()
			local env = boot(profile, {
				function(runtime)
					part(runtime, "Wall", Vector3.new(2, 40, 200), Vector3.new(17, 10, 0))
				end,
			})
			local a = env.player("A", Vector3.new(0, 3, 0))
			env.pass(30)
			expect(env.get("Proximity"):IsSeparated(a)).toBe(false)
			local b = env.player("B", Vector3.new(35, 3, 0))
			env.pass(22)
			expect(env.get("Proximity"):IsSeparated(a)).toBe(true)
			env.runtime:removePlayer(b)
			env.pass(1)
			expect(env.get("Proximity"):IsSeparated(a)).toBe(false)
		end)

		it("remembers where players were, without the zone they are in now", function()
			local env = boot(profile, {
				function(runtime)
					local size = Vector3.new(20, 20, 20)
					part(runtime, "Z1", size, Vector3.new(0, 0, 0), "HK_Zone", { HK_Id = "hall", HK_Label = "balai" })
					part(runtime, "Z2", size, Vector3.new(100, 0, 0), "HK_Zone", { HK_Id = "row4" })
				end,
			})
			env.record("Proximity.ZoneChanged")
			local a = env.player("A", Vector3.new(0, 3, 0))
			local proximity = env.get("Proximity")
			env.pass(60)
			expect(proximity:GetZone(a)).toBe("hall")
			expect(#proximity:GetZonesBetween(a, 0, 300)).toBe(0) -- still there: not late
			env.runtime:placeCharacter(a, Vector3.new(100, 3, 0))
			env.pass(60)
			expect(proximity:GetZone(a)).toBe("row4")
			expect(#proximity:GetZonesBetween(a, 120, 300)).toBe(0) -- left only a minute ago, came two minutes ago
			env.pass(60)
			expect(proximity:GetZonesBetween(a, 120, 300)[1]).toBe("hall")
			expect(proximity:GetZoneLabel("hall")).toBe("balai")
			expect(proximity:GetZoneLabel("row4")).toBe("row4")
			env.pass(400)
			expect(#proximity:GetZonesBetween(a, 0, 1000)).toBe(0) -- forgotten
			expect(#env.all("Proximity.ZoneChanged")).toBe(2)
		end)
	end)

	describe("Radio", function()
		it("gives clients the same data for true and mimic messages", function()
			local env = boot({ Modules = { Radio = true } })
			env.record("Radio.Sent")
			local raka = env.player("Raka")
			local citra = env.player("Citra")
			local radio = env.get("Radio")
			expect(radio:Send({ To = { citra }, From = raka, Text = "aku di {place}", Values = { place = "balai" } })).toBe(
				true
			)
			expect(radio:Send({
				To = { citra },
				From = raka,
				Text = "{who} kamu di mana",
				Values = { who = citra },
				Mimic = true,
			})).toBe(true)
			local sent = env.sent("Radio.Message")
			expect(#sent).toBe(2)
			for index, message in sent do
				expect(message.player).toBe(citra)
				expect(message.args.n).toBe(1)
				local keys = {}
				for key in message.args[1] do
					table.insert(keys, key)
				end
				table.sort(keys)
				expect(table.concat(keys, ",")).toBe("From,Id,Text")
				expect(message.args[1].Id).toBe(index)
				expect(message.args[1].From).toBe("Raka")
			end
			expect(sent[1].args[1].Text).toBe("aku di balai")
			expect(sent[2].args[1].Text).toBe("Citra kamu di mana")
			-- Only the server knows, and it never pretends to know a sender.
			local log = radio:GetLog()
			expect(log[1].Mimic).toBe(false)
			expect(log[1].SenderUserId).toBe(raka.UserId)
			expect(log[2].Mimic).toBe(true)
			expect(log[2].SenderUserId).toBeNil()
			expect(#env.all("Radio.Sent")).toBe(2)
		end)

		it("marks only mimic messages, and only when the game asks for a tell", function()
			local env = boot({ Modules = { Radio = true }, ModuleSettings = { Radio = { MimicHintChance = 1 } } })
			local raka, citra = env.player("Raka"), env.player("Citra")
			env.get("Radio"):Send({ To = { citra }, From = raka, Text = "a" })
			env.get("Radio"):Send({ To = { citra }, From = raka, Text = "b", Mimic = true })
			local sent = env.sent("Radio.Message")
			expect(sent[1].args[1].Hint).toBeNil()
			expect(sent[2].args[1].Hint).toBe(true)
		end)

		it("supports callsigns and refuses players who left", function()
			local env = boot({
				Modules = { Radio = true },
				ModuleSettings = { Radio = { NameMode = "Callsign" } },
			})
			env.player("Raka")
			local citra = env.player("Citra")
			local bima = env.player("Bima")
			local radio = env.get("Radio")
			expect(radio:Send({ To = { bima }, From = citra, Text = "oke {who}", Values = { who = bima } })).toBe(true)
			local message = env.sent("Radio.Message")[1].args[1]
			expect(message.From).toBe("Regu 2")
			expect(message.Text).toBe("oke Regu 3")
			expect(select(2, radio:Send({ To = { bima }, From = citra, Text = "di {place}" }))).toBe("MissingValue")
			env.runtime:removePlayer(citra)
			expect(select(2, radio:Send({ To = { bima }, From = citra, Text = "x" }))).toBe("SenderGone")
			expect(select(2, radio:Send({ To = { citra }, From = "Posko", Text = "x" }))).toBe("NoRecipients")
		end)
	end)

	describe("Encounters", function()
		local function profile(settings)
			settings.StartDelay = settings.StartDelay or 0
			return { Modules = { Encounters = true }, ModuleSettings = { Encounters = settings } }
		end

		it("uses up caps and gaps only for encounters that happened", function()
			local env = boot(profile({ TeamGap = 100, RetryDelay = 10, MaxPerPlayer = 2 }))
			env.record("Encounters.Started")
			env.record("Encounters.Skipped")
			local works = false
			local encounters = env.get("Encounters")
			encounters:Register("Test", {
				Run = function()
					return works
				end,
			})
			local player = env.player("A")
			env.pass(25)
			expect(#env.all("Encounters.Skipped")).toBe(3) -- at once, then every RetryDelay
			expect(encounters:GetCount(player)).toBe(0)
			works = true
			env.pass(10)
			expect(encounters:GetCount(player)).toBe(1)
			env.pass(90)
			expect(encounters:GetCount(player)).toBe(1) -- team gap
			env.pass(20)
			expect(encounters:GetCount(player)).toBe(2)
			env.pass(1000)
			expect(encounters:GetCount(player)).toBe(2) -- cap
			expect(#env.all("Encounters.Started")).toBe(2)
			expect(select(2, encounters:Trigger("Test", player))).toBe("PlayerCap")

			-- Leaving and rejoining does not reset the cap.
			env.runtime:removePlayer(player)
			local again = env.runtime:addPlayer({ UserId = player.UserId })
			expect(encounters:GetCount(again)).toBe(2)
		end)

		it("gives the budget back when a pending encounter was not seen", function()
			local env = boot(profile({ TeamGap = 100, RetryDelay = 10, PendingTime = 30 }))
			env.record("Encounters.Started")
			local answer
			local encounters = env.get("Encounters")
			encounters:Register("Test", {
				Run = function(_, resolve)
					answer = resolve
					return "Pending"
				end,
			})
			local player = env.player("A")
			env.pass(1)
			expect(encounters:GetCount(player)).toBe(1) -- reserved
			answer(false)
			answer(true) -- a second answer is ignored
			expect(encounters:GetCount(player)).toBe(0)
			expect(#env.all("Encounters.Started")).toBe(0)
			env.pass(11) -- the team gap was given back too
			expect(encounters:GetCount(player)).toBe(1)
			env.pass(31) -- never answered: counts as happened
			expect(#env.all("Encounters.Started")).toBe(1)
			expect(encounters:GetCount(player)).toBe(1)
		end)

		it("shortens the gap with pressure to half at most and keeps ambient ones apart", function()
			local env = boot(profile({
				TeamGap = 100,
				MaxPerPlayer = 5,
				Limits = { Glimpse = { MaxPerPlayer = 2, PlayerGap = 30 } },
			}))
			local encounters = env.get("Encounters")
			local function always()
				return true
			end
			encounters:Register("Main", { Run = always })
			encounters:Register("Glimpse", { Run = always, Ambient = true })
			local player = env.player("A")
			env.pass(1)
			expect(encounters:GetCount(player)).toBe(1) -- ambient not counted
			expect(encounters:GetCount(player, "Glimpse")).toBe(1)
			env.pass(20)
			expect(encounters:GetCount(player, "Glimpse")).toBe(1)
			env.pass(200)
			expect(encounters:GetCount(player, "Glimpse")).toBe(2)
			encounters:AddPressure(5)
			expect(encounters:GetPressure()).toBe(1)
			local before = encounters:GetCount(player)
			encounters:SetEnabled(false)
			env.pass(200)
			expect(encounters:GetCount(player)).toBe(before)
			encounters:SetEnabled(true)
			env.pass(1)
			expect(encounters:GetPressure()).toBe(0) -- spent
			encounters:AddPressure(1)
			env.pass(48)
			expect(encounters:GetCount(player)).toBe(before + 1)
			env.pass(3)
			expect(encounters:GetCount(player)).toBe(before + 2)
		end)

		it("reports failing encounters without using the budget", function()
			local env = boot(profile({}))
			local encounters = env.get("Encounters")
			encounters:Register("Bad", {
				Run = function()
					error("boom")
				end,
			})
			local player = env.player("A")
			expect(select(2, encounters:Trigger("Bad", player))).toBe("Error")
			expect(select(2, encounters:Trigger("Nope", player))).toBe("Unknown")
			expect(encounters:GetCount(player)).toBe(0)
		end)
	end)

	describe("Journal", function()
		it("writes each finding once, moves objectives and hides undiscovered text", function()
			local env = boot({
				Modules = { Journal = true, Interaction = true, Objectives = true },
				ModuleSettings = {
					Journal = {
						Entries = {
							Row1 = { Title = "Deret 1", Text = "22", Category = "Chalk" },
							Secret = { Title = "Rahasia", Text = "belum ditemukan" },
						},
					},
					Objectives = {
						List = { { Id = "Chalk", Event = "Journal.EntryAdded", Match = "Chalk", Required = 1 } },
					},
				},
			}, {
				function(runtime)
					part(runtime, "Post", Vector3.new(1, 1, 1), Vector3.new(0, 0, 0), "HK_Interactable", {
						HK_Action = "Document",
						HK_Entry = "Row1",
						HK_Cooldown = 0,
					})
				end,
			})
			env.record("Journal.EntryAdded")
			local a = env.player("A", Vector3.new(0, 3, 0), true)
			local b = env.player("B", Vector3.new(0, 3, 2))
			local client = env.client()
			local interaction = env.get("Interaction")
			expect(interaction:TryInteract(a, env.runtime.workspace.Post)).toBe(true)
			expect(select(2, interaction:TryInteract(b, env.runtime.workspace.Post))).toBe("Known")
			expect(#env.all("Journal.EntryAdded")).toBe(1)
			expect(env.get("Objectives"):IsCompleted("Chalk")).toBe(true)
			local entries = client.State:Get("Journal.Entries")
			expect(#entries).toBe(1)
			expect(entries[1].Text).toBe("22")
			for _, message in env.sent("Journal.Update") do
				for _, entry in message.args[1] do
					expect(entry.Id).never_toBe("Secret")
				end
			end
			expect(select(2, env.get("Journal"):Add("Nope"))).toBe("UnknownEntry")
		end)
	end)

	describe("Unseen", function()
		local profile = { Modules = { Proximity = true, Unseen = true } }
		local TO = CFrame.new(5, 5, -30)

		local function setup(wall)
			local env = boot(profile, {
				function(runtime)
					part(runtime, "Door", Vector3.new(4, 8, 0.4), Vector3.new(0, 5, -30))
					if wall then
						part(runtime, "Wall", Vector3.new(60, 40, 1), Vector3.new(0, 10, -15))
					end
				end,
			})
			env.door = env.runtime.workspace.Door
			env.record("Unseen.Applied")
			return env
		end
		local function face(player, position, degrees)
			player.Character:PivotTo(CFrame.new(position) * CFrame.Angles(0, math.rad(degrees), 0))
		end

		it("waits until every player has turned away", function()
			local env = setup()
			local a = env.player("A", Vector3.new(0, 3, 0)) -- faces the door
			local b = env.player("B", Vector3.new(10, 3, 0))
			face(b, Vector3.new(10, 3, 0), 180)
			local calls = 0
			local unseen = env.get("Unseen")
			local options = {
				OnApplied = function()
					calls += 1
				end,
			}
			expect(unseen:Move("Door", env.door, TO, options)).toBe(true)
			expect(unseen:Move("Door", env.door, TO)).toBe(false) -- already waiting
			env.pass(5)
			expect(env.door.CFrame.Position.X).toBe(0)
			expect(unseen:IsWaiting("Door")).toBe(true)
			face(a, Vector3.new(0, 3, 0), 60) -- still at the edge of the view
			env.pass(2)
			expect(calls).toBe(0)
			face(a, Vector3.new(0, 3, 0), 180)
			env.pass(1)
			expect(env.door.CFrame.Position.X).toBe(5)
			expect(calls).toBe(1)
			expect(#env.all("Unseen.Applied")).toBe(1)
			env.pass(3)
			expect(calls).toBe(1)
		end)

		it("a wall hides the change, being close never does", function()
			local env = setup(true)
			local a = env.player("A", Vector3.new(0, 3, -22))
			face(a, Vector3.new(0, 3, -22), 180)
			env.get("Unseen"):Move("Door", env.door, TO)
			env.pass(3)
			expect(env.door.CFrame.Position.X).toBe(0) -- 8 studs behind the back
			env.runtime:placeCharacter(a, Vector3.new(0, 3, 0)) -- facing it, wall between
			env.pass(1)
			expect(env.door.CFrame.Position.X).toBe(5)
		end)

		it("honours the delay, the new place, the distance and Cancel", function()
			local env = setup()
			local unseen = env.get("Unseen")
			local a = env.player("A", Vector3.new(0, 3, 0))
			face(a, Vector3.new(0, 3, 0), 180)
			unseen:Move("Late", env.door, TO, { Delay = 5 })
			env.pass(4)
			expect(env.door.CFrame.Position.X).toBe(0)
			env.pass(2)
			expect(env.door.CFrame.Position.X).toBe(5)

			unseen:Move("InView", env.door, CFrame.new(0, 5, 30)) -- would appear in front of the player
			env.pass(3)
			expect(env.door.CFrame.Position.X).toBe(5)
			unseen:Cancel("InView")
			expect(unseen:IsWaiting("InView")).toBe(false)

			unseen:Move("Far", env.door, CFrame.new(-5, 5, -30), { MaxDistance = 20 })
			env.pass(3)
			expect(env.door.CFrame.Position.X).toBe(5)
			face(a, Vector3.new(0, 3, -12), 180)
			env.pass(1)
			expect(env.door.CFrame.Position.X).toBe(-5)
		end)
	end)

	describe("Mimic", function()
		local profile = { Modules = { Mimic = true, Proximity = true } }

		-- Observer at the origin facing -Z, cover ahead, the subject far behind a wall.
		local function world(runtime)
			ground(runtime)
			part(runtime, "Cover", Vector3.new(10, 12, 1), Vector3.new(0, 6, -14))
			part(runtime, "Wall", Vector3.new(400, 60, 1), Vector3.new(0, 30, 60))
		end
		local function scene(before, otherProfile)
			local env = boot(otherProfile or profile, before or { world })
			env.record("Mimic.Shown")
			env.record("Mimic.Ended")
			env.observer = env.player("Citra", Vector3.new(0, 3, 0), true)
			env.subject = env.player("Bima", Vector3.new(0, 3, 100))
			env.camera = env.runtime.workspace.CurrentCamera
			env.camera.CFrame = CFrame.new(0, 4.5, 0)
			env.kernel = env.client()
			env.controller = env.kernel:GetModule("MimicController")
			env.controller.AutoRun = false
			env.ended = {}
			env.onEnded = function(seen)
				table.insert(env.ended, seen)
			end
			-- Runs client frames until done() or the limit; returns whether done.
			env.frames = function(seconds, done)
				for _ = 1, math.ceil(seconds * 20) do
					env.controller:Tick(0.05)
					if done and done() then
						return true
					end
				end
				return false
			end
			env.figure = function()
				return env.runtime.workspace:FindFirstChild("Figure")
			end
			env.glimpse = function()
				return env.runtime.workspace:FindFirstChild("Glimpse")
			end
			-- Keeps the camera on somebody until they are gone. Returns whether they
			-- went, and whether their chest was in clear view just before that.
			env.stare = function(name, seconds)
				local eye = env.camera.CFrame.Position
				local last = nil
				local gone = env.frames(seconds, function()
					local model = env.runtime.workspace:FindFirstChild(name)
					if not model then
						return true
					end
					last = model:GetPivot().Position
					env.camera.CFrame = lookAt(eye, Vector3.new(last.X, eye.Y, last.Z))
					return false
				end)
				return gone, last ~= nil and env.get("Proximity"):IsClear(eye, last + Vector3.new(0, 0.5, 0))
			end
			return env
		end

		it("walks a teammate's look into view from behind cover, for one player only", function()
			local env = scene()
			local lines = {}
			local speaker = nil
			env.kernel.Events:Subscribe("Mimic.Line", function(text, model)
				speaker = model
				table.insert(lines, text)
			end)
			local mimic, proximity = env.get("Mimic"), env.get("Proximity")
			expect(mimic:ShowFigure(env.observer, env.subject, { Line = "Lagi cari apa?", OnEnded = env.onEnded })).toBe(
				true
			)
			local sent = env.sent("Mimic.Show")
			expect(#sent).toBe(1)
			expect(sent[1].player).toBe(env.observer)
			local data = sent[1].args[1]
			local eye = Vector3.new(0, 4.5, 0)
			local flat = Vector3.new(data.From.X, 3, data.From.Z)
			expect((flat - Vector3.new(0, 3, 0)).Magnitude >= 15).toBe(true)
			expect((flat - Vector3.new(0, 3, 0)).Magnitude <= 25.01).toBe(true)
			expect(proximity:IsClear(eye, data.From + Vector3.new(0, 4.5, 0))).toBe(false) -- starts hidden
			expect(proximity:IsClear(eye, data.To + Vector3.new(0, 4.5, 0))).toBe(true) -- ends in view
			expect(select(2, mimic:ShowFigure(env.observer, env.subject))).toBe("Busy")

			-- Look at where it stops.
			local to = data.To
			env.camera.CFrame = lookAt(eye, Vector3.new(to.X, 4.5, to.Z))
			env.frames(4, function()
				return #lines > 0
			end)
			expect(lines[1]).toBe("Lagi cari apa?")
			env.frames(0.5)
			local figure = env.figure()
			expect(speaker).toBe(figure)
			expect(figure.HumanoidRootPart.Anchored).toBe(true)
			expect(figure.HumanoidRootPart.CanCollide).toBe(false)
			local at = figure:GetPivot().Position
			expect((at - to).Magnitude < 4).toBe(true)

			-- A look away does not make it vanish; in the end it walks off.
			env.camera.CFrame = lookAt(eye, eye - (Vector3.new(to.X, 4.5, to.Z) - eye))
			env.frames(2)
			expect(env.figure()).toBeTruthy()
			env.camera.CFrame = lookAt(eye, Vector3.new(to.X, 4.5, to.Z))
			env.frames(1)
			expect((env.figure():GetPivot().Position - to).Magnitude < 4).toBe(true)
			local gone, popped = env.stare("Figure", 30)
			expect(gone).toBe(true)
			expect(popped).toBe(false)
			expect(#env.ended).toBe(1)
			expect(env.ended[1]).toBe(true)
			expect(mimic:IsActive(env.observer)).toBe(false)
			expect(#env.runtime:find("ReplicatedStorage.HorrorKitMimicRigs"):GetChildren()).toBe(0)
			expect(env.all("Mimic.Ended")[1][3]).toBe(true)
		end)

		it("does its errand with things in its hand, then leaves", function()
			local env = scene()
			local runtime = env.runtime
			local character = env.subject.Character
			local arm = runtime.Instance.new("Part")
			arm.Name, arm.Size, arm.Parent = "Right Arm", Vector3.new(1, 2, 1), character
			local function tool(name)
				local item = runtime.Instance.new("Tool")
				item.Name, item.Grip = name, CFrame.new()
				local handle = runtime.Instance.new("Part")
				handle.Name, handle.Parent = "Handle", item
				local lamp = runtime.Instance.new("PointLight")
				lamp.Name, lamp.Enabled, lamp.Parent = "Flash", false, handle
				return item
			end
			tool("Radio").Parent = character -- what the real one holds is not taken over
			local log, started = {}, nil
			env.kernel.Events:Subscribe("Mimic.Line", function(text)
				table.insert(log, text)
			end)
			local ok = env.get("Mimic"):ShowFigure(env.observer, env.subject, {
				Items = { tool("Torch"), tool("Camera") },
				Held = "Torch",
				Duration = 40,
				OnEnded = env.onEnded,
				Acts = {
					{ Do = "Wait", Time = 1, Player = true },
					{ Do = "Take", Item = "Camera" },
					{ Do = "Flash" },
					{ Do = "Jump" },
					{ Do = "Say", Line = "sini", Time = 2 },
					{ Do = "Walk", At = Vector3.new(30, 0, -20), Stop = 3 },
					{ Do = "Take" },
				},
			})
			expect(ok).toBe(true)
			local data = env.sent("Mimic.Show")[1].args[1]
			local eye = Vector3.new(0, 4.5, 0)
			env.camera.CFrame = lookAt(eye, Vector3.new(data.To.X, 4.5, data.To.Z))
			env.frames(0.1)
			local figure = env.figure()
			expect(figure:FindFirstChild("HK_Items")).toBeNil() -- or they would drop to the ground
			expect(figure:FindFirstChild("Torch")).toBeTruthy()
			expect(figure:FindFirstChild("Radio")).toBeNil()
			local flashed, highest, heldCamera = false, 0, false
			local done = env.frames(40, function()
				if #env.ended > 0 then
					return true
				end
				local camera = figure:FindFirstChild("Camera")
				heldCamera = heldCamera or camera ~= nil
				expect(camera == nil or figure:FindFirstChild("Torch") == nil).toBe(true) -- one hand
				flashed = flashed or (camera ~= nil and camera.Handle.Flash.Enabled)
				started = started or figure:GetPivot().Position.Y
				highest = math.max(highest, figure:GetPivot().Position.Y - started)
				return false
			end)
			expect(done).toBe(true)
			expect(heldCamera and flashed).toBe(true)
			expect(highest > 3 and highest < 8).toBe(true)
			expect(#log).toBe(1)
			expect(log[1]).toBe("sini")
			expect(figure:FindFirstChildWhichIsA("Tool")).toBeNil()
			expect((figure:GetPivot().Position * Vector3.new(1, 0, 1) - Vector3.new(30, 0, -20)).Magnitude < 5).toBe(
				true
			)
		end)

		it("leaves its errand when the player walks up to touch it", function()
			local env = scene()
			env.get("Mimic"):ShowFigure(env.observer, env.subject, {
				OnEnded = env.onEnded,
				Acts = { { Do = "Wait", Time = 60, Player = true } },
			})
			local to = env.sent("Mimic.Show")[1].args[1].To
			env.camera.CFrame = lookAt(Vector3.new(0, 4.5, 0), Vector3.new(to.X, 4.5, to.Z))
			env.frames(5)
			expect(#env.ended).toBe(0)
			env.runtime:placeCharacter(env.observer, to + Vector3.new(0, 3, 6)) -- close, as people stand
			env.frames(3)
			expect(#env.ended).toBe(0)
			env.runtime:placeCharacter(env.observer, to + Vector3.new(0, 3, 2))
			env.frames(0.2)
			expect(#env.ended).toBe(1)
			expect(env.figure()).toBeTruthy() -- on foot
		end)

		it("walks back behind cover when watched, and is dropped when never seen", function()
			local env = scene()
			local mimic = env.get("Mimic")
			mimic:ShowFigure(env.observer, env.subject, { OnEnded = env.onEnded })
			local to = env.sent("Mimic.Show")[1].args[1].To
			local eye = Vector3.new(0, 4.5, 0)
			env.camera.CFrame = lookAt(eye, Vector3.new(to.X, 4.5, to.Z))
			env.frames(11)
			expect(env.figure()).toBeTruthy()
			expect(env.frames(6, function()
				return env.figure() == nil
			end)).toBe(true)
			expect(env.ended[1]).toBe(true)

			mimic:ShowFigure(env.observer, env.subject, { OnEnded = env.onEnded })
			env.camera.CFrame = lookAt(eye, Vector3.new(0, 4.5, 50)) -- never turns around
			env.frames(13)
			expect(env.figure()).toBeNil()
			expect(env.ended[2]).toBe(false)
		end)

		it("never shows the figure together with the real player", function()
			local env = scene()
			local mimic = env.get("Mimic")
			mimic:ShowFigure(env.observer, env.subject, { OnEnded = env.onEnded })
			expect(env.figure()).toBeTruthy()
			env.pass(1)
			expect(env.figure()).toBeTruthy()
			env.runtime:placeCharacter(env.subject, Vector3.new(0, 3, 50)) -- in front of the wall
			env.pass(0.25, 0.25)
			env.frames(6) -- it was not in view: dropped without a walk, or off the screen
			expect(env.figure()).toBeNil()
			expect(#env.ended).toBe(1)
			expect(select(2, mimic:ShowFigure(env.observer, env.subject))).toBe("SubjectVisible")
			env.runtime:placeCharacter(env.subject, Vector3.new(0, 3, 100))
			mimic:ShowFigure(env.observer, env.subject)
			env.runtime:removePlayer(env.subject) -- a player who left is not shown any more
			env.frames(6)
			expect(env.figure()).toBeNil()
		end)

		it("leaves on foot when the real player comes while it is watched, also without cover", function()
			local env = scene()
			local mimic = env.get("Mimic")
			mimic:ShowFigure(env.observer, env.subject, { OnEnded = env.onEnded })
			local to = env.sent("Mimic.Show")[1].args[1].To
			env.camera.CFrame = lookAt(Vector3.new(0, 4.5, 0), Vector3.new(to.X, 4.5, to.Z))
			env.frames(3)
			env.runtime.workspace.Cover.Parent = nil -- nowhere to hide any more
			env.runtime:placeCharacter(env.subject, Vector3.new(0, 3, 50))
			env.pass(0.25, 0.25)
			expect(env.ended[1]).toBe(true)
			expect(mimic:IsActive(env.observer)).toBe(false)
			local from = env.figure():GetPivot().Position
			expect((env.stare("Figure", 3))).toBe(false)
			local now = env.figure():GetPivot().Position
			expect(now.Magnitude > from.Magnitude + 10).toBe(true) -- away from the player
			expect((env.stare("Figure", 60))).toBe(true) -- far off it fades
		end)

		it("does not take an invisible wall for cover", function()
			local env = scene()
			local mimic = env.get("Mimic")
			mimic:ShowFigure(env.observer, env.subject, { OnEnded = env.onEnded })
			local to = env.sent("Mimic.Show")[1].args[1].To
			env.camera.CFrame = lookAt(Vector3.new(0, 4.5, 0), Vector3.new(to.X, 4.5, to.Z))
			env.frames(2)
			local fence = part(env.runtime, "Fence", Vector3.new(80, 30, 1), Vector3.new(0, 15, -5))
			fence.Transparency = 1
			env.runtime.workspace.Cover.Parent = nil
			mimic:Hide(env.observer)
			env.frames(2)
			expect(env.figure()).toBeTruthy()
		end)

		it("refuses figures without cover and ignores forged answers", function()
			local env = scene({
				ground,
				function(runtime)
					part(runtime, "Wall", Vector3.new(400, 60, 1), Vector3.new(0, 30, 60))
				end,
			})
			local mimic = env.get("Mimic")
			expect(select(2, mimic:ShowFigure(env.observer, env.subject))).toBe("NoPlace")
			expect(select(2, mimic:ShowFigure(env.observer, env.observer))).toBe("SamePlayer")
			expect(select(2, mimic:ShowGlimpse(env.observer))).toBe("NoSpot")

			part(env.runtime, "Cover", Vector3.new(10, 12, 1), Vector3.new(0, 6, -14))
			mimic:ShowFigure(env.observer, env.subject, { OnEnded = env.onEnded })
			local remotes = env.kernel:GetModule("RemoteClient")
			remotes:Fire("Mimic.Finished", 999, true)
			remotes:Fire("Mimic.Finished", "x", true)
			expect(#env.ended).toBe(0)
			env.pass(40) -- the client never answers
			expect(env.ended[1]).toBe(true)
		end)

		it("stands a silhouette at the edge of the screen that a look removes", function()
			local env = scene({
				function(runtime)
					world(runtime)
					part(runtime, "Spot", Vector3.new(1, 0.2, 1), Vector3.new(0, 0, 20), "HK_GlimpseSpot").CanQuery =
						false
				end,
			})
			local mimic = env.get("Mimic")
			local eye = Vector3.new(0, 4.5, 0)
			-- Facing +Z, turned by an angle; the screen edge is at about 51 degrees.
			local function turn(degrees)
				local angle = math.rad(degrees)
				env.camera.CFrame = lookAt(eye, eye + Vector3.new(math.sin(angle), 0, math.cos(angle)))
			end
			expect(mimic:ShowGlimpse(env.observer, { OnEnded = env.onEnded })).toBe(true)
			turn(0)
			env.frames(1)
			expect(env.glimpse()).toBeNil() -- in the middle: nothing
			turn(120)
			env.frames(1)
			expect(env.glimpse()).toBeNil() -- off screen: nothing
			turn(46)
			env.frames(0.35)
			expect(env.glimpse()).toBeTruthy()
			expect(#env.glimpse():GetChildren()).toBe(3)
			turn(25)
			env.frames(0.05)
			expect(env.glimpse()).toBeNil()
			expect(env.ended[1]).toBe(true)
			expect(#env.runtime.soundsPlayed).toBe(0)

			-- At most a second when the player does not react.
			turn(46)
			mimic:ShowGlimpse(env.observer, { OnEnded = env.onEnded })
			env.frames(0.5)
			expect(env.glimpse()).toBeTruthy()
			env.frames(0.7)
			expect(env.glimpse()).toBeNil()
			expect(env.ended[2]).toBe(true)

			-- No good moment within the window: nothing happened.
			turn(0)
			mimic:ShowGlimpse(env.observer, { OnEnded = env.onEnded })
			env.frames(61)
			expect(env.ended[3]).toBe(false)

			-- Swept away by the camera at once: nobody saw it, so it does not count.
			mimic:ShowGlimpse(env.observer, { OnEnded = env.onEnded })
			turn(46)
			env.frames(0.05)
			expect(env.glimpse()).toBeTruthy()
			turn(0)
			env.frames(0.05)
			expect(env.glimpse()).toBeNil()
			expect(env.ended[4]).toBe(false)
		end)

		describe("Walker", function()
			local EYE = Vector3.new(0, 4.5, 0)
			-- Two blocks of cover ahead with open ground between and around them.
			local function covers(runtime)
				ground(runtime)
				part(runtime, "Left", Vector3.new(24, 14, 2), Vector3.new(-20, 7, -40))
				part(runtime, "Right", Vector3.new(24, 14, 2), Vector3.new(20, 7, -40))
				part(runtime, "Wall", Vector3.new(400, 60, 1), Vector3.new(0, 30, 60))
			end
			local function walker(env)
				return env.runtime.workspace:FindFirstChild("Walker")
			end
			local function start(env, subject, options)
				options = options or {}
				options.OnEnded = env.onEnded
				local ok = false
				for _ = 1, 40 do -- the search is random
					ok = env.get("Mimic"):ShowWalker(env.observer, subject, options)
					if ok then
						break
					end
				end
				expect(ok).toBe(true)
				local data = env.sent("Mimic.Show")[1].args[1]
				local middle = data.Path[math.ceil(#data.Path / 2)]
				env.camera.CFrame = lookAt(EYE, Vector3.new(middle.X, 4.5, middle.Z))
				return data
			end

			it("may stop halfway to look, and go on", function()
				local env = scene({ covers })
				local data = start(env, env.subject, { Manner = "Turn" })
				local still, before = 0, nil
				for _ = 1, 400 do
					env.frames(0.05)
					local model = walker(env)
					if not model then
						break
					end
					env.camera.CFrame =
						lookAt(EYE, Vector3.new(model:GetPivot().Position.X, 4.5, model:GetPivot().Position.Z))
					local now = model:GetPivot().Position
					still += if before and (now - before).Magnitude < 0.01 then 0.05 else 0
					before = now
				end
				expect(data.Manner).toBe("Turn")
				expect(still > 1.8 and still < 4).toBe(true)
			end)

			it("crosses the distance once, and is gone when something hides it", function()
				local env = scene({ covers })
				local data = start(env, env.subject)
				local proximity = env.get("Proximity")
				local function clear(feet)
					return proximity:IsClear(EYE, feet + Vector3.new(0, 4.5, 0))
				end
				expect(data.Kind).toBe("Walker")
				expect(clear(data.Path[1])).toBe(false)
				local open = 0
				for index, feet in data.Path do
					expect((feet - EYE).Magnitude >= 28).toBe(true)
					open += if clear(feet) then 1 else 0
					if index > 1 then
						expect((feet - data.Path[index - 1]).Magnitude < 4.5).toBe(true)
					end
				end
				expect(open >= 2).toBe(true)
				env.frames(0.1)
				expect(walker(env)).toBeTruthy()
				expect(walker(env).HumanoidRootPart.CanCollide).toBe(false)
				expect(env.frames(12, function()
					return walker(env) == nil
				end)).toBe(true)
				expect(#env.ended).toBe(1)
				expect(env.ended[1]).toBe(true)
				expect(env.get("Mimic"):IsActive(env.observer)).toBe(false)
			end)

			it("waits for the player's look, and costs nothing when it never comes", function()
				local env = scene({ covers })
				start(env, env.subject)
				env.camera.CFrame = lookAt(EYE, EYE + Vector3.new(0, 0, 10))
				env.frames(10)
				expect(walker(env)).toBeNil()
				env.frames(11)
				expect(#env.ended).toBe(1)
				expect(env.ended[1]).toBe(false)
			end)

			it("walks on when the player turns away, and leaves when the real one appears", function()
				local env = scene({ covers })
				start(env, env.subject)
				env.frames(12, function()
					local model = walker(env)
					local at = model and model:GetPivot().Position
					return at ~= nil and env.get("Proximity"):IsClear(EYE, at + Vector3.new(0, 1, 0))
				end)
				env.frames(1)
				expect(walker(env)).toBeTruthy()
				env.camera.CFrame = lookAt(EYE, EYE + Vector3.new(0, 0, 10))
				env.frames(0.05)
				expect(walker(env)).toBeTruthy() -- it walks on, and is dropped later
				env.frames(12)
				expect(walker(env)).toBeNil()
				expect(env.ended[1]).toBe(true)

				local other = scene({ covers })
				start(other, other.subject)
				other.frames(0.1)
				expect(walker(other)).toBeTruthy()
				other.runtime:placeCharacter(other.subject, Vector3.new(0, 3, 20))
				other.get("Mimic"):Tick()
				expect(other.get("Mimic"):IsActive(other.observer)).toBe(false)
				local gone, popped = other.stare("Walker", 30)
				expect(gone).toBe(true)
				expect(popped).toBe(false)
			end)

			it("solo: the player's own rig in another look, and refused without cover", function()
				local env = scene({ covers })
				local dressed = nil
				start(env, env.observer, {
					Dress = function(rig)
						dressed = rig
						rig:SetAttribute("Dressed", true)
					end,
				})
				expect(dressed).toBeTruthy()
				env.frames(0.1)
				expect(walker(env):GetAttribute("Dressed")).toBe(true)
				env.get("Mimic"):Tick()
				expect(walker(env)).toBeTruthy() -- there is no real one to appear

				local bare = scene({ ground })
				expect(select(2, bare.get("Mimic"):ShowWalker(bare.observer, bare.observer))).toBe("NoPlace")
			end)
		end)

		describe("Watcher", function()
			local EYE = Vector3.new(0, 4.5, 0)
			local function watcher(env)
				return env.runtime.workspace:FindFirstChild("Watcher")
			end
			local function start()
				local env = scene()
				local ok, _, at = env.get("Mimic"):ShowWatcher(env.observer, env.observer, { OnEnded = env.onEnded })
				expect(ok).toBe(true)
				local function turn(point)
					env.camera.CFrame = lookAt(EYE, Vector3.new(point.X, 4.5, point.Z))
				end
				turn(Vector3.new(0, 0, -10))
				return env, at, turn
			end

			it("stands behind the player, and walks off once they look away", function()
				local env, at, turn = start()
				local feet = at.Position
				expect(feet.Z > 5).toBe(true) -- the player faces -Z
				expect(feet.Magnitude >= 15.9 and feet.Magnitude <= 30.1).toBe(true)
				expect(at.LookVector:Dot(-feet.Unit) > 0.99).toBe(true)
				env.frames(0.5)
				expect(watcher(env)).toBeTruthy()
				expect(watcher(env).HumanoidRootPart.CanCollide).toBe(false)
				turn(feet)
				env.frames(1)
				expect(watcher(env)).toBeTruthy()
				turn(-feet)
				env.frames(0.1)
				expect(env.ended[1]).toBe(true)
				expect(watcher(env)).toBeTruthy() -- a quick look back still finds it, walking off
				env.frames(1)
				expect((watcher(env):GetPivot().Position - feet).Magnitude > 3.5).toBe(true)
				env.frames(5)
				expect(watcher(env)).toBeNil()
			end)

			it("is not there when it would pop up in view, and leaves a player who stares", function()
				local env, at, turn = start()
				turn(at.Position)
				env.frames(1)
				expect(watcher(env)).toBeNil()
				turn(-at.Position)
				env.frames(0.1)
				turn(at.Position)
				env.frames(3)
				expect(watcher(env)).toBeTruthy()
				env.frames(1.5)
				expect(env.ended[1]).toBe(true)
				local from = watcher(env):GetPivot().Position
				env.stare("Watcher", 2)
				expect((watcher(env):GetPivot().Position - from).Magnitude > 5).toBe(true)
			end)

			it("costs nothing when the player never turns, and can be shared", function()
				local env, at = start()
				env.frames(31)
				expect(watcher(env)).toBeNil()
				expect(env.ended[1]).toBe(false)
				local _, _, same = env.get("Mimic"):ShowWatcher(env.subject, env.subject, { At = at })
				expect(same).toBe(at)
				env.get("Mimic"):Tick()
				expect(env.get("Mimic"):IsActive(env.subject)).toBe(true)
			end)

			it("ahead of the player steps in only while the game covers the screen", function()
				local env = scene()
				local ok, _, at = env.get("Mimic")
					:ShowWatcher(env.observer, env.observer, { OnEnded = env.onEnded, Ahead = true })
				expect(ok).toBe(true)
				local feet = at.Position
				expect(math.deg(math.atan2(math.abs(feet.X), -feet.Z)) < 37).toBe(true) -- on a phone's screen
				env.camera.CFrame = lookAt(EYE, Vector3.new(0, 4.5, -10))
				env.frames(1)
				expect(watcher(env)).toBeNil()
				env.kernel.State:Set("View.Covered", true)
				env.frames(0.1)
				env.kernel.State:Set("View.Covered", false)
				env.frames(1)
				expect(watcher(env)).toBeTruthy()
				env.camera.CFrame = lookAt(EYE, Vector3.new(0, 4.5, 10))
				env.frames(6)
				expect(watcher(env)).toBeNil()
				expect(env.ended[1]).toBe(true)
			end)

			it("has other manners: turning round, moving along, leaving backwards", function()
				local function meet(manner)
					local env = scene()
					local _, _, at = env.get("Mimic"):ShowWatcher(env.observer, env.observer, {
						OnEnded = env.onEnded,
						Dress = function() end,
						Manner = manner,
					})
					local feet = at.Position
					env.camera.CFrame = lookAt(EYE, Vector3.new(-feet.X, 4.5, -feet.Z))
					env.frames(0.2)
					env.camera.CFrame = lookAt(EYE, Vector3.new(feet.X, 4.5, feet.Z))
					return env
				end
				local function facing(env)
					local pivot = watcher(env):GetPivot()
					return pivot.LookVector:Dot(((EYE - pivot.Position) * Vector3.new(1, 0, 1)).Unit)
				end

				local env = meet("Turn")
				env.frames(1)
				expect(facing(env) < -0.99).toBe(true)
				env.frames(3.8)
				expect(facing(env) > 0.99).toBe(true)
				expect(#env.ended).toBe(0)
				env.frames(1.5)
				expect(env.ended[1]).toBe(true)

				env = meet("Mirror")
				env.frames(1)
				local stood = watcher(env):GetPivot().Position
				for step = 1, 20 do
					env.runtime:placeCharacter(env.observer, Vector3.new(step * 0.2, 3, 0))
					env.frames(1 / 30)
				end
				local aside = watcher(env):GetPivot().Position - stood
				expect(aside.Magnitude > 2 and aside.Magnitude < 5).toBe(true)
				env.frames(3)
				expect(#env.ended).toBe(0) -- it stays longer than the others
				env.frames(7)
				expect(env.ended[1]).toBe(true)

				env = meet("Backward")
				env.frames(4)
				expect(env.ended[1]).toBe(true)
				local from = watcher(env):GetPivot().Position
				env.stare("Watcher", 1)
				local pivot = watcher(env):GetPivot()
				expect((pivot.Position - from).Magnitude > 4).toBe(true)
				expect(pivot.LookVector:Dot((pivot.Position - from).Unit) < -0.9).toBe(true)
			end)

			it("as an undisguised double keeps to the rules of a figure", function()
				local env = scene()
				local mimic = env.get("Mimic")
				expect(mimic:ShowWatcher(env.observer, env.subject, { OnEnded = env.onEnded })).toBe(true)
				env.runtime:placeCharacter(env.subject, Vector3.new(4, 3, 0))
				mimic:Tick()
				env.frames(0.2)
				expect(mimic:IsActive(env.observer)).toBe(false)
				local ok, reason = mimic:ShowWatcher(env.observer, env.subject)
				expect(ok).toBe(false)
				expect(reason).toBe("SubjectVisible")
				expect(mimic:ShowWatcher(env.observer, env.subject, { Dress = function() end })).toBe(true)
			end)
		end)

		describe("GlimpseAnywhere", function()
			local anywhere = {
				Modules = { Mimic = true, Proximity = true },
				ModuleSettings = { Mimic = { GlimpseAnywhere = true } },
			}
			local function open(build)
				return scene({
					function(runtime)
						ground(runtime)
						if build then
							build(runtime)
						end
					end,
				}, anywhere)
			end

			it("finds a place at the edge of the camera without prepared spots", function()
				local env = open()
				for _ = 1, 4 do -- more would run into the remote's rate limit
					expect(env.get("Mimic"):ShowGlimpse(env.observer, { OnEnded = env.onEnded })).toBe(true)
					expect(env.frames(5, env.glimpse)).toBe(true)
					local at = env.glimpse():GetPivot().Position
					expect(math.abs(at.Y) < 0.01).toBe(true) -- feet on the ground
					local flat = Vector3.new(at.X, 0, at.Z)
					expect(flat.Magnitude >= 11.5 and flat.Magnitude <= 35).toBe(true)
					local degrees = math.deg(math.atan2(math.abs(at.X), -at.Z))
					expect(degrees > 39 and degrees < 51.5).toBe(true)
					env.frames(1.1)
					expect(env.glimpse()).toBeNil()
				end
				expect(#env.ended).toBe(4)
			end)

			it("refuses walls, water, blocked views and cramped places", function()
				local function never(build)
					local env = open(build)
					env.get("Mimic"):ShowGlimpse(env.observer, { OnEnded = env.onEnded })
					expect(env.frames(59, env.glimpse)).toBe(false)
					env.frames(2)
					expect(env.ended[1]).toBe(false)
				end
				never(function(runtime) -- walls close to both sides
					part(runtime, "Left", Vector3.new(1, 20, 80), Vector3.new(-5, 10, 0))
					part(runtime, "Right", Vector3.new(1, 20, 80), Vector3.new(5, 10, 0))
				end)
				never(function(runtime) -- water all around the player
					part(runtime, "Pier", Vector3.new(6, 1, 6), Vector3.new(0, 1, 0))
					part(runtime, "Water", Vector3.new(200, 1, 200), Vector3.new(0, 0.6, 0)).CanCollide = false
				end)
				never(function(runtime) -- too low to stand under
					part(runtime, "Shelf", Vector3.new(200, 0.5, 200), Vector3.new(0, 5.4, 0))
				end)
			end)

			it("leaves the first half of the window to prepared spots", function()
				local env = open(function(runtime)
					part(runtime, "Spot", Vector3.new(1, 0.2, 1), Vector3.new(0, 0, 20), "HK_GlimpseSpot").CanQuery =
						false
				end)
				env.get("Mimic"):ShowGlimpse(env.observer) -- the spot is behind the player
				expect(env.frames(29, env.glimpse)).toBe(false)
				expect(env.frames(6, env.glimpse)).toBe(true)
			end)
		end)
	end)
end
