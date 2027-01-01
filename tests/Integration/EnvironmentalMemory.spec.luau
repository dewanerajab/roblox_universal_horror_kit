-- EnvironmentalMemory with the real Proximity and Unseen, ray casts against box
-- geometry and a manual clock.
local roblox = require("@lune/roblox")
local Vector3 = roblox.Vector3
local CFrame = roblox.CFrame

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	local OUTSIDE = Vector3.new(0, 3, 60)
	local INSIDE = Vector3.new(0, 3, 0)

	local function part(runtime, name, size, position, tags, attributes)
		local p = runtime.Instance.new("Part")
		p.Name = name
		p.Size = size
		p.Position = position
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

	-- A 30 x 30 room around the origin; a wall hides it from OUTSIDE.
	local function bedroom(runtime)
		part(runtime, "Zone", Vector3.new(30, 12, 30), Vector3.new(0, 6, 0), { "HK_Zone" }, { HK_Id = "Bedroom" })
		part(runtime, "Wall", Vector3.new(80, 40, 1), Vector3.new(0, 10, 20))
		part(runtime, "Chair", Vector3.new(2, 3, 2), Vector3.new(5, 1.5, 0), { "HK_ChangeObject" }, { HK_Id = "Chair" })
		for index, x in { -8, 8 } do
			local name = "ChairAt" .. index
			part(runtime, name, Vector3.new(2, 3, 2), Vector3.new(x, 1.5, -8), { "HK_ChangeTarget" }, { HK_Id = name })
		end
		local writing = part(
			runtime,
			"Writing",
			Vector3.new(6, 4, 0.2),
			Vector3.new(0, 5, -14),
			{ "HK_ChangeObject" },
			{ HK_Id = "Writing", HK_Hidden = true }
		)
		local decal = runtime.Instance.new("Decal")
		decal.Transparency = 0.25
		decal.Parent = writing
		local lamp = part(
			runtime,
			"Lamp",
			Vector3.new(1, 1, 1),
			Vector3.new(0, 10, 0),
			{ "HK_ChangeObject", "HK_Light" },
			{ HK_Id = "Lamp" }
		)
		runtime.Instance.new("PointLight").Parent = lamp
	end

	local STAGES = {
		{ Visit = 2, Changes = { { Kind = "Move", Object = "Chair", To = "ChairAt1" } } },
		{
			Visit = 3,
			OnReturn = "Whisper",
			Changes = {
				{ Kind = "Move", Object = "Chair", To = "ChairAt2" },
				{ Kind = "Show", Object = "Writing" },
				{ Kind = "LightOff", Object = "Lamp" },
			},
		},
		{ Visit = 4, Changes = { { Kind = "Hide", Object = "Chair" }, { Kind = "LightOn", Object = "Lamp" } } },
	}

	local function boot(options)
		options = options or {}
		local runtime = t.newRuntime({ Geometry = true })
		bedroom(runtime)
		if options.map then
			options.map(runtime)
		end
		local Logger = runtime:require("ReplicatedStorage.HorrorKit.Core.Logger")
		local logs = {}
		local logger = Logger.new({ Level = "Debug", UseDefaultSink = false })
		logger:AddSink(function(record)
			table.insert(logs, record)
		end)
		local modules = { EnvironmentalMemory = true, Proximity = true, Unseen = true }
		for name in options.modules or {} do
			modules[name] = true
		end
		local settings = {
			Proximity = { AutoTick = false },
			Unseen = { AutoTick = false },
			EnvironmentalMemory = {
				AutoTick = false,
				Zones = options.zones or { Bedroom = { Stages = STAGES } },
			},
		}
		for name, value in options.modules or {} do
			settings[name] = value
		end
		local result = runtime:require("ServerScriptService.HorrorKitServer.Core.ServerBoot").Run({
			Profile = { Name = "Memory", Version = "1.0.0", Modules = modules, ModuleSettings = settings },
			ModulesContainer = runtime:find("ServerScriptService.HorrorKitServer.Modules"),
			Logger = logger,
		})
		local env = { runtime = runtime, kernel = result.Kernel, report = result.Report, now = 1000, events = {} }
		function env.get(name)
			return result.Kernel:GetModule(name)
		end
		if not options.broken then
			expect(result.Report.Failed).toEqual({})
		end
		env.memory = if result.Report.Failed.EnvironmentalMemory then nil else env.get("EnvironmentalMemory")
		if env.memory then
			for _, name in { "Unseen", "EnvironmentalMemory" } do
				env.get(name):SetClock(function()
					return env.now
				end)
			end
		end
		function env.pass(seconds)
			for _ = 1, seconds do
				env.now += 1
				env.memory:Tick()
				env.get("Unseen"):Tick()
			end
		end
		function env.count(name)
			local total = 0
			for _, event in env.events do
				if event.name == name then
					total += 1
				end
			end
			return total
		end
		for _, name in { "Memory.Visited", "Memory.Returned", "Memory.Changed", "Memory.Reset" } do
			result.Kernel.Events:Subscribe(name, function(...)
				table.insert(env.events, { name = name, args = table.pack(...) })
			end)
		end
		function env.warned(fragment)
			for _, record in logs do
				if record.Level == "Warn" and string.find(record.Message, fragment, 1, true) then
					return true
				end
			end
			return false
		end
		function env.player(name, position)
			local player = runtime:addPlayer({ Name = name })
			runtime:placeCharacter(player, position or OUTSIDE)
			return player
		end
		function env.go(player, position)
			runtime:placeCharacter(player, position)
		end
		function env.visit(player, stay)
			env.go(player, INSIDE)
			env.pass(stay or 7)
			env.go(player, OUTSIDE)
		end
		env.map = runtime.workspace
		return env
	end

	local function chairX(env)
		return env.map.Chair.CFrame.Position.X
	end

	describe("EnvironmentalMemory", function()
		it("hides targets and hidden objects at the start, nothing else", function()
			local env = boot({ modules = { EventDirector = { AutoTick = false } } })
			expect(env.map.ChairAt1.Transparency).toBe(1)
			expect(env.map.ChairAt1.CanCollide).toBe(false)
			expect(env.map.Writing.Transparency).toBe(1)
			expect(env.map.Writing.Decal.Transparency).toBe(1)
			expect(env.map.Chair.Transparency).toBe(0)
			expect(env.warned("")).toBe(false)
		end)

		it("changes the room in stages, one per visit", function()
			local env = boot()
			local player = env.player("A")
			env.visit(player)
			expect(env.memory:GetVisits("Bedroom")).toBe(1)
			env.pass(15)
			expect(chairX(env)).toBe(5) -- not empty for long enough
			env.pass(10)
			expect(chairX(env)).toBe(-8)
			expect(env.map.Writing.Transparency).toBe(1)
			expect(env.map.Lamp.PointLight.Enabled).toBe(true)

			env.visit(player)
			env.pass(25)
			expect(chairX(env)).toBe(8)
			expect(env.map.Writing.Transparency).toBe(0)
			expect(env.map.Writing.CanCollide).toBe(true)
			expect(env.map.Writing.Decal.Transparency).toBe(0.25)
			expect(env.map.Lamp.PointLight.Enabled).toBe(false)

			env.visit(player)
			env.pass(25)
			expect(env.map.Chair.Transparency).toBe(1)
			expect(env.map.Chair.CanCollide).toBe(false)
			expect(env.map.Lamp.PointLight.Enabled).toBe(true)
			expect(env.count("Memory.Changed")).toBe(6)

			env.visit(player) -- no stage left: nothing more happens
			env.pass(25)
			expect(env.count("Memory.Changed")).toBe(6)
			expect(env.memory:GetVisits("Bedroom")).toBe(4)
		end)

		it("does not count walking through or stepping out for a moment", function()
			local env = boot()
			local player = env.player("A")
			for _ = 1, 3 do
				env.visit(player, 3)
				env.pass(30)
			end
			expect(env.memory:GetVisits("Bedroom")).toBe(0)
			for _ = 1, 3 do
				env.visit(player)
				env.pass(5)
			end
			expect(env.memory:GetVisits("Bedroom")).toBe(1)
			expect(chairX(env)).toBe(5)
		end)

		it("waits until everybody has left, and counts one visit for the team", function()
			local env = boot()
			local a, b = env.player("A"), env.player("B")
			env.go(a, INSIDE)
			env.go(b, INSIDE)
			env.pass(8)
			env.go(a, OUTSIDE)
			env.pass(40)
			expect(chairX(env)).toBe(5)
			expect(env.memory:IsOccupied("Bedroom")).toBe(true)
			env.go(b, OUTSIDE)
			env.pass(25)
			expect(chairX(env)).toBe(-8)
			expect(env.memory:GetVisits("Bedroom")).toBe(1)
		end)

		it("never changes what somebody is looking at", function()
			local env = boot()
			local a, b = env.player("A"), env.player("B", Vector3.new(0, 3, 18)) -- at the door, facing in
			env.visit(a)
			env.pass(60)
			expect(chairX(env)).toBe(5)
			env.go(b, INSIDE) -- comes in before it could happen
			b.Character:PivotTo(CFrame.new(INSIDE) * CFrame.Angles(0, math.pi, 0))
			env.pass(3)
			expect(chairX(env)).toBe(5) -- not behind somebody's back either
			env.go(b, OUTSIDE)
			env.pass(2)
			expect(chairX(env)).toBe(-8)
		end)

		it("treats death and leaving the game as leaving the room", function()
			local env = boot()
			local a, b = env.player("A"), env.player("B")
			env.go(a, INSIDE)
			env.go(b, INSIDE)
			env.pass(7)
			a.Character:FindFirstChildOfClass("Humanoid").Health = 0
			env.runtime:removePlayer(b)
			env.pass(21)
			env.go(a, OUTSIDE)
			a.Character:FindFirstChildOfClass("Humanoid").Health = 100
			env.pass(2)
			expect(chairX(env)).toBe(-8)
		end)

		it("welcomes the first one back, once, with the stage's event", function()
			local ran = {}
			local env = boot({
				modules = {
					EventDirector = { AutoTick = false },
				},
			})
			env.get("EventDirector"):RegisterEvent("Whisper", function(info)
				table.insert(ran, info)
			end)
			local a, b = env.player("A"), env.player("B")
			env.visit(a)
			env.pass(25)
			expect(env.count("Memory.Returned")).toBe(0) -- the first visit is no return
			env.visit(a)
			expect(env.count("Memory.Returned")).toBe(1)
			expect(#ran).toBe(0)
			env.pass(25)
			env.go(b, INSIDE)
			env.pass(1)
			env.go(a, INSIDE)
			env.pass(8)
			expect(env.count("Memory.Returned")).toBe(2)
			expect(#ran).toBe(1)
			expect(ran[1].Player).toBe(b)
		end)

		it("keeps its lights after an outage that was going on", function()
			local env = boot({
				modules = {
					EventDirector = { AutoTick = false },
					DynamicEvents = { AutoTick = false },
				},
				zones = {
					Bedroom = { Stages = { { Visit = 2, Changes = { { Kind = "LightOff", Object = "Lamp" } } } } },
				},
			})
			local light = env.map.Lamp.PointLight
			local dynamic = env.get("DynamicEvents")
			local player = env.player("A")
			env.visit(player)
			dynamic:Outage(5)
			env.pass(25)
			expect(env.count("Memory.Changed")).toBe(1)
			dynamic:Tick(5)
			expect(light.Enabled).toBe(false)
			dynamic:Outage(5)
			env.memory:Reset()
			expect(light.Enabled).toBe(false) -- still an outage
			dynamic:Tick(5)
			expect(light.Enabled).toBe(true)
		end)

		it("moves models whole and accepts a room made of two zones", function()
			local env = boot({
				map = function(runtime)
					part(
						runtime,
						"Annex",
						Vector3.new(10, 12, 10),
						Vector3.new(-20, 6, 0),
						{ "HK_Zone" },
						{ HK_Id = "Bedroom" }
					)
					local table_ = runtime.Instance.new("Model")
					table_.Name = "Table"
					table_:SetAttribute("HK_Id", "Table")
					table_:AddTag("HK_ChangeObject")
					for index = 1, 2 do
						local leg = part(runtime, "Leg" .. index, Vector3.new(1, 3, 1), Vector3.new(index * 2, 1.5, -5))
						leg.Parent = table_
					end
					table_._pivot = CFrame.new(3, 0, -5)
					table_.Parent = runtime.workspace
				end,
				zones = {
					Bedroom = {
						MinAway = 2,
						Stages = {
							{ Visit = 2, Changes = { { Kind = "Move", Object = "Table", To = "ChairAt1" } } },
						},
					},
				},
			})
			local player = env.player("A", Vector3.new(-20, 3, 0)) -- in the annex
			env.pass(7)
			expect(env.memory:GetVisits("Bedroom")).toBe(1)
			env.go(player, OUTSIDE)
			env.pass(4)
			local model = env.map.Table
			expect(model:GetPivot().Position.X).toBe(-8)
			expect(model.Leg2.CFrame.Position.X - model.Leg1.CFrame.Position.X).toBe(2)
		end)

		it("puts everything back when the session ends", function()
			local env = boot()
			local player = env.player("A")
			env.visit(player)
			env.pass(25)
			env.visit(player)
			env.pass(25)
			env.visit(player)
			env.pass(21)
			env.get("SessionManager"):StartSession()
			env.get("SessionManager"):EndSession("Test")
			expect(env.count("Memory.Reset")).toBe(1)
			expect(chairX(env)).toBe(5)
			expect(env.map.Chair.Transparency).toBe(0)
			expect(env.map.Chair.CanCollide).toBe(true)
			expect(env.map.Writing.Transparency).toBe(1)
			expect(env.map.Lamp.PointLight.Enabled).toBe(true)
			expect(env.memory:GetVisits("Bedroom")).toBe(0)
			env.pass(30) -- and nothing that was still waiting follows
			expect(chairX(env)).toBe(5)
			env.visit(player)
			env.pass(25)
			expect(chairX(env)).toBe(-8) -- starts over
		end)

		it("the example in examples/EnvironmentalMemory plays all its stages", function()
			local runtime = t.newRuntime({
				Geometry = true,
				Sourcemap = "examples/EnvironmentalMemory/sourcemap.json",
			})
			runtime:require("ServerScriptService.Demo.Map").Build(runtime.workspace)
			local profile = runtime:require("ServerScriptService.Demo.GameProfile")
			for _, name in { "Proximity", "Unseen", "EnvironmentalMemory", "EventDirector", "DynamicEvents" } do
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
			expect(warnings).toEqual({})
			local memory, unseen = kernel:GetModule("EnvironmentalMemory"), kernel:GetModule("Unseen")
			local now, changed = 1000, 0
			for _, module in { memory, unseen } do
				module:SetClock(function()
					return now
				end)
			end
			kernel.Events:Subscribe("Memory.Changed", function()
				changed += 1
			end)
			local player = runtime:addPlayer({ Name = "A" })
			local expected = 0
			for _, zone in profile.ModuleSettings.EnvironmentalMemory.Zones do
				for _, stage in zone.Stages do
					expected += #(stage.Changes or {})
				end
			end
			-- Back and forth between the two rooms, facing away from the other one.
			for _ = 1, 4 do
				for _, side in { -1, 1 } do
					runtime:placeCharacter(player, Vector3.new(side * 30, 3, 0))
					for _ = 1, 15 do
						now += 1
						memory:Tick()
						unseen:Tick()
					end
				end
			end
			expect(changed).toBe(expected)
		end)

		it("warns about mistakes on the map and refuses a broken profile", function()
			local env = boot({
				map = function(runtime)
					part(
						runtime,
						"Gate",
						Vector3.new(4, 8, 1),
						Vector3.new(0, 4, 10),
						{ "HK_ChangeObject", "HK_Exit" },
						{ HK_Id = "Gate" }
					)
				end,
				zones = {
					Cellar = { Stages = {} },
					Bedroom = {
						Stages = {
							{
								Visit = 2,
								OnReturn = "Whisper",
								Changes = {
									{ Kind = "Show", Object = "Nope" },
									{ Kind = "Move", Object = "Chair", To = "Nowhere" },
									{ Kind = "Hide", Object = "Gate" },
								},
							},
						},
					},
				},
			})
			expect(env.warned("Zone 'Cellar' is configured")).toBe(true)
			expect(env.warned("no HK_ChangeObject named 'Nope'")).toBe(true)
			expect(env.warned("no HK_ChangeTarget named 'Nowhere'")).toBe(true)
			expect(env.warned("also affects an HK_Exit")).toBe(true)
			expect(env.warned("OnReturn needs the EventDirector")).toBe(true)
			env.visit(env.player("A"))
			env.pass(25)
			expect(chairX(env)).toBe(5)

			local broken = boot({
				broken = true,
				zones = {
					Bedroom = { Stages = { { Visit = 2, Changes = { { Kind = "Move", Object = "Chair" } } } } },
				},
			})
			expect(broken.memory).toBeNil()
		end)
	end)
end
