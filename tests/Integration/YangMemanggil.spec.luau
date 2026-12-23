-- The game built on HorrorKit: its own Rojo project, profile, test map,
-- Chapter1 (Area 2) and client panels.
local roblox = require("@lune/roblox")
local Vector3 = roblox.Vector3
local CFrame = roblox.CFrame

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect
	local SOURCEMAP = "games/YangMemanggil/sourcemap.json"
	local GAME = "ServerScriptService.YangMemanggil."
	local TICKING = { "Proximity", "Encounters", "Mimic", "Unseen", "Village", "Chapter1" }

	local function boot(options)
		options = options or {}
		local runtime = t.newRuntime({ Sourcemap = SOURCEMAP, Geometry = true })
		local map = runtime:require(GAME .. "TestMap").Build(runtime.workspace)
		local profile = table.clone(runtime:require(GAME .. "GameProfile"))
		profile.ModuleSettings = table.clone(profile.ModuleSettings)
		for _, name in TICKING do
			local settings = table.clone(profile.ModuleSettings[name] or {})
			settings.AutoTick = false
			if name ~= "Proximity" and name ~= "Unseen" then
				settings.Seed = options.Seed or 11
			end
			profile.ModuleSettings[name] = settings
		end
		profile.ModuleSettings.Chapter1.HushTime = options.HushTime or 0
		if options.NameMode then
			profile.ModuleSettings.Radio = { NameMode = options.NameMode }
		end
		local Logger = runtime:require("ReplicatedStorage.HorrorKit.Core.Logger")
		local logger = Logger.new({ Level = "Info", UseDefaultSink = false })
		local logs = {}
		logger:AddSink(function(record)
			table.insert(logs, record)
		end)
		local result = runtime:require("ServerScriptService.HorrorKitServer.Core.ServerBoot").Run({
			Profile = profile,
			ModulesContainer = runtime:find("ServerScriptService.HorrorKitServer.Modules"),
			Modules = { runtime:require(GAME .. "Modules.Chapter1"), runtime:require(GAME .. "Modules.Village") },
			Logger = logger,
		})
		local env = { runtime = runtime, map = map, result = result, logs = logs, now = 1000 }
		for _, name in TICKING do
			result.Kernel:GetModule(name):SetClock(function()
				return env.now
			end)
		end
		function env.get(name)
			return result.Kernel:GetModule(name)
		end
		function env.pass(seconds)
			for _ = 1, seconds do
				env.now += 1
				for _, name in TICKING do
					result.Kernel:GetModule(name):Tick()
				end
			end
		end
		function env.player(name, position, isLocal)
			local player = runtime:addPlayer({ Name = name, Local = isLocal })
			runtime:placeCharacter(player, position)
			return player
		end
		function env.post(row)
			return map["Row" .. row]["Angka kapur"].Position
		end
		-- Walks to an entry's part and documents it.
		function env.document(player, id)
			for _, object in env.get("MapRegistry"):GetAll("Interactable") do
				if object.Instance:GetAttribute("HK_Entry") == id then
					runtime:placeCharacter(player, object.Instance.Position + Vector3.new(0, 0, -3))
					return env.get("Interaction"):TryInteract(player, object.Instance)
				end
			end
			error("no interactable for " .. id)
		end
		function env.radio(kind)
			local found = {}
			for _, record in env.get("Radio"):GetLog() do
				if kind == nil or record.Kind == kind then
					table.insert(found, record)
				end
			end
			return found
		end
		return env
	end

	describe("Boot", function()
		it("the game's own bootstrap starts the server and the panels start on a client", function()
			local runtime = t.newRuntime({ Sourcemap = SOURCEMAP, PrivateServerId = "reserved" })
			local player = runtime:addPlayer({ Local = true })
			runtime:runScript("ServerScriptService.YangMemanggil.Bootstrap")
			expect(runtime.workspace:FindFirstChild("Area2TestMap")).toBeTruthy()
			local client = runtime:require("StarterPlayer.StarterPlayerScripts.HorrorKitClient.ClientBoot").Run({
				Timeout = 1,
				ControllersContainer = runtime:find("StarterPlayer.StarterPlayerScripts.HorrorKitClient.Controllers"),
			})
			expect(client.Error).toBeNil()
			for _, name in { "Radio", "Notebook", "Notice" } do
				expect(player.PlayerGui:FindFirstChild(name)).toBeTruthy()
			end
			client.Kernel:Stop()
			runtime:close()
		end)

		it("enables only what the first playtest needs and accepts every map tag", function()
			local env = boot()
			expect(env.result.Report.Success).toBe(true)
			for _, name in { "AI", "Combat", "Fear", "Sanity", "Jumpscare", "Hallucination", "EventDirector" } do
				expect(env.result.Kernel:GetModuleState(name)).toBe("Disabled")
			end
			local map = env.get("MapRegistry")
			expect(#map:GetInvalid()).toBe(0)
			expect(#map:GetAll("Zone")).toBe(7)
			expect(#map:GetAll("PlayerSpawn")).toBe(6)
			expect(#map:GetAll("GlimpseSpot")).toBe(20)
			for _, record in env.logs do
				expect(record.Level).never_toBe("Error")
				expect(record.Level).never_toBe("Warn")
			end
		end)
	end)

	describe("Area 2", function()
		it("every entry can be documented and the six rows add up to 123", function()
			local env = boot()
			local player = env.player("Citra", Vector3.new(0, 3, 0))
			local completed = nil
			env.result.Kernel.Events:Subscribe("Chapter1.AreaCompleted", function(area)
				completed = area
			end)
			local total = 0
			local Area2 = env.runtime:require(GAME .. "Area2")
			for id in Area2.Entries do
				if not string.match(id, "^Row") then
					expect(env.document(player, id)).toBe(true)
				end
			end
			expect(completed).toBeNil()
			for row = 1, 6 do
				expect(env.document(player, "Row" .. row)).toBe(true)
			end
			expect(completed).toBe("Area2")
			for _, entry in env.get("Journal"):GetAll() do
				if entry.Category == "Chalk" then
					total += tonumber(entry.Text)
				end
			end
			expect(total).toBe(123)
		end)

		it("opens a row's windows for glimpses only after the row was checked", function()
			local env = boot()
			local map = env.get("MapRegistry")
			local function open()
				local count = 0
				for _, spot in map:GetAll("GlimpseSpot") do
					count += if map:IsEnabled(spot) then 1 else 0
				end
				return count
			end
			expect(open()).toBe(2) -- the hall's doorways
			env.document(env.player("Citra", Vector3.new(0, 3, 0)), "Row2")
			expect(open()).toBe(5)
		end)

		it("sends true reports to the others only, and honest hints when stuck", function()
			local env = boot()
			local citra = env.player("Citra", Vector3.new(0, 3, -110))
			local bima = env.player("Bima", Vector3.new(5, 3, -110))
			env.get("Encounters"):SetEnabled(false)
			for row = 1, 6 do
				env.document(citra, "Row" .. row)
				env.pass(30)
			end
			local done = env.radio("RowDone")
			expect(#done >= 3).toBe(true)
			for _, record in done do
				expect(record.Mimic).toBe(false)
				expect(record.SenderUserId).toBe(citra.UserId)
				expect(#record.To).toBe(1)
				expect(record.To[1]).toBe(bima)
				expect(string.match(record.Text, "deret %d s?udah")).toBeTruthy()
			end
			env.pass(300)
			expect(#env.radio("Hint")).toBe(0) -- the area is finished

			local stuck = boot()
			stuck.get("Encounters"):SetEnabled(false)
			stuck.player("Citra", Vector3.new(0, 3, -110))
			stuck.pass(238)
			expect(#stuck.radio("Hint")).toBe(0)
			stuck.pass(4)
			local hint = stuck.radio("Hint")[1]
			expect(hint.From).toBe("Posko")
			expect(string.sub(hint.Text, 1, 10)).toBe("Regu Riam,")
		end)

		it("every late message names a place its sender has already left", function()
			for seed = 1, 6 do
				local env = boot({ Seed = seed })
				local citra = env.player("Citra", env.post(1) + Vector3.new(0, 0, -4))
				local bima = env.player("Bima", Vector3.new(0, 3, 0)) -- in the hall
				local proximity = env.get("Proximity")
				local received = {}
				env.result.Kernel.Events:Subscribe("Radio.Sent", function(record)
					if record.Mimic then
						local recipient = record.To[1]
						local sender = if recipient == citra then bima else citra
						local zones = proximity:GetZonesBetween(sender, 120, 300)
						local label = proximity:GetZoneLabel(zones[1])
						local current = proximity:GetZone(sender)
						table.insert(received, {
							ok = #record.To == 1
								and record.From == sender.Name
								and string.find(record.Text, label, 1, true) ~= nil
								and zones[1] ~= current
								and record.SenderUserId == nil
								and proximity:IsSeparated(recipient),
						})
					end
				end)
				env.pass(130)
				expect(#received).toBe(0) -- nobody has moved, nothing could be late
				env.runtime:placeCharacter(bima, env.post(6) + Vector3.new(0, 0, -4))
				env.pass(300)
				expect(#received >= 1).toBe(true)
				for _, item in received do
					expect(item.ok).toBe(true)
				end
			end
		end)

		it("keeps every limit during a long session with six wandering players", function()
			local env = boot({ Seed = 5 })
			local players = {}
			local spots = { Vector3.new(0, 3, 0) }
			for row = 1, 6 do
				table.insert(spots, env.post(row) + Vector3.new(10, 0, -3))
				table.insert(spots, env.post(row) + Vector3.new(34, 0, 12)) -- inside the middle house
			end
			for index = 1, 6 do
				players[index] = env.player("P" .. index, spots[index * 2])
			end
			local figures = {}
			local events = env.result.Kernel.Events
			events:Subscribe("Mimic.Shown", function(kind, observer, subject)
				if kind == "Figure" then
					expect(env.get("Proximity"):CanSee(observer, subject)).toBe(false)
					table.insert(figures, observer)
				end
			end)
			local personal, last = {}, nil
			events:Subscribe("Encounters.Started", function(name, player)
				if name ~= "Glimpse" then
					personal[player] = (personal[player] or 0) + 1
					if name == "DelayedMessage" then
						expect(last == nil or env.now - last >= 239).toBe(true)
						last = env.now
					end
				end
			end)
			-- 45 minutes; one player moves every 25 seconds, no client answers.
			for step = 1, 108 do
				local player = players[step % 6 + 1]
				local spot = spots[(step * 5) % #spots + 1]
				player.Character:PivotTo(CFrame.new(spot) * CFrame.Angles(0, step * 1.3, 0))
				env.pass(25)
			end
			expect(last).toBeTruthy()
			local glimpses = env.get("Encounters"):GetTeamCount("Glimpse")
			print(string.format("      45 minutes, 6 players: %d figures, %d glimpses", #figures, glimpses))
			expect(#figures >= 1 and #figures <= 2).toBe(true)
			expect(glimpses >= 6).toBe(true)
			for _, player in players do
				expect((personal[player] or 0) <= 2).toBe(true)
				expect(env.get("Encounters"):GetCount(player, "Glimpse") <= 4).toBe(true)
			end
		end)

		it("finds a place for the figure from most spots in the rows", function()
			local env = boot()
			local citra = env.player("Citra", Vector3.new(0, 3, 0))
			env.player("Bima", Vector3.new(0, 3, 150))
			local bimaHidden = 0
			local placed = 0
			for row = 1, 6 do
				for _, offset in { Vector3.new(10, 0, -4), Vector3.new(34, 0, -2), Vector3.new(58, 0, -4) } do
					for turn = 0, 3 do
						local cframe = CFrame.new(env.post(row) * Vector3.new(1, 0, 1) + offset + Vector3.new(0, 3, 0))
							* CFrame.Angles(0, turn * math.pi / 2, 0)
						citra.Character:PivotTo(cframe)
						local bima = env.runtime.services.Players:FindFirstChild("Bima")
						env.runtime:placeCharacter(bima, Vector3.new(-cframe.X, 3, if cframe.Z > 0 then -150 else 150))
						local ok, reason = env.get("Mimic"):ShowFigure(citra, bima)
						if reason ~= "SubjectVisible" then
							bimaHidden += 1
							placed += if ok then 1 else 0
						end
						env.pass(60) -- the unanswered figure times out
					end
				end
			end
			print(string.format("      figure placed in %d of %d poses", placed, bimaHidden))
			expect(bimaHidden > 20).toBe(true)
			expect(placed / bimaHidden > 0.4).toBe(true)
		end)

		it("solo: the late message comes from the boat and no figure appears", function()
			local env = boot()
			env.player("Citra", Vector3.new(0, 3, 0))
			env.pass(700)
			local late = env.radio("Delayed")
			expect(#late).toBe(2)
			expect(late[1].From).toBe("Pak Idar")
			expect(late[1].Text == late[2].Text).toBe(false)
			expect(env.get("Encounters"):GetTeamCount("FamiliarStranger")).toBe(0)
		end)
	end)

	describe("Village", function()
		local function tagged(env, attribute, value)
			local found = {}
			for _, item in env.map:GetDescendants() do
				if item:GetAttribute(attribute) == value then
					table.insert(found, item)
				end
			end
			return found
		end
		local function played(env, key)
			local count = 0
			for _, sound in env.runtime.soundsPlayed do
				count += if sound.Name == "HK_" .. key then 1 else 0
			end
			return count
		end
		local function moved(parts)
			local count = 0
			for _, item in parts do
				count += if (item.CFrame.Position - item:GetAttribute("YM_To").Position).Magnitude < 0.01 then 1 else 0
			end
			return count
		end
		-- Characters face -Z; the houses are towards +Z.
		local function look(env, player, turn)
			local position = player.Character.HumanoidRootPart.Position
			player.Character:PivotTo(CFrame.new(position) * CFrame.Angles(0, turn, 0))
			env.pass(1)
		end

		it("opens one closed door of a recorded row, only behind the player", function()
			local env = boot()
			env.get("Encounters"):SetEnabled(false)
			local citra = env.player("Citra", Vector3.new(0, 3, -110))
			for row = 1, 6 do
				local doors = tagged(env, "YM_Row", row)
				expect(#doors).toBe(2)
				env.document(citra, "Row" .. row)
				env.runtime:placeCharacter(citra, doors[1].Position * Vector3.new(1, 0, 1) + Vector3.new(0, 3, -20))
				look(env, citra, math.pi) -- watching the houses
				env.pass(10)
				expect(moved(doors)).toBe(0)
				look(env, citra, 0)
				env.pass(1)
				expect(moved(doors)).toBe(1)
				expect(played(env, "DoorCreak")).toBe(row)
			end
		end)

		it("moves the raincoats after the second and the fourth row", function()
			local env = boot()
			env.get("Encounters"):SetEnabled(false)
			local citra = env.player("Citra", Vector3.new(0, 3, -110))
			local first, second = tagged(env, "YM_After", 2), tagged(env, "YM_After", 4)
			for count = 1, 4 do
				env.document(citra, "Row" .. count)
				env.runtime:placeCharacter(citra, Vector3.new(0, 3, -65)) -- facing away from the hall
				env.pass(6)
				expect(moved(first)).toBe(if count >= 2 then 1 else 0)
				expect(moved(second)).toBe(if count >= 4 then 1 else 0)
			end
		end)

		it("creaks on wood only, and rings the bell of a recorded row nobody is at", function()
			local env = boot()
			env.get("Encounters"):SetEnabled(false)
			local citra = env.player("Citra", Vector3.new(-10, 3, -110))
			local function creaks()
				return played(env, "Creak1") + played(env, "Creak2") + played(env, "Creak3")
			end
			for step = 1, 40 do
				env.runtime:placeCharacter(citra, Vector3.new(-10 + step % 10, 3, -110))
				env.pass(1)
			end
			expect(creaks()).toBe(0)
			for step = 1, 40 do
				env.runtime:placeCharacter(citra, Vector3.new(-5 + step % 10, 3.4, 0)) -- the hall floor
				env.pass(1)
			end
			expect(creaks() >= 3).toBe(true)
			env.pass(300)
			expect(played(env, "Bell")).toBe(0) -- no row recorded yet
			env.document(citra, "Row1")
			env.pass(300) -- standing at the only recorded row
			expect(played(env, "Bell")).toBe(0)
			env.runtime:placeCharacter(citra, Vector3.new(0, 3.4, 0))
			env.pass(300)
			expect(played(env, "Bell") >= 6).toBe(true)
			expect(played(env, "Bell") % 3).toBe(0)
			expect(played(env, "Forest")).toBe(1)
		end)

		it("goes silent for the player before an encounter, and drops it if they reunite", function()
			local env = boot({ HushTime = 4 })
			local citra = env.player("Citra", env.post(1) + Vector3.new(0, 0, -4))
			local bima = env.player("Bima", Vector3.new(0, 3, 0))
			local function hushes()
				local found = {}
				for _, message in env.runtime.network.toClients do
					if message.remote == "Audio.Hush" then
						table.insert(found, message.player)
					end
				end
				return found
			end
			env.pass(110)
			env.runtime:placeCharacter(bima, env.post(6) + Vector3.new(0, 0, -4))
			local waited = 0
			while #hushes() == 0 and waited < 300 do
				env.pass(1)
				waited += 1
			end
			expect(#hushes()).toBe(1)
			expect(#env.radio("Delayed")).toBe(0)
			env.runtime:placeCharacter(bima, citra.Character.HumanoidRootPart.Position + Vector3.new(3, 0, 0))
			env.pass(6)
			expect(#env.radio("Delayed")).toBe(0)
			expect(env.get("Encounters"):GetTeamCount("DelayedMessage")).toBe(0)

			local solo = boot({ HushTime = 4 })
			solo.player("Citra", Vector3.new(0, 3, 0))
			solo.pass(122)
			expect(#solo.radio("Delayed")).toBe(0)
			solo.pass(6)
			expect(#solo.radio("Delayed")).toBe(1)
		end)
	end)

	describe("RadioLines", function()
		it("keeps the approved style and never repeats a body twice in a row", function()
			local runtime = t.newRuntime({ Sourcemap = SOURCEMAP })
			local RadioLines = runtime:require(GAME .. "RadioLines")
			local rng = runtime:require("ReplicatedStorage.HorrorKit.Utilities.Rng").new(3)
			for pool, lines in RadioLines.Pools do
				local previous = nil
				local seen = {}
				for _ = 1, 200 do
					local text, body = RadioLines.Pick(rng, pool, previous)
					expect(string.lower(text)).toBe(text)
					expect(string.sub(text, -1)).never_toBe(".")
					expect(string.find(text, "Regu Riam", 1, true)).toBeNil()
					if #lines > 1 then
						expect(body == previous).toBe(false)
					end
					previous = body
					seen[text] = true
				end
				local count = 0
				for _ in seen do
					count += 1
				end
				expect(count >= #lines).toBe(true)
			end
		end)
	end)

	describe("Panels", function()
		it("show radio, objective, caption and notebook", function()
			local env = boot()
			local citra = env.player("Citra", Vector3.new(0, 3, 0), true)
			local client = env.runtime:require("StarterPlayer.StarterPlayerScripts.HorrorKitClient.ClientBoot").Run({
				Timeout = 1,
				Logger = env.runtime:require("ReplicatedStorage.HorrorKit.Core.Logger").new({ UseDefaultSink = false }),
				ControllersContainer = env.runtime:find(
					"StarterPlayer.StarterPlayerScripts.HorrorKitClient.Controllers"
				),
			})
			expect(client.Error).toBeNil()
			local gui = citra.PlayerGui
			gui.Notice.Frame.Start.Activated:Fire()
			expect(gui:FindFirstChild("Notice")).toBeNil()

			local radio = env.get("Radio")
			for index = 1, 7 do
				radio:Send({ To = { citra }, From = "Posko", Text = "pesan " .. index })
			end
			local panel = gui.Radio.Panel
			expect(panel.Line1.Text).toBe("Posko: pesan 3")
			expect(panel.Line5.Text).toBe("Posko: pesan 7")
			env.document(citra, "Row3")
			expect(string.find(panel.Objective.Text, "(1/6)", 1, true)).toBeTruthy()

			client.Kernel.Events:Publish("Mimic.Line", "Udah ketemu?")
			expect(gui.Radio.Caption.Text).toBe("Udah ketemu?")

			local page = gui.Notebook.Page
			expect(page.Entry1.Text).toBe("Deret 3\n24")
			expect(page.Visible).toBe(false)
			env.runtime.services.UserInputService.InputBegan:Fire({ KeyCode = roblox.Enum.KeyCode.J }, false)
			expect(page.Visible).toBe(true)
			env.get("Journal"):Reset()
			expect(page:FindFirstChild("Entry1")).toBeNil()
			client.Kernel:Stop()
		end)
	end)
end
