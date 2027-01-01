-- Uncanny doubles and impostors: Quirks, Mimic:ShowDouble, DoubleController and server/Core/Impostor.
local roblox = require("@lune/roblox")
local Vector3 = roblox.Vector3
local CFrame = roblox.CFrame

return function(t)
	local lookAt = t.Runtime.lookAt
	local describe, it, expect = t.describe, t.it, t.expect
	local EYE = Vector3.new(0, 4.5, 0)

	local function part(runtime, name, size, position)
		local p = runtime.Instance.new("Part")
		p.Name = name
		p.Size = size
		p.Position = position
		p.CFrame = CFrame.new(position)
		p.Parent = runtime.workspace
		return p
	end

	--[[
		The observer at the origin facing -Z, cover ahead, the subject far behind
		a wall. env.pass moves the server, env.frames the observer's client.
	]]
	local function boot(mimic, modules, build)
		local runtime = t.newRuntime({ Geometry = true })
		part(runtime, "Ground", Vector3.new(400, 2, 400), Vector3.new(0, -1, 0))
		part(runtime, "Cover", Vector3.new(10, 12, 1), Vector3.new(0, 6, -14))
		part(runtime, "Wall", Vector3.new(400, 60, 1), Vector3.new(0, 30, 60))
		if build then
			build(runtime)
		end
		local Logger = runtime:require("ReplicatedStorage.HorrorKit.Core.Logger")
		local settings = { AutoTick = false, Seed = 7 }
		for key, value in mimic or {} do
			settings[key] = value
		end
		local enabled = { Mimic = true, Proximity = true }
		for _, name in modules or {} do
			enabled[name] = true
		end
		local result = runtime:require("ServerScriptService.HorrorKitServer.Core.ServerBoot").Run({
			Profile = {
				Name = "Doubles",
				Version = "1.0.0",
				Modules = enabled,
				ModuleSettings = {
					Mimic = settings,
					Proximity = { AutoTick = false },
					AI = { AutoTick = false },
				},
			},
			ModulesContainer = runtime:find("ServerScriptService.HorrorKitServer.Modules"),
			Logger = Logger.new({ UseDefaultSink = false }),
		})
		local env = { runtime = runtime, report = result.Report, events = {}, ended = {} }
		if result.Report.Failed.Mimic then
			return env
		end
		function env.get(name)
			return result.Kernel:GetModule(name)
		end
		for _, name in { "Mimic.Ended", "Mimic.Exposed", "AI.Attack" } do
			env.events[name] = {}
			result.Kernel.Events:Subscribe(name, function(...)
				table.insert(env.events[name], { ... })
			end)
		end
		env.publish = function(...)
			result.Kernel.Events:Publish(...)
		end
		env.observer = runtime:addPlayer({ Name = "Citra", Local = true })
		env.subject = runtime:addPlayer({ Name = "Bima", DisplayName = "Bima D." })
		runtime:placeCharacter(env.observer, Vector3.new(0, 3, 0))
		runtime:placeCharacter(env.subject, Vector3.new(0, 3, 100))
		for _, player in { env.observer, env.subject } do
			for name, parent in { Neck = "Head", Root = "LowerTorso" } do
				local limb = runtime.Instance.new("Part")
				limb.Name = parent
				limb.CanQuery = false
				limb.Parent = player.Character
				local joint = runtime.Instance.new("Motor6D")
				joint.Name = name
				joint.C0 = CFrame.new()
				joint.Transform = CFrame.new()
				joint.Parent = limb
			end
		end
		env.camera = runtime.workspace.CurrentCamera
		function env.face(point)
			env.camera.CFrame = lookAt(EYE, Vector3.new(point.X, 4.5, point.Z))
		end
		env.face(Vector3.new(0, 0, -10))
		local client = runtime:require("StarterPlayer.StarterPlayerScripts.HorrorKitClient.ClientBoot").Run({
			Logger = Logger.new({ UseDefaultSink = false }),
			Timeout = 1,
			ControllersContainer = runtime:find("StarterPlayer.StarterPlayerScripts.HorrorKitClient.Controllers"),
		})
		assert(client.Success, client.Error)
		env.client = client.Kernel
		env.controller = client.Kernel:GetModule("DoubleController")
		env.controller.AutoRun = false
		local leavers = client.Kernel:GetModule("MimicController")
		leavers.AutoRun = false
		function env.frames(seconds, each)
			for _ = 1, math.ceil(seconds * 20) do
				env.controller:Tick(0.05)
				leavers:Tick(0.05)
				if each and each() then
					return true
				end
			end
			return false
		end
		function env.show(options)
			options = options or {}
			options.OnEnded = function(seen)
				table.insert(env.ended, seen)
			end
			return env.get("Mimic"):ShowDouble(env.observer, env.subject, options)
		end
		function env.sent()
			local last = nil
			for _, message in runtime.network.toClients do
				if message.remote == "Mimic.Show" then
					last = message
				end
			end
			return last and last.args[1], last and last.player
		end
		function env.double()
			return runtime.workspace:FindFirstChild("Double")
		end
		-- Walks a server entity as its humanoid would, and runs the AI.
		function env.pass(seconds, entity)
			for _ = 1, math.ceil(seconds / 0.2) do
				env.get("AI"):Tick(0.2)
				env.get("Mimic"):Tick()
				if entity and entity.Alive then
					local humanoid = entity.Model:FindFirstChildOfClass("Humanoid")
					local root = entity.Model.HumanoidRootPart
					local goal = humanoid._moveTarget
					local offset = goal and Vector3.new(goal.X - root.Position.X, 0, goal.Z - root.Position.Z)
					if offset and offset.Magnitude > 0.05 then
						local step = math.min(offset.Magnitude, humanoid.WalkSpeed * 0.2)
						local at = root.Position + offset.Unit * step
						root.CFrame = CFrame.new(at)
						root.Position = at
					end
				end
			end
		end
		return env
	end

	describe("Quirks", function()
		local runtime = t.newRuntime({})
		local Quirks = runtime:require("ReplicatedStorage.HorrorKit.Utilities.Quirks")
		local Rng = runtime:require("ReplicatedStorage.HorrorKit.Utilities.Rng")
		local function count(set)
			local n = 0
			for _ in set do
				n += 1
			end
			return n
		end

		it("always picks at least one that suits the action, more and stronger with the level", function()
			local rng = Rng.new(3)
			for _, action in Quirks.Actions do
				for _, level in { 0, 0.5, 1 } do
					for _ = 1, 40 do
						local set = Quirks.Pick(rng, level, action)
						expect(count(set) >= 1).toBe(true)
						expect(count(set) <= 1 + level * 2).toBe(true)
						expect(set.LateHead and set.Stare).toBeNil()
						expect(set.Copy and set.Still).toBeNil()
						if level == 0 then
							expect(set.Stare or set.TooClose or set.Copy).toBeNil()
						end
						if action == "Stand" then
							expect(set.TooClose).toBeNil()
						end
					end
				end
			end
			expect(Quirks.Amount("Tilted", 0) < Quirks.Amount("Tilted", 1)).toBe(true)
			-- Not reached its level yet, but the only one allowed: better than none.
			expect(count(Quirks.Pick(rng, 0, "Approach", { "TooClose" }))).toBe(1)
			expect(Quirks.CanPick("Stand", { "TooClose" })).toBe(false)
		end)

		-- Moves feet as the brain asks; returns the steps.
		local function run(brain, seconds, feet, player, each)
			for index = 1, math.ceil(seconds * 20) do
				local step = brain:Step(0.05, feet, if type(player) == "function" then player(index * 0.05) else player)
				if step.Goal then
					local offset = step.Goal - feet
					offset = Vector3.new(offset.X, 0, offset.Z)
					feet += offset.Unit * math.min(offset.Magnitude, 0.4)
				end
				if each then
					each(step, feet, index * 0.05)
				end
			end
			return feet
		end
		local PLAYER = CFrame.new(0, 3, 0)

		it("TooClose comes nearer than others, Halting stops on the way", function()
			local function approach(quirks)
				local brain = Quirks.NewBrain({ Action = "Approach", Quirks = quirks, To = Vector3.new(0, 0, -16) })
				local stops, walking = 0, true
				local feet = run(brain, 12, Vector3.new(0, 0, -20), PLAYER, function(step)
					if walking and not step.Goal then
						stops += 1
					end
					walking = step.Goal ~= nil
				end)
				return feet.Magnitude, stops
			end
			local far, stops = approach({ Still = 1 })
			expect(far > 5 and far < 6).toBe(true)
			expect(stops).toBe(1)
			expect(approach({ TooClose = 2 }) < 2.1).toBe(true)
			expect(select(2, approach({ Halting = 0.5 })) >= 3).toBe(true)
		end)

		it("FacesAway turns its back and keeps it, Unresponsive does not turn", function()
			local here = Vector3.new(0, 0, -10)
			local function look(quirks, player)
				local brain = Quirks.NewBrain({ Action = "Stand", Quirks = quirks, To = here })
				brain:Step(0.05, here, PLAYER)
				return brain:Step(0.05, here, player).Look
			end
			local aside = CFrame.new(10, 3, -10)
			expect(look({ Still = 1 }, aside).X > 0.99).toBe(true)
			expect(look({ FacesAway = 180 }, aside).Z < -0.99).toBe(true)
			expect(look({ Unresponsive = 1 }, aside)).toBeNil()
		end)

		it("Copy repeats the player's steps later, Follow keeps its distance", function()
			local here = Vector3.new(0, 0, -10)
			local brain = Quirks.NewBrain({ Action = "Stand", Quirks = { Copy = 1 }, To = here })
			local function player(now)
				return CFrame.new(if now > 2 then 5 else 0, 3, 0)
			end
			local moved = nil
			local feet = run(brain, 5, here, player, function(_, at, now)
				if not moved and at.X > 0.1 then
					moved = now
				end
			end)
			expect(moved >= 2.95 and moved < 3.3).toBe(true)
			expect(math.abs(feet.X - 5) < 0.5).toBe(true)

			local follower = Quirks.NewBrain({ Action = "Follow", Quirks = { Still = 1 }, To = here })
			feet = run(follower, 10, here, CFrame.new(0, 3, 30))
			expect(math.abs((feet - Vector3.new(0, 0, 30)).Magnitude - 12) < 0.6).toBe(true)
		end)
	end)

	describe("Mimic:ShowDouble (Interact)", function()
		it("walks in from cover for one player, comes close and speaks, and is gone when found out", function()
			local env = boot()
			local lines = {}
			env.client.Events:Subscribe("Mimic.Line", function(text)
				table.insert(lines, text)
			end)
			local ok, _, quirks =
				env.show({ Action = "Approach", Quirks = { "Still" }, Line = "Di sini kamu rupanya." })
			expect(ok).toBe(true)
			expect(quirks.Still).toBe(1)
			local data, receiver = env.sent()
			expect(receiver).toBe(env.observer)
			expect(data.Kind).toBe("Double")
			local near = env.get("Proximity")
			expect(near:IsClear(EYE, data.From + Vector3.new(0, 4.5, 0))).toBe(false)
			expect(env.double()).toBeTruthy()
			expect(env.double().HumanoidRootPart.CanCollide).toBe(false)
			expect(env.frames(15, function()
				if env.double() then
					env.face(env.double():GetPivot().Position)
				end
				return #lines > 0
			end)).toBe(true)
			expect(lines[1]).toBe("Di sini kamu rupanya.")
			local at = env.double():GetPivot().Position
			expect(Vector3.new(at.X, 0, at.Z).Magnitude < 6).toBe(true)
			expect(#env.ended).toBe(0)
			env.frames(5)
			expect(env.ended[1]).toBe(true)
			expect(env.get("Mimic"):IsActive(env.observer)).toBe(false)
			-- It does not vanish before their eyes, it walks off.
			expect(env.double()).toBeTruthy()
			expect((env.double():GetPivot().Position - at).Magnitude > 3).toBe(true)
			env.face(-env.double():GetPivot().Position)
			env.frames(6)
			expect(env.double()).toBeNil()
			expect(math.abs(env.get("Mimic"):GetLevel() - 0.15) < 1e-6).toBe(true)
		end)

		it("stops at walls and leaves out of sight when its time is over", function()
			local env = boot({ DoubleDuration = 8, CloseTime = 60 })
			expect(env.show({ Action = "Approach", Quirks = { "Still" } })).toBe(true)
			local to = env.sent().To
			-- A fence between the two, too low to hide anything.
			part(env.runtime, "Fence", Vector3.new(60, 3, 1), Vector3.new(0, 1.5, -8))
			env.face(to)
			env.frames(7)
			expect(env.double():GetPivot().Position.Z < -8.5).toBe(true)
			env.frames(2)
			expect(env.double()).toBeTruthy() -- still watched
			env.face(-to)
			expect(env.ended[1]).toBe(true)
			env.frames(6)
			expect(env.double()).toBeNil()
		end)

		it("costs nothing unseen, and never shares a view with the real one", function()
			local env = boot()
			env.face(Vector3.new(0, 0, 10))
			env.show({ Action = "Stand" })
			env.frames(21)
			expect(env.double()).toBeNil()
			expect(env.ended[1]).toBe(false)
			expect(env.get("Mimic"):GetLevel()).toBe(0)

			expect(env.show({ Action = "Follow" })).toBe(true)
			env.runtime:placeCharacter(env.subject, Vector3.new(0, 3, 50))
			env.get("Mimic"):Tick()
			env.frames(6)
			expect(env.double()).toBeNil()
			expect(select(2, env.show())).toBe("SubjectVisible")
			-- Somebody in another look has no real one to meet.
			expect(env.show({ Dress = function() end })).toBe(true)
		end)

		it("turns its head: late, too far, and not further every frame", function()
			local env = boot()
			local function yaw()
				local look = env.double().Head.Neck.Transform.LookVector
				return math.deg(math.atan2(-look.X, -look.Z))
			end
			env.show({ Action = "Stand", Quirks = { "Stare" }, Level = 1 })
			env.frames(5)
			expect(math.abs(yaw()) < 2).toBe(true)
			-- Fully behind it at once: the body needs half a second, the eyes do not.
			local at = env.double():GetPivot().Position
			local aside = CFrame.new(at):PointToWorldSpace(Vector3.new(8, 0, 0))
			env.runtime:placeCharacter(env.observer, aside)
			env.frames(0.05)
			expect(math.abs(yaw()) > 40).toBe(true)
			env.frames(2)
			expect(math.abs(yaw()) < 2).toBe(true)

			env.get("Mimic"):Hide(env.observer)
			env.runtime:placeCharacter(env.observer, Vector3.new(0, 3, 0))
			expect(env.show({ Action = "Stand", Quirks = { "Tilted" }, Level = 1 })).toBe(true)
			env.frames(5)
			local root = env.double().LowerTorso.Root
			expect(math.abs(math.deg(math.acos(root.Transform.UpVector.Y)) - 14) < 0.5).toBe(true)
		end)

		it("gives reasons, and checks the settings", function()
			local env = boot({ Quirks = { "TooClose" } })
			expect(select(2, env.show({ Action = "Stand" }))).toBe("NoQuirk")
			expect(select(2, env.show({ Behavior = "Attack" }))).toBe("NoAttack")
			expect(env.show()).toBe(true) -- picks an action that suits it
			expect(env.sent().Action ~= "Stand").toBe(true)
			expect(select(2, env.show())).toBe("Busy")
			expect(boot({ Quirks = { "TooClose" }, Actions = { "Stand" } }).report.Failed.Mimic).toContain(
				"none of Quirks"
			)
			expect(boot({ Behavior = "Attack" }).report.Failed.Mimic).toContain("Entities and AI")
		end)
	end)

	describe("Mimic:ShowDouble (Attack)", function()
		local MODULES = { "Entities", "AI", "Combat" }
		local function attacker(settings, build, modules)
			local all = { Behavior = "Attack", Quirks = { "Still" }, CloseTime = 2 }
			for key, value in settings or {} do
				all[key] = value
			end
			return boot(all, modules or MODULES, build)
		end

		it("walks up in disguise, gives a head start, then hunts and hurts", function()
			local env = attacker()
			expect(env.show({ Action = "Approach" })).toBe(true)
			local entity = env.get("Mimic"):GetImpostor(env.observer)
			local model = entity.Model
			expect(model.Parent).toBe(env.runtime.workspace)
			expect(env.sent()).toBeNil() -- nothing private: everybody sees it
			expect(model.Humanoid.DisplayName).toBe("Bima D.")
			expect(model:GetAttribute("HK_Quirk_Still")).toBe(1)
			expect(model.HumanoidRootPart._networkOwner).toBe("server")
			env.pass(3.5, entity)
			expect(#env.events["Mimic.Exposed"]).toBe(0)
			local health = env.observer.Character.Humanoid.Health
			env.pass(8, entity)
			local exposed = env.events["Mimic.Exposed"]
			expect(#exposed).toBe(1)
			expect(exposed[1][2]).toBe(env.observer)
			expect(exposed[1][3]).toBe("Close")
			expect(#env.events["AI.Attack"] >= 1).toBe(true)
			expect(env.observer.Character.Humanoid.Health < health).toBe(true)
		end)

		it("does not attack during the head start", function()
			local env = attacker({ Attack = { RevealTime = 2 } })
			env.show({ Action = "Stand" })
			local entity = env.get("Mimic"):GetImpostor(env.observer)
			env.pass(3, entity)
			expect(env.get("Mimic"):Expose(env.observer)).toBe(true)
			expect(env.events["Mimic.Exposed"][1][3]).toBe("Called")
			expect(entity.Model:GetAttribute("HK_Exposed")).toBe(true)
			env.pass(1.8, entity)
			expect(entity.State:GetState()).toBe("Idle")
			env.pass(0.6, entity)
			expect(entity.State:GetState()).toBe("Chase")
			expect(env.get("Mimic"):Expose(env.observer)).toBe(false)
		end)

		it("drops the disguise when its time is over, when hurt, or next to the real one", function()
			local function cause(settings, act)
				local env = attacker(settings)
				env.show({ Action = "Stand" })
				local entity = env.get("Mimic"):GetImpostor(env.observer)
				env.pass(2, entity)
				expect(#env.events["Mimic.Exposed"]).toBe(0)
				act(env, entity)
				env.pass(0.4, entity)
				expect(#env.events["Mimic.Exposed"]).toBe(1)
				return env.events["Mimic.Exposed"][1][3]
			end
			expect(cause({ Attack = { DisguiseTime = 5 } }, function(env, entity)
				env.pass(3, entity)
			end)).toBe("Time")
			expect(cause({ Attack = { Health = 50 } }, function(env, entity)
				env.get("Combat"):Damage(entity, 10, env.observer)
			end)).toBe("Hurt")
			expect(cause({}, function(env, entity)
				env.get("AI"):Stun(entity, 1)
			end)).toBe("Hurt")
			expect(cause({}, function(env)
				env.runtime:placeCharacter(env.subject, Vector3.new(0, 3, 20))
			end)).toBe("Together")
		end)

		it("leaves after the hunt, out of sight or fading", function()
			local env = attacker({ Attack = { HuntTime = 2, LeaveTime = 3, RevealTime = 0 } })
			env.show({ Action = "Stand" })
			local entity = env.get("Mimic"):GetImpostor(env.observer)
			env.pass(2, entity)
			env.get("Mimic"):Expose(env.observer)
			env.pass(3, entity)
			expect(entity.Alive).toBe(true)
			env.pass(10, entity)
			expect(entity.Alive).toBe(false)
			expect(env.ended[1]).toBe(true)
			expect(env.events["Mimic.Ended"][1][1]).toBe("Impostor")
			expect(env.get("Mimic"):IsActive(env.observer)).toBe(false)
		end)

		it("goes away when its player leaves, and when the session ends", function()
			local env = attacker()
			env.show({ Action = "Stand" })
			local entity = env.get("Mimic"):GetImpostor(env.observer)
			env.pass(2, entity)
			env.runtime:removePlayer(env.observer)
			env.pass(1, entity)
			expect(entity.Alive).toBe(false)

			local other = attacker()
			other.show({ Action = "Stand" })
			entity = other.get("Mimic"):GetImpostor(other.observer)
			other.publish("Session.Ended")
			other.pass(20, entity)
			expect(entity.Alive).toBe(false)
		end)

		it("poses the impostor on every client, and stares once exposed", function()
			local env = attacker({ Quirks = { "Tilted" } })
			env.show({ Action = "Stand", Level = 1 })
			local entity = env.get("Mimic"):GetImpostor(env.observer)
			env.frames(0.5)
			local root = entity.Model.LowerTorso.Root
			expect(math.abs(math.deg(math.acos(root.Transform.UpVector.Y)) - 14) < 0.5).toBe(true)
			env.pass(2, entity)
			env.get("Mimic"):Expose(env.observer)
			env.frames(0.05)
			local look = entity.Model.Head.Neck.Transform.LookVector
			local face = entity.Model.HumanoidRootPart.CFrame:VectorToWorldSpace(look)
			local towards = (Vector3.new(0, 3, 0) - entity.Model.HumanoidRootPart.Position).Unit
			expect(face:Dot(towards) > 0.9).toBe(true)
		end)
	end)

	it("the example in examples/UncannyMimic shows doubles and impostors to a single player", function()
		local runtime = t.newRuntime({ Geometry = true, Sourcemap = "examples/UncannyMimic/sourcemap.json" })
		runtime:require("ServerScriptService.Demo.Map").Build(runtime.workspace)
		local profile = runtime:require("ServerScriptService.Demo.GameProfile")
		for _, name in { "Proximity", "AI", "Mimic" } do
			profile.ModuleSettings[name] = profile.ModuleSettings[name] or {}
			profile.ModuleSettings[name].AutoTick = false
		end
		local result = runtime:require("ServerScriptService.HorrorKitServer.Core.ServerBoot").Run({
			Profile = profile,
			ModulesContainer = runtime:find("ServerScriptService.HorrorKitServer.Modules"),
			Logger = runtime:require("ReplicatedStorage.HorrorKit.Core.Logger").new({ UseDefaultSink = false }),
		})
		expect(result.Report.Success).toBe(true)
		local player = runtime:addPlayer({ Name = "Citra" })
		runtime:placeCharacter(player, Vector3.new(0, 3, 0))
		local mimic = result.Kernel:GetModule("Mimic")
		local shown = { Interact = 0, Attack = 0 }
		for _ = 1, 10 do
			for behavior in shown do
				if mimic:ShowDouble(player, player, { Behavior = behavior, Dress = function() end }) then
					shown[behavior] += 1
					local entity = mimic:GetImpostor(player)
					if entity then
						result.Kernel:GetModule("Entities"):Despawn(entity)
					else
						result.Kernel.Events:Publish("Player.Leaving", player)
					end
				end
			end
		end
		expect(shown.Interact >= 5).toBe(true)
		expect(shown.Attack >= 5).toBe(true)
	end)
end
