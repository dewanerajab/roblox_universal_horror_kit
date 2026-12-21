-- Phase 4 tests: Combat, Stamina, Flashlight, Inventory, Objectives, Puzzle,
-- Stealth, Progression and the client GameplayController.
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

	local function part(runtime, name, position, tags, attributes)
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
		p.Parent = runtime.workspace
		return p
	end

	-- Monster template + spawn marker (same shape as the Phase 3 tests).
	local function monsters(runtime)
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
	end

	local stalkerTypes = {
		Types = {
			Stalker = {
				Template = "StalkerModel",
				Behavior = "Stalker",
				Health = 50,
				Damage = 30,
				DetectionRange = 40,
				RequireLineOfSight = false,
				SearchTime = 3,
			},
		},
	}

	describe("Combat", function()
		local profile = {
			Modules = { Combat = true, Entities = true, AI = true, Inventory = true },
			ModuleSettings = {
				AI = noTick,
				Entities = stalkerTypes,
				Inventory = { Items = { Crowbar = {}, Flashbang = { MaxStack = 3 } } },
				Combat = {
					InvulnerabilityTime = 1,
					Weapons = {
						Crowbar = { Damage = 20, Range = 7, Cooldown = 1, Item = "Crowbar" },
						Flashbang = { Stun = 3, Range = 20, Item = "Flashbang", ConsumeItem = true },
						Fists = { Damage = 5, Range = 4 },
					},
				},
			},
		}

		local function setup()
			local env = boot(profile, { before = { monsters } })
			local clock = 0
			env.get("Combat"):SetClock(function()
				return clock
			end)
			env.advance = function(dt)
				clock += dt
			end
			return env
		end

		it("applies monster attacks to players with an invulnerability window", function()
			local env = setup()
			env.record("Combat.PlayerDied")
			local player = env.runtime:addPlayer()
			env.runtime:placeCharacter(player, Vector3.new(2, 0, 0))
			local entity = env.get("Entities"):Spawn("Stalker", CFrame.new(0, 0, 0))
			env.kernel.Events:Publish("AI.Attack", entity, player)
			expect(player.Character.Humanoid.Health).toBe(70)
			env.kernel.Events:Publish("AI.Attack", entity, player) -- inside the window
			expect(player.Character.Humanoid.Health).toBe(70)
			local combat = env.get("Combat")
			for _ = 1, 3 do
				env.advance(1)
				combat:Damage(player, 30, entity)
			end
			expect(player.Character.Humanoid.Health).toBe(0)
			expect(combat:IsDead(player)).toBe(true)
			expect(env.count("Combat.PlayerDied")).toBe(1)
			env.advance(1)
			local ok, reason = combat:Damage(player, 10)
			expect(ok).toBe(false)
			expect(reason).toBe("Dead")
		end)

		it("heals players up to their max health", function()
			local env = setup()
			local player = env.runtime:addPlayer()
			env.runtime:placeCharacter(player, Vector3.new(0, 0, 0))
			local combat = env.get("Combat")
			combat:Damage(player, 40)
			combat:Heal(player, 100)
			expect(player.Character.Humanoid.Health).toBe(100)
		end)

		it("checks weapons: item, cooldown, range, friendly fire, then damages and kills entities", function()
			local env = setup()
			env.record("Combat.EntityKilled")
			local combat = env.get("Combat")
			local player = env.runtime:addPlayer()
			env.runtime:placeCharacter(player, Vector3.new(5, 0, 0))
			local other = env.runtime:addPlayer()
			env.runtime:placeCharacter(other, Vector3.new(6, 0, 0))
			local entity = env.get("Entities"):Spawn("Stalker", CFrame.new(0, 0, 0))
			expect(combat:GetHealth(entity)).toBe(50)
			expect(entity.Model:GetAttribute("HK_Health")).toBe(50)

			local _, reason = combat:UseWeapon(player, "Crowbar", entity.Model.HumanoidRootPart)
			expect(reason).toBe("NoItem")
			env.get("Inventory"):Give(player, "Crowbar")
			expect(combat:UseWeapon(player, "Crowbar", entity.Model.HumanoidRootPart)).toBe(true)
			expect(combat:GetHealth(entity)).toBe(30)
			_, reason = combat:UseWeapon(player, "Crowbar", entity.Model)
			expect(reason).toBe("Cooldown")
			_, reason = combat:UseWeapon(player, "Fists", other.Character)
			expect(reason).toBe("FriendlyFire")
			_, reason = combat:UseWeapon(player, "Laser")
			expect(reason).toBe("UnknownWeapon")
			env.runtime:placeCharacter(player, Vector3.new(30, 0, 0))
			env.advance(2)
			_, reason = combat:UseWeapon(player, "Crowbar", entity.Model)
			expect(reason).toBe("OutOfRange")
			env.runtime:placeCharacter(player, Vector3.new(5, 0, 0))
			expect(combat:UseWeapon(player, "Crowbar", entity.Model)).toBe(true)
			env.advance(2)
			expect(combat:UseWeapon(player, "Crowbar", entity.Model)).toBe(true)
			expect(env.count("Combat.EntityKilled")).toBe(1)
			expect(entity.Alive).toBe(false)
		end)

		it("stuns entities with a flashbang and consumes it; the stun wears off", function()
			local env = setup()
			env.record("AI.Stunned")
			local player = env.runtime:addPlayer()
			env.runtime:placeCharacter(player, Vector3.new(10, 0, 0))
			env.get("Inventory"):Give(player, "Flashbang", 2)
			local entity = env.get("Entities"):Spawn("Stalker", CFrame.new(0, 0, 0))
			expect(env.get("Combat"):UseWeapon(player, "Flashbang", entity.Model)).toBe(true)
			expect(env.get("Inventory"):Count(player, "Flashbang")).toBe(1)
			expect(entity.State:GetState()).toBe("Stunned")
			expect(env.count("AI.Stunned")).toBe(1)
			local ai = env.get("AI")
			ai:Tick(2)
			expect(entity.State:GetState()).toBe("Stunned") -- does not chase while stunned
			ai:Tick(1.5)
			expect(entity.State:GetState()).toBe("Chase") -- stun over; sees the player again
		end)

		it("accepts weapon use from the client remote", function()
			local env = setup()
			local player = env.runtime:addPlayer({ Local = true })
			env.runtime:placeCharacter(player, Vector3.new(3, 0, 0))
			local entity = env.get("Entities"):Spawn("Stalker", CFrame.new(0, 0, 0))
			local client = env.client()
			expect(client:GetModule("GameplayController"):UseWeapon("Fists", entity.Model)).toBe(true)
			expect(env.get("Combat"):GetHealth(entity)).toBe(45)
		end)
	end)

	describe("Survival (Stamina, Flashlight)", function()
		local profile = {
			Modules = { Stamina = true, Flashlight = true },
			ModuleSettings = {
				Stamina = {
					AutoTick = false,
					DrainPerSecond = 50,
					RegenPerSecond = 20,
					RegenDelay = 1,
					MinToSprint = 30,
				},
				Flashlight = { AutoTick = false, DrainPerSecond = 10 },
			},
		}

		it("sprints only while moving and with stamina, then exhausts and recovers", function()
			local env = boot(profile)
			env.record("Stamina.SprintChanged")
			local player = env.runtime:addPlayer({ Local = true })
			env.runtime:placeCharacter(player, Vector3.new(0, 0, 0))
			local client = env.client()
			local stamina = env.get("Stamina")
			local humanoid = player.Character.Humanoid
			client:GetModule("GameplayController"):SetSprinting(true)
			stamina:Tick(0.5)
			expect(humanoid.WalkSpeed).toBe(16) -- not moving
			humanoid.MoveDirection = Vector3.new(1, 0, 0)
			stamina:Tick(1)
			expect(humanoid.WalkSpeed).toBe(24)
			expect(stamina:Get(player)).toBe(50)
			stamina:Tick(1)
			expect(stamina:Get(player)).toBe(0)
			expect(stamina:IsExhausted(player)).toBe(true)
			expect(humanoid.WalkSpeed).toBe(16)
			stamina:Tick(1) -- regen delay
			stamina:Tick(1)
			expect(stamina:IsSprinting(player)).toBe(false) -- still exhausted at the start of this tick
			expect(stamina:Get(player)).toBe(40)
			stamina:SetSprinting(player, false)
			stamina:Tick(1)
			expect(stamina:Get(player)).toBe(60)
			stamina:SetSprinting(player, true)
			stamina:Tick(0.1)
			expect(stamina:IsSprinting(player)).toBe(true)
			expect(stamina:Get(player)).toBe(55)
			expect(client.State:Get("Stamina.Level")).toBeTruthy()
			expect(env.count("Stamina.SprintChanged") >= 3).toBe(true)
		end)

		it("drops sprint requests with an invalid payload", function()
			local env = boot(profile)
			local player = env.runtime:addPlayer({ Local = true })
			env.runtime:placeCharacter(player, Vector3.new(0, 0, 0))
			local client = env.client()
			client:GetModule("RemoteClient"):Fire("Stamina.Sprint", "yes")
			player.Character.Humanoid.MoveDirection = Vector3.new(1, 0, 0)
			env.get("Stamina"):Tick(0.1)
			expect(env.get("Stamina"):IsSprinting(player)).toBe(false)
		end)

		it("turns the flashlight on, drains the battery, turns off when empty, recharges", function()
			local env = boot(profile)
			env.record("Flashlight.Toggled")
			local player = env.runtime:addPlayer({ Local = true })
			env.runtime:placeCharacter(player, Vector3.new(0, 0, 0))
			local client = env.client()
			local flashlight = env.get("Flashlight")
			client:GetModule("GameplayController"):SetFlashlight(true)
			expect(flashlight:IsOn(player)).toBe(true)
			local light = player.Character.HumanoidRootPart:FindFirstChild("HK_Flashlight")
			expect(light.ClassName).toBe("SpotLight")
			expect(player.Character:GetAttribute("HK_FlashlightOn")).toBe(true)
			flashlight:Tick(5)
			expect(flashlight:Get(player)).toBe(50)
			flashlight:Tick(5)
			expect(flashlight:IsOn(player)).toBe(false)
			expect(player.Character.HumanoidRootPart:FindFirstChild("HK_Flashlight")).toBeNil()
			local ok, reason = flashlight:SetOn(player, true)
			expect(ok).toBe(false)
			expect(reason).toBe("Empty")
			flashlight:Recharge(player, 30)
			expect(flashlight:SetOn(player, true)).toBe(true)
			expect(env.count("Flashlight.Toggled")).toBe(3)
			expect(client.State:Get("Flashlight.Value")).toBe(30)
		end)
	end)

	describe("Inventory", function()
		local profile = {
			Modules = { Inventory = true, Interaction = true },
			ModuleSettings = {
				Interaction = { CreatePrompts = false },
				Inventory = {
					Slots = 2,
					Items = {
						Key = {},
						Battery = { MaxStack = 2, Usable = true },
						Note = { MaxStack = 5, Usable = true, Consume = false },
					},
					StartingItems = { Battery = 1 },
				},
			},
		}

		it("gives starting items, stacks, enforces slots and replicates to the owner", function()
			local env = boot(profile)
			local player = env.runtime:addPlayer({ Local = true })
			local client = env.client()
			local inventory = env.get("Inventory")
			expect(inventory:Count(player, "Battery")).toBe(1)
			expect(inventory:Give(player, "Battery")).toBe(true) -- stack of 2: still 1 slot
			expect(inventory:Give(player, "Key")).toBe(true) -- slot 2
			local ok, reason = inventory:Give(player, "Battery")
			expect(ok).toBe(false)
			expect(reason).toBe("Full")
			_, reason = inventory:Give(player, "Sword")
			expect(reason).toBe("UnknownItem")
			expect(inventory:Remove(player, "Key")).toBe(true)
			expect(inventory:Remove(player, "Key")).toBe(false)
			expect(client.State:Get("Inventory.Items").Battery).toBe(2)
			expect(client.State:Get("Inventory.Items").Key).toBeNil()
		end)

		it("uses items through registered handlers and the client remote", function()
			local withUses = table.clone(profile)
			withUses.Modules = { Inventory = true, Interaction = true, Uses = true }
			local env = boot(withUses, {
				modules = {
					{
						Name = "Uses",
						Dependencies = { "Inventory" },
						Init = function(_, context)
							local inventory = context.GetModule("Inventory")
							inventory:RegisterUse("Battery", function(player)
								player:SetAttribute("Charged", true)
							end)
							inventory:RegisterUse("Note", function() end)
						end,
					},
				},
			})
			local player = env.runtime:addPlayer({ Local = true })
			local client = env.client()
			client:GetModule("GameplayController"):UseItem("Battery")
			expect(player:GetAttribute("Charged")).toBe(true)
			expect(env.get("Inventory"):Count(player, "Battery")).toBe(0)
			local _, reason = env.get("Inventory"):Use(player, "Battery")
			expect(reason).toBe("NoItem")
			_, reason = env.get("Inventory"):Use(player, "Key")
			expect(reason).toBe("NotUsable")
			env.get("Inventory"):Give(player, "Note")
			expect(env.get("Inventory"):Use(player, "Note")).toBe(true)
			expect(env.get("Inventory"):Count(player, "Note")).toBe(1) -- Consume = false
		end)

		it("picks up map items through Interaction and rolls spawn chances", function()
			local env = boot(profile, {
				before = {
					function(runtime)
						part(runtime, "KeyPickup", Vector3.new(0, 0, 0), { "HK_Interactable", "HK_ItemSpawn" }, {
							HK_Action = "PickupItem",
							HK_ItemId = "Key",
						})
						part(runtime, "Unlucky", Vector3.new(0, 0, 0), { "HK_Interactable", "HK_ItemSpawn" }, {
							HK_Action = "PickupItem",
							HK_ItemId = "Note",
							HK_Chance = 0,
						})
					end,
				},
			})
			local player = env.runtime:addPlayer()
			env.runtime:placeCharacter(player, Vector3.new(2, 0, 0))
			local pickup = env.runtime.workspace.KeyPickup
			expect(env.runtime.workspace:FindFirstChild("Unlucky")).toBeNil()
			expect(env.get("Interaction"):TryInteract(player, pickup)).toBe(true)
			expect(env.get("Inventory"):Has(player, "Key")).toBe(true)
			expect(pickup.Parent).toBeNil()
		end)

		it("refuses a pickup when the inventory is full", function()
			local env = boot(profile, {
				before = {
					function(runtime)
						part(runtime, "KeyPickup", Vector3.new(0, 0, 0), { "HK_Interactable", "HK_ItemSpawn" }, {
							HK_Action = "PickupItem",
							HK_ItemId = "Key",
						})
					end,
				},
			})
			local player = env.runtime:addPlayer()
			env.runtime:placeCharacter(player, Vector3.new(2, 0, 0))
			env.get("Inventory"):Give(player, "Note")
			local ok, reason = env.get("Interaction"):TryInteract(player, env.runtime.workspace.KeyPickup)
			expect(ok).toBe(false)
			expect(reason).toBe("Full")
			expect(env.runtime.workspace:FindFirstChild("KeyPickup")).toBeTruthy()
		end)
	end)

	describe("Objectives", function()
		local profile = {
			Modules = { Objectives = true, Inventory = true },
			ModuleSettings = {
				Inventory = { Items = { Key = { MaxStack = 5 } } },
				Objectives = {
					EndSessionOnComplete = true,
					List = {
						{
							Id = "Keys",
							Text = "Find 2 keys",
							Required = 2,
							Event = "Inventory.ItemAdded",
							Match = "Key",
						},
						{ Id = "Gate", Requires = { "Keys" } },
						{ Id = "Notes", Required = 3, Optional = true },
					},
				},
			},
		}

		it("progresses from events, unlocks in order, completes and ends the session", function()
			local env = boot(profile)
			env.record("Objectives.AllCompleted")
			env.record("Session.Ended")
			local session = env.get("SessionManager"):StartSession()
			expect(session).toBeTruthy()
			local player = env.runtime:addPlayer({ Local = true })
			local client = env.client()
			local objectives = env.get("Objectives")
			local _, reason = objectives:Progress("Gate")
			expect(reason).toBe("Locked")
			env.get("Inventory"):Give(player, "Key")
			expect(objectives:Get("Keys").Progress).toBe(1)
			env.get("Inventory"):Give(player, "Key")
			expect(objectives:IsCompleted("Keys")).toBe(true)
			expect(objectives:Get("Gate").Status).toBe("Active")
			expect(objectives:AreAllCompleted()).toBe(false)
			objectives:Complete("Gate", player)
			expect(objectives:AreAllCompleted()).toBe(true) -- Notes is optional
			expect(env.count("Objectives.AllCompleted")).toBe(1)
			expect(env.get("SessionManager"):GetActiveSession()).toBeNil()
			local list = client.State:Get("Objectives.List")
			expect(#list).toBe(3)
			expect(list[2].Status).toBe("Completed")
			_, reason = objectives:Progress("Gate")
			expect(reason).toBe("Completed")
			objectives:Reset()
			expect(objectives:Get("Keys").Progress).toBe(0)
			expect(objectives:Get("Gate").Status).toBe("Locked")
		end)

		it("rejects unknown requirements and duplicate ids at boot", function()
			local env = boot({
				Modules = { Objectives = true },
				ModuleSettings = { Objectives = { List = { { Id = "A", Requires = { "Nope" } } } } },
			})
			expect(env.report.Failed.Objectives).toContain("unknown objective 'Nope'")
			env = boot({
				Modules = { Objectives = true },
				ModuleSettings = { Objectives = { List = { { Id = "A" }, { Id = "A" } } } },
			})
			expect(env.report.Failed.Objectives).toContain("Duplicate objective id 'A'")
		end)
	end)

	describe("Puzzle", function()
		local profile = {
			Modules = { Puzzle = true, Inventory = true, Interaction = true, Mirrors = true },
			ModuleSettings = {
				Interaction = { CreatePrompts = false, DefaultCooldown = 0 },
				Inventory = { Items = { GateKey = {} } },
				Puzzle = {
					Puzzles = {
						Safe = { Type = "Code", Code = "4815", MaxAttempts = 2, LockoutTime = 30 },
						Organ = { Type = "Sequence", Sequence = { "C", "E", "G" } },
						Gate = { Type = "Item", Item = "GateKey", ConsumeItem = true },
						Mirror = { Type = "Mirror" },
					},
				},
			},
		}
		local mirrorModule = {
			Name = "Mirrors",
			Dependencies = { "Puzzle" },
			Init = function(_, context)
				context.GetModule("Puzzle"):RegisterType("Mirror", function(state, _player, input)
					state.Data.turns = (state.Data.turns or 0) + 1
					if input == "north" and state.Data.turns >= 2 then
						return "Solved"
					end
					return "Progress"
				end)
			end,
		}

		local function setup(before)
			local env = boot(profile, { modules = { mirrorModule }, before = before })
			local clock = 0
			env.get("Puzzle"):SetClock(function()
				return clock
			end)
			env.advance = function(dt)
				clock += dt
			end
			return env
		end

		it("checks codes on the server with attempt lockouts", function()
			local env = setup()
			env.record("Puzzle.Solved")
			local player = env.runtime:addPlayer({ Local = true })
			local client = env.client()
			local results = {}
			client.Events:Subscribe("Puzzle.Result", function(id, result)
				table.insert(results, id .. ":" .. result)
			end)
			local controller = client:GetModule("GameplayController")
			controller:SubmitPuzzle("Safe", "1111")
			controller:SubmitPuzzle("Safe", "2222")
			local puzzle = env.get("Puzzle")
			local solved, result = puzzle:Submit(player, "Safe", "4815")
			expect(solved).toBe(false)
			expect(result).toBe("LockedOut")
			env.advance(31)
			expect(puzzle:Submit(player, "Safe", "4815")).toBe(true)
			expect(puzzle:IsSolved("Safe")).toBe(true)
			_, result = puzzle:Submit(player, "Safe", "4815")
			expect(result).toBe("AlreadySolved")
			expect(results[1]).toBe("Safe:Wrong")
			expect(results[2]).toBe("Safe:Wrong")
			expect(env.count("Puzzle.Solved")).toBe(1)
			-- The code never reaches the client.
			for _, sent in env.runtime.network.toClients do
				for index = 1, sent.args.n do
					expect(sent.args[index] == "4815").toBe(false)
				end
			end
		end)

		it("runs sequences with shared progress and restarts on a wrong step", function()
			local env = setup()
			local a = env.runtime:addPlayer()
			local b = env.runtime:addPlayer()
			local puzzle = env.get("Puzzle")
			expect(select(2, puzzle:Submit(a, "Organ", "C"))).toBe("Progress")
			expect(select(2, puzzle:Submit(b, "Organ", "E"))).toBe("Progress")
			expect(select(2, puzzle:Submit(a, "Organ", "C"))).toBe("Wrong")
			expect(puzzle:GetProgress("Organ")).toBe(1) -- the wrong step was the first step
			puzzle:Submit(b, "Organ", "E")
			expect(puzzle:Submit(a, "Organ", "G")).toBe(true)
		end)

		it("solves item puzzles and buttons through Interaction, and custom types", function()
			local env = setup({
				function(runtime)
					part(runtime, "GateLock", Vector3.new(0, 0, 0), { "HK_Interactable", "HK_Puzzle" }, {
						HK_Action = "PuzzleItem",
						HK_PuzzleId = "Gate",
					})
					part(runtime, "KeyC", Vector3.new(0, 0, 0), { "HK_Interactable", "HK_Puzzle" }, {
						HK_Action = "PuzzleStep",
						HK_PuzzleId = "Organ",
						HK_Step = "C",
					})
				end,
			})
			local player = env.runtime:addPlayer()
			env.runtime:placeCharacter(player, Vector3.new(1, 0, 0))
			local interaction = env.get("Interaction")
			local puzzle = env.get("Puzzle")
			interaction:TryInteract(player, env.runtime.workspace.GateLock)
			expect(puzzle:IsSolved("Gate")).toBe(false)
			env.get("Inventory"):Give(player, "GateKey")
			interaction:TryInteract(player, env.runtime.workspace.GateLock)
			expect(puzzle:IsSolved("Gate")).toBe(true)
			expect(env.get("Inventory"):Has(player, "GateKey")).toBe(false)
			interaction:TryInteract(player, env.runtime.workspace.KeyC)
			expect(puzzle:GetProgress("Organ")).toBe(1)
			expect(select(2, puzzle:Submit(player, "Mirror", "north"))).toBe("Progress")
			expect(puzzle:Submit(player, "Mirror", "north")).toBe(true)
			puzzle:Reset("Mirror")
			expect(puzzle:IsSolved("Mirror")).toBe(false)
		end)

		it("fails at start when a puzzle uses an unregistered type", function()
			local env = boot({
				Modules = { Puzzle = true },
				ModuleSettings = { Puzzle = { Puzzles = { X = { Type = "Ghost" } } } },
			})
			expect(env.report.Failed.Puzzle).toContain("unknown type 'Ghost'")
		end)
	end)

	describe("Stealth", function()
		local profile = {
			Modules = { Stealth = true, Entities = true, AI = true, Interaction = true },
			ModuleSettings = {
				AI = noTick,
				Interaction = { CreatePrompts = false, DefaultCooldown = 0 },
				Entities = stalkerTypes,
				Stealth = { RevealDistance = 10 },
			},
		}
		local function spots(runtime)
			monsters(runtime)
			part(runtime, "Locker", Vector3.new(20, 0, 0), { "HK_HidingSpot", "HK_Interactable" }, {
				HK_Action = "Hide",
			})
		end

		it("hides players from AI, limits capacity, unhides when they move away", function()
			local env = boot(profile, { before = { spots } })
			local stealth = env.get("Stealth")
			local ai = env.get("AI")
			local player = env.runtime:addPlayer({ Local = true })
			local client = env.client()
			env.runtime:placeCharacter(player, Vector3.new(19, 0, 0))
			local other = env.runtime:addPlayer()
			env.runtime:placeCharacter(other, Vector3.new(21, 0, 0))
			local entity = env.get("Entities"):Spawn("Stalker", CFrame.new(-25, 0, 0))
			local locker = env.runtime.workspace.Locker
			expect(env.get("Interaction"):TryInteract(player, locker)).toBe(true)
			expect(stealth:IsHidden(player)).toBe(true)
			expect(player.Character:GetAttribute("HK_Hidden")).toBe(true)
			expect(client.State:Get("Stealth.Hidden")).toBe(true)
			local ok, reason = stealth:Hide(other, locker)
			expect(ok).toBe(false)
			expect(reason).toBe("Full")
			expect(ai:FindTarget(entity, 100, false)).toBe(other) -- hidden player is skipped
			env.runtime:placeCharacter(other, Vector3.new(500, 0, 0))
			expect(ai:FindTarget(entity, 100, false)).toBeNil()
			env.runtime:placeCharacter(player, Vector3.new(40, 0, 0))
			stealth:Check()
			expect(stealth:IsHidden(player)).toBe(false)
			expect(client.State:Get("Stealth.Hidden")).toBe(false)
		end)

		it("cannot hide while a monster is chasing close by; interacting again leaves", function()
			local env = boot(profile, { before = { spots } })
			local stealth = env.get("Stealth")
			local player = env.runtime:addPlayer()
			env.runtime:placeCharacter(player, Vector3.new(19, 0, 0))
			local entity = env.get("Entities"):Spawn("Stalker", CFrame.new(12, 0, 0))
			env.get("AI"):Tick(0.2)
			expect(entity.State:GetState()).toBe("Chase")
			local ok, reason = stealth:Hide(player, env.runtime.workspace.Locker)
			expect(ok).toBe(false)
			expect(reason).toBe("Seen")
			env.get("Entities"):Despawn(entity)
			local interaction = env.get("Interaction")
			interaction:TryInteract(player, env.runtime.workspace.Locker)
			expect(stealth:IsHidden(player)).toBe(true)
			interaction:TryInteract(player, env.runtime.workspace.Locker)
			expect(stealth:IsHidden(player)).toBe(false)
		end)

		it("alerts entities within a noise radius", function()
			local env = boot(profile, { before = { spots } })
			env.record("AI.Alerted")
			local near = env.get("Entities"):Spawn("Stalker", CFrame.new(0, 0, 0))
			local alerted = env.get("Stealth"):MakeNoise(Vector3.new(10, 0, 0), 15, "Glass")
			expect(alerted).toBe(1)
			expect(near.State:GetState()).toBe("Search")
			expect(env.get("AI"):GetBrain(near).Data.LastKnown.X).toBe(10)
			expect(env.get("Stealth"):MakeNoise(Vector3.new(100, 0, 0), 15)).toBe(0)
		end)
	end)

	describe("Progression", function()
		local base = {
			XPBase = 100,
			XPGrowth = 2,
			MaxLevel = 4,
			Unlocks = { { Level = 2, Id = "Lantern" }, { Level = 3, Id = "Crowbar" } },
			AutoSaveInterval = 0,
		}
		local function profileWith(extra)
			local settings = table.clone(base)
			for key, value in extra or {} do
				settings[key] = value
			end
			return { Modules = { Progression = true }, ModuleSettings = { Progression = settings } }
		end

		it("levels up with an XP curve, grants unlocks and caps at MaxLevel", function()
			local env = boot(profileWith())
			env.record("Progression.LevelUp")
			local player = env.runtime:addPlayer({ Local = true })
			local client = env.client()
			local progression = env.get("Progression")
			expect(progression:IsLoaded(player)).toBe(true)
			expect(progression:XPToNext(1)).toBe(100)
			expect(progression:XPToNext(2)).toBe(200)
			local ok, gained = progression:AddXP(player, 350, "Escaped")
			expect(ok).toBe(true)
			expect(gained).toBe(2)
			expect(progression:GetLevel(player)).toBe(3)
			expect(progression:GetXP(player)).toBe(50)
			expect(progression:HasUnlock(player, "Lantern")).toBe(true)
			expect(progression:HasUnlock(player, "Crowbar")).toBe(true)
			progression:AddXP(player, 100000)
			expect(progression:GetLevel(player)).toBe(4)
			expect(progression:GetXP(player)).toBe(0)
			expect(env.count("Progression.LevelUp")).toBe(3)
			expect(progression:IncrementStat(player, "Escapes")).toBe(1)
			local data = client.State:Get("Progression.Data")
			expect(data.Level).toBe(4)
			expect(data.XPToNext).toBe(0)
			expect(#data.Unlocks).toBe(2)
		end)

		it("saves to a DataStore with a session lock and reloads on the next join", function()
			local stores = {}
			local settings = profileWith({ Storage = "DataStore", RetryDelay = 0 })
			local env = boot(settings, { runtime = { DataStores = stores, JobId = "server-A" } })
			local player = env.runtime:addPlayer({ UserId = 77 })
			local progression = env.get("Progression")
			progression:AddXP(player, 150)
			progression:Unlock(player, "Secret")
			local record = stores.HorrorKitProgression.Player_77
			expect(record.Lock.JobId).toBe("server-A")

			-- A second server cannot load the player while server A holds the lock.
			local envB = boot(settings, { runtime = { DataStores = stores, JobId = "server-B" } })
			envB.record("Progression.LoadFailed")
			local copy = envB.runtime:addPlayer({ UserId = 77 })
			expect(envB.get("Progression"):IsLoaded(copy)).toBe(false)
			expect(envB.count("Progression.LoadFailed")).toBe(1)
			local _, reason = envB.get("Progression"):AddXP(copy, 10)
			expect(reason).toBe("NotLoaded")
			envB.runtime:removePlayer(copy)
			expect(stores.HorrorKitProgression.Player_77.Lock.JobId).toBe("server-A") -- untouched

			env.runtime:removePlayer(player) -- saves and releases the lock
			record = stores.HorrorKitProgression.Player_77
			expect(record.Lock).toBeNil()
			expect(record.Data.Level).toBe(2)
			expect(record.Data.XP).toBe(50)

			local envC = boot(settings, { runtime = { DataStores = stores, JobId = "server-C" } })
			local again = envC.runtime:addPlayer({ UserId = 77 })
			local progressionC = envC.get("Progression")
			expect(progressionC:GetLevel(again)).toBe(2)
			expect(progressionC:HasUnlock(again, "Secret")).toBe(true)
			expect(progressionC:HasUnlock(again, "Lantern")).toBe(true)
		end)

		it("retries failed DataStore calls and saves everyone on shutdown", function()
			local stores = {}
			local settings = profileWith({ Storage = "DataStore", RetryDelay = 0 })
			local env = boot(settings, { runtime = { DataStores = stores } })
			env.runtime.dataStoreFailures = 2
			local player = env.runtime:addPlayer({ UserId = 5 })
			expect(env.get("Progression"):IsLoaded(player)).toBe(true)
			env.get("Progression"):AddXP(player, 40)
			env.kernel:Stop()
			local record = stores.HorrorKitProgression.Player_5
			expect(record.Data.XP).toBe(40)
			expect(record.Lock).toBeNil()
		end)

		it("takes over a stale lock and migrates old data", function()
			local stores = {
				HorrorKitProgression = {
					Player_9 = { Data = { XP = 20 }, Lock = { JobId = "dead-server", Time = os.time() - 10000 } },
				},
			}
			local env =
				boot(profileWith({ Storage = "DataStore", RetryDelay = 0 }), { runtime = { DataStores = stores } })
			local player = env.runtime:addPlayer({ UserId = 9 })
			local data = env.get("Progression"):GetData(player)
			expect(data.Version).toBe(1)
			expect(data.Level).toBe(1)
			expect(data.XP).toBe(20)
		end)
	end)
end
