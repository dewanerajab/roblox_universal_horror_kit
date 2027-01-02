-- The lobby: Rooms and PlaceTravel (HorrorKit) with the boats, map and panel
-- of YANG MEMANGGIL on top.
local roblox = require("@lune/roblox")
local Vector3 = roblox.Vector3

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect
	local SOURCEMAP = "games/YangMemanggil/sourcemap.json"
	local GAME = "ServerScriptService.YangMemanggil."

	local function boot(options)
		options = options or {}
		local runtime = t.newRuntime({ Sourcemap = SOURCEMAP })
		runtime.game.PlaceId = 77
		local LobbyMap = runtime:require(GAME .. "LobbyMap")
		local map = LobbyMap.Build(runtime.workspace)
		local profile = table.clone(runtime:require(GAME .. "LobbyProfile"))
		profile.ModuleSettings = table.clone(profile.ModuleSettings)
		profile.ModuleSettings.Lobby = { AutoTick = false }
		profile.ModuleSettings.Rooms = table.clone(profile.ModuleSettings.Rooms)
		profile.ModuleSettings.Rooms.AutoTick = false

		local env = { runtime = runtime, map = map, now = 1000, trips = {}, waited = {}, refuse = options.Refuse or 0 }
		local Modules = "ServerScriptService.HorrorKitServer.Modules.Multiplayer."
		runtime:require(Modules .. "PlaceTravel"):SetTransport({
			NewServerId = function()
				return "server-1"
			end,
			Teleport = function(placeId, players, serverId, data)
				if env.refuse > 0 then
					env.refuse -= 1
					error("refused")
				end
				table.insert(env.trips, { Place = placeId, Players = players, Server = serverId, Data = data })
			end,
			OnFailed = function(callback)
				env.fail = callback
				return { Disconnect = function() end }
			end,
			Wait = function(seconds)
				table.insert(env.waited, seconds)
			end,
		})
		local Logger = runtime:require("ReplicatedStorage.HorrorKit.Core.Logger")
		local logger = Logger.new({ Level = "Info", UseDefaultSink = false })
		env.logs = {}
		logger:AddSink(function(record)
			table.insert(env.logs, record)
		end)
		env.result = runtime:require("ServerScriptService.HorrorKitServer.Core.ServerBoot").Run({
			Profile = profile,
			ModulesContainer = runtime:find("ServerScriptService.HorrorKitServer.Modules"),
			Modules = { runtime:require(GAME .. "Modules.Lobby") },
			Logger = logger,
		})
		function env.get(name)
			return env.result.Kernel:GetModule(name)
		end
		env.rooms, env.lobby = env.get("Rooms"), env.get("Lobby")
		for _, module in { env.rooms, env.lobby } do
			module:SetClock(function()
				return env.now
			end)
		end
		function env.pass(seconds)
			for _ = 1, seconds do
				env.now += 1
				env.rooms:Tick()
				env.lobby:Tick()
			end
		end
		function env.player(name, isLocal)
			local player = runtime:addPlayer({ Name = name, Local = isLocal })
			runtime:placeCharacter(player, Vector3.new(3000, 3, 30))
			return player
		end
		function env.deck(id)
			return map.Boats[id].Deck.CFrame
		end
		function env.sign(id)
			return map.Boats[id].Deck.Status.Text.Text
		end
		function env.at(player)
			return player.Character.HumanoidRootPart.Position
		end
		return env
	end

	describe("Rooms", function()
		it("the first player leads and the longest member takes over", function()
			local env = boot()
			local a, b, c = env.player("A"), env.player("B"), env.player("C")
			expect(env.rooms:Join(a, "2")).toBe(true)
			expect(env.rooms:Join(b, "2")).toBe(true)
			expect(env.rooms:Join(c, "2")).toBe(true)
			expect(env.rooms:GetSnapshot("2").Leader).toBe(a.UserId)
			env.rooms:Leave(a)
			expect(env.rooms:GetSnapshot("2").Leader).toBe(b.UserId)
			env.runtime:removePlayer(b)
			expect(env.rooms:GetSnapshot("2").Leader).toBe(c.UserId)
			expect(env.rooms:GetSnapshot("2").Members).toHaveLength(1)
		end)

		it("refuses full, unknown and second rooms", function()
			local env = boot()
			local a, b, c = env.player("A"), env.player("B"), env.player("C")
			env.rooms:Join(a, "1")
			expect(env.rooms:Configure(a, { Limit = 2 })).toBe(true)
			env.rooms:Join(b, "1")
			expect(select(2, env.rooms:Join(c, "1"))).toBe("Full")
			expect(select(2, env.rooms:Join(c, "9"))).toBe("UnknownRoom")
			expect(select(2, env.rooms:Join(a, "2"))).toBe("AlreadyInRoom")
			expect(select(2, env.rooms:Configure(a, { Limit = 1 }))).toBe("BadLimit")
			expect(select(2, env.rooms:Configure(a, { Limit = 7 }))).toBe("BadLimit")
			expect(select(2, env.rooms:Configure(a, { Choice = "Chapter5" }))).toBe("BadChoice")
			expect(select(2, env.rooms:Configure(b, { Limit = 3 }))).toBe("NotLeader")
			expect(select(2, env.rooms:Kick(b, a.UserId))).toBe("NotLeader")
			expect(env.rooms:Kick(a, b.UserId)).toBe(true)
			expect(env.rooms:GetRoomId(b)).toBeNil()
		end)

		it("a friends-only room admits friends of the leader, and an empty room is reset", function()
			local env = boot()
			local a, b, c = env.player("A"), env.player("B"), env.player("C")
			env.rooms:SetFriendCheck(function(player)
				return player == b
			end)
			env.rooms:Join(a, "1")
			env.rooms:Configure(a, { Access = "Friends", Limit = 3 })
			expect(env.rooms:Join(b, "1")).toBe(true)
			expect(select(2, env.rooms:Join(c, "1"))).toBe("FriendsOnly")
			env.rooms:Leave(a)
			env.rooms:Leave(b)
			local room = env.rooms:GetSnapshot("1")
			expect(room.Access).toBe("Open")
			expect(room.Limit).toBe(6)
		end)

		it("a room that changed during the friend check is checked again", function()
			local env = boot()
			local a, b = env.player("A"), env.player("B")
			env.rooms:Join(a, "1")
			env.rooms:Configure(a, { Access = "Friends" })
			env.rooms:SetFriendCheck(function()
				env.rooms:Leave(a)
				return true
			end)
			expect(select(2, env.rooms:Join(b, "1"))).toBe("Busy")
			expect(env.rooms:GetRoomId(b)).toBeNil()
		end)

		it("starts only when everyone is ready, and stops when someone changes their mind", function()
			local env = boot()
			local a, b, c = env.player("A"), env.player("B"), env.player("C")
			env.rooms:Join(a, "1")
			env.rooms:Join(b, "1")
			expect(select(2, env.rooms:Depart(a))).toBe("NotReady")
			env.rooms:SetReady(b, true)
			expect(select(2, env.rooms:Depart(b))).toBe("NotLeader")
			expect(env.rooms:Depart(a)).toBe(true)
			env.pass(2)
			expect(env.rooms:GetSnapshot("1").TimeLeft).toBe(3)
			expect(select(2, env.rooms:Join(c, "1"))).toBe("Busy")
			env.rooms:SetReady(b, false)
			expect(env.rooms:GetSnapshot("1").Phase).toBe("Waiting")
			env.rooms:SetReady(b, true)
			env.rooms:Depart(a)
			env.rooms:Leave(b)
			expect(env.rooms:GetSnapshot("1").Phase).toBe("Waiting")
			env.pass(10)
			expect(env.trips).toHaveLength(0)
		end)
	end)

	describe("Lobby", function()
		it("the game's bootstrap starts a lobby, and the chapter in a reserved server", function()
			for _, case in { { "", "YM_Lobby", "Area2TestMap" }, { "reserved", "Area2TestMap", "YM_Lobby" } } do
				local runtime = t.newRuntime({ Sourcemap = SOURCEMAP, PrivateServerId = case[1] })
				runtime:require(GAME .. "LobbyMap").Build(runtime.workspace)
				runtime:runScript("ServerScriptService.YangMemanggil.Bootstrap")
				expect(runtime.workspace:FindFirstChild(case[2])).toBeTruthy()
				expect(runtime.workspace:FindFirstChild(case[3])).toBeNil()
				runtime:close()
			end
		end)

		it("boots without warnings and has a boat for every room", function()
			local env = boot()
			expect(env.result.Report.Success).toBe(true)
			expect(#env.get("MapRegistry"):GetAll("Interactable")).toBe(6)
			expect(#env.get("MapRegistry"):GetInvalid()).toBe(0)
			for index = 1, 6 do
				expect(env.sign(tostring(index))).toContain("Kosong")
			end
			for _, record in env.logs do
				expect(record.Level).never_toBe("Error")
				expect(record.Level).never_toBe("Warn")
			end
		end)

		it("boards from the post, moves members to the deck and back to the dock", function()
			local env = boot()
			local a = env.player("A")
			local post = env.map.Boats["3"]["Tiang perahu 3"]
			env.runtime:placeCharacter(a, post.Position + Vector3.new(0, 0, 3))
			expect(env.get("Interaction"):TryInteract(a, post)).toBe(true)
			expect(env.rooms:GetRoomId(a)).toBe("3")
			expect((env.at(a) - env.deck("3").Position).Magnitude < 8).toBe(true)
			expect(env.sign("3")).toContain("1/6")
			env.pass(10)
			expect(env.rooms:GetRoomId(a)).toBe("3")
			env.rooms:Leave(a)
			expect((env.at(a) - env.map.Boats["3"].Landing.Position).Magnitude < 5).toBe(true)
			env.pass(3)
			expect(env.rooms:GetRoomId(a)).toBeNil()
		end)

		it("stepping aboard joins, walking off leaves, and every slot is on the deck", function()
			local env = boot()
			local players = {}
			for index = 1, 6 do
				players[index] = env.player("P" .. index)
				env.runtime:placeCharacter(players[index], env.deck("1").Position + Vector3.new(0, 3, 0))
				env.pass(1)
				expect(env.rooms:GetRoomId(players[index])).toBe("1")
			end
			env.pass(10)
			expect(env.rooms:GetSnapshot("1").Members).toHaveLength(6)
			env.runtime:placeCharacter(players[2], Vector3.new(3000, 3, 20))
			env.pass(1)
			expect(env.rooms:GetSnapshot("1").Members).toHaveLength(5)
			-- A seventh player cannot stay on a full boat.
			env.rooms:Join(players[2], "1")
			local late = env.player("Late")
			env.runtime:placeCharacter(late, env.deck("1").Position + Vector3.new(0, 3, 0))
			env.pass(1)
			expect(env.rooms:GetRoomId(late)).toBeNil()
			expect((env.at(late) - env.map.Boats["1"].Landing.Position).Magnitude < 5).toBe(true)
		end)

		it("takes players out of the river", function()
			local env = boot()
			local a = env.player("A")
			env.runtime:placeCharacter(a, Vector3.new(3000, -9, -120))
			env.pass(1)
			expect(env.at(a).Y > 0).toBe(true)
		end)
	end)

	describe("Departure", function()
		local function departing(env)
			local a, b = env.player("A"), env.player("B")
			env.rooms:Join(a, "4")
			env.rooms:Join(b, "4")
			env.rooms:SetReady(b, true)
			env.rooms:Depart(a)
			env.pass(5)
			return a, b
		end

		it("sends the whole room to one private server", function()
			local env = boot()
			local a, b = departing(env)
			expect(env.trips).toHaveLength(1)
			expect(env.trips[1].Players).toHaveLength(2)
			expect(env.trips[1].Place).toBe(77)
			expect(env.trips[1].Data.Chapter).toBe("Chapter1")
			expect(env.rooms:GetSnapshot("4").Phase).toBe("Departing")
			expect(select(2, env.rooms:Leave(a))).toBe("Busy")
			env.runtime:removePlayer(a)
			env.runtime:removePlayer(b)
			expect(env.rooms:GetSnapshot("4").Phase).toBe("Waiting")
			expect(env.sign("4")).toContain("Kosong")
		end)

		it("tries again when Roblox refuses, and reopens the boat when it keeps refusing", function()
			local env = boot({ Refuse = 2 })
			departing(env)
			expect(env.trips).toHaveLength(1)
			expect(env.waited).toEqual({ 2, 4 })

			env = boot({ Refuse = 99 })
			local a = departing(env)
			expect(env.trips).toHaveLength(0)
			expect(env.rooms:GetSnapshot("4").Phase).toBe("Waiting")
			expect(env.rooms:GetRoomId(a)).toBe("4")
		end)

		it("a player whose teleport fails later is retried into the same server", function()
			local env = boot()
			local a, b = departing(env)
			env.runtime:removePlayer(b)
			env.fail(a, "Flooded")
			expect(env.trips).toHaveLength(2)
			expect(env.trips[2].Server).toBe(env.trips[1].Server)
			env.fail(a, "Unauthorized")
			expect(env.trips).toHaveLength(2)
			expect(env.rooms:GetSnapshot("4").Phase).toBe("Waiting")
		end)

		it("goes into a server that is already running, or to a public one", function()
			local env = boot()
			local a = env.player("A")
			local travel = env.result.Kernel:GetModule("PlaceTravel")
			expect(travel:Send({ a }, { PlaceId = 5, ServerId = "team" })).toBe(true)
			expect(env.trips[1].Server).toBe("team")
			env.fail(a, "Flooded")
			expect(env.trips[2].Server).toBe("team")
			expect(travel:Send({ a }, { PlaceId = 6, Public = true })).toBe(true)
			expect(env.trips[3].Place).toBe(6)
			expect(env.trips[3].Server).toBeNil()
		end)
	end)

	describe("Client", function()
		it("the panel lists the boats, shows the own room and sends requests", function()
			local env = boot()
			local player = env.player("Kael", true)
			local client = env.runtime:require("StarterPlayer.StarterPlayerScripts.HorrorKitClient.ClientBoot").Run({
				Timeout = 1,
				ControllersContainer = env.runtime:find(
					"StarterPlayer.StarterPlayerScripts.HorrorKitClient.Controllers"
				),
			})
			expect(client.Error).toBeNil()
			local other = env.player("B")
			env.rooms:Join(other, "2")
			local page = player.PlayerGui.Lobby.Page
			expect(page.Content.Room2.Label.Text).toContain("1/6")
			page.Content.Room2.Join.Activated:Fire()
			expect(env.rooms:GetRoomId(player)).toBe("2")
			expect(page.Visible).toBe(true)
			expect(page.Content:FindFirstChild("Room2")).toBeNil()
			expect(page.Content.Actions:FindFirstChild("Depart")).toBeNil()
			page.Content.Actions.Ready.Activated:Fire()
			expect(env.rooms:GetSnapshot("2").Members[2].Ready).toBe(true)
			env.rooms:Leave(other)
			page.Content.Options.More.Activated:Fire()
			expect(env.rooms:GetSnapshot("2").Limit).toBe(6)
			page.Content.Options.Fewer.Activated:Fire()
			expect(env.rooms:GetSnapshot("2").Limit).toBe(5)
			page.Content.Actions.Depart.Activated:Fire()
			expect(env.rooms:GetSnapshot("2").Phase).toBe("Countdown")
			expect(player.PlayerGui.Lobby.Notice.Text).toContain("5")
			client.Kernel:Stop()
		end)
	end)
end
