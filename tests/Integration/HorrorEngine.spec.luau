-- Phase 3 tests: Fear, Sanity, Jumpscare, Audio, Atmosphere, Entities, AI,
-- EventDirector and the client horror controllers.
local task = require("@lune/task")
local roblox = require("@lune/roblox")
local Vector3 = roblox.Vector3
local CFrame = roblox.CFrame

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	local function boot(profile, options)
		options = options or {}
		local runtime = t.newRuntime()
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

	describe("Fear and Sanity", function()
		local profile = {
			Modules = { Fear = true, Sanity = true },
			ModuleSettings = {
				Fear = { AutoTick = false, DecayPerSecond = 10, DecayDelay = 2 },
				Sanity = { AutoTick = false, FearDrainPerSecond = 4, RegenPerSecond = 1 },
			},
		}

		it("tracks players, clamps values and publishes level changes", function()
			local env = boot(profile)
			expect(env.report.Success).toBe(true)
			env.record("Fear.LevelChanged")
			env.record("Fear.ReachedMax")
			local fear = env.get("Fear")
			local player = env.runtime:addPlayer()
			expect(fear:Get(player)).toBe(0)
			expect(fear:GetLevel(player)).toBe("Calm")
			fear:Add(player, 60, "Test")
			expect(fear:GetLevel(player)).toBe("Scared")
			fear:Add(player, 500)
			expect(fear:Get(player)).toBe(100)
			expect(env.count("Fear.LevelChanged")).toBe(2)
			expect(env.count("Fear.ReachedMax")).toBe(1)
			expect(fear:Add(env.runtime:addPlayer() and {} or nil, 5)).toBeNil()
		end)

		it("decays fear only after the calm delay", function()
			local env = boot(profile)
			local fear = env.get("Fear")
			local player = env.runtime:addPlayer()
			fear:Add(player, 50)
			fear:Tick(1)
			expect(fear:Get(player)).toBe(50)
			fear:Tick(1.5) -- calm for 2.5s >= 2
			expect(fear:Get(player)).toBe(35)
			fear:Add(player, 10) -- resets the calm timer
			fear:Tick(1)
			expect(fear:Get(player)).toBe(45)
		end)

		it("drains sanity with fear, regenerates when calm, reports depletion", function()
			local env = boot(profile)
			env.record("Sanity.Depleted")
			local fear, sanity = env.get("Fear"), env.get("Sanity")
			local player = env.runtime:addPlayer()
			expect(sanity:Get(player)).toBe(100)
			fear:Set(player, 50)
			sanity:Tick(2) -- 4 * 0.5 * 2 = 4
			expect(sanity:Get(player)).toBe(96)
			fear:Set(player, 0)
			sanity:Tick(2)
			expect(sanity:Get(player)).toBe(98)
			sanity:Set(player, 1)
			fear:Set(player, 100)
			sanity:Tick(1)
			expect(sanity:Get(player)).toBe(0)
			expect(env.count("Sanity.Depleted")).toBe(1)
			expect(sanity:GetLevel(player)).toBe("Broken")
		end)

		it("replicates each player's own value to that client", function()
			local env = boot(profile)
			local player = env.runtime:addPlayer({ Local = true })
			local client = env.client()
			env.get("Fear"):Add(player, 30)
			env.get("Fear"):Add(player, 0.4) -- below 1 point: not resent
			expect(client.State:Get("Fear.Value")).toBe(30)
			expect(client.State:Get("Fear.Level")).toBe("Uneasy")
			local other = env.runtime:addPlayer()
			env.get("Fear"):Add(other, 90)
			expect(client.State:Get("Fear.Value")).toBe(30)
			-- The initial Sanity push happened before this client booted, so only
			-- later changes reach it here (Roblox itself queues early remote events).
			env.get("Sanity"):Set(player, 80)
			expect(client.State:Get("Sanity.Value")).toBe(80)
			expect(client.State:Get("Sanity.Level")).toBe("Stable")
		end)

		it("forgets players who leave", function()
			local env = boot(profile)
			local player = env.runtime:addPlayer()
			env.get("Fear"):Add(player, 10)
			env.runtime:removePlayer(player)
			expect(env.get("Fear"):Get(player)).toBeNil()
			expect(#env.get("Fear"):GetPlayers()).toBe(0)
		end)

		it("rejects invalid meter settings", function()
			local env = boot({ Modules = { Fear = true }, ModuleSettings = { Fear = { DecayPerSecond = -1 } } })
			expect(env.report.Failed.Fear).toContain("DecayPerSecond: must be >= 0")
		end)
	end)

	describe("Jumpscare", function()
		local definitions = {
			Face = { Image = "rbxassetid://1", Sound = "rbxassetid://2", Duration = 0.5, FearAmount = 40 },
		}

		it("sends the scare to the client, adds fear and enforces the interval", function()
			local env = boot({
				Modules = { Jumpscare = true, Fear = true },
				ModuleSettings = { Fear = noTick, Jumpscare = { MinInterval = 10, Definitions = definitions } },
			})
			local now = 0
			local jumpscare = env.get("Jumpscare")
			jumpscare:SetClock(function()
				return now
			end)
			local player = env.runtime:addPlayer({ Local = true })
			local client = env.client()
			local seen = {}
			client.Events:Subscribe("Jumpscare.Play", function(id)
				table.insert(seen, id)
			end)
			expect(jumpscare:Trigger(player, "Face")).toBe(true)
			expect(seen).toEqual({ "Face" })
			expect(env.get("Fear"):Get(player)).toBe(40)
			local gui = player.PlayerGui:FindFirstChild("HK_Jumpscare_Face")
			expect(gui.ClassName).toBe("ScreenGui")
			local _, reason = jumpscare:Trigger(player, "Face")
			expect(reason).toBe("Cooldown")
			expect(jumpscare:Trigger(player, "Face", { Force = true })).toBe(true)
			now = 30
			expect(jumpscare:Trigger(player, "Face")).toBe(true)
			_, reason = jumpscare:Trigger(player, "Nope")
			expect(reason).toBe("UnknownJumpscare")
		end)

		it("is refused everywhere when EnableJumpscares is false", function()
			local env = boot({
				Settings = { EnableJumpscares = false },
				Modules = { Jumpscare = true },
				ModuleSettings = { Jumpscare = { Definitions = definitions } },
			})
			local player = env.runtime:addPlayer()
			local ok, reason = env.get("Jumpscare"):Trigger(player, "Face", { Force = true })
			expect(ok).toBe(false)
			expect(reason).toBe("Disabled")
		end)

		it("validates asset ids in definitions", function()
			local env = boot({
				Modules = { Jumpscare = true },
				ModuleSettings = { Jumpscare = { Definitions = { Bad = { Image = "http://evil" } } } },
			})
			expect(env.report.Failed.Jumpscare).toContain("does not match pattern")
		end)
	end)

	describe("Audio", function()
		local sounds = {
			Scream = { SoundId = "rbxassetid://10", Volume = 1 },
			Drone = { SoundId = "rbxassetid://11", Looped = true },
		}

		it("plays 3D, global and per-player sounds", function()
			local env = boot({ Modules = { Audio = true }, ModuleSettings = { Audio = { Sounds = sounds } } })
			local audio = env.get("Audio")
			local player = env.runtime:addPlayer({ Local = true })
			local client = env.client()
			local heard = {}
			client.Events:Subscribe("Audio.Play", function(key)
				table.insert(heard, key)
			end)
			local positional = audio:PlayAt("Scream", Vector3.new(5, 0, 0))
			expect(positional.Parent.Name).toBe("HK_SoundAnchor")
			expect(positional.IsPlaying).toBe(true)
			local global = audio:PlayGlobal("Scream")
			expect(global.Parent).toBe(env.runtime.services.SoundService)
			expect(audio:PlayFor(player, "Scream")).toBe(true)
			expect(heard).toEqual({ "Scream" })
			expect(audio:PlayFor(player, "Missing")).toBe(false)
			global.Ended:Fire()
			expect(global:IsDestroyed()).toBe(false) -- clients may still be playing it
			task.wait(2.1)
			expect(global:IsDestroyed()).toBe(true)
		end)

		it("keeps a single looping ambience", function()
			local env = boot({ Modules = { Audio = true }, ModuleSettings = { Audio = { Sounds = sounds } } })
			local audio = env.get("Audio")
			expect(audio:SetAmbient("Drone")).toBe(true)
			local first = env.runtime.services.SoundService:FindFirstChild("HK_Drone")
			expect(first.Looped).toBe(true)
			expect(audio:SetAmbient("Scream")).toBe(true)
			expect(first:IsDestroyed()).toBe(true)
			expect(audio:GetAmbient()).toBe("Scream")
			audio:SetAmbient(nil)
			expect(audio:GetAmbient()).toBeNil()
		end)

		it("releases the anchor of a finished 3D sound and applies the roll-off", function()
			local near = {
				SoundId = "rbxassetid://12",
				RollOffMode = "InverseTapered",
				RollOffMinDistance = 5,
				RollOffMaxDistance = 40,
				Equalizer = { Low = -20, High = 8 },
			}
			local env = boot({ Modules = { Audio = true }, ModuleSettings = { Audio = { Sounds = { Near = near } } } })
			local sound = env.get("Audio"):PlayAt("Near", Vector3.new(5, 0, 0))
			expect(sound.RollOffMode.Name).toBe("InverseTapered")
			expect(sound.RollOffMinDistance).toBe(5)
			expect(sound.RollOffMaxDistance).toBe(40)
			local equalizer = sound:FindFirstChildOfClass("EqualizerSoundEffect")
			expect(equalizer.LowGain).toBe(-20)
			expect(equalizer.MidGain).toBe(0)
			expect(equalizer.HighGain).toBe(8)
			local anchor = sound.Parent
			sound.Ended:Fire()
			expect(anchor:IsDestroyed()).toBe(false)
			task.wait(2.1)
			expect(sound:IsDestroyed()).toBe(true)
			expect(anchor:IsDestroyed()).toBe(true)
		end)

		it("hushes the ambience for one player and lets it return", function()
			local env = boot({ Modules = { Audio = true }, ModuleSettings = { Audio = { Sounds = sounds } } })
			local audio = env.get("Audio")
			local player = env.runtime:addPlayer({ Local = true })
			local other = env.runtime:addPlayer()
			env.client()
			audio:SetAmbient("Drone")
			local drone = env.runtime.services.SoundService:FindFirstChild("HK_Drone")
			audio:Hush(other, 0.05)
			expect(drone.Volume).toBe(0.5)
			audio:Hush(player, 0.05, 0.1)
			expect(math.abs(drone.Volume - 0.05) < 0.001).toBe(true)
			task.wait(0.15)
			expect(drone.Volume).toBe(0.5)
		end)
	end)

	describe("Atmosphere", function()
		it("applies presets instantly or with a tween", function()
			local env = boot({
				Modules = { Atmosphere = true },
				ModuleSettings = {
					Atmosphere = {
						DefaultPreset = "Dusk",
						Presets = {
							Dusk = { ClockTime = 18.5, FogEnd = 400, FogColor = { 40, 30, 50 } },
							Blackout = { ClockTime = 0, Brightness = 0 },
						},
					},
				},
			})
			env.record("Atmosphere.PresetChanged")
			local lighting = env.runtime.services.Lighting
			expect(lighting.ClockTime).toBe(18.5)
			expect(lighting.FogEnd).toBe(400)
			local atmosphere = env.get("Atmosphere")
			expect(atmosphere:SetPreset("Blackout", 3)).toBe(true)
			expect(lighting.Brightness).toBe(0)
			expect(#env.runtime.tweens).toBe(1)
			expect(env.runtime.tweens[1].Info.Time).toBe(3)
			local ok, reason = atmosphere:SetPreset("Nope")
			expect(ok).toBe(false)
			expect(reason).toBe("UnknownPreset")
			expect(env.count("Atmosphere.PresetChanged")).toBe(1)
			expect(atmosphere:GetPreset()).toBe("Blackout")
		end)

		it("fails at boot when the default preset is missing or colours are wrong", function()
			local env = boot({
				Modules = { Atmosphere = true },
				ModuleSettings = { Atmosphere = { DefaultPreset = "Nope", Presets = {} } },
			})
			expect(env.report.Failed.Atmosphere).toContain("DefaultPreset 'Nope'")
			env = boot({
				Modules = { Atmosphere = true },
				ModuleSettings = { Atmosphere = { Presets = { X = { FogColor = { 1, 2 } } } } },
			})
			expect(env.report.Failed.Atmosphere).toContain("colour must be")
		end)
	end)

	-- Builds a monster template in ServerStorage and spawn/path markers.
	local function world(runtime)
		local folder = runtime.Instance.new("Folder")
		folder.Name = "HorrorKitEntities"
		folder.Parent = runtime.services.ServerStorage
		local model = runtime.Instance.new("Model")
		model.Name = "StalkerModel"
		local root = runtime.Instance.new("Part")
		root.Name = "HumanoidRootPart"
		root.Parent = model
		runtime.Instance.new("Humanoid").Parent = model
		model.Parent = folder

		local function marker(name, position, tag, attributes)
			local part = runtime.Instance.new("Part")
			part.Name = name
			part.Position = position
			part.CFrame = CFrame.new(position)
			for key, value in attributes or {} do
				part:SetAttribute(key, value)
			end
			part:AddTag(tag)
			part.Parent = runtime.workspace
			return part
		end
		marker("MonsterSpawn", Vector3.new(0, 0, 0), "HK_EntitySpawn", { HK_EntityType = "Stalker" })
		marker("NodeA", Vector3.new(0, 0, 0), "HK_PathNode", { HK_Order = 1 })
		marker("NodeB", Vector3.new(30, 0, 0), "HK_PathNode", { HK_Order = 2 })
	end

	local entityProfile = {
		Modules = { Entities = true, AI = true, Fear = true },
		ModuleSettings = {
			Fear = noTick,
			AI = { AutoTick = false, FearOnSpotted = 20 },
			Entities = {
				Types = {
					Stalker = {
						Template = "StalkerModel",
						MaxCount = 1,
						Behavior = "Stalker",
						DetectionRange = 40,
						AttackRange = 5,
						AttackCooldown = 1,
						SearchTime = 2,
					},
					Ghost = { Template = "Missing" },
				},
			},
		},
	}

	describe("Entities", function()
		it("spawns from server templates with server network ownership", function()
			local env = boot(entityProfile, { before = { world } })
			env.record("Entity.Spawned")
			local entities = env.get("Entities")
			local entity, reason = entities:Spawn("Stalker")
			expect(reason).toBeNil()
			expect(entity.Model.Parent).toBe(env.runtime.workspace)
			expect(entity.Model.HumanoidRootPart._networkOwner).toBe("server")
			expect(entity.Model:GetAttribute("HK_EntityType")).toBe("Stalker")
			expect(entity.State:GetState()).toBe("Idle")
			expect(env.count("Entity.Spawned")).toBe(1)
			local _, max = entities:Spawn("Stalker")
			expect(max).toBe("MaxCount")
			local _, missing = entities:Spawn("Ghost")
			expect(missing).toBe("NoTemplate")
			local _, unknown = entities:Spawn("Clown")
			expect(unknown).toBe("UnknownType")
			expect(entities:GetByModel(entity.Model)).toBe(entity)
		end)

		it("warns about missing templates and despawns on shutdown", function()
			local env = boot(entityProfile, { before = { world } })
			local warned = false
			for _, record in env.logs do
				if string.find(record.Message, "template 'Missing' not found", 1, true) then
					warned = true
				end
			end
			expect(warned).toBe(true)
			local entity = env.get("Entities"):Spawn("Stalker", CFrame.new(1, 2, 3))
			expect(entity.Model:GetPivot().Position.Y).toBe(2)
			env.runtime:close()
			expect(entity.Model:IsDestroyed()).toBe(true)
			expect(entity.Alive).toBe(false)
		end)
	end)

	describe("AI (Stalker behaviour)", function()
		it("patrols, chases a visible player, attacks, searches, then patrols", function()
			local env = boot(entityProfile, { before = { world } })
			env.record("AI.TargetSpotted")
			env.record("AI.Attack")
			env.record("AI.TargetLost")
			local ai = env.get("AI")
			local entity = env.get("Entities"):Spawn("Stalker")
			ai:Tick(0.2)
			expect(entity.State:GetState()).toBe("Patrol")
			ai:Tick(0.2)
			local humanoid = entity.Model.Humanoid
			expect(humanoid._moveTarget.X).toBe(30) -- at node A already, heads to node B

			local player = env.runtime:addPlayer()
			env.runtime:placeCharacter(player, Vector3.new(20, 0, 0))
			ai:Tick(0.2)
			expect(entity.State:GetState()).toBe("Chase")
			expect(env.count("AI.TargetSpotted")).toBe(1)
			expect(env.get("Fear"):Get(player)).toBe(20)
			expect(humanoid._moveTarget.X).toBe(20)

			env.runtime:placeCharacter(player, Vector3.new(3, 0, 0))
			ai:Tick(0.2)
			expect(entity.State:GetState()).toBe("Attack")
			ai:Tick(0.2) -- cooldown 1s: no second attack yet
			expect(env.count("AI.Attack")).toBe(1)

			env.runtime.raycastHandler = function()
				return { Instance = "Wall" } -- line of sight blocked
			end
			ai:Tick(0.2)
			expect(entity.State:GetState()).toBe("Search")
			expect(env.count("AI.TargetLost")).toBe(1)
			ai:Tick(1)
			ai:Tick(1.1)
			expect(entity.State:GetState()).toBe("Patrol")
		end)

		it("respects visibility filters and ignores dead players", function()
			local env = boot(entityProfile, { before = { world } })
			local ai = env.get("AI")
			local entity = env.get("Entities"):Spawn("Stalker")
			local player = env.runtime:addPlayer()
			env.runtime:placeCharacter(player, Vector3.new(10, 0, 0))
			local remove = ai:AddVisibilityFilter(function()
				return false -- e.g. the player is hiding
			end)
			expect(ai:FindTarget(entity, 40, true)).toBeNil()
			remove()
			expect(ai:FindTarget(entity, 40, true)).toBe(player)
			player.Character.Humanoid.Health = 0
			expect(ai:FindTarget(entity, 40, false)).toBeNil()
		end)

		it("supports custom behaviours and isolates their errors", function()
			local calls = 0
			local env = boot({
				Modules = { Entities = true, AI = true, Custom = true },
				ModuleSettings = {
					AI = { AutoTick = false },
					Entities = { Types = { Crawler = { Template = "StalkerModel", Behavior = "Crawl" } } },
				},
			}, {
				before = { world },
				modules = {
					{
						Name = "Custom",
						Dependencies = { "AI" },
						Init = function(_, context)
							context.GetModule("AI"):RegisterBehavior("Crawl", {
								Update = function()
									calls += 1
									if calls == 2 then
										error("crawl bug")
									end
								end,
							})
						end,
					},
				},
			})
			local crawler = env.get("Entities"):Spawn("Crawler", CFrame.new(0, 0, 0))
			expect(crawler).toBeTruthy()
			env.get("AI"):Tick(0.1)
			env.get("AI"):Tick(0.1)
			env.get("AI"):Tick(0.1)
			expect(calls).toBe(3)
		end)
	end)

	describe("EventDirector", function()
		local function directorEnv(extra)
			local ran = {}
			local settings = {
				AutoTick = false,
				Interval = 10,
				Events = {
					Flicker = { Weight = 1, Cooldown = 15, MaxTension = 50 },
					Scream = { Weight = 1, MinTension = 40 },
					Finale = { Once = true },
					Unregistered = {},
				},
			}
			for key, value in extra or {} do
				settings[key] = value
			end
			local env = boot({
				Modules = { EventDirector = true, Fear = true, Scares = true },
				ModuleSettings = { Fear = noTick, EventDirector = settings },
			}, {
				before = {
					function(runtime)
						local trigger = runtime.Instance.new("Part")
						trigger.Name = "Hallway"
						trigger:SetAttribute("HK_Event", "Finale")
						trigger:SetAttribute("HK_Once", true)
						trigger:AddTag("HK_EventTrigger")
						trigger.Parent = runtime.workspace
					end,
				},
				modules = {
					{
						Name = "Scares",
						Dependencies = { "EventDirector" },
						Init = function(_, context)
							local director = context.GetModule("EventDirector")
							for _, name in { "Flicker", "Scream", "Finale" } do
								director:RegisterEvent(name, function(info)
									table.insert(ran, { name = name, source = info.Source, player = info.Player })
								end)
							end
						end,
					},
				},
			})
			return env, ran
		end

		it("picks eligible events by tension and weight every interval", function()
			local env, ran = directorEnv()
			local director = env.get("EventDirector")
			director:SetRandom(function()
				return 1 -- always the first candidate (sorted by name)
			end)
			director:Tick(5)
			expect(#ran).toBe(0)
			director:Tick(5) -- tension 0: Finale, Flicker eligible -> "Finale"
			expect(ran[1].name).toBe("Finale")
			director:Tick(10) -- Finale used (Once) -> Flicker
			expect(ran[2].name).toBe("Flicker")
			local player = env.runtime:addPlayer()
			env.get("Fear"):Set(player, 60)
			expect(director:GetTension()).toBe(60)
			director:Tick(10) -- Flicker above MaxTension; Scream eligible
			expect(ran[3].name).toBe("Scream")
			local warned = false
			for _, record in env.logs do
				if string.find(record.Message, "'Unregistered' is configured but no module registered it", 1, true) then
					warned = true
				end
			end
			expect(warned).toBe(true)
		end)

		it("only picks events allowed in the current game phase", function()
			local env, ran = directorEnv({ Events = { Flicker = { Phases = { "InProgress" } } } })
			local director = env.get("EventDirector")
			env.kernel.State:SetPhase("Lobby")
			director:Tick(10)
			expect(#ran).toBe(0)
			env.kernel.State:SetPhase("InProgress")
			director:Tick(10)
			expect(#ran).toBe(1)
			expect(ran[1].name).toBe("Flicker")
			expect(ran[1].source).toBe("Director")
		end)

		it("applies cooldowns to manual triggers and isolates handler errors", function()
			-- A long interval keeps automatic picks out of this test.
			local env, ran = directorEnv({ Interval = 1000 })
			local director = env.get("EventDirector")
			expect(director:Trigger("Flicker")).toBe(true)
			local _, reason = director:Trigger("Flicker")
			expect(reason).toBe("Cooldown")
			director:Tick(16)
			expect(director:Trigger("Flicker")).toBe(true)
			expect(#ran).toBe(2)
			_, reason = director:Trigger("Nope")
			expect(reason).toBe("UnknownEvent")
			director:RegisterEvent("Broken", function()
				error("event bug")
			end)
			_, reason = director:Trigger("Broken")
			expect(reason).toBe("HandlerError")
			expect(director:Trigger("Scream")).toBe(true)
		end)

		it("fires map triggers when a player touches them, once", function()
			local env, ran = directorEnv()
			local player = env.runtime:addPlayer()
			env.runtime:placeCharacter(player, Vector3.new(0, 0, 0))
			local trigger = env.runtime.workspace.Hallway
			trigger.Touched:Fire(player.Character.HumanoidRootPart)
			trigger.Touched:Fire(player.Character.HumanoidRootPart)
			local stray = env.runtime.Instance.new("Part", env.runtime.workspace)
			trigger.Touched:Fire(stray)
			expect(#ran).toBe(1)
			expect(ran[1].source).toBe("MapTrigger")
			expect(ran[1].player).toBe(player)
		end)
	end)
end
