-- Phase 6 tests: Procedural, AdvancedAI, DynamicEvents, Evidence, Dialogue,
-- Cutscene and the client controllers for them.
local roblox = require("@lune/roblox")
local Vector3 = roblox.Vector3
local CFrame = roblox.CFrame

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	local function boot(profile, options)
		options = options or {}
		local runtime = t.newRuntime(options.runtime)
		for _, setup in options.before or {} do
			setup(runtime)
		end
		local Logger = runtime:require("ReplicatedStorage.HorrorKit.Core.Logger")
		local logger = Logger.new({ Level = "Debug", UseDefaultSink = false })
		local logs = {}
		logger:AddSink(function(record)
			table.insert(logs, record)
		end)
		local full = { Name = "Phase3", Version = "1.0.0" }
		for key, value in profile or {} do
			full[key] = value
		end
		local ServerBoot = runtime:require("ServerScriptService.HorrorKitServer.Core.ServerBoot")
		local modules = options.modules
		if type(modules) == "function" then
			modules = modules(runtime)
		end
		local result = ServerBoot.Run({
			Profile = full,
			ModulesContainer = runtime:find("ServerScriptService.HorrorKitServer.Modules"),
			Modules = modules,
			Logger = logger,
		})
		local env = { runtime = runtime, kernel = result.Kernel, report = result.Report, logs = logs, events = {} }
		function env.get(name)
			return result.Kernel:GetModule(name)
		end
		function env.record(name)
			result.Kernel.Events:Subscribe(name, function(...)
				table.insert(env.events, { name = name, args = table.pack(...) })
			end)
		end
		function env.count(name)
			local n = 0
			for _, event in env.events do
				if event.name == name then
					n += 1
				end
			end
			return n
		end
		function env.client()
			local ClientBoot = runtime:require("StarterPlayer.StarterPlayerScripts.HorrorKitClient.ClientBoot")
			local client = ClientBoot.Run({
				Logger = Logger.new({ UseDefaultSink = false }),
				Timeout = 1,
				ControllersContainer = runtime:find("StarterPlayer.StarterPlayerScripts.HorrorKitClient.Controllers"),
			})
			assert(client.Success, client.Error)
			return client.Kernel
		end
		return env
	end

	local noTick = { AutoTick = false }

	local function part(runtime, name, position, tags, attributes, parent)
		local p = runtime.Instance.new("Part")
		p.Name = name
		p.Position = position
		p.CFrame = CFrame.new(position)
		for key, value in attributes or {} do
			p:SetAttribute(key, value)
		end
		for _, tag in tags do
			p:AddTag(tag)
		end
		p.Parent = parent or runtime.workspace
		return p
	end

	describe("Procedural", function()
		local rooms = {
			Entrance = { Exits = { "N" } },
			Hall = { Exits = { "N", "S" }, Weight = 3 },
			Corner = { Exits = { "N", "E" }, Weight = 2 },
			Hub = { Exits = { "N", "E", "S", "W" }, Weight = 1, Max = 2 },
			Exit = { Exits = { "S" } },
		}
		local function templates(runtime)
			local folder = runtime.Instance.new("Folder")
			folder.Name = "HorrorKitRooms"
			folder.Parent = runtime.services.ServerStorage
			for name, config in rooms do
				local model = runtime.Instance.new("Model")
				model.Name = name
				part(runtime, "Floor", Vector3.new(0, 0, 0), {}, nil, model)
				part(runtime, "Marker", Vector3.new(10, 0, 0), {}, nil, model)
				for _, dir in config.Exits do
					part(runtime, "HK_Wall_" .. dir, Vector3.new(0, 5, 0), {}, nil, model)
					part(runtime, "HK_Door_" .. dir, Vector3.new(0, 5, 0), {}, nil, model)
				end
				if name == "Entrance" then
					part(runtime, "Spawn", Vector3.new(0, 3, 0), { "HK_PlayerSpawn" }, nil, model)
				end
				model.Parent = folder
			end
		end
		local function profile(extra)
			local settings = {
				MinRooms = 6,
				MaxRooms = 10,
				Seed = 42,
				StartRoom = "Entrance",
				EndRoom = "Exit",
				CellSize = 50,
				GenerateOnStart = false,
				Rooms = rooms,
			}
			for key, value in extra or {} do
				settings[key] = value
			end
			return { Modules = { Procedural = true }, ModuleSettings = { Procedural = settings } }
		end

		it("builds deterministic, connected layouts from a seed", function()
			local env = boot(profile(), { before = { templates } })
			local procedural = env.get("Procedural")
			local a = procedural:GenerateLayout(7)
			local b = procedural:GenerateLayout(7)
			expect(#a.Rooms).toBe(#b.Rooms)
			for index, room in a.Rooms do
				expect(b.Rooms[index].Template).toBe(room.Template)
				expect(b.Rooms[index].X).toBe(room.X)
				expect(b.Rooms[index].Rotation).toBe(room.Rotation)
			end
			local offsets = { N = { 0, -1 }, E = { 1, 0 }, S = { 0, 1 }, W = { -1, 0 } }
			local opposite = { N = "S", E = "W", S = "N", W = "E" }
			for seed = 1, 25 do
				local layout = procedural:GenerateLayout(seed)
				local cells = {}
				for _, room in layout.Rooms do
					local key = room.X .. "," .. room.Z
					expect(cells[key]).toBeNil() -- one room per cell
					cells[key] = room
					expect(room.Template == "Entrance" or next(room.Connected) ~= nil).toBe(true)
				end
				expect(layout.Rooms[1].Template).toBe("Entrance")
				for _, room in layout.Rooms do
					for dir in room.Connected do
						expect(room.Exits[dir]).toBe(true)
						local o = offsets[dir]
						local neighbour = cells[(room.X + o[1]) .. "," .. (room.Z + o[2])]
						expect(neighbour.Connected[opposite[dir]]).toBe(true)
					end
				end
				local hubs = 0
				for _, room in layout.Rooms do
					if room.Template == "Hub" then
						hubs += 1
					end
				end
				expect(hubs <= 2).toBe(true)
			end
		end)

		it("places rooms in the world, opens connected sides and tracks tagged parts", function()
			local env = boot(profile(), { before = { templates } })
			env.record("Procedural.Generated")
			local procedural = env.get("Procedural")
			local ok, layout = procedural:Generate()
			expect(ok).toBe(true)
			expect(#layout.Rooms >= 6 and #layout.Rooms <= 10).toBe(true)
			expect(layout.EndPlaced).toBe(true)
			local folder = env.runtime.workspace.HorrorKitGenerated
			expect(#folder:GetChildren()).toBe(#layout.Rooms)
			local start = folder:FindFirstChild("Entrance_0_0")
			expect(start:GetAttribute("HK_Connected")).toBe("N")
			expect(start:FindFirstChild("HK_Wall_N")).toBeNil()
			expect(start:FindFirstChild("HK_Door_N")).toBeTruthy()
			for _, room in layout.Rooms do
				local model = folder:FindFirstChild(string.format("%s_%d_%d", room.Template, room.X, room.Z))
				expect(model:GetPivot().Position.X).toBe(room.X * 50)
				expect(model:GetPivot().Position.Z).toBe(room.Z * 50)
				if room.Rotation == 1 then
					-- A quarter turn clockwise moves the +X marker to +Z.
					local marker = model.Marker.Position - model:GetPivot().Position
					expect(math.floor(marker.Z + 0.5)).toBe(10)
				end
			end
			local spawns = env.get("MapRegistry"):GetAll("PlayerSpawn")
			expect(#spawns).toBe(1)
			procedural:Generate(99)
			expect(#env.runtime.workspace:GetChildren() > 0).toBe(true)
			expect(env.count("Procedural.Generated")).toBe(2)
			procedural:Clear()
			expect(env.runtime.workspace:FindFirstChild("HorrorKitGenerated")).toBeNil()
		end)

		it("reports configuration and template problems", function()
			local env = boot(profile({ StartRoom = "Lobby" }), { before = { templates } })
			expect(env.report.Failed.Procedural).toContain("StartRoom 'Lobby'")
			local withMissing = profile()
			withMissing.ModuleSettings.Procedural.Rooms = table.clone(rooms)
			withMissing.ModuleSettings.Procedural.Rooms.Crypt = { Exits = { "N" } }
			env = boot(withMissing, { before = { templates } })
			local ok, reason = env.get("Procedural"):Generate()
			expect(ok).toBe(false)
			expect(reason).toBe("MissingTemplate")
		end)
	end)

	-- Monster template + patrol nodes for AI tests.
	local function world(runtime)
		local folder = runtime.Instance.new("Folder")
		folder.Name = "HorrorKitEntities"
		folder.Parent = runtime.services.ServerStorage
		local model = runtime.Instance.new("Model")
		model.Name = "Rig"
		local root = runtime.Instance.new("Part")
		root.Name = "HumanoidRootPart"
		root.Parent = model
		runtime.Instance.new("Humanoid").Parent = model
		model.Parent = folder
		part(runtime, "NodeA", Vector3.new(0, 0, 0), { "HK_PathNode" })
		part(runtime, "NodeB", Vector3.new(40, 0, 0), { "HK_PathNode" })
		part(runtime, "NodeC", Vector3.new(0, 0, 40), { "HK_PathNode" })
		part(runtime, "NodeD", Vector3.new(-40, 0, 0), { "HK_PathNode" })
	end

	describe("AdvancedAI", function()
		local function aiProfile(extra)
			local profile = {
				Modules = { Entities = true, AI = true, AdvancedAI = true, Fear = true },
				ModuleSettings = {
					Fear = noTick,
					AI = { AutoTick = false, FearOnSpotted = 0 },
					AdvancedAI = { Seed = 3 },
					Entities = {
						Types = {
							Stalker = { Template = "Rig", Behavior = "Stalker", RequireLineOfSight = false },
							Straight = {
								Template = "Rig",
								Behavior = "Stalker",
								Pathfinding = false,
								RequireLineOfSight = false,
							},
							Hunter = {
								Template = "Rig",
								Behavior = "Hunter",
								DetectionRange = 50,
								SearchNodes = 2,
								SearchTime = 30,
							},
							Ghost = {
								Template = "Rig",
								Behavior = "Wanderer",
								StareTime = 2,
								StareFear = 10,
								VanishAfterStare = true,
							},
						},
					},
				},
			}
			for key, value in extra or {} do
				profile.ModuleSettings.AdvancedAI[key] = value
			end
			return profile
		end

		it("follows PathfindingService waypoints and recomputes when the goal moves", function()
			local env = boot(aiProfile(), { before = { world } })
			env.runtime.pathHandler = function(start, goal)
				return { start, Vector3.new(5, 0, 20), goal } -- around a wall
			end
			local player = env.runtime:addPlayer()
			env.runtime:placeCharacter(player, Vector3.new(10, 0, 30))
			local entity = env.get("Entities"):Spawn("Stalker", CFrame.new(0, 0, 0))
			local ai = env.get("AI")
			ai:Tick(0.2)
			expect(entity.State:GetState()).toBe("Chase")
			local humanoid = entity.Model.Humanoid
			expect(humanoid._moveTarget.Z).toBe(20) -- first waypoint after the start
			local computed = env.runtime.pathsComputed
			ai:Tick(0.2) -- same goal: no new path
			expect(env.runtime.pathsComputed).toBe(computed)
			entity.Model:PivotTo(CFrame.new(5, 0, 20)) -- reached the waypoint
			ai:Tick(0.2)
			expect(humanoid._moveTarget.Z).toBe(30)
			env.runtime:placeCharacter(player, Vector3.new(30, 0, 30)) -- goal moved far
			ai:Tick(0.2)
			expect(env.runtime.pathsComputed).toBe(computed + 1)
		end)

		it("reaches ground waypoints although the root is at hip height", function()
			local env = boot(aiProfile(), { before = { world } })
			env.runtime.pathHandler = function(_start, goal)
				return { Vector3.new(0, 0, 0), Vector3.new(5, 0, 20), goal }
			end
			local player = env.runtime:addPlayer()
			env.runtime:placeCharacter(player, Vector3.new(10, 3.4, 30))
			local entity = env.get("Entities"):Spawn("Stalker", CFrame.new(0, 3.4, 0))
			local ai = env.get("AI")
			ai:Tick(0.2)
			expect(entity.Model.Humanoid._moveTarget.Z).toBe(20)
			entity.Model:PivotTo(CFrame.new(5, 3.4, 20)) -- above the waypoint
			ai:Tick(0.2)
			expect(entity.Model.Humanoid._moveTarget.Z).toBe(30)
		end)

		it("walks straight when there is no path or pathfinding is off for the type", function()
			local env = boot(aiProfile(), { before = { world } })
			env.record("AdvancedAI.PathFailed")
			env.runtime.pathHandler = function()
				return nil
			end
			local player = env.runtime:addPlayer()
			env.runtime:placeCharacter(player, Vector3.new(10, 0, 10))
			local entity = env.get("Entities"):Spawn("Stalker", CFrame.new(0, 0, 0))
			env.get("AI"):Tick(0.2)
			expect(env.count("AdvancedAI.PathFailed")).toBe(1)
			expect(entity.Model.Humanoid._moveTarget.X).toBe(10)
			env.runtime.pathHandler = nil
			local before = env.runtime.pathsComputed
			local straight = env.get("Entities"):Spawn("Straight", CFrame.new(0, 0, 0))
			env.get("AI"):Tick(0.2)
			expect(straight.Model.Humanoid._moveTarget.X).toBe(10)
			expect(env.runtime.pathsComputed).toBe(before + 1) -- only the Stalker recomputed
		end)

		it("Hunter prefers the most frightened visible player and searches nodes near where it lost them", function()
			local env = boot(aiProfile({ Pathfinding = false }), { before = { world } })
			local calm = env.runtime:addPlayer()
			local scared = env.runtime:addPlayer()
			env.runtime:placeCharacter(calm, Vector3.new(10, 0, 0))
			env.runtime:placeCharacter(scared, Vector3.new(25, 0, 0))
			env.get("Fear"):Set(scared, 100)
			local hunter = env.get("Entities"):Spawn("Hunter", CFrame.new(0, 0, 0))
			local ai = env.get("AI")
			ai:Tick(0.2)
			expect(ai:GetBrain(hunter).Data.Target).toBe(scared) -- 100*0.5-25 > 0-10
			ai:Tick(0.2)
			expect(hunter.Model.Humanoid._moveTarget.X).toBe(25)
			env.runtime.raycastHandler = function()
				return { Instance = "Wall" }
			end
			ai:Tick(0.2)
			expect(hunter.State:GetState()).toBe("Search")
			ai:Tick(0.2)
			expect(hunter.Model.Humanoid._moveTarget.X).toBe(25) -- last known position first
			hunter.Model:PivotTo(CFrame.new(25, 0, 0))
			ai:Tick(0.2)
			expect(hunter.Model.Humanoid._moveTarget.X).toBe(40) -- nearest node to (25,0,0) is NodeB
			hunter.Model:PivotTo(CFrame.new(40, 0, 0))
			ai:Tick(0.2)
			hunter.Model:PivotTo(CFrame.new(0, 0, 0))
			ai:Tick(0.2)
			ai:Tick(0.2)
			expect(hunter.State:GetState()).toBe("Patrol")
		end)

		it("Wanderer stares, frightens and vanishes", function()
			local env = boot(aiProfile({ Pathfinding = false }), { before = { world } })
			env.record("AdvancedAI.Stare")
			local player = env.runtime:addPlayer()
			env.runtime:placeCharacter(player, Vector3.new(10, 0, 0))
			local ghost = env.get("Entities"):Spawn("Ghost", CFrame.new(0, 0, 0))
			local ai = env.get("AI")
			ai:Tick(0.5)
			expect(env.count("AdvancedAI.Stare")).toBe(1)
			ai:Tick(1)
			expect(env.get("Fear"):Get(player)).toBe(10)
			ai:Tick(1)
			expect(ghost.Alive).toBe(false)
		end)
	end)

	describe("DynamicEvents", function()
		local function lightsWorld(runtime)
			for index = 1, 2 do
				local lamp = part(runtime, "Lamp" .. index, Vector3.new(index * 10, 0, 0), { "HK_Light" })
				runtime.Instance.new("PointLight").Parent = lamp
			end
			local folder = runtime.Instance.new("Folder")
			folder.Name = "HorrorKitEntities"
			folder.Parent = runtime.services.ServerStorage
			local model = runtime.Instance.new("Model")
			model.Name = "Rig"
			local root = runtime.Instance.new("Part")
			root.Name = "HumanoidRootPart"
			root.Parent = model
			model.Parent = folder
			part(runtime, "NearSpawn", Vector3.new(20, 0, 0), { "HK_EntitySpawn" })
			part(runtime, "FarSpawn", Vector3.new(500, 0, 0), { "HK_EntitySpawn" })
		end
		local profile = {
			Modules = {
				DynamicEvents = true,
				EventDirector = true,
				Atmosphere = true,
				Audio = true,
				Sanity = true,
				Entities = true,
			},
			ModuleSettings = {
				EventDirector = { AutoTick = false },
				Sanity = noTick,
				Atmosphere = {
					DefaultPreset = "Normal",
					Presets = { Normal = { Brightness = 2 }, Blackout = { Brightness = 0 } },
				},
				Audio = {
					Sounds = { Whisper = { SoundId = "rbxassetid://7" }, Scream = { SoundId = "rbxassetid://8" } },
				},
				Entities = { Types = { Shade = { Template = "Rig" } } },
				DynamicEvents = {
					AutoTick = false,
					Seed = 5,
					Events = {
						LightsFlicker = { Duration = 1, Interval = 0.25 },
						PowerOutage = { Duration = 10, Preset = "Blackout" },
						Whisper = { Sound = "Whisper", SanityLoss = 15 },
						DistantSound = { Sound = "Scream", MinDistance = 30, MaxDistance = 30 },
						Ambush = { EntityType = "Shade", MaxDistance = 50, Lifetime = 5 },
					},
				},
			},
		}

		local function lightsOf(env)
			return {
				env.runtime.workspace.Lamp1.PointLight,
				env.runtime.workspace.Lamp2.PointLight,
			}
		end

		it("flickers lights through the director and restores them", function()
			local env = boot(profile, { before = { lightsWorld } })
			local dynamic = env.get("DynamicEvents")
			expect(env.get("EventDirector"):Trigger("LightsFlicker")).toBe(true)
			dynamic:Tick(0.25)
			local lights = lightsOf(env)
			expect(lights[1].Enabled).toBe(false)
			dynamic:Tick(0.25)
			expect(lights[1].Enabled).toBe(true)
			dynamic:Tick(0.25)
			expect(lights[2].Enabled).toBe(false)
			dynamic:Tick(1)
			expect(lights[1].Enabled).toBe(true)
			expect(lights[2].Enabled).toBe(true)
		end)

		it("cuts the power with an atmosphere preset and brings it back", function()
			local env = boot(profile, { before = { lightsWorld } })
			local dynamic = env.get("DynamicEvents")
			dynamic:Run("PowerOutage")
			expect(dynamic:IsOutage()).toBe(true)
			expect(lightsOf(env)[1].Enabled).toBe(false)
			expect(env.get("Atmosphere"):GetPreset()).toBe("Blackout")
			dynamic:Tick(10)
			expect(dynamic:IsOutage()).toBe(false)
			expect(lightsOf(env)[2].Enabled).toBe(true)
			expect(env.get("Atmosphere"):GetPreset()).toBe("Normal")
		end)

		it("whispers to a player, plays distant sounds and ambushes near them", function()
			local env = boot(profile, { before = { lightsWorld } })
			local player = env.runtime:addPlayer()
			env.runtime:placeCharacter(player, Vector3.new(0, 0, 0))
			local dynamic = env.get("DynamicEvents")
			expect(dynamic:Run("Whisper", { Player = player })).toBe(true)
			expect(env.get("Sanity"):Get(player)).toBe(85)
			local whispered = false
			for _, sent in env.runtime.network.toClients do
				if sent.remote == "Audio.Play" and sent.player == player then
					whispered = true
				end
			end
			expect(whispered).toBe(true)
			expect(dynamic:Run("DistantSound")).toBe(true)
			local anchor = env.runtime.workspace:FindFirstChild("HK_SoundAnchor")
			expect(math.floor(anchor.Position.Magnitude + 0.5)).toBe(30)
			expect(dynamic:Run("Ambush")).toBe(true)
			local shades = env.get("Entities"):GetAll("Shade")
			expect(#shades).toBe(1)
			expect(shades[1].Model.HumanoidRootPart.Position.X).toBe(20) -- the near spawn
			dynamic:Tick(5)
			expect(#env.get("Entities"):GetAll("Shade")).toBe(0)
		end)

		it("rejects unknown built-ins", function()
			local env = boot({
				Modules = { DynamicEvents = true, EventDirector = true },
				ModuleSettings = {
					EventDirector = { AutoTick = false },
					DynamicEvents = { Events = { Earthquake = {} } },
				},
			})
			expect(env.report.Failed.DynamicEvents).toContain("Earthquake is not a built-in event")
		end)
	end)

	describe("Evidence", function()
		local profile = {
			Modules = { Evidence = true, Interaction = true },
			ModuleSettings = {
				Interaction = { CreatePrompts = false, DefaultCooldown = 0 },
				Evidence = {
					Types = { "ColdSpot", "Residue", "Voices", "Prints" },
					Kinds = {
						Shade = { "ColdSpot", "Prints" },
						Hollow = { "Residue", "Voices" },
						Mimic = { "ColdSpot", "Voices" },
					},
					MaxGuesses = 2,
					ChooseOn = "Start",
				},
			},
		}
		local function spots(runtime)
			part(runtime, "ColdCorner", Vector3.new(0, 0, 0), { "HK_Interactable", "HK_EvidenceSpot" }, {
				HK_Action = "Investigate",
				HK_Evidence = "ColdSpot",
			})
			part(runtime, "Mirror", Vector3.new(0, 0, 0), { "HK_Interactable", "HK_EvidenceSpot" }, {
				HK_Action = "Investigate",
				HK_Evidence = "Residue",
			})
		end

		it("finds evidence only for the hidden answer and narrows the journal", function()
			local env = boot(profile, { before = { spots } })
			local evidence = env.get("Evidence")
			evidence:SetAnswer("Mimic")
			local player = env.runtime:addPlayer({ Local = true })
			env.runtime:placeCharacter(player, Vector3.new(1, 0, 0))
			local client = env.client()
			local interaction = env.get("Interaction")
			interaction:TryInteract(player, env.runtime.workspace.ColdCorner)
			interaction:TryInteract(player, env.runtime.workspace.Mirror)
			local journal = client.State:Get("Evidence.Journal")
			expect(#journal.Found).toBe(1)
			expect(journal.Found[1]).toBe("ColdSpot")
			expect(#journal.Possible).toBe(2) -- Mimic, Shade
			expect(journal.Answer).toBeNil()
			local _, reason = evidence:Collect(player, "ColdSpot")
			expect(reason).toBe("AlreadyFound")
			client:GetModule("EvidenceController"):RuleOut("Prints", true)
			journal = client.State:Get("Evidence.Journal")
			expect(#journal.Possible).toBe(1)
			expect(journal.Possible[1]).toBe("Mimic")
			for _, sent in env.runtime.network.toClients do
				if sent.remote == "Evidence.Update" then
					expect(sent.args[1].Answer).toBeNil()
				end
			end
		end)

		it("handles wrong and right guesses, then reveals the answer", function()
			local env = boot(profile)
			local evidence = env.get("Evidence")
			evidence:SetAnswer("Hollow")
			env.record("Evidence.Solved")
			local player = env.runtime:addPlayer({ Local = true })
			local client = env.client()
			local controller = client:GetModule("EvidenceController")
			controller:Guess("Shade")
			expect(client.State:Get("Evidence.Journal").GuessesLeft).toBe(1)
			local correct = evidence:Guess(player, "Hollow")
			expect(correct).toBe(true)
			expect(client.State:Get("Evidence.Journal").Status).toBe("Solved")
			expect(client.State:Get("Evidence.Journal").Answer).toBe("Hollow")
			local _, reason = evidence:Guess(player, "Hollow")
			expect(reason).toBe("Closed")
			expect(env.count("Evidence.Solved")).toBe(1)
		end)

		it("fails after the last wrong guess and starts a new case per session", function()
			local settings = table.clone(profile.ModuleSettings.Evidence)
			settings.ChooseOn = "Session"
			settings.MaxGuesses = 1
			local env = boot({ Modules = { Evidence = true }, ModuleSettings = { Evidence = settings } })
			env.record("Evidence.Failed")
			env.record("Evidence.CaseOpened")
			local evidence = env.get("Evidence")
			evidence:SetAnswer("Shade")
			evidence:Guess(nil, "Mimic")
			expect(env.count("Evidence.Failed")).toBe(1)
			expect(evidence:GetJournal().Answer).toBe("Shade")
			env.get("SessionManager"):StartSession()
			expect(evidence:GetJournal().Status).toBe("Open")
			expect(env.count("Evidence.CaseOpened")).toBe(2)
		end)
	end)

	describe("Dialogue", function()
		local profile = {
			Modules = { Dialogue = true, Interaction = true, Inventory = true, Objectives = true, Lore = true },
			ModuleSettings = {
				Interaction = { CreatePrompts = false, DefaultCooldown = 0 },
				Inventory = { Items = { CellarKey = {} } },
				Objectives = { List = { { Id = "TalkToCaretaker" } } },
				Dialogue = {
					MaxDistance = 10,
					Dialogues = {
						Caretaker = {
							Start = "hello",
							Nodes = {
								hello = {
									Speaker = "Caretaker",
									Text = "You shouldn't be here.",
									Choices = {
										{ Text = "I need the key.", Next = "key", Condition = "NotHasItem:CellarKey" },
										{ Text = "Tell me a secret.", Next = "secret", Condition = "Trusted" },
										{ Text = "Goodbye." },
									},
								},
								key = {
									Text = "Take it.",
									Actions = {
										"GiveItem:CellarKey",
										"SetFlag:GotKey",
										"CompleteObjective:TalkToCaretaker",
									},
									Next = "bye",
								},
								secret = { Text = "..." },
								bye = { Text = "Don't open the cellar.", Actions = { "Remember" } },
							},
						},
					},
				},
			},
		}
		local lore = {
			Name = "Lore",
			Dependencies = { "Dialogue" },
			Init = function(_, context)
				local dialogue = context.GetModule("Dialogue")
				dialogue:RegisterCondition("Trusted", function(player)
					return player:GetAttribute("Trusted") == true
				end)
				dialogue:RegisterAction("Remember", function(player)
					player:SetAttribute("Remembered", true)
				end)
			end,
		}
		local function npc(runtime)
			part(runtime, "Caretaker", Vector3.new(0, 0, 0), { "HK_Interactable" }, {
				HK_Action = "Talk",
				HK_Dialogue = "Caretaker",
			})
		end

		it("runs a conversation with conditions, actions and the client controller", function()
			local env = boot(profile, { before = { npc }, modules = { lore } })
			local player = env.runtime:addPlayer({ Local = true })
			env.runtime:placeCharacter(player, Vector3.new(2, 0, 0))
			local client = env.client()
			expect(env.get("Interaction"):TryInteract(player, env.runtime.workspace.Caretaker)).toBe(true)
			local view = client.State:Get("Dialogue.Current")
			expect(view.Speaker).toBe("Caretaker")
			expect(#view.Choices).toBe(2) -- "Tell me a secret" is hidden (not Trusted)
			expect(view.Choices[2].Index).toBe(3)
			local dialogue = env.get("Dialogue")
			local _, reason = dialogue:Choose(player, 2)
			expect(reason).toBe("BadChoice")
			local controller = client:GetModule("DialogueController")
			controller:Choose(1)
			expect(env.get("Inventory"):Has(player, "CellarKey")).toBe(true)
			expect(dialogue:GetFlag(player, "GotKey")).toBe(true)
			expect(env.get("Objectives"):IsCompleted("TalkToCaretaker")).toBe(true)
			expect(client.State:Get("Dialogue.Current").Text).toBe("Take it.")
			controller:Choose(0)
			expect(client.State:Get("Dialogue.Current").Text).toBe("Don't open the cellar.")
			expect(player:GetAttribute("Remembered")).toBe(true)
			controller:Choose(0)
			expect(client.State:Get("Dialogue.Current")).toBeNil()
			expect(dialogue:GetActive(player)).toBeNil()
			-- Talking again: the key choice is now hidden.
			dialogue:Begin(player, "Caretaker")
			expect(#client.State:Get("Dialogue.Current").Choices).toBe(1)
		end)

		it("ends when the player walks away from the speaker", function()
			local env = boot(profile, { before = { npc }, modules = { lore } })
			local player = env.runtime:addPlayer()
			env.runtime:placeCharacter(player, Vector3.new(2, 0, 0))
			local dialogue = env.get("Dialogue")
			expect(dialogue:Begin(player, "Caretaker", env.runtime.workspace.Caretaker)).toBe(true)
			env.runtime:placeCharacter(player, Vector3.new(50, 0, 0))
			local _, reason = dialogue:Choose(player, 3)
			expect(reason).toBe("TooFar")
			expect(dialogue:GetActive(player)).toBeNil()
		end)

		it("catches broken links and unknown actions at start", function()
			local broken = table.clone(profile)
			broken.Modules = { Dialogue = true }
			broken.ModuleSettings = {
				Dialogue = {
					Dialogues = { X = { Start = "a", Nodes = { a = { Text = "hi", Actions = { "Teleport:Moon" } } } } },
				},
			}
			local env = boot(broken)
			expect(env.report.Failed.Dialogue).toContain("unknown action 'Teleport'")
			broken.ModuleSettings.Dialogue.Dialogues.X = { Start = "a", Nodes = { a = { Text = "hi", Next = "b" } } }
			env = boot(broken)
			expect(env.report.Failed.Dialogue).toContain("missing node 'b'")
		end)
	end)

	describe("Cutscene", function()
		local profile = {
			Modules = { Cutscene = true, Audio = true },
			ModuleSettings = {
				Audio = { Sounds = { Creak = { SoundId = "rbxassetid://3" } } },
				Cutscene = {
					AutoTick = false,
					Cutscenes = {
						Intro = {
							Length = 6,
							Steps = {
								{ At = 0, Camera = "Cam1" },
								{ At = 0.5, Subtitle = "The house has been empty for years.", Duration = 2 },
								{ At = 3, Camera = "Cam2", Tween = 2 },
								{ At = 4, Sound = "Creak" },
								{ At = 5, Event = "IntroDone" },
							},
						},
						Broken = { Length = 1, Steps = { { At = 0, Camera = "Nowhere" } } },
					},
				},
			},
		}
		local function cameras(runtime)
			local a = part(
				runtime,
				"CamPartA",
				Vector3.new(0, 10, 0),
				{ "HK_CameraPoint" },
				{ HK_Id = "Cam1", HK_FieldOfView = 50 }
			)
			a.CFrame = CFrame.new(0, 10, 0)
			local b = part(runtime, "CamPartB", Vector3.new(30, 10, 0), { "HK_CameraPoint" }, { HK_Id = "Cam2" })
			b.CFrame = CFrame.new(30, 10, 0)
		end

		it("plays the timeline on server and client, freezes and restores the player", function()
			local env = boot(profile, { before = { cameras } })
			env.record("Cutscene.Event")
			env.record("Cutscene.Ended")
			local player = env.runtime:addPlayer({ Local = true })
			env.runtime:placeCharacter(player, Vector3.new(0, 0, 0))
			local client = env.client()
			local controller = client:GetModule("CutsceneController")
			controller.AutoRun = false
			local cutscene = env.get("Cutscene")
			expect(cutscene:Play("Intro")).toBe(true)
			local camera = env.runtime.workspace.CurrentCamera
			expect(camera.CameraType).toBe(roblox.Enum.CameraType.Scriptable)
			expect(camera.CFrame.Position.Y).toBe(10)
			expect(camera.FieldOfView).toBe(50)
			expect(player.Character.Humanoid.WalkSpeed).toBe(0)
			expect(cutscene:IsWatching(player)).toBe(true)
			controller:Tick(1)
			expect(client.State:Get("Cutscene.Subtitle").Text).toBe("The house has been empty for years.")
			controller:Tick(2.5)
			expect(client.State:Get("Cutscene.Subtitle")).toBeNil()
			expect(camera.CFrame.Position.X).toBe(30) -- the fake tween applies at once
			cutscene:Tick(4.5)
			local sent = env.runtime.network.toClients[#env.runtime.network.toClients]
			expect(sent.remote).toBe("Audio.Play")
			expect(env.count("Cutscene.Event")).toBe(0)
			cutscene:Tick(0.5)
			expect(env.count("Cutscene.Event")).toBe(1)
			cutscene:Tick(1)
			expect(env.count("Cutscene.Ended")).toBe(1)
			expect(player.Character.Humanoid.WalkSpeed).toBe(16)
			expect(camera.CameraType).toBe(roblox.Enum.CameraType.Custom)
			expect(camera.CameraSubject).toBe(player.Character.Humanoid)
			expect(client.State:Get("Cutscene.Playing")).toBeNil()
		end)

		it("lets the only watcher skip and still runs the remaining events", function()
			local env = boot(profile, { before = { cameras } })
			env.record("Cutscene.Event")
			local player = env.runtime:addPlayer({ Local = true })
			env.runtime:placeCharacter(player, Vector3.new(0, 0, 0))
			local client = env.client()
			client:GetModule("CutsceneController").AutoRun = false
			env.get("Cutscene"):Play("Intro")
			expect(client:GetModule("CutsceneController"):Skip()).toBe(true)
			expect(env.get("Cutscene"):IsWatching(player)).toBe(false)
			expect(env.count("Cutscene.Event")).toBe(1)
			expect(player.Character.Humanoid.WalkSpeed).toBe(16)
		end)

		it("refuses cutscenes with missing camera points", function()
			local env = boot(profile, { before = { cameras } })
			env.runtime:addPlayer()
			local ok, reason = env.get("Cutscene"):Play("Broken")
			expect(ok).toBe(false)
			expect(reason).toBe("MissingCamera")
		end)
	end)
end
