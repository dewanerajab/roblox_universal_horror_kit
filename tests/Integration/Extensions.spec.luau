-- v1.1 tests: Checkpoint, Equipment, Quest, Hallucination and the
-- HallucinationController.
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

	local function template(runtime, parent, folderName, name, className)
		local folder = parent:FindFirstChild(folderName)
		if not folder then
			folder = runtime.Instance.new("Folder")
			folder.Name = folderName
			folder.Parent = parent
		end
		local model = runtime.Instance.new(className or "Model")
		model.Name = name
		local root = runtime.Instance.new("Part")
		root.Name = "HumanoidRootPart"
		root.Parent = model
		model.Parent = folder
		return model
	end

	describe("Checkpoint", function()
		local function world(runtime)
			part(runtime, "Start", Vector3.new(0, 0, 0), { "HK_PlayerSpawn" })
			part(runtime, "CP1", Vector3.new(100, 0, 0), { "HK_Checkpoint" }, { HK_Id = "Hall", HK_Order = 1 })
			part(runtime, "CP2", Vector3.new(200, 0, 0), { "HK_Checkpoint", "HK_Interactable" }, {
				HK_Id = "Roof",
				HK_Order = 2,
				HK_Action = "Checkpoint",
			})
		end
		local profile = {
			Modules = { Checkpoint = true, Spawn = true, Interaction = true },
			ModuleSettings = { Spawn = { HeightOffset = 0 }, Checkpoint = { HeightOffset = 0 } },
		}

		it("saves by touch or interaction, respawns there and only moves forward", function()
			local env = boot(profile, { before = { world } })
			env.record("Checkpoint.Reached")
			local player = env.runtime:addPlayer()
			player:LoadCharacterAsync()
			expect(player.Character:GetPivot().Position.X).toBe(0) -- normal spawn
			local checkpoint = env.get("Checkpoint")
			env.runtime.workspace.CP1.Touched:Fire(player.Character.HumanoidRootPart)
			expect(checkpoint:Get(player)).toBe("Hall")
			player:LoadCharacterAsync()
			expect(player.Character:GetPivot().Position.X).toBe(100)

			env.runtime:placeCharacter(player, Vector3.new(200, 0, 0))
			expect(env.get("Interaction"):TryInteract(player, env.runtime.workspace.CP2)).toBe(true)
			expect(checkpoint:Get(player)).toBe("Roof")
			local ok, reason = checkpoint:Set(player, "Hall")
			expect(ok).toBe(false)
			expect(reason).toBe("Behind")
			expect(select(2, checkpoint:Set(player, "Nowhere"))).toBe("UnknownCheckpoint")
			expect(env.count("Checkpoint.Reached")).toBe(2)

			local other = env.runtime:addPlayer()
			other:LoadCharacterAsync()
			expect(other.Character:GetPivot().Position.X).toBe(0) -- per player by default

			local session = env.get("SessionManager")
			session:StartSession()
			session:EndSession("Done")
			expect(checkpoint:Get(player)).toBeNil()
		end)

		it("shares one checkpoint in Shared mode and works without Spawn", function()
			local env = boot({
				Modules = { Checkpoint = true },
				ModuleSettings = { Checkpoint = { Mode = "Shared", HeightOffset = 0, ResetOnSessionEnd = false } },
			}, { before = { world } })
			local a = env.runtime:addPlayer({ Local = true })
			local b = env.runtime:addPlayer()
			local client = env.client()
			a:LoadCharacterAsync()
			env.runtime.workspace.CP1.Touched:Fire(a.Character.HumanoidRootPart)
			expect(env.get("Checkpoint"):Get(b)).toBe("Hall")
			b:LoadCharacterAsync()
			expect(b.Character:GetPivot().Position.X).toBe(100)
			expect(client).toBeTruthy()
			local sent = nil
			for _, message in env.runtime.network.toClients do
				if message.remote == "Checkpoint.Update" then
					sent = message
				end
			end
			expect(sent).toBeTruthy()
		end)
	end)

	describe("Equipment", function()
		local function tools(runtime)
			template(runtime, runtime.services.ServerStorage, "HorrorKitTools", "PipeTool", "Tool")
			template(runtime, runtime.services.ServerStorage, "HorrorKitEntities", "Crawler")
			runtime.services.ServerStorage.HorrorKitEntities.Crawler:FindFirstChild("HumanoidRootPart")
			runtime.Instance.new("Humanoid").Parent = runtime.services.ServerStorage.HorrorKitEntities.Crawler
		end
		local profile = {
			Modules = { Equipment = true, Inventory = true, Combat = true, Entities = true },
			ModuleSettings = {
				Inventory = {
					Items = {
						Pipe = { Name = "Pipe", MaxStack = 1 },
						Axe = { Name = "Axe", MaxStack = 1 },
						Lantern = { Name = "Lantern", MaxStack = 1 },
					},
				},
				Combat = { Weapons = { Pipe = { Damage = 10, Range = 10, Item = "Pipe" } } },
				Entities = { Types = { Crawler = { Template = "Crawler", Health = 50 } } },
				Equipment = {
					Slots = { "Hand", "Back" },
					Items = {
						Pipe = { Slot = "Hand", Tool = "PipeTool", Weapons = { "Pipe" } },
						Axe = { Slot = "Hand" },
						Lantern = { Slot = "Back", Attributes = { CarriesLantern = true } },
					},
				},
			},
		}

		it("equips owned items into slots, shows them and re-applies after respawn", function()
			local env = boot(profile, { before = { tools } })
			env.record("Equipment.Unequipped")
			local player = env.runtime:addPlayer({ Local = true })
			env.runtime:placeCharacter(player, Vector3.new(0, 0, 0))
			local equipment = env.get("Equipment")
			local inventory = env.get("Inventory")
			expect(select(2, equipment:Equip(player, "Pipe"))).toBe("NoItem")
			expect(select(2, equipment:Equip(player, "Rock"))).toBe("UnknownItem")
			inventory:Give(player, "Pipe")
			inventory:Give(player, "Axe")
			inventory:Give(player, "Lantern")
			expect(equipment:Equip(player, "Pipe")).toBe(true)
			expect(player.Character:GetAttribute("HK_Equipped_Hand")).toBe("Pipe")
			expect(player.Character:FindFirstChild("PipeTool")).toBeTruthy()
			expect(equipment:Equip(player, "Lantern")).toBe(true)
			expect(player.Character:GetAttribute("CarriesLantern")).toBe(true)

			expect(equipment:Equip(player, "Axe")).toBe(true) -- replaces the pipe
			expect(player.Character:FindFirstChild("PipeTool")).toBeNil()
			expect(equipment:GetItemIn(player, "Hand")).toBe("Axe")
			expect(env.events[1].args[4]).toBe("Replaced")

			local client = env.client()
			client:GetModule("RemoteClient"):Fire("Equipment.Equip", "Pipe")
			expect(equipment:IsEquipped(player, "Pipe")).toBe(true)
			player:LoadCharacterAsync()
			expect(player.Character:FindFirstChild("PipeTool")).toBeTruthy()
			expect(player.Character:GetAttribute("HK_Equipped_Back")).toBe("Lantern")

			inventory:Remove(player, "Lantern")
			expect(equipment:GetItemIn(player, "Back")).toBeNil()
			expect(player.Character:GetAttribute("CarriesLantern")).toBeNil()
			expect(equipment:GetEquipped(player)).toEqual({ Hand = "Pipe" })
			client:GetModule("RemoteClient"):Fire("Equipment.Unequip", "Hand")
			expect(equipment:GetEquipped(player)).toEqual({})
		end)

		it("makes listed weapons work only while equipped", function()
			local env = boot(profile, { before = { tools } })
			local player = env.runtime:addPlayer()
			env.runtime:placeCharacter(player, Vector3.new(0, 0, 0))
			env.get("Inventory"):Give(player, "Pipe")
			local crawler = env.get("Entities"):Spawn("Crawler", CFrame.new(3, 0, 0))
			local combat = env.get("Combat")
			local _, reason = combat:UseWeapon(player, "Pipe", crawler.Model)
			expect(reason).toBe("NotEquipped")
			env.get("Equipment"):Equip(player, "Pipe")
			expect(combat:UseWeapon(player, "Pipe", crawler.Model)).toBe(true)
			expect(combat:GetHealth(crawler)).toBe(40)
		end)

		it("rejects unknown slots and items that are not in the inventory", function()
			local bad = table.clone(profile)
			bad.ModuleSettings = table.clone(profile.ModuleSettings)
			bad.ModuleSettings.Equipment = { Items = { Pipe = { Slot = "Head" } } }
			local env = boot(bad)
			expect(env.report.Failed.Equipment).toContain("unknown slot 'Head'")
			bad.ModuleSettings.Equipment = { Items = { Rock = { Slot = "Hand" } } }
			env = boot(bad)
			expect(env.report.Failed.Equipment).toContain("'Rock' is not an Inventory item")
		end)
	end)

	describe("Quest", function()
		local profile = {
			Modules = { Quest = true, Inventory = true, Progression = true, Dialogue = true },
			ModuleSettings = {
				Inventory = {
					Items = { Collar = { Name = "Collar", MaxStack = 1 }, Battery = { Name = "Battery", MaxStack = 4 } },
				},
				Progression = { Storage = "Memory" },
				Quest = {
					MaxActive = 1,
					Quests = {
						LostDog = {
							Title = "The lost dog",
							Steps = {
								{ Text = "Find the collar", Event = "Inventory.ItemAdded", Match = "Collar" },
								{ Text = "Search the cabin", Event = "Dialogue.Event", Match = "CabinSearched" },
								{ Text = "Return" },
							},
							Rewards = { Items = { Battery = 2 }, XP = 150, Event = "DogFound" },
						},
						Revenge = {
							Title = "Revenge",
							Requires = { "LostDog" },
							AutoStart = true,
							Steps = {
								{
									Text = "Ring the bell 2 times",
									Event = "Bell.Rung",
									Required = 2,
									ForEveryone = true,
								},
							},
						},
						Side = { Title = "Side", ClientAccept = true, Steps = { { Text = "Anything" } } },
					},
				},
				Dialogue = {
					Dialogues = {
						Hale = {
							Start = "ask",
							Nodes = {
								ask = {
									Text = "Have you seen my dog?",
									Choices = {
										{
											Text = "I'll look.",
											Condition = "QuestAvailable:LostDog",
											Actions = { "StartQuest:LostDog" },
										},
										{
											Text = "Here he is.",
											Condition = "QuestActive:LostDog",
											Actions = { "ProgressQuest:LostDog" },
										},
									},
								},
							},
						},
					},
				},
			},
		}

		it("runs per-player quests from dialogue and events, with rewards and unlocks", function()
			local env = boot(profile)
			env.record("Quest.Completed")
			env.record("Quest.Reward")
			local a = env.runtime:addPlayer({ Local = true })
			local b = env.runtime:addPlayer()
			local quest = env.get("Quest")
			local dialogue = env.get("Dialogue")
			expect(quest:GetStatus(a, "Revenge")).toBe("Locked")
			expect(dialogue:Begin(a, "Hale")).toBe(true)
			expect(dialogue:Choose(a, 1)).toBe(true) -- only the available choice is shown
			expect(quest:GetStatus(a, "LostDog")).toBe("Active")
			expect(quest:GetStatus(b, "LostDog")).toBe("Available") -- quests are per player

			env.get("Inventory"):Give(b, "Collar") -- someone else's pickup does not count
			expect(quest:GetStep(a, "LostDog")).toBe(1)
			env.get("Inventory"):Give(a, "Collar")
			expect(quest:GetStep(a, "LostDog")).toBe(2)
			env.kernel.Events:Publish("Dialogue.Event", "CabinSearched", a)
			expect(quest:GetStep(a, "LostDog")).toBe(3)
			expect(select(2, quest:Begin(a, "Side"))).toBe("TooMany")
			dialogue:Begin(a, "Hale")
			expect(select(2, dialogue:Choose(a, 1))).toBe("BadChoice") -- "I'll look." is hidden now
			expect(dialogue:Choose(a, 2)).toBe(true) -- "Here he is." -- "Here he is." (the first choice is now hidden)
			expect(quest:GetStatus(a, "LostDog")).toBe("Completed")
			expect(env.get("Inventory"):Count(a, "Battery")).toBe(2)
			expect(env.get("Progression"):GetLevel(a)).toBe(2)
			expect(env.count("Quest.Reward")).toBe(1)

			expect(quest:GetStatus(a, "Revenge")).toBe("Active") -- AutoStart once unlocked
			env.kernel.Events:Publish("Bell.Rung")
			env.kernel.Events:Publish("Bell.Rung")
			expect(quest:GetStatus(a, "Revenge")).toBe("Completed") -- ForEveryone step
			expect(env.count("Quest.Completed")).toBe(2)

			local client = env.client()
			client:GetModule("RemoteClient"):Fire("Quest.Accept", "LostDog") -- not ClientAccept
			client:GetModule("RemoteClient"):Fire("Quest.Accept", "Side")
			expect(quest:GetStatus(a, "Side")).toBe("Active")
			client:GetModule("RemoteClient"):Fire("Quest.Abandon", "Side")
			expect(quest:GetStatus(a, "Side")).toBe("Available")
			local list = quest:GetAll(a)
			expect(#list).toBe(3)
			expect(list[1].Id).toBe("LostDog")
			expect(list[1].Status).toBe("Completed")
		end)

		it("rejects quests that require unknown quests", function()
			local env = boot({
				Modules = { Quest = true },
				ModuleSettings = {
					Quest = { Quests = { A = { Title = "A", Requires = { "B" }, Steps = { { Text = "x" } } } } },
				},
			})
			expect(env.report.Failed.Quest).toContain("requires unknown quest 'B'")
		end)
	end)

	describe("Hallucination", function()
		local function visuals(runtime)
			template(runtime, runtime:find("ReplicatedStorage"), "HorrorKitHallucinations", "Shadow")
		end
		local profile = {
			Modules = { Hallucination = true, Sanity = true, Fear = true, Audio = true },
			ModuleSettings = {
				Sanity = noTick,
				Fear = noTick,
				Audio = { Sounds = { Steps = { SoundId = "rbxassetid://1" } } },
				Hallucination = {
					AutoTick = false,
					Seed = 7,
					Interval = 10,
					Chance = 1,
					OnDepleted = "Figure",
					Visions = {
						Figure = {
							Kind = "Figure",
							Template = "Shadow",
							MaxSanity = 40,
							Duration = 5,
							MinDistance = 10,
							MaxDistance = 20,
							Behind = true,
							FearAmount = 10,
							Weight = 0,
						},
						Steps = { Kind = "Sound", Sound = "Steps", MaxSanity = 60 },
						Grey = {
							Kind = "Screen",
							Effect = "Desaturate",
							Intensity = 0.5,
							Duration = 2,
							MaxSanity = 30,
							Weight = 0,
						},
					},
				},
			},
		}

		it("only hallucinates players whose sanity is low enough, one vision at a time", function()
			local env = boot(profile, { before = { visuals } })
			env.record("Hallucination.Shown")
			local calm = env.runtime:addPlayer()
			local shaken = env.runtime:addPlayer()
			env.runtime:placeCharacter(calm, Vector3.new(0, 0, 0))
			env.runtime:placeCharacter(shaken, Vector3.new(50, 0, 0))
			env.get("Sanity"):Set(shaken, 50)
			local hallucination = env.get("Hallucination")
			hallucination:Tick(10)
			expect(env.count("Hallucination.Shown")).toBe(1)
			expect(env.events[1].args[1]).toBe(shaken)
			expect(env.events[1].args[2]).toBe("Steps") -- the only weighted vision under 60
			local played = nil
			for _, message in env.runtime.network.toClients do
				if message.remote == "Audio.Play" then
					played = message
				end
			end
			expect(played.player).toBe(shaken)
			hallucination:Tick(10)
			expect(env.count("Hallucination.Shown")).toBe(1) -- cooldown
			expect(select(2, hallucination:Trigger(calm, "Figure"))).toBe("TooSane")
			hallucination:SetEnabled(false)
			expect(select(2, hallucination:Trigger(shaken, "Steps", true))).toBe("Disabled")
		end)

		it("shows a figure behind the player on their client only, which vanishes", function()
			local env = boot(profile, { before = { visuals } })
			local player = env.runtime:addPlayer({ Local = true })
			local other = env.runtime:addPlayer()
			env.runtime:placeCharacter(player, Vector3.new(0, 0, 0))
			env.runtime:placeCharacter(other, Vector3.new(5, 0, 0))
			local client = env.client()
			local controller = client:GetModule("HallucinationController")
			controller.AutoRun = false
			env.get("Sanity"):Set(player, 20)
			local before = env.get("Fear"):Get(player)
			expect(env.get("Hallucination"):Trigger(player, "Figure")).toBe(true)
			expect(env.get("Fear"):Get(player)).toBe(before + 10)
			local sent = nil
			for _, message in env.runtime.network.toClients do
				if message.remote == "Hallucination.Show" then
					expect(message.player).toBe(player) -- never the other player
					sent = message
				end
			end
			expect(sent).toBeTruthy()
			local position = sent.args[2].Position
			local distance = (position - Vector3.new(0, 0, 0)).Magnitude
			expect(distance >= 10 and distance <= 20).toBe(true)
			expect(position.Z > 0).toBe(true) -- behind: the character faces -Z

			local figure = env.runtime.workspace:FindFirstChild("Shadow")
			expect(figure).toBeTruthy()
			expect(client.State:Get("Hallucination.Active")).toBe(1)
			-- Turn the camera to look at it: it vanishes.
			local camera = env.runtime.workspace.CurrentCamera
			-- Roblox: CFrame.Angles(0, yaw, 0).LookVector = (-sin yaw, 0, -cos yaw).
			camera.CFrame = CFrame.Angles(0, math.atan2(-position.X, -position.Z), 0)
			controller:Tick(0.1)
			expect(env.runtime.workspace:FindFirstChild("Shadow")).toBeNil()
			expect(client.State:Get("Hallucination.Active")).toBe(0)

			expect(env.get("Hallucination"):Trigger(player, "Grey", true)).toBe(true)
			local effect = camera:FindFirstChild("HK_Hallucination")
			expect(effect.ClassName).toBe("ColorCorrectionEffect")
			expect(effect.Saturation).toBe(-0.5)
			controller:Tick(2)
			expect(camera:FindFirstChild("HK_Hallucination")).toBeNil()
		end)

		it("shows the OnDepleted vision when sanity runs out and validates visions", function()
			local env = boot(profile, { before = { visuals } })
			env.record("Hallucination.Shown")
			local player = env.runtime:addPlayer()
			env.runtime:placeCharacter(player, Vector3.new(0, 0, 0))
			env.get("Sanity"):Set(player, 0)
			expect(env.count("Hallucination.Shown")).toBe(1)
			expect(env.events[1].args[2]).toBe("Figure")

			local bad = boot({
				Modules = { Hallucination = true, Sanity = true },
				ModuleSettings = { Hallucination = { Visions = { X = { Kind = "Figure" } } } },
			})
			expect(bad.report.Failed.Hallucination).toContain("needs a Template")
		end)
	end)
end
