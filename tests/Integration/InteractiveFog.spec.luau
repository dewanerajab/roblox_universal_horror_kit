-- Interactive Fog: physics, both modes, several players on one client, two
-- clients watching the same players, streaming, limits, cleanup and the API.
-- These run in the simulated DataModel; how it looks is checked in Studio.
local roblox = require("@lune/roblox")
local Vector3 = roblox.Vector3
local CFrame = roblox.CFrame

local SYSTEM = "ReplicatedStorage.HorrorKit.Systems.InteractiveFog"
local ZERO = Vector3.new(0, 0, 0)

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	-- A client with flat ground at Y = 0 and the camera at `camera`.
	local function newClient(camera, options)
		local runtime = t.newRuntime({ Environment = "Client" })
		local ground = runtime.Instance.new("Part")
		ground.Parent = runtime.workspace
		runtime.raycasts = 0
		runtime.raycastHandler = function(origin, direction)
			runtime.raycasts += 1
			if origin.Y < 0 or origin.Y + direction.Y > 0 then
				return nil
			end
			return { Instance = ground, Position = Vector3.new(origin.X, 0, origin.Z) }
		end
		runtime.workspace.CurrentCamera.CFrame = CFrame.new(camera or Vector3.new(0, 12, 30))
		local FogConfig = runtime:require(SYSTEM .. ".FogConfig")
		local FogController = runtime:require(SYSTEM .. ".FogController")
		local config, message = FogConfig.Merge(FogConfig.Defaults, options or {})
		assert(config, message)
		return runtime, FogController.new(config, false), FogConfig
	end

	local STANDING = 3 -- root height of a standing character (HipHeight 2 + half root)

	local function place(runtime, player, x, z)
		runtime:placeCharacter(player, Vector3.new(x, STANDING, z))
	end

	local function wait(controller, seconds)
		for _ = 1, math.ceil(seconds * 30) do
			controller:Update(1 / 30)
		end
	end

	-- Walks a player from -> to in a straight line, updating every controller.
	local function walk(clients, name, from, to, speed)
		local steps = math.ceil((to - from).Magnitude / speed * 30)
		for step = 1, steps do
			local position = from:Lerp(to, step / steps)
			for _, client in clients do
				place(client.runtime, client.players[name], position.X, position.Z)
				client.controller:Update(1 / 30)
			end
		end
	end

	local function stats(controller, name)
		for _, source in controller:GetStats().Sources do
			if source.Name == name then
				return source
			end
		end
		return nil
	end

	local function emitters(runtime)
		local list = {}
		for _, item in runtime.workspace:GetDescendants() do
			if item.ClassName == "ParticleEmitter" then
				table.insert(list, item)
			end
		end
		return list
	end

	describe("InteractiveFog physics", function()
		local function setup()
			local runtime = t.newRuntime({ Environment = "Client" })
			return runtime:require(SYSTEM .. ".FogInteraction")
		end
		local function body(position, velocity)
			return { Position = position, Velocity = velocity, Radius = 1.1, Reach = 3.6, Bottom = 0, Top = 5 }
		end
		local walking = Vector3.new(16, 0, 0)

		it("pushes fog on both sides outwards and along the movement", function()
			local Interaction = setup()
			local collider = body(ZERO, walking)
			local left = Interaction.Sample(Vector3.new(0.5, 1, 2), collider, ZERO, 1, 1)
			local right = Interaction.Sample(Vector3.new(0.5, 1, -2), collider, ZERO, 1, 1)
			expect(left.Z > 1).toBe(true)
			expect(right.Z < -1).toBe(true)
			expect(left.X > 1).toBe(true)
			expect(math.abs(left.Z + right.Z) < 1e-4).toBe(true)
		end)

		it("closes the fog behind the body", function()
			local Interaction = setup()
			local collider = body(ZERO, walking)
			-- Same distance from the path, ahead and behind.
			local from = Vector3.new(-0.5, 0, 0)
			local ahead = Interaction.Sample(Vector3.new(2, 1, 1.5), collider, from, 1, 1)
			local behind = Interaction.Sample(Vector3.new(-2.5, 1, 1.5), collider, from, 1, 1)
			expect(ahead.Z > behind.Z).toBe(true)
			expect(behind.X > 0).toBe(true)
		end)

		it("ignores fog out of reach and below or above the body", function()
			local Interaction = setup()
			local collider = body(ZERO, walking)
			for _, point in { Vector3.new(0, 1, 6), Vector3.new(0, 12, 1), Vector3.new(0, -8, 1) } do
				local _, weight = Interaction.Sample(point, collider, ZERO, 1, 1)
				expect(weight).toBe(0)
			end
		end)

		it("does not skip fog between two positions of a fast body", function()
			local Interaction = setup()
			local collider = body(Vector3.new(20, 0, 0), Vector3.new(60, 0, 0))
			local _, weight = Interaction.Sample(Vector3.new(5, 1, 1), collider, Vector3.new(-5, 0, 0), 1, 1)
			expect(weight > 0.5).toBe(true)
		end)

		it("returns home slowly, without bouncing, at any step size", function()
			local Interaction = setup()
			for _, dt in { 1 / 60, 1 / 10, 0.5 } do
				local motion = { Offset = Vector3.new(3, 0, 0), Velocity = ZERO, Disturbance = 1 }
				local previous, time = 3, 0
				local atOne = nil
				while time < 12 do
					Interaction.Integrate(motion, ZERO, 0, dt, 0.6, 4)
					time += dt
					expect(motion.Offset.X <= previous + 1e-6).toBe(true)
					expect(motion.Offset.X > -0.01).toBe(true)
					previous = motion.Offset.X
					if not atOne and time >= 1 - 1e-6 then
						atOne = motion.Offset.X
					end
				end
				expect(atOne > 1.2).toBe(true) -- still clearly open after a second
				expect(motion.Offset.X < 0.1).toBe(true)
				expect(Interaction.IsSettled(motion)).toBe(true)
			end
		end)

		it("never moves a puff further than the limit", function()
			local Interaction = setup()
			local motion = { Offset = ZERO, Velocity = ZERO, Disturbance = 0 }
			for _ = 1, 100 do
				Interaction.Integrate(motion, Vector3.new(80, 0, 0), 1, 1 / 30, 0.6, 4)
				expect(motion.Offset.Magnitude <= 4.0001).toBe(true)
			end
		end)
	end)

	describe("InteractiveFog on one client", function()
		it("surrounds the character, not the map, in both modes", function()
			for mode, layers in { Ground = 1, FullBody = 2 } do
				local runtime, controller = newClient(Vector3.new(100, 12, 80), { FogMode = mode })
				local player = runtime:addPlayer({ Local = true })
				place(runtime, player, 100, 50)
				wait(controller, 1)
				local heights = {}
				local count = 0
				for _, emitter in emitters(runtime) do
					if emitter.Enabled then
						count += 1
						local position = emitter.Parent.Position
						local distance = math.sqrt((position.X - 100) ^ 2 + (position.Z - 50) ^ 2)
						expect(distance < 14 + 2).toBe(true)
						expect(emitter.LockedToPart).toBe(true)
						heights[math.round(position.Y / 2.6)] = true
						if mode == "Ground" then
							expect(position.Y < 2.2).toBe(true) -- feet to knees
						end
					end
				end
				expect(count >= 20 * layers).toBe(true)
				local levels = 0
				for _ in heights do
					levels += 1
				end
				expect(levels >= layers).toBe(true)
			end
		end)

		it("parts while walking and closes afterwards", function()
			for _, mode in { "Ground", "FullBody" } do
				local runtime, controller = newClient(nil, { FogMode = mode })
				local player = runtime:addPlayer({ Local = true, Name = "A" })
				place(runtime, player, -10, 0)
				wait(controller, 1)
				local before = stats(controller, "A")
				local client = { runtime = runtime, controller = controller, players = { A = player } }
				walk({ client }, "A", Vector3.new(-10, 0, 0), Vector3.new(10, 0, 0), 16)
				local moving = stats(controller, "A")
				expect(moving.DisturbedPuffs > before.DisturbedPuffs + 2).toBe(true)
				expect(moving.LargestDisplacement > 1.5).toBe(true)
				wait(controller, 10)
				local after = stats(controller, "A")
				expect(after.DisturbedPuffs <= before.DisturbedPuffs + 1).toBe(true)
				expect(after.LargestDisplacement < 1.5).toBe(true)
			end
		end)

		it("reacts to feet in Ground mode", function()
			local function largestPush(withFeet)
				local runtime, controller = newClient()
				local player = runtime:addPlayer({ Local = true, Name = "A" })
				place(runtime, player, 1.8, 1.8)
				if withFeet then
					local foot = runtime.Instance.new("Part")
					foot.Name = "LeftFoot"
					foot.Position = Vector3.new(1.8, 0.5, 1.8)
					foot.Parent = player.Character
				end
				wait(controller, 3)
				local largest = 0
				for index = 1, 60 do
					local foot = player.Character:FindFirstChild("LeftFoot")
					if foot then
						foot.Position = Vector3.new(1.8 + math.sin(index / 5) * 1.5, 0.5, 1.8)
					end
					controller:Update(1 / 30)
					largest = math.max(largest, stats(controller, "A").DisturbedPuffs)
				end
				return largest
			end
			expect(largestPush(true) > largestPush(false)).toBe(true)
		end)

		it("keeps other players' fog when the local player is far away", function()
			local runtime, controller = newClient()
			local localPlayer = runtime:addPlayer({ Local = true, Name = "A" })
			local other = runtime:addPlayer({ Name = "B" })
			place(runtime, localPlayer, 0, 0)
			place(runtime, other, 200, 0)
			wait(controller, 1)
			local far = stats(controller, "B")
			expect(far.Tier).toBe(3)
			expect(far.Puffs >= 4).toBe(true)
			local client = { runtime = runtime, controller = controller, players = { B = other } }
			walk({ client }, "B", Vector3.new(200, 0, 0), Vector3.new(200, 0, 30), 16)
			expect(stats(controller, "B").DisturbedPuffs >= 1).toBe(true)
			place(runtime, other, 900, 0)
			wait(controller, 3)
			expect(stats(controller, "B").Tier).toBe(0)
			expect(stats(controller, "B").Puffs).toBe(0)
		end)

		it("has no gaps in the reaction at 100 and 200 studs", function()
			-- Found in Studio: straight walks could pass between coarse far puffs.
			for _, mode in { "Ground", "FullBody" } do
				for _, distance in { 100, 200 } do
					for _, offset in { 0, 1.3, 2.7 } do
						local runtime, controller = newClient(Vector3.new(0, 8, distance), { FogMode = mode })
						local player = runtime:addPlayer({ Name = "A" })
						place(runtime, player, offset, -30)
						wait(controller, 1)
						local calm, longest = 0, 0
						for step = 1, 112 do
							place(runtime, player, offset, -30 + step * 16 / 30)
							controller:Update(1 / 30)
							if step > 15 then
								calm = if stats(controller, "A").DisturbedPuffs == 0 then calm + 1 else 0
								longest = math.max(longest, calm)
							end
						end
						expect(longest <= 6).toBe(true) -- 0.2 seconds
					end
				end
			end
		end)

		it("fits two players side by side in FullBody and draws few particles", function()
			local runtime, controller = newClient(nil, { FogMode = "FullBody" })
			local players = {}
			for index = 1, 2 do
				players[index] = runtime:addPlayer({ Local = index == 1 })
			end
			local most = 0
			for step = 1, 120 do
				place(runtime, players[1], 0, -step * 16 / 30)
				place(runtime, players[2], 8, -step * 16 / 30)
				controller:Update(1 / 30)
				most = math.max(most, controller:GetStats().ActiveEmitters)
			end
			expect(most < 120).toBe(true)
			local particles = 0
			for _, emitter in emitters(runtime) do
				if emitter.Enabled then
					particles += emitter.Rate * (emitter.Lifetime.Min + emitter.Lifetime.Max) / 2
				end
			end
			expect(particles < 250).toBe(true)
		end)

		it("does not draw fog right in front of the camera", function()
			local runtime, controller = newClient(Vector3.new(0, 2, 0))
			local player = runtime:addPlayer({ Local = true })
			place(runtime, player, 0, 0)
			local function near()
				local shown = 0
				for _, emitter in emitters(runtime) do
					if emitter.Enabled and (emitter.Parent.Position - Vector3.new(0, 2, 0)).Magnitude < 3.5 then
						shown += 1
					end
				end
				return shown
			end
			wait(controller, 1)
			expect(near()).toBe(0)
			runtime.workspace.CurrentCamera.CFrame = CFrame.new(0, 12, 20)
			wait(controller, 1)
			expect(near() > 0).toBe(true)
		end)

		it("shares fog between players who stand together", function()
			local runtime, controller = newClient()
			local a = runtime:addPlayer({ Local = true })
			place(runtime, a, 0, 0)
			wait(controller, 1)
			local alone = controller:GetStats().Puffs
			local b = runtime:addPlayer()
			place(runtime, b, 0.5, 0)
			wait(controller, 2)
			expect(controller:GetStats().Puffs < alone * 1.3).toBe(true)
		end)

		it("never exceeds the emitter limit and keeps some fog for everyone", function()
			local runtime, controller = newClient(nil, { FogMode = "FullBody", MaximumActiveEmitters = 60 })
			local clients = { runtime = runtime, controller = controller, players = {} }
			for index = 1, 6 do
				local name = "P" .. index
				clients.players[name] = runtime:addPlayer({ Local = index == 1, Name = name })
				place(runtime, clients.players[name], index * 40 - 140, 0)
			end
			for step = 1, 150 do
				for index = 1, 6 do
					place(runtime, clients.players["P" .. index], index * 40 - 140, step * 0.5)
				end
				controller:Update(1 / 30)
				expect(controller:GetStats().ActiveEmitters <= 60).toBe(true)
			end
			wait(controller, 2)
			for index = 1, 6 do
				expect(stats(controller, "P" .. index).Puffs > 0).toBe(true)
			end
			expect(runtime.emittersCreated <= 60).toBe(true)
			expect(#emitters(runtime) <= 60).toBe(true)
		end)

		it("reuses emitters instead of creating new ones", function()
			local runtime, controller = newClient()
			local player = runtime:addPlayer({ Local = true, Name = "A" })
			place(runtime, player, 0, 0)
			local client = { runtime = runtime, controller = controller, players = { A = player } }
			walk({ client }, "A", ZERO, Vector3.new(80, 0, 0), 16)
			local created = runtime.emittersCreated
			walk({ client }, "A", Vector3.new(80, 0, 0), Vector3.new(400, 0, 0), 16)
			expect(runtime.emittersCreated <= created + 6).toBe(true)
		end)

		it("does less work when everyone stands still", function()
			local runtime, controller = newClient()
			local player = runtime:addPlayer({ Local = true, Name = "A" })
			place(runtime, player, 0, 0)
			wait(controller, 6)
			local puffs, updated = 0, 0
			local raycasts = runtime.raycasts
			for _ = 1, 40 do
				controller:Update(1 / 30)
				local now = controller:GetStats()
				puffs += now.Puffs
				updated += now.UpdatedPuffs
			end
			expect(updated < puffs * 0.6).toBe(true)
			expect(runtime.raycasts).toBe(raycasts)
		end)

		it("cleans up after respawn, leaving and streaming out", function()
			local runtime, controller = newClient()
			local a = runtime:addPlayer({ Local = true, Name = "A" })
			local b = runtime:addPlayer({ Name = "B" })
			place(runtime, a, 0, 0)
			place(runtime, b, 60, 0)
			wait(controller, 1)
			local both = controller:GetStats().Puffs

			-- StreamingEnabled: the character's parts leave this client and return.
			local character = b.Character
			character.Parent = nil
			wait(controller, 2)
			expect(stats(controller, "B")).toBe(nil)
			expect(controller:GetStats().Puffs < both).toBe(true)
			character.Parent = runtime.workspace
			wait(controller, 1)
			expect(stats(controller, "B").Puffs > 0).toBe(true)

			-- Respawn somewhere else.
			character:Destroy()
			b.Character = nil
			b:LoadCharacterAsync()
			place(runtime, b, -80, 0)
			wait(controller, 2)
			expect(stats(controller, "B").Puffs > 0).toBe(true)
			expect(stats(controller, "B").Speed < 1).toBe(true)

			b.Character:Destroy()
			runtime:removePlayer(b)
			wait(controller, 3)
			expect(#controller:GetStats().Sources).toBe(1)
			expect(controller:GetStats().Puffs < both).toBe(true)
			controller:Destroy()
			expect(#emitters(runtime)).toBe(0)
			expect(runtime.workspace:FindFirstChild("HorrorKitFog")).toBe(nil)
		end)

		it("does not tear the fog when a character teleports", function()
			local runtime, controller = newClient()
			local a = runtime:addPlayer({ Local = true, Name = "A" })
			place(runtime, a, 0, 0)
			wait(controller, 1)
			place(runtime, a, 60, 0)
			controller:Update(1 / 30)
			expect(stats(controller, "A").Speed).toBe(0)
		end)

		it("uses fewer emitters on mobile and leaves gaps without ground", function()
			local runtime = t.newRuntime({ Environment = "Client" })
			runtime.services.UserInputService.TouchEnabled = true
			runtime.services.UserInputService.KeyboardEnabled = false
			local FogConfig = runtime:require(SYSTEM .. ".FogConfig")
			local controller = runtime:require(SYSTEM .. ".FogController").new(FogConfig.Defaults, false)
			local player = runtime:addPlayer({ Local = true })
			place(runtime, player, 0, 0)
			wait(controller, 1)
			expect(controller:GetStats().MaximumEmitters).toBe(77)
			expect(controller:GetStats().Puffs).toBe(0) -- raycasts hit nothing
		end)
	end)

	describe("InteractiveFog with two clients", function()
		it("shows both clients the same reaction around both players", function()
			local function client(localName, camera)
				local runtime, controller = newClient(camera)
				local players = {}
				for _, name in { "A", "B" } do
					players[name] = runtime:addPlayer({ Name = name, Local = name == localName })
				end
				place(runtime, players.A, 0, 0)
				place(runtime, players.B, 50, 0)
				wait(controller, 1)
				return { runtime = runtime, controller = controller, players = players }
			end
			local clientA = client("A", Vector3.new(0, 10, 12))
			local clientB = client("B", Vector3.new(50, 10, 12))
			local both = { clientA, clientB }

			walk(both, "A", ZERO, Vector3.new(0, 0, 16), 16)
			local seenByA, seenByB = stats(clientA.controller, "A"), stats(clientB.controller, "A")
			expect(seenByB.DisturbedPuffs > 2).toBe(true)
			expect(seenByB.DisturbedPuffs).toBe(seenByA.DisturbedPuffs)
			expect(math.abs(seenByA.LargestDisplacement - seenByB.LargestDisplacement) < 0.2).toBe(true)

			walk(both, "B", Vector3.new(50, 0, 0), Vector3.new(50, 0, 16), 16)
			expect(stats(clientA.controller, "B").DisturbedPuffs > 2).toBe(true)
			expect(stats(clientA.controller, "B").DisturbedPuffs).toBe(stats(clientB.controller, "B").DisturbedPuffs)
			-- All of it without a single remote call.
			expect(#clientA.runtime.network.toServer + #clientB.runtime.network.toServer).toBe(0)
		end)
	end)

	describe("InteractiveFog API", function()
		it("validates values and applies presets", function()
			local runtime = t.newRuntime({ Environment = "Client" })
			local Fog = runtime:require(SYSTEM)
			expect(Fog:Start()).toBe(true)
			expect(Fog:IsRunning()).toBe(true)
			expect(Fog:SetMode("FullBody")).toBe(true)
			expect(Fog:SetDensity(0.9)).toBe(true)
			expect(Fog:SetRadius(20)).toBe(true)
			expect(Fog:GetConfig().FogMode).toBe("FullBody")
			for _, call in
				{
					function()
						return Fog:SetMode("Everywhere")
					end,
					function()
						return Fog:SetDensity(2)
					end,
					function()
						return Fog:SetDensity(0 / 0)
					end,
					function()
						return Fog:SetRadius("big")
					end,
					function()
						return Fog:ApplyPreset("Nope")
					end,
					function()
						return Fog:Configure({ Unknown = 1 })
					end,
					function()
						return Fog:Configure({ DistanceQuality = {} })
					end,
				}
			do
				local ok, message = call()
				expect(ok).toBe(false)
				expect(type(message)).toBe("string")
			end
			expect(Fog:GetConfig().Density).toBe(0.9)
			for _, name in Fog:GetPresetNames() do
				expect(Fog:ApplyPreset(name)).toBe(true)
			end
			Fog:Reset()
			expect(Fog:GetConfig().FogMode).toBe("Ground")
			expect(Fog:GetConfig().Density).toBe(0.6)
			Fog:Stop()
			expect(Fog:IsRunning()).toBe(false)
			expect(Fog:GetStats()).toBe(nil)
		end)

		it("gives every preset the same fields", function()
			local runtime = t.newRuntime({ Environment = "Client" })
			local presets = runtime:require(SYSTEM .. ".FogPresets")
			local reference = presets.GroundMist
			for _, preset in presets do
				for key in reference do
					expect(preset[key] ~= nil).toBe(true)
				end
				for key in preset do
					expect(reference[key] ~= nil).toBe(true)
				end
			end
		end)

		it("runs from Heartbeat at the update interval and fades out when disabled", function()
			local runtime = t.newRuntime({ Environment = "Client" })
			local ground = runtime.Instance.new("Part")
			runtime.raycastHandler = function(origin)
				return { Instance = ground, Position = Vector3.new(origin.X, 0, origin.Z) }
			end
			runtime.workspace.CurrentCamera.CFrame = CFrame.new(0, 12, 30)
			local Fog = runtime:require(SYSTEM)
			local player = runtime:addPlayer({ Local = true })
			place(runtime, player, 0, 0)
			Fog:Start()
			local function frames(count)
				for _ = 1, count do
					runtime.services.RunService.Heartbeat:Fire(1 / 60)
				end
			end
			frames(60)
			expect(Fog:GetStats().ActiveEmitters > 20).toBe(true)
			-- A mode change crossfades and ends with the new layers.
			Fog:SetMode("FullBody")
			frames(180)
			expect(Fog:GetStats().Puffs > 40).toBe(true)
			Fog:SetEnabled(false)
			frames(120)
			expect(Fog:GetStats().ActiveEmitters).toBe(0)
			expect(Fog:GetStats().UpdatedPuffs).toBe(0)
			expect(Fog:GetStats().UpdateMs).toBe(0)
			Fog:SetEnabled(true)
			frames(60)
			expect(Fog:GetStats().ActiveEmitters > 20).toBe(true)
			Fog:Stop()
			expect(#emitters(runtime)).toBe(0)
			frames(10)
			expect(#emitters(runtime)).toBe(0)
		end)

		it("sends server settings to clients through an attribute", function()
			local server = t.newRuntime()
			local serverFog = server:require(SYSTEM)
			serverFog:Start({ Preset = "Graveyard", KeepCharactersLoaded = true })
			local player = server:addPlayer()
			player:LoadCharacterAsync()
			expect(player.Character.ModelStreamingMode).toBe(roblox.Enum.ModelStreamingMode.Persistent)

			local client = t.newRuntime({ Environment = "Client" })
			local clientFog = client:require(SYSTEM)
			local stop = clientFog:FollowServer()
			expect(clientFog:IsRunning()).toBe(false)
			local function replicate()
				local source = server.game:GetService("ReplicatedStorage").HorrorKitFogState
				local storage = client.game:GetService("ReplicatedStorage")
				local copy = storage:FindFirstChild("HorrorKitFogState")
				local value = source:GetAttribute("HK_FogState")
				if copy then
					copy:SetAttribute("HK_FogState", value)
				else
					copy = client.Instance.new("Configuration")
					copy.Name = "HorrorKitFogState"
					copy:SetAttribute("HK_FogState", value)
					copy.Parent = storage
				end
			end
			replicate()
			expect(clientFog:IsRunning()).toBe(true)
			expect(clientFog:GetConfig().FogRadius).toBe(14)
			serverFog:SetMode("FullBody")
			replicate()
			expect(clientFog:GetConfig().FogMode).toBe("FullBody")
			serverFog:Stop()
			replicate()
			expect(clientFog:IsRunning()).toBe(false)
			expect(player.Character.ModelStreamingMode).toBe(roblox.Enum.ModelStreamingMode.Default)
			stop()
			expect(#server.network.toClients).toBe(0)
		end)

		it("works as an opt-in HorrorKit module", function()
			local runtime = t.newRuntime()
			local Logger = runtime:require("ReplicatedStorage.HorrorKit.Core.Logger")
			local ServerBoot = runtime:require("ServerScriptService.HorrorKitServer.Core.ServerBoot")
			local result = ServerBoot.Run({
				Profile = {
					Name = "Fog",
					Version = "1.0.0",
					Modules = { InteractiveFog = true },
					ModuleSettings = { InteractiveFog = { Preset = "DenseFog", FogRadius = 18 } },
				},
				ModulesContainer = runtime:find("ServerScriptService.HorrorKitServer.Modules"),
				Logger = Logger.new({ UseDefaultSink = false }),
			})
			expect(next(result.Report.Failed)).toBe(nil)
			local storage = runtime.game:GetService("ReplicatedStorage")
			local text = storage.HorrorKitFogState:GetAttribute("HK_FogState")
			local state = runtime.game:GetService("HttpService"):JSONDecode(text)
			expect(state.Running).toBe(true)
			expect(state.Config.FogRadius).toBe(18)
			expect(state.Config.FogMode).toBe("FullBody")
			local ok = result.Kernel:GetModule("InteractiveFog"):SetDensity(0.2)
			expect(ok).toBe(true)
			result.Kernel:Stop()
			text = storage.HorrorKitFogState:GetAttribute("HK_FogState")
			expect(runtime.game:GetService("HttpService"):JSONDecode(text).Running).toBe(false)
		end)
	end)
end
