-- Phase 5 tests: Roles, PlayerSync, Rounds, Coop, Asymmetric, Spectator and
-- the client multiplayer controllers.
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

	local roleSettings = {
		DefaultRole = "Survivor",
		Roles = {
			Survivor = { Team = "Survivors" },
			Monster = { Team = "Monsters", Min = 1, Max = 1 },
		},
	}

	-- Always picks the first candidate, so role draws are predictable.
	local function firstPick(env)
		env.get("Roles"):SetRandom(function()
			return 1
		end)
	end

	local function frozenClock(env, moduleName)
		local now = 0
		env.get(moduleName):SetClock(function()
			return now
		end)
		return function(dt)
			now += dt
		end
	end

	describe("Roles", function()
		it("assigns the default role, enforces Max and fills Min on auto-assign", function()
			local env = boot({ Modules = { Roles = true }, ModuleSettings = { Roles = roleSettings } })
			env.record("Roles.Assigned")
			firstPick(env)
			local roles = env.get("Roles")
			local a = env.runtime:addPlayer()
			local b = env.runtime:addPlayer()
			local c = env.runtime:addPlayer()
			expect(roles:GetRole(a)).toBe("Survivor")
			expect(a:GetAttribute("HK_Role")).toBe("Survivor")
			expect(a:GetAttribute("HK_Team")).toBe("Survivors")
			expect(roles:Assign(b, "Monster")).toBe(true)
			local ok, reason = roles:Assign(c, "Monster")
			expect(ok).toBe(false)
			expect(reason).toBe("Full")
			_, reason = roles:Assign(c, "Pilot")
			expect(reason).toBe("UnknownRole")
			expect(roles:AreEnemies(a, b)).toBe(true)
			expect(roles:AreEnemies(a, c)).toBe(false)
			roles:AutoAssign()
			expect(#roles:GetPlayers("Monster")).toBe(1)
			expect(#roles:GetTeamPlayers("Survivors")).toBe(2)
			expect(roles:GetRole(a)).toBe("Monster") -- first pick from the pool
		end)

		it("rejects an unknown default role and Min above Max", function()
			local env =
				boot({ Modules = { Roles = true }, ModuleSettings = { Roles = { DefaultRole = "X", Roles = {} } } })
			expect(env.report.Failed.Roles).toContain("DefaultRole 'X'")
			env = boot({
				Modules = { Roles = true },
				ModuleSettings = { Roles = { Roles = { M = { Min = 3, Max = 1 } } } },
			})
			expect(env.report.Failed.Roles).toContain("Min greater than Max")
		end)

		it("lets enemy teams hit each other with weapons but not teammates", function()
			local env = boot({
				Modules = { Roles = true, Combat = true },
				ModuleSettings = {
					Roles = roleSettings,
					Combat = { Weapons = { Bat = { Damage = 10, Range = 6 } } },
				},
			})
			local a = env.runtime:addPlayer()
			local b = env.runtime:addPlayer()
			local c = env.runtime:addPlayer()
			for _, player in { a, b, c } do
				env.runtime:placeCharacter(player, Vector3.new(0, 0, 0))
			end
			env.get("Roles"):Assign(b, "Monster")
			local combat = env.get("Combat")
			expect(combat:UseWeapon(a, "Bat", b.Character)).toBe(true)
			expect(b.Character.Humanoid.Health).toBe(90)
			local _, reason = combat:UseWeapon(c, "Bat", a.Character)
			expect(reason).toBe("FriendlyFire")
		end)
	end)

	describe("PlayerSync", function()
		local profile = {
			Modules = { PlayerSync = true },
			ModuleSettings = {
				PlayerSync = {
					Keys = {
						Ready = { Type = "boolean", ClientWritable = true, Default = false },
						Emote = { Type = "string", ClientWritable = true, MaxLength = 5 },
						Kills = { Type = "number", Min = 0 },
					},
				},
			},
		}

		it("replicates public values as attributes and checks client writes", function()
			local env = boot(profile)
			local player = env.runtime:addPlayer({ Local = true })
			local client = env.client()
			local sync = env.get("PlayerSync")
			expect(player:GetAttribute("HK_Ready")).toBe(false)
			local controller = client:GetModule("MultiplayerController")
			controller:SetSync("Ready", true)
			expect(sync:Get(player, "Ready")).toBe(true)
			controller:SetSync("Emote", "waveeeeeee") -- too long
			expect(sync:Get(player, "Emote")).toBeNil()
			controller:SetSync("Kills", 99) -- server-only key
			expect(sync:Get(player, "Kills")).toBeNil()
			expect(sync:Set(player, "Kills", 3)).toBe(true)
			local ok, reason = sync:Set(player, "Kills", -1)
			expect(ok).toBe(false)
			expect(reason).toBe("BadValue")
			_, reason = sync:Set(player, "Mood", "ok")
			expect(reason).toBe("UnknownKey")
			expect(sync:AllEqual("Ready", true)).toBe(true)
			env.runtime:addPlayer()
			expect(sync:AllEqual("Ready", true)).toBe(false)
		end)
	end)

	describe("Rounds", function()
		local function roundsProfile(extra, modules)
			local settings = { AutoTick = false, MinPlayers = 2, IntermissionTime = 5, RoundTime = 60, ResultsTime = 3 }
			for key, value in extra or {} do
				settings[key] = value
			end
			local profile = {
				Modules = { Rounds = true, Roles = true },
				ModuleSettings = { Rounds = settings, Roles = roleSettings },
			}
			for name, value in modules or {} do
				profile.Modules[name] = value
			end
			return profile
		end

		it("waits, counts down, plays a session, ends on time up and loops", function()
			local env = boot(roundsProfile({ TimeUpWinner = "Survivors" }))
			firstPick(env)
			env.record("Round.Started")
			env.record("Round.Ended")
			local rounds = env.get("Rounds")
			local first = env.runtime:addPlayer({ Local = true })
			local client = env.client()
			rounds:Tick(1)
			expect(rounds:GetState().Phase).toBe("Waiting")
			local second = env.runtime:addPlayer()
			env.runtime:placeCharacter(first, Vector3.new(0, 0, 0))
			env.runtime:placeCharacter(second, Vector3.new(0, 0, 0))
			rounds:Tick(1)
			expect(rounds:GetState().Phase).toBe("Intermission")
			rounds:Tick(2)
			expect(client.State:Get("Round.State").TimeLeft).toBe(3)
			rounds:Tick(3)
			local state = rounds:GetState()
			expect(state.Phase).toBe("Playing")
			expect(state.Round).toBe(1)
			expect(env.get("SessionManager"):GetActiveSession()).toBeTruthy()
			expect(env.get("Roles"):GetRole(first)).toBe("Monster") -- assigned at round start
			expect(env.get("Roles"):GetRole(second)).toBe("Survivor")
			rounds:Tick(61)
			state = rounds:GetState()
			expect(state.Phase).toBe("Results")
			expect(state.Winner).toBe("Survivors")
			expect(state.Reason).toBe("TimeUp")
			expect(env.get("SessionManager"):GetActiveSession()).toBeNil()
			expect(env.get("Roles"):GetRole(first)).toBe("Survivor") -- reset after the round
			rounds:Tick(3)
			expect(rounds:GetState().Phase).toBe("Waiting")
			expect(client.State:Get("Round.State").Phase).toBe("Waiting")
			expect(env.count("Round.Started")).toBe(1)
			expect(env.count("Round.Ended")).toBe(1)
		end)

		it("needs everyone Ready when RequireReady, and resets Ready afterwards", function()
			local profile = roundsProfile({ RequireReady = true, IntermissionTime = 0 }, { PlayerSync = true })
			profile.ModuleSettings.PlayerSync = { Keys = { Ready = { Type = "boolean", ClientWritable = true } } }
			local env = boot(profile)
			local sync = env.get("PlayerSync")
			local rounds = env.get("Rounds")
			local a = env.runtime:addPlayer()
			local b = env.runtime:addPlayer()
			rounds:Tick(1)
			expect(rounds:GetState().Phase).toBe("Waiting")
			sync:Set(a, "Ready", true)
			sync:Set(b, "Ready", true)
			rounds:Tick(1)
			expect(rounds:GetState().Phase).toBe("Playing")
			rounds:EndRound("Nobody", "Test")
			expect(sync:Get(a, "Ready")).toBe(false)
		end)

		it("ends with the monsters winning when no survivor is up, and stops after MaxRounds", function()
			local env = boot(roundsProfile({ IntermissionTime = 0, MaxRounds = 1 }, { Combat = true }))
			firstPick(env)
			env.record("Round.AllFinished")
			local rounds = env.get("Rounds")
			local monster = env.runtime:addPlayer()
			local survivor = env.runtime:addPlayer()
			env.runtime:placeCharacter(monster, Vector3.new(0, 0, 0))
			env.runtime:placeCharacter(survivor, Vector3.new(0, 0, 0))
			rounds:Tick(1)
			expect(rounds:GetState().Phase).toBe("Playing")
			rounds:Tick(1)
			expect(rounds:GetState().Phase).toBe("Playing")
			env.get("Combat"):Damage(survivor, 1000)
			rounds:Tick(1)
			local state = rounds:GetState()
			expect(state.Winner).toBe("Monsters")
			expect(state.Reason).toBe("NoSurvivors")
			rounds:Tick(3)
			expect(rounds:GetState().Phase).toBe("Finished")
			expect(env.count("Round.AllFinished")).toBe(1)
			expect(rounds:ForceStart()).toBe(false)
		end)

		it("ends on objectives and on custom conditions, and resets objectives each round", function()
			local env = boot(roundsProfile({ IntermissionTime = 0, MinPlayers = 1 }, { Objectives = true }))
			local rounds = env.get("Rounds")
			env.runtime:addPlayer()
			rounds:Tick(1)
			expect(rounds:GetState().Phase).toBe("Playing")
			local remove = rounds:AddCondition(function(state)
				if state.Round == 1 then
					return "Ghosts", "Haunted"
				end
				return nil
			end)
			rounds:Tick(1)
			expect(rounds:GetState().Winner).toBe("Ghosts")
			expect(rounds:GetState().Reason).toBe("Haunted")
			remove()
			rounds:Tick(3)
			rounds:Tick(1)
			expect(rounds:GetState().Round).toBe(2)
			env.kernel.Events:Publish("Objectives.AllCompleted")
			expect(rounds:GetState().Winner).toBe("Survivors")
			expect(rounds:GetState().Reason).toBe("ObjectivesCompleted")
		end)
	end)

	describe("Coop", function()
		local function coopEnv(extra)
			local settings = { AutoTick = false, BleedOutTime = 10, ReviveTime = 3, ReviveDistance = 8 }
			for key, value in extra or {} do
				settings[key] = value
			end
			local env = boot({
				Modules = { Coop = true, Combat = true, Roles = true },
				ModuleSettings = { Coop = settings, Combat = { InvulnerabilityTime = 0 }, Roles = roleSettings },
			})
			return env
		end

		it("downs instead of killing and lets a teammate revive over time", function()
			local env = coopEnv()
			env.record("Coop.Revived")
			local helper = env.runtime:addPlayer({ Local = true })
			local hurt = env.runtime:addPlayer()
			env.runtime:placeCharacter(helper, Vector3.new(0, 0, 0))
			env.runtime:placeCharacter(hurt, Vector3.new(3, 0, 0))
			local client = env.client()
			local coop = env.get("Coop")
			env.get("Combat"):Damage(hurt, 500)
			expect(coop:IsDowned(hurt)).toBe(true)
			expect(env.get("Combat"):IsDead(hurt)).toBe(false)
			expect(hurt.Character.Humanoid.Health).toBe(1)
			expect(hurt.Character.Humanoid.WalkSpeed).toBe(4)
			expect(hurt.Character:GetAttribute("HK_Downed")).toBe(true)
			expect(client:GetModule("MultiplayerController"):Revive(hurt)).toBe(true)
			coop:Tick(2)
			expect(hurt.Character:GetAttribute("HK_ReviveProgress") > 0.6).toBe(true)
			coop:Tick(1)
			expect(coop:IsDowned(hurt)).toBe(false)
			expect(hurt.Character.Humanoid.Health).toBe(50)
			expect(hurt.Character.Humanoid.WalkSpeed).toBe(16)
			expect(env.count("Coop.Revived")).toBe(1)
		end)

		it("cancels a revive when the reviver walks away, and refuses enemies and self", function()
			local env = coopEnv()
			local coop = env.get("Coop")
			local helper = env.runtime:addPlayer()
			local hurt = env.runtime:addPlayer()
			local monster = env.runtime:addPlayer()
			for _, player in { helper, hurt, monster } do
				env.runtime:placeCharacter(player, Vector3.new(0, 0, 0))
			end
			env.get("Roles"):Assign(monster, "Monster")
			coop:Down(hurt)
			local _, reason = coop:StartRevive(monster, hurt)
			expect(reason).toBe("NotTeammate")
			_, reason = coop:StartRevive(hurt, hurt)
			expect(reason).toBe("Self")
			expect(coop:StartRevive(helper, hurt)).toBe(true)
			env.runtime:placeCharacter(helper, Vector3.new(50, 0, 0))
			coop:Tick(1)
			expect(hurt.Character:GetAttribute("HK_ReviveProgress")).toBe(0)
			_, reason = coop:StartRevive(helper, hurt)
			expect(reason).toBe("TooFar")
		end)

		it("bleeds out, finishes downed players and reports a team wipe", function()
			local env = coopEnv()
			env.record("Coop.BledOut")
			env.record("Coop.TeamWiped")
			env.record("Combat.PlayerDied")
			local coop = env.get("Coop")
			local combat = env.get("Combat")
			local a = env.runtime:addPlayer()
			local b = env.runtime:addPlayer()
			env.runtime:placeCharacter(a, Vector3.new(0, 0, 0))
			env.runtime:placeCharacter(b, Vector3.new(100, 0, 0))
			combat:Damage(a, 500)
			coop:Tick(10)
			expect(env.count("Coop.BledOut")).toBe(1)
			expect(combat:IsDead(a)).toBe(true)
			combat:Damage(b, 500)
			expect(coop:IsDowned(b)).toBe(true)
			expect(env.count("Coop.TeamWiped")).toBe(1)
			combat:Damage(b, 5) -- finishing a downed player kills them
			expect(combat:IsDead(b)).toBe(true)
			expect(env.count("Combat.PlayerDied")).toBe(2)
		end)

		it("kills after MaxDowns downs", function()
			local env = coopEnv({ MaxDowns = 1 })
			local coop = env.get("Coop")
			local a = env.runtime:addPlayer()
			env.runtime:placeCharacter(a, Vector3.new(0, 0, 0))
			env.get("Combat"):Damage(a, 500)
			coop:Revive(a)
			env.get("Combat"):Damage(a, 500)
			expect(env.get("Combat"):IsDead(a)).toBe(true)
			expect(coop:GetDowns(a)).toBe(1)
		end)
	end)

	describe("Asymmetric", function()
		local function rigs(runtime)
			local folder = runtime.Instance.new("Folder")
			folder.Name = "HorrorKitCharacters"
			folder.Parent = runtime.services.ServerStorage
			local rig = runtime.Instance.new("Model")
			rig.Name = "MonsterRig"
			local root = runtime.Instance.new("Part")
			root.Name = "HumanoidRootPart"
			root.Parent = rig
			runtime.Instance.new("Humanoid").Parent = rig
			rig.Parent = folder
		end
		local profile = {
			Modules = { Asymmetric = true, Roles = true, Combat = true, AI = true, Entities = true },
			ModuleSettings = {
				AI = noTick,
				Combat = { InvulnerabilityTime = 0 },
				Roles = roleSettings,
				Asymmetric = {
					Roles = {
						Monster = {
							WalkSpeed = 22,
							MaxHealth = 400,
							Damage = 40,
							AttackRange = 6,
							AttackCooldown = 2,
							CharacterTemplate = "MonsterRig",
						},
					},
				},
			},
		}

		it("turns a player into the monster rig and lets them attack enemies", function()
			local env = boot(profile, { before = { rigs } })
			local advance = frozenClock(env, "Asymmetric")
			local monster = env.runtime:addPlayer({ Local = true })
			local survivor = env.runtime:addPlayer()
			local other = env.runtime:addPlayer()
			env.runtime:placeCharacter(monster, Vector3.new(0, 0, 0))
			env.runtime:placeCharacter(survivor, Vector3.new(4, 0, 0))
			env.runtime:placeCharacter(other, Vector3.new(40, 0, 0))
			local oldCharacter = monster.Character
			env.get("Roles"):Assign(monster, "Monster")
			expect(monster.Character).never_toBe(oldCharacter)
			expect(monster.Character.Name).toBe(monster.Name)
			expect(oldCharacter.Parent).toBeNil()
			expect(monster.Character:GetAttribute("HK_PlayableRole")).toBe("Monster")
			expect(monster.Character.Humanoid.WalkSpeed).toBe(22)
			expect(monster.Character.Humanoid.MaxHealth).toBe(400)

			local client = env.client()
			expect(client:GetModule("MultiplayerController"):MonsterAttack(survivor.Character)).toBe(true)
			expect(survivor.Character.Humanoid.Health).toBe(60)
			local asym = env.get("Asymmetric")
			local _, reason = asym:Attack(monster, survivor.Character)
			expect(reason).toBe("Cooldown")
			advance(3)
			_, reason = asym:Attack(monster, other.Character)
			expect(reason).toBe("OutOfRange")
			_, reason = asym:Attack(survivor, monster.Character)
			expect(reason).toBe("NotPlayable")
			local entity = env.get("Entities")
			expect(entity).toBeTruthy()
			expect(env.get("AI"):IsHidden({}, monster)).toBe(true) -- AI monsters ignore player monsters
			expect(env.get("AI"):IsHidden({}, survivor)).toBe(false)
		end)
	end)

	describe("Spectator", function()
		local profile = {
			Modules = { Spectator = true, Combat = true, Roles = true, Rounds = true },
			ModuleSettings = {
				Combat = { InvulnerabilityTime = 0 },
				Roles = roleSettings,
				Rounds = { AutoTick = false, IntermissionTime = 0, MinPlayers = 1 },
			},
		}

		it("spectates teammates after dying in a round and stops when the round ends", function()
			local env = boot(profile)
			env.get("Roles"):SetRandom(function(max)
				return max -- the last player in the pool becomes the monster
			end)
			local me = env.runtime:addPlayer({ Local = true })
			local mate = env.runtime:addPlayer()
			local mate2 = env.runtime:addPlayer()
			for _, player in { me, mate, mate2 } do
				env.runtime:placeCharacter(player, Vector3.new(0, 0, 0))
			end
			local client = env.client()
			local rounds = env.get("Rounds")
			rounds:Tick(1)
			expect(rounds:GetState().Phase).toBe("Playing")
			local roles = env.get("Roles")
			expect(roles:GetRole(mate2)).toBe("Monster")
			env.get("Combat"):Damage(me, 1000)
			local spectator = env.get("Spectator")
			expect(spectator:IsSpectating(me)).toBe(true)
			expect(me:GetAttribute("HK_Spectating")).toBe(true)
			local targets = spectator:GetTargets(me)
			expect(#targets).toBe(1) -- only the living teammate, not the monster
			expect(targets[1]).toBe(mate)
			local state = client.State:Get("Spectator.State")
			expect(state.Spectating).toBe(true)
			local camera = env.runtime.workspace.CurrentCamera
			expect(camera.CameraSubject).toBe(mate.Character.Humanoid)
			expect(client:GetModule("SpectatorController"):GetTarget()).toBe(mate)
			rounds:EndRound("Monsters", "Test")
			expect(spectator:IsSpectating(me)).toBe(false)
			expect(client.State:Get("Spectator.State").Spectating).toBe(false)
			expect(camera.CameraSubject).toBe(me.Character.Humanoid)
		end)

		it("does not spectate outside a round and cycles targets on the client", function()
			local env = boot(profile)
			local me = env.runtime:addPlayer({ Local = true })
			local a = env.runtime:addPlayer()
			local b = env.runtime:addPlayer()
			for _, player in { me, a, b } do
				env.runtime:placeCharacter(player, Vector3.new(0, 0, 0))
			end
			local client = env.client()
			env.get("Combat"):Damage(me, 1000)
			local spectator = env.get("Spectator")
			expect(spectator:IsSpectating(me)).toBe(false) -- Waiting phase
			spectator:Add(me)
			local controller = client:GetModule("SpectatorController")
			local first = controller:GetTarget()
			controller:Next()
			expect(controller:GetTarget()).never_toBe(first)
			controller:Next()
			expect(controller:GetTarget()).toBe(first)
			controller:Previous()
			expect(controller:GetTarget()).never_toBe(first)
		end)
	end)
end
