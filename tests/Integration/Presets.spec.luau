-- Phase 7 tests: the five GameProfile presets in server/Profiles/Presets.
-- Each preset is booted unchanged (only the background tick loops are turned
-- off so the tests can drive time) and played through its core loop.
local roblox = require("@lune/roblox")
local Vector3 = roblox.Vector3
local CFrame = roblox.CFrame

local PRESETS = {
	"EscapeHorror",
	"PsychologicalHorror",
	"SurvivalHorror",
	"CoopInvestigation",
	"AsymmetricHorror",
}

-- Modules with an AutoTick setting (loops driven by Tick(dt) in tests).
local TICKING = {
	"Fear",
	"Sanity",
	"Stamina",
	"Flashlight",
	"AI",
	"EventDirector",
	"DynamicEvents",
	"Cutscene",
	"Rounds",
	"Coop",
	"Hallucination",
	"Anticipation",
	"Traces",
	"Suspense",
	"Narrative",
}

local function deepCopy(value)
	if type(value) ~= "table" then
		return value
	end
	local copy = {}
	for key, inner in value do
		copy[key] = deepCopy(inner)
	end
	return copy
end

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	-- Adds a template Model (with root and Humanoid) to ServerStorage[folderName].
	local function template(runtime, folderName, name)
		local folder = runtime.services.ServerStorage:FindFirstChild(folderName)
		if not folder then
			folder = runtime.Instance.new("Folder")
			folder.Name = folderName
			folder.Parent = runtime.services.ServerStorage
		end
		local model = runtime.Instance.new("Model")
		model.Name = name
		local root = runtime.Instance.new("Part")
		root.Name = "HumanoidRootPart"
		root.Parent = model
		runtime.Instance.new("Humanoid").Parent = model
		model.Parent = folder
	end

	local function boot(presetName, setup)
		local runtime = t.newRuntime()
		if setup then
			setup(runtime)
		end
		local preset = runtime:require("ServerScriptService.HorrorKitServer.Profiles.Presets." .. presetName)
		local profile = deepCopy(preset)
		for _, name in TICKING do
			if profile.Modules[name] then
				profile.ModuleSettings[name] = profile.ModuleSettings[name] or {}
				profile.ModuleSettings[name].AutoTick = false
			end
		end
		local Logger = runtime:require("ReplicatedStorage.HorrorKit.Core.Logger")
		local logger = Logger.new({ Level = "Debug", UseDefaultSink = false })
		local logs = {}
		logger:AddSink(function(record)
			table.insert(logs, record)
		end)
		local ServerBoot = runtime:require("ServerScriptService.HorrorKitServer.Core.ServerBoot")
		local result = ServerBoot.Run({
			Profile = profile,
			ModulesContainer = runtime:find("ServerScriptService.HorrorKitServer.Modules"),
			Logger = logger,
		})
		local env = {
			runtime = runtime,
			kernel = result.Kernel,
			report = result.Report,
			preset = preset,
			events = {},
			logs = logs,
		}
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
		return env
	end

	describe("Presets", function()
		it("each preset boots unchanged with every listed module running", function()
			for _, name in PRESETS do
				local env = boot(name)
				expect(env.report.Success).toBe(true)
				expect(next(env.report.Failed)).toBeNil()
				expect(next(env.report.Skipped)).toBeNil()
				expect(#env.report.UnknownProfileModules).toBe(0)
				for moduleName, enabled in env.preset.Modules do
					if enabled then
						expect(env.kernel:GetModuleState(moduleName)).toBe("Started")
					end
				end
				expect(env.preset.FrameworkVersion).toBe("^1.0.0")
				-- The only warnings come from map assets the test place does not have.
				for _, record in env.logs do
					expect(record.Level).never_toBe("Error")
					if record.Level == "Warn" then
						local missingAsset = string.find(record.Message, "not found in ServerStorage", 1, true)
							or string.find(record.Message, "not found in ReplicatedStorage", 1, true)
							or string.find(record.Message, "template 'MonsterRig' is missing", 1, true)
						expect(missingAsset ~= nil).toBe(true)
					end
				end
				env.kernel:Stop()
			end
		end)

		it("every opt-in module (48) enabled at once boots without conflicts", function()
			local runtime = t.newRuntime()
			local all = {}
			for _, folder in runtime:find("ServerScriptService.HorrorKitServer.Modules"):GetChildren() do
				for _, child in folder:GetChildren() do
					if child.ClassName == "ModuleScript" then
						all[child.Name] = true
					end
				end
			end
			local count = 0
			for _ in all do
				count += 1
			end
			expect(count).toBe(48)
			local settings = {
				SessionManager = { AutoStart = "Manual" },
				PlayerSync = { Keys = { Ready = { Type = "boolean", ClientWritable = true, Default = false } } },
				Procedural = { StartRoom = "Start", Rooms = { Start = { Exits = { "N" } } }, GenerateOnStart = false },
				Evidence = { Types = { "A", "B" }, Kinds = { K = { "A" }, L = { "B" } } },
			}
			for _, name in TICKING do
				settings[name] = settings[name] or {}
				settings[name].AutoTick = false
			end
			local Logger = runtime:require("ReplicatedStorage.HorrorKit.Core.Logger")
			local logs = {}
			local logger = Logger.new({ Level = "Debug", UseDefaultSink = false })
			logger:AddSink(function(record)
				table.insert(logs, record)
			end)
			local ServerBoot = runtime:require("ServerScriptService.HorrorKitServer.Core.ServerBoot")
			local result = ServerBoot.Run({
				Profile = {
					Name = "Everything",
					Version = "1.0.0",
					GameMode = "Cooperative",
					Modules = all,
					ModuleSettings = settings,
				},
				ModulesContainer = runtime:find("ServerScriptService.HorrorKitServer.Modules"),
				Logger = logger,
			})
			expect(result.Report.Success).toBe(true)
			expect(next(result.Report.Failed)).toBeNil()
			expect(next(result.Report.Skipped)).toBeNil()
			for name in all do
				expect(result.Kernel:GetModuleState(name)).toBe("Started")
			end
			for _, record in logs do
				expect(record.Level).never_toBe("Error")
			end
			-- A player can join and leave with every module tracking them.
			local player = runtime:addPlayer()
			runtime:placeCharacter(player, Vector3.new(0, 0, 0))
			runtime:removePlayer(player)
			result.Kernel:Stop()
			expect(result.Kernel:GetState()).toBe("Stopped")
		end)

		it("presets differ only in configuration: distinct modules and game modes", function()
			local seen = {}
			local modes = {}
			for _, name in PRESETS do
				local env = boot(name)
				local list = {}
				for moduleName, enabled in env.preset.Modules do
					if enabled then
						table.insert(list, moduleName)
					end
				end
				table.sort(list)
				local key = table.concat(list, ",")
				expect(seen[key]).toBeNil() -- no two presets use the same module set
				seen[key] = true
				modes[env.preset.GameMode] = true
				env.kernel:Stop()
			end
			expect(modes.SinglePlayer).toBe(true)
			expect(modes.Cooperative).toBe(true)
			expect(modes.RoundBased).toBe(true)
			expect(modes.Asymmetric).toBe(true)
		end)

		it("Escape: fuses, safe and gate complete the objectives and end the session", function()
			local env = boot("EscapeHorror", function(runtime)
				template(runtime, "HorrorKitEntities", "StalkerModel")
			end)
			env.record("Objectives.AllCompleted")
			env.record("Session.Ended")
			local player = env.runtime:addPlayer()
			env.runtime:placeCharacter(player, Vector3.new(0, 0, 0))
			expect(env.get("SessionManager"):GetActiveSession()).toBeTruthy() -- OnMinPlayers

			-- The Stalker's attack goes through Combat.
			local stalker = env.get("Entities"):Spawn("Stalker", CFrame.new(3, 0, 0))
			env.kernel.Events:Publish("AI.Attack", stalker, player)
			expect(player.Character.Humanoid.Health).toBe(65)

			local inventory = env.get("Inventory")
			local puzzle = env.get("Puzzle")
			for _ = 1, 3 do
				expect(inventory:Give(player, "Fuse")).toBe(true)
			end
			expect(env.get("Objectives"):IsCompleted("FindFuses")).toBe(true)
			expect(select(2, puzzle:Submit(player, "Safe", "1234"))).toBe("Wrong")
			expect(puzzle:Submit(player, "Safe", "0451")).toBe(true)
			expect(select(2, puzzle:Submit(player, "ExitGate", ""))).toBe("NoItem")
			inventory:Give(player, "GateKey")
			expect(puzzle:Submit(player, "ExitGate", "")).toBe(true)
			expect(inventory:Has(player, "GateKey")).toBe(false) -- consumed
			expect(env.count("Objectives.AllCompleted")).toBe(1)
			expect(env.get("SessionManager"):GetActiveSession()).toBeNil()
			expect(env.count("Session.Ended")).toBe(1)
			env.kernel:Stop()
		end)

		it("Psychological: dialogue drives objectives, whispers drain sanity, no combat", function()
			local env = boot("PsychologicalHorror")
			local player = env.runtime:addPlayer()
			env.runtime:placeCharacter(player, Vector3.new(0, 0, 0))
			expect(env.get("Combat")).toBeNil()

			local dialogue = env.get("Dialogue")
			expect(dialogue:Begin(player, "Mother")).toBe(true)
			expect(dialogue:Choose(player, 2)).toBe(true) -- "Which door?"
			expect(dialogue:GetFlag(player, "KnowsDoor")).toBe(true)
			local objectives = env.get("Objectives")
			expect(objectives:IsCompleted("TalkToMother")).toBe(true)
			expect(objectives:Get("OpenDoor").Status).toBe("Locked")
			for _ = 1, 5 do
				env.get("Inventory"):Give(player, "Note")
			end
			expect(objectives:Get("OpenDoor").Status).toBe("Active")

			expect(env.get("DynamicEvents"):Run("Whisper", { Player = player })).toBe(true)
			expect(env.get("Sanity"):Get(player)).toBe(94)

			-- Side quest through the same dialogue.
			local quest = env.get("Quest")
			dialogue:Begin(player, "Mother")
			expect(dialogue:Choose(player, 3)).toBe(true) -- "Where is the old photo?"
			expect(quest:GetStatus(player, "Photo")).toBe("Active")
			env.get("Inventory"):Give(player, "Photo")
			dialogue:Begin(player, "Mother")
			expect(dialogue:Choose(player, 4)).toBe(true) -- "I found the photo."
			expect(quest:GetStatus(player, "Photo")).toBe("Completed")

			-- Low sanity: the player alone hallucinates.
			env.get("Sanity"):Set(player, 30)
			expect(env.get("Hallucination"):Trigger(player, "Grey")).toBe(true)
			expect(env.get("Entities"):GetAll()).toEqual({})
			env.kernel:Stop()
		end)

		it("Survival: scarce weapons kill creatures, ammo is consumed, kills count", function()
			local env = boot("SurvivalHorror", function(runtime)
				template(runtime, "HorrorKitEntities", "CrawlerModel")
			end)
			local player = env.runtime:addPlayer()
			env.runtime:placeCharacter(player, Vector3.new(0, 0, 0))
			local combat = env.get("Combat")
			local now = 0
			combat:SetClock(function()
				return now
			end)
			local inventory = env.get("Inventory")
			expect(inventory:Count(player, "Battery")).toBe(1) -- starting item

			local crawler = env.get("Entities"):Spawn("Crawler", CFrame.new(4, 0, 0))
			local _, reason = combat:UseWeapon(player, "Pipe", crawler.Model)
			expect(reason).toBe("NoItem")
			inventory:Give(player, "Pipe")
			expect(select(2, combat:UseWeapon(player, "Pipe", crawler.Model))).toBe("NotEquipped")
			expect(env.get("Equipment"):Equip(player, "Pipe")).toBe(true)
			expect(combat:UseWeapon(player, "Pipe", crawler.Model)).toBe(true)
			expect(combat:GetHealth(crawler)).toBe(20)
			now += 1
			expect(combat:UseWeapon(player, "Pipe", crawler.Model)).toBe(true)
			expect(env.get("Objectives"):Get("Clear").Progress).toBe(1)

			local second = env.get("Entities"):Spawn("Crawler", CFrame.new(20, 0, 0))
			inventory:Give(player, "Shells", 2)
			inventory:Give(player, "Shotgun")
			env.get("Equipment"):Equip(player, "Shotgun")
			now += 2
			expect(combat:UseWeapon(player, "Shotgun", second.Model)).toBe(true)
			expect(inventory:Count(player, "Shells")).toBe(1)
			expect(env.get("Objectives"):Get("Clear").Progress).toBe(2)

			expect(env.get("Progression"):IsLoaded(player)).toBe(true)
			expect(env.get("Progression"):AddXP(player, 100)).toBe(true)
			expect(env.get("Progression"):GetLevel(player)).toBe(2)
			env.kernel:Stop()
		end)

		it("Co-op investigation: ready up, collect evidence, identify the ghost, win the round", function()
			local env = boot("CoopInvestigation")
			env.record("Round.Ended")
			local rounds = env.get("Rounds")
			local sync = env.get("PlayerSync")
			local a = env.runtime:addPlayer()
			local b = env.runtime:addPlayer()
			env.runtime:placeCharacter(a, Vector3.new(0, 0, 0))
			env.runtime:placeCharacter(b, Vector3.new(5, 0, 0))
			rounds:Tick(1)
			expect(rounds:GetState().Phase).toBe("Waiting") -- RequireReady
			sync:Set(a, "Ready", true)
			sync:Set(b, "Ready", true)
			rounds:Tick(1)
			expect(rounds:GetState().Phase).toBe("Intermission")
			rounds:Tick(10)
			expect(rounds:GetState().Phase).toBe("Playing")

			local evidence = env.get("Evidence")
			expect(evidence:GetAnswer()).toBeTruthy() -- a new case for the session
			evidence:SetAnswer("Wraith")
			expect(evidence:Collect(a, "EMF")).toBe(true)
			expect(evidence:Collect(b, "ColdSpot")).toBe(true)
			expect(evidence:Collect(a, "Voices")).toBe(true)
			expect(evidence:GetPossibleKinds()).toEqual({ "Wraith" })
			expect(evidence:Guess(b, "Wraith")).toBe(true)
			local state = rounds:GetState()
			expect(state.Phase).toBe("Results")
			expect(state.Winner).toBe("Survivors")
			expect(env.count("Round.Ended")).toBe(1)
			env.kernel:Stop()
		end)

		it("Co-op investigation: the ghost downs players, a teammate revives", function()
			local env = boot("CoopInvestigation", function(runtime)
				template(runtime, "HorrorKitEntities", "GhostModel")
			end)
			local a = env.runtime:addPlayer()
			local b = env.runtime:addPlayer()
			env.runtime:placeCharacter(a, Vector3.new(0, 0, 0))
			env.runtime:placeCharacter(b, Vector3.new(3, 0, 0))
			local ghost = env.get("Entities"):Spawn("Ghost", CFrame.new(2, 0, 0))
			env.get("Combat"):SetClock(function()
				return 0
			end)
			env.kernel.Events:Publish("AI.Attack", ghost, a)
			expect(a.Character.Humanoid.Health).toBe(50)
			env.get("Combat"):SetClock(function()
				return 5
			end)
			env.kernel.Events:Publish("AI.Attack", ghost, a)
			local coop = env.get("Coop")
			expect(coop:IsDowned(a)).toBe(true)
			expect(coop:StartRevive(b, a)).toBe(true)
			coop:Tick(4)
			expect(coop:IsDowned(a)).toBe(false)
			env.kernel:Stop()
		end)

		it("Asymmetric: one player becomes the monster, survivors repair generators and win", function()
			local env = boot("AsymmetricHorror", function(runtime)
				template(runtime, "HorrorKitCharacters", "MonsterRig")
			end)
			env.record("Round.Ended")
			local roles = env.get("Roles")
			roles:SetRandom(function()
				return 1
			end)
			for index = 1, 3 do
				local player = env.runtime:addPlayer()
				env.runtime:placeCharacter(player, Vector3.new(index * 3, 0, 0))
				env.get("PlayerSync"):Set(player, "Ready", true)
			end
			local rounds = env.get("Rounds")
			rounds:Tick(1)
			rounds:Tick(15)
			expect(rounds:GetState().Phase).toBe("Playing")
			local monster = roles:GetPlayers("Monster")[1]
			expect(monster).toBeTruthy()
			expect(#roles:GetPlayers("Survivor")).toBe(2)
			expect(monster.Character:GetAttribute("HK_PlayableRole")).toBe("Monster")
			expect(monster.Character.Humanoid.WalkSpeed).toBe(19)

			local survivor = roles:GetPlayers("Survivor")[1]
			local now = 0
			env.get("Asymmetric"):SetClock(function()
				return now
			end)
			env.get("Combat"):SetClock(function()
				return now
			end)
			env.runtime:placeCharacter(survivor, monster.Character.HumanoidRootPart.Position + Vector3.new(3, 0, 0))
			local attacked, why = env.get("Asymmetric"):Attack(monster, survivor.Character)
			expect(why).toBeNil()
			expect(attacked).toBe(true)
			expect(survivor.Character.Humanoid.Health).toBe(50)
			now += 2
			expect(env.get("Asymmetric"):Attack(monster, survivor.Character)).toBe(true)
			expect(env.get("Coop"):IsDowned(survivor)).toBe(true) -- downed, not dead
			expect(rounds:GetState().Phase).toBe("Playing") -- one survivor still up

			local puzzle = env.get("Puzzle")
			local solver = roles:GetPlayers("Survivor")[2]
			local sequences = {
				Gen1 = { "Red", "Blue", "Green" },
				Gen2 = { "Blue", "Blue", "Red", "Green" },
				Gen3 = { "Green", "Red", "Green", "Blue", "Red" },
			}
			for _, id in { "Gen1", "Gen2", "Gen3" } do
				for _, step in sequences[id] do
					puzzle:Submit(solver, id, step)
				end
				expect(puzzle:IsSolved(id)).toBe(true)
			end
			local state = rounds:GetState()
			expect(state.Phase).toBe("Results")
			expect(state.Winner).toBe("Survivors")
			expect(env.count("Round.Ended")).toBe(1)
			env.kernel:Stop()
		end)
	end)
end
