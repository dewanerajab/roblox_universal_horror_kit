-- Perception, PerceptionController and EnvironmentalMemory's Player zones. The
-- test client shares its instances with the server, so what the local player
-- sees is read from the objects, and what others see from the messages.
local roblox = require("@lune/roblox")
local Vector3 = roblox.Vector3
local CFrame = roblox.CFrame

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	local function part(runtime, name, size, position, tags, attributes)
		local p = runtime.Instance.new("Part")
		p.Name = name
		p.Size = size
		p.CFrame = CFrame.new(position)
		for key, value in attributes or {} do
			p:SetAttribute(key, value)
		end
		for _, tag in tags or {} do
			p:AddTag(tag)
		end
		p.Parent = runtime.workspace
		return p
	end

	local CHANGE = { "HK_ChangeObject" }

	local function world(runtime)
		local photo =
			part(runtime, "Photo", Vector3.new(4, 4, 0.2), Vector3.new(0, 5, -20), CHANGE, { HK_Id = "Photo" })
		local decal = runtime.Instance.new("Decal")
		decal.Texture = "four"
		decal.Transparency = 0
		decal.Parent = photo
		local stains = part(
			runtime,
			"Stains",
			Vector3.new(4, 0.2, 4),
			Vector3.new(6, 0, -20),
			CHANGE,
			{ HK_Id = "Stains", HK_Hidden = true }
		)
		stains.Transparency = 0.3
		local lamp = part(runtime, "Lamp", Vector3.new(1, 1, 1), Vector3.new(-6, 8, -20), CHANGE, { HK_Id = "Lamp" })
		runtime.Instance.new("PointLight").Parent = lamp
		part(runtime, "Doll", Vector3.new(1, 2, 1), Vector3.new(-3, 1, -20), CHANGE, { HK_Id = "Doll" })
		part(
			runtime,
			"DollTarget",
			Vector3.new(1, 2, 1),
			Vector3.new(9, 1, -20),
			{ "HK_ChangeTarget" },
			{ HK_Id = "DollTarget" }
		)
	end

	local PHOTO = {
		Versions = {
			Four = {},
			Five = { Changes = { { Kind = "Texture", Object = "Photo", Value = "five" } } },
		},
	}
	local ALL = {
		Assign = "Manual",
		Versions = {
			Other = {
				Changes = {
					{ Kind = "Show", Object = "Stains" },
					{ Kind = "LightOff", Object = "Lamp" },
					{ Kind = "Move", Object = "Doll", To = "DollTarget" },
					{ Kind = "Hide", Object = "Photo" },
				},
			},
		},
	}

	local function boot(options)
		local runtime = t.newRuntime({ Geometry = true })
		world(runtime)
		if options.map then
			options.map(runtime)
		end
		local Logger = runtime:require("ReplicatedStorage.HorrorKit.Core.Logger")
		local logs = {}
		local logger = Logger.new({ Level = "Debug", UseDefaultSink = false })
		logger:AddSink(function(record)
			table.insert(logs, record)
		end)
		local modules = { Perception = true }
		local settings = { Perception = { Seed = 3, Sets = options.sets } }
		for name, value in options.modules or {} do
			modules[name] = value ~= false
			settings[name] = value or nil
		end
		local result = runtime:require("ServerScriptService.HorrorKitServer.Core.ServerBoot").Run({
			Profile = { Name = "Perception", Version = "1.0.0", Modules = modules, ModuleSettings = settings },
			ModulesContainer = runtime:find("ServerScriptService.HorrorKitServer.Modules"),
			Logger = logger,
		})
		if not options.broken then
			expect(result.Report.Failed).toEqual({})
		end
		local env =
			{ runtime = runtime, report = result.Report, events = result.Kernel.Events, map = runtime.workspace }
		function env.get(name)
			return result.Kernel:GetModule(name)
		end
		function env.player(name, isLocal)
			local player = runtime:addPlayer({ Name = name, Local = isLocal })
			runtime:placeCharacter(player, Vector3.new(0, 3, 0))
			return player
		end
		function env.client()
			local client = runtime:require("StarterPlayer.StarterPlayerScripts.HorrorKitClient.ClientBoot").Run({
				Logger = Logger.new({ UseDefaultSink = false }),
				Timeout = 1,
				ControllersContainer = runtime:find("StarterPlayer.StarterPlayerScripts.HorrorKitClient.Controllers"),
			})
			assert(client.Success, client.Error)
			env.controller = client.Kernel:GetModule("PerceptionController")
			env.controller.AutoRun = false
			return client.Kernel
		end
		-- The newest view sent to a player: { changes, instant }.
		function env.view(player)
			local last = nil
			for _, message in runtime.network.toClients do
				if message.remote == "Perception.View" and message.player == player then
					last = message.args
				end
			end
			return last
		end
		function env.look(away)
			runtime.workspace.CurrentCamera.CFrame = CFrame.new(0, 4.5, 0)
				* CFrame.Angles(0, if away then math.pi else 0, 0)
		end
		function env.warned(fragment)
			for _, record in logs do
				if record.Level == "Warn" and string.find(record.Message, fragment, 1, true) then
					return true
				end
			end
			return false
		end
		return env
	end

	describe("Perception", function()
		it("splits versions between the players and tells each only their own", function()
			local env = boot({ sets = { Photo = PHOTO } })
			local perception = env.get("Perception")
			local players = {}
			for index = 1, 4 do
				players[index] = env.player("P" .. index)
			end
			local five = 0
			for index, player in players do
				local version = perception:GetVersion(player, "Photo")
				if index % 2 == 0 then
					expect(version).never_toBe(perception:GetVersion(players[index - 1], "Photo"))
				end
				local changes, instant = table.unpack(env.view(player))
				expect(instant).toBe(true)
				expect(#changes).toBe(if version == "Five" then 1 else 0)
				five += #changes
			end
			expect(five).toBe(2)
		end)

		it("follows roles, and falls back to the version for everyone else", function()
			local env = boot({
				modules = { Roles = { DefaultRole = "Child", Roles = { Child = {}, Seer = {} } } },
				sets = {
					Blood = {
						Assign = "Role",
						Versions = {
							Clean = {},
							Seen = { Roles = { "Seer" }, Changes = { { Kind = "Show", Object = "Stains" } } },
						},
					},
				},
			})
			local player = env.player("A")
			expect(env.get("Perception"):GetVersion(player, "Blood")).toBe("Clean")
			env.get("Roles"):Assign(player, "Seer")
			expect(env.get("Perception"):GetVersion(player, "Blood")).toBe("Seen")
			local changes, instant = table.unpack(env.view(player))
			expect(changes[1].Kind).toBe("Show")
			expect(instant).toBe(false)
		end)

		it("follows sanity without flickering at the limit", function()
			local env = boot({
				modules = { Sanity = { AutoTick = false } },
				sets = {
					Blood = {
						Assign = "Sanity",
						Versions = {
							Clean = {},
							Some = { MaxSanity = 50, Changes = { { Kind = "Show", Object = "Stains" } } },
							Dark = { MaxSanity = 20, Changes = { { Kind = "LightOff", Object = "Lamp" } } },
						},
					},
				},
			})
			local player = env.player("A")
			local function at(sanity)
				env.get("Sanity"):Set(player, sanity)
				return env.get("Perception"):GetVersion(player, "Blood")
			end
			expect(at(60)).toBe("Clean")
			expect(at(50)).toBe("Some")
			expect(at(54)).toBe("Some")
			expect(at(56)).toBe("Clean")
			expect(at(54)).toBe("Clean")
			expect(at(10)).toBe("Dark")
			expect(at(30)).toBe("Some")
		end)

		it("lets a layer win over a set, and takes it away again", function()
			local env = boot({ sets = { All = ALL } })
			local perception = env.get("Perception")
			local player = env.player("A")
			expect(perception:SetVersion(player, "All", "Other")).toBe(true)
			expect(#env.view(player)[1]).toBe(4)
			perception:SetLayer(player, "Mine", { { Kind = "LightOn", Object = "Lamp" } })
			local changes = env.view(player)[1]
			expect(#changes).toBe(4)
			expect(changes[2].Kind).toBe("LightOn")
			perception:SetLayer(player, "Mine", nil)
			expect(env.view(player)[1][2].Kind).toBe("LightOff")
			expect(select(2, perception:SetVersion(player, "Nope", "Other"))).toBe("UnknownSet")
			expect(select(2, perception:SetVersion(player, "All", "Nope"))).toBe("UnknownVersion")
		end)

		it("warns about the map, and refuses a broken profile", function()
			local env = boot({
				sets = {
					All = { Assign = "Role", Versions = { V = { Changes = { { Kind = "Show", Object = "Nope" } } } } },
				},
			})
			expect(env.warned("no HK_ChangeObject named 'Nope'")).toBe(true)
			expect(env.warned("needs the Roles module")).toBe(true)
			local broken = boot({
				broken = true,
				sets = { All = { Versions = { V = { Changes = { { Kind = "Text", Object = "Photo" } } } } } },
			})
			expect(broken.report.Failed.Perception).toContain("need Value")
		end)
	end)

	describe("PerceptionController", function()
		local function scene()
			local env = boot({ sets = { All = ALL, Photo = { Assign = "Manual", Versions = PHOTO.Versions } } })
			env.me = env.player("Me", true)
			env.look(false)
			env.client()
			return env
		end
		local function expectOriginal(map)
			expect(map.Stains.Transparency).toBe(1)
			expect(map.Lamp.PointLight.Enabled).toBe(true)
			expect(map.Doll.CFrame.Position.X).toBe(-3)
			expect(map.Photo.Transparency).toBe(0)
			expect(map.Photo.CanCollide).toBe(true)
		end

		it("changes things only once the player looks away, and back again", function()
			local env = scene()
			local perception = env.get("Perception")
			perception:SetVersion(env.me, "All", "Other")
			env.controller:Tick()
			expectOriginal(env.map)
			env.look(true)
			env.controller:Tick()
			expect(env.map.Stains.Transparency).toBe(0.3)
			expect(env.map.Lamp.PointLight.Enabled).toBe(false)
			expect(env.map.Doll.CFrame.Position.X).toBe(9)
			expect(env.map.Photo.Transparency).toBe(1)
			expect(env.map.Photo.Decal.Transparency).toBe(1)
			expect(env.map.Photo.CanCollide).toBe(false)

			env.look(false)
			perception:SetVersion(env.me, "All", nil)
			env.controller:Tick()
			expect(env.map.Doll.CFrame.Position.X).toBe(9)
			env.look(true)
			env.controller:Tick()
			expectOriginal(env.map)
		end)

		it("a wall hides the change, standing next to it does not", function()
			local env = scene()
			part(env.runtime, "Wall", Vector3.new(80, 40, 1), Vector3.new(0, 10, -10))
			env.runtime:placeCharacter(env.me, Vector3.new(-3, 3, -18))
			env.get("Perception"):SetVersion(env.me, "All", "Other")
			env.controller:Tick()
			expect(env.map.Doll.CFrame.Position.X).toBe(-3)
			env.runtime:placeCharacter(env.me, Vector3.new(0, 3, 0))
			env.controller:Tick()
			expect(env.map.Doll.CFrame.Position.X).toBe(9)
		end)

		it("does nothing for somebody else's version", function()
			local env = scene()
			local other = env.player("Other")
			env.look(true)
			env.get("Perception"):SetVersion(other, "All", "Other")
			env.controller:Tick()
			expectOriginal(env.map)
		end)

		it("keeps the override when the server changes the object, and returns to that value", function()
			local env = scene()
			local perception = env.get("Perception")
			env.look(true)
			perception:SetVersion(env.me, "All", "Other")
			env.controller:Tick()
			env.map.Lamp.PointLight.Enabled = true -- a flicker on the server
			expect(env.map.Lamp.PointLight.Enabled).toBe(false)
			env.map.Doll.CFrame = CFrame.new(-4, 1, -20)
			expect(env.map.Doll.CFrame.Position.X).toBe(9)
			perception:SetVersion(env.me, "All", nil)
			env.controller:Tick()
			expect(env.map.Lamp.PointLight.Enabled).toBe(true)
			expect(env.map.Doll.CFrame.Position.X).toBe(-4)
			env.map.Lamp.PointLight.Enabled = false -- and no longer interferes
			expect(env.map.Lamp.PointLight.Enabled).toBe(false)
		end)

		it("applies the version to objects and parts that stream in later", function()
			local env = scene()
			env.look(true)
			env.get("Perception"):SetVersion(env.me, "Photo", "Five")
			env.controller:Tick()
			local photo = env.map.Photo
			expect(env.view(env.me)[1][1].Value).toBe("five")
			expect(photo.Decal.Texture).toBe("five")
			local late = env.runtime.Instance.new("Decal")
			late.Name = "Late"
			late.Texture = "four"
			late.Parent = photo
			expect(late.Texture).toBe("five")
			photo.Parent = nil
			late.Texture = "four"
			photo.Parent = env.map
			expect(late.Texture).toBe("five")
		end)
	end)

	describe("EnvironmentalMemory, Mode = Player", function()
		local noTick = { AutoTick = false }
		local function scene(mode)
			local env = boot({
				map = function(runtime)
					for name, x in { Attic = 0, Cellar = 200 } do
						part(
							runtime,
							name,
							Vector3.new(30, 12, 60),
							Vector3.new(x, 6, 0),
							{ "HK_Zone" },
							{ HK_Id = name }
						)
					end
				end,
				modules = {
					Proximity = noTick,
					Unseen = noTick,
					EnvironmentalMemory = {
						AutoTick = false,
						Zones = {
							Attic = {
								Mode = mode,
								Stages = {
									{
										Visit = 2,
										Changes = {
											{ Kind = "Move", Object = "Doll", To = "DollTarget" },
											{ Kind = "LightOff", Object = "Lamp" },
										},
									},
									{ Visit = 3, Changes = { { Kind = "LightOn", Object = "Lamp" } } },
								},
							},
						},
					},
				},
			})
			env.now = 1000
			env.memory = env.get("EnvironmentalMemory")
			for _, name in { "EnvironmentalMemory", "Unseen" } do
				env.get(name):SetClock(function()
					return env.now
				end)
			end
			function env.pass(seconds)
				for _ = 1, seconds do
					env.now += 1
					env.memory:Tick()
					env.get("Unseen"):Tick()
				end
			end
			function env.visit(player)
				env.runtime:placeCharacter(player, Vector3.new(0, 3, 0))
				env.pass(7)
				env.runtime:placeCharacter(player, Vector3.new(200, 3, 0))
				env.pass(25)
			end
			return env
		end

		it("counts and changes the room for one player, whoever else is inside", function()
			local env = scene("Player")
			local a, b = env.player("A"), env.player("B") -- B never leaves
			env.visit(a)
			expect(env.memory:GetVisits("Attic", a)).toBe(1)
			expect(env.memory:GetVisits("Attic", b)).toBe(1)
			expect(env.view(b)).toBeNil()
			local changes = env.view(a)[1]
			expect(#changes).toBe(2)
			expect(changes[1].Shift.Position.X).toBe(12)
			expect(#changes[2].Points).toBe(1)
			expect(env.map.Doll.CFrame.Position.X).toBe(-3) -- the real one stays

			env.visit(a)
			changes = env.view(a)[1]
			expect(#changes).toBe(2) -- the doll is still moved
			expect(changes[1].Object).toBe("Doll")
			expect(changes[2].Kind).toBe("LightOn")

			env.memory:Reset()
			expect(#env.view(a)[1]).toBe(0)
			expect(env.memory:GetVisits("Attic", a)).toBe(0)
			env.runtime:removePlayer(a)
			env.visit(b)
			expect(#env.view(b)[1]).toBe(2)
		end)

		it("needs Perception", function()
			local env = boot({
				broken = true,
				modules = {
					Perception = false,
					Proximity = noTick,
					Unseen = noTick,
					EnvironmentalMemory = { AutoTick = false, Zones = { Attic = { Mode = "Player", Stages = {} } } },
				},
			})
			expect(env.report.Failed.EnvironmentalMemory).toContain("needs the Perception module")
		end)
	end)
end
