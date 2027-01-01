-- Narrative with the real Journal, Perception, Interaction and EventDirector, and examples/TwoStories.
local roblox = require("@lune/roblox")
local Vector3 = roblox.Vector3

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	local function entry(title)
		return { Title = title, Text = title .. " text" }
	end

	local function story()
		return {
			Theories = { Ghost = { Title = "A ghost" }, Crime = { Title = "A crime" }, Dream = { Title = "A dream" } },
			Clues = {
				Letter = { Supports = { "Ghost", "Crime" } },
				Photo = { Supports = { "Crime", "Dream" }, Contradicts = { "Ghost" } },
				Tape = { Supports = { "Ghost", "Dream" }, Conflicts = { "Letter" } },
			},
			Seed = 3,
			AutoTick = false,
		}
	end

	local function boot(settings, journal, extra)
		local runtime = t.newRuntime({})
		local env = { runtime = runtime, warnings = "", events = {} }
		local Logger = runtime:require("ReplicatedStorage.HorrorKit.Core.Logger")
		local logger = Logger.new({ UseDefaultSink = false })
		logger:AddSink(function(record)
			if record.Level == "Warn" and not string.find(record.Message, "'Knock'") then
				env.warnings ..= record.Message .. "\n"
			end
		end)
		local all = story()
		for key, value in settings or {} do
			all[key] = value
		end
		local entries = { Letter = entry("Letter"), Photo = entry("Photo"), Tape = entry("Tape"), Page = entry("Page") }
		for key, value in journal or {} do
			entries[key] = value
		end
		local modules = { Narrative = true, Journal = true, EventDirector = true }
		local moduleSettings = {
			Narrative = all,
			Journal = { Entries = entries },
			EventDirector = { AutoTick = false, Events = { Knock = {} } },
		}
		for key, value in extra or {} do
			modules[key] = true
			moduleSettings[key] = value
		end
		local result = runtime:require("ServerScriptService.HorrorKitServer.Core.ServerBoot").Run({
			Profile = { Name = "Story", Version = "1.0.0", Modules = modules, ModuleSettings = moduleSettings },
			ModulesContainer = runtime:find("ServerScriptService.HorrorKitServer.Modules"),
			Logger = logger,
		})
		env.failed = result.Report.Failed
		env.kernel = result.Kernel
		if env.failed.Narrative then
			return env
		end
		env.narrative = result.Kernel:GetModule("Narrative")
		env.journal = result.Kernel:GetModule("Journal")
		result.Kernel:GetModule("EventDirector"):RegisterEvent("Knock", function()
			table.insert(env.events, { "Knock" })
		end)
		for _, name in { "ClueFound", "Conflict", "Collected", "Concluded" } do
			result.Kernel.Events:Subscribe("Narrative." .. name, function(a, b)
				table.insert(env.events, { name, a, if typeof(b) == "string" then b else nil })
			end)
		end
		-- The newest message of this remote to the player.
		function env.latest(remote, player)
			local last
			for _, message in runtime.network.toClients do
				if message.remote == remote and (message.player == player or message.player == "all") then
					last = message.args[1]
				end
			end
			return last
		end
		return env
	end

	describe("Narrative", function()
		it("finds clues through the Journal, notes conflicts and completes collections", function()
			local env = boot({
				Collections = {
					Family = { Clues = { "Letter", "Photo", "Tape" }, Needed = 2, Entry = "Page", Event = "Knock" },
				},
			})
			expect(env.warnings).toBe("")
			local player = env.runtime:addPlayer({ Name = "Citra" })
			env.journal:Add("Letter", player)
			env.journal:Add("Tape", player)
			env.journal:Add("Photo", player)
			expect(env.events).toEqual({
				{ "ClueFound", "Letter" },
				{ "ClueFound", "Tape" },
				{ "Conflict", "Letter", "Tape" },
				{ "Collected", "Family" },
				{ "Knock" },
				{ "ClueFound", "Photo" },
			})
			expect(env.journal:Has("Page")).toBe(true)
			expect(env.narrative:GetClues()).toEqual({ "Letter", "Tape", "Photo" })
			expect(env.narrative:GetConflicts()).toEqual({ { "Letter", "Tape" } })
			expect(env.narrative:GetScores()).toEqual({
				Ghost = { For = 2, Against = 1 },
				Crime = { For = 2, Against = 0 },
				Dream = { For = 2, Against = 0 },
			})
			-- Clients learn nothing of this.
			expect(env.latest("Narrative.Update", player)).toEqual({ Open = false, Ended = false })
			env.kernel.Events:Publish("Session.Started")
			expect(env.narrative:GetClues()).toEqual({})
			expect(#env.journal:GetAll()).toBe(0)
		end)

		it("lets the team choose, and the most votes become the truth", function()
			local env = boot({ Ending = "Team" })
			local a, b, c =
				env.runtime:addPlayer({ Name = "A" }),
				env.runtime:addPlayer({ Name = "B" }),
				env.runtime:addPlayer({ Name = "C" })
			local narrative = env.narrative
			expect(select(2, narrative:Choose(a, "Ghost"))).toBe("NotOpen")
			expect(narrative:OpenChoice()).toBe(true)
			expect(select(2, narrative:OpenChoice())).toBe("AlreadyOpen")
			expect(select(2, narrative:Choose(a, "Aliens"))).toBe("UnknownTheory")
			narrative:Choose(a, "Ghost")
			narrative:Choose(a, "Dream") -- changed their mind
			narrative:Choose(b, "Dream")
			local state = env.latest("Narrative.Update", a)
			expect(state.Votes).toEqual({ Ghost = 0, Crime = 0, Dream = 2 })
			expect(state.Theories[1]).toEqual({ Id = "Crime", Title = "A crime" })
			expect(narrative:IsChoiceOpen()).toBe(true)
			narrative:Choose(c, "Crime")
			expect(narrative:IsChoiceOpen()).toBe(false)
			expect(narrative:GetResult()).toBe("Dream")
			expect(narrative:GetTruth()).toBe("Dream")
			expect(env.events).toEqual({ { "Concluded", "Dream", "Dream" } })
			state = env.latest("Narrative.Update", a)
			expect(state.Result).toBe("Dream")
			expect(state.Correct).toBeNil()
			expect(select(2, narrative:OpenChoice())).toBe("Ended")
		end)

		it("can have one truth, or a new one each session, or none", function()
			local env = boot({ Ending = "Fixed", Truth = "Crime" })
			local player = env.runtime:addPlayer({ Name = "A" })
			env.narrative:OpenChoice()
			expect(env.latest("Narrative.Update", player).Truth).toBeNil()
			env.narrative:Choose(player, "Ghost")
			local state = env.latest("Narrative.Update", player)
			expect(state.Truth).toBe("Crime")
			expect(state.Correct).toBe(false)

			local random = boot({ Ending = "Random" })
			local seen = {}
			for _ = 1, 40 do
				random.narrative:Reset()
				seen[random.narrative:GetTruth()] = true
			end
			expect(seen).toEqual({ Ghost = true, Crime = true, Dream = true })

			local open = boot()
			player = open.runtime:addPlayer({ Name = "A" })
			open.narrative:OpenChoice()
			open.narrative:Choose(player, "Ghost")
			expect(open.narrative:GetResult()).toBe("Ghost")
			expect(open.narrative:GetTruth()).toBeNil()
			expect(boot({ Ending = "Fixed" }).failed.Narrative).toBeTruthy()
		end)

		it("ends when time is up, and does not wait for players who left", function()
			local env = boot({ ChoiceTime = 10 })
			local a, b = env.runtime:addPlayer({ Name = "A" }), env.runtime:addPlayer({ Name = "B" })
			env.narrative:OpenChoice()
			env.narrative:Choose(a, "Ghost")
			env.narrative:Tick(9)
			expect(env.narrative:IsChoiceOpen()).toBe(true)
			env.narrative:Tick(2)
			expect(env.narrative:GetResult()).toBe("Ghost")
			env.narrative:Reset()
			env.narrative:OpenChoice()
			env.narrative:Choose(a, "Crime")
			env.runtime:removePlayer(b)
			expect(env.narrative:GetResult()).toBe("Crime")
			env.narrative:Reset()
			env.narrative:OpenChoice()
			env.narrative:Tick(20)
			expect(env.narrative:GetResult()).toBeNil()
			expect(env.events[#env.events]).toEqual({ "Concluded" })
		end)

		it("warns about clues that end the doubt and names that do not exist", function()
			local env = boot({
				Theories = {
					Ghost = { Title = "G" },
					Crime = { Title = "C" },
					Dream = { Title = "D" },
					Bus = { Title = "B" },
				},
				Clues = {
					Letter = { Supports = { "Ghost" } },
					Photo = { Supports = { "Crime", "Dream" }, Contradicts = { "Ghost", "Dream", "Bus" } },
					Tape = { Supports = { "Crime" }, Decisive = true },
					Lost = { Supports = { "Ghost", "Alien" }, Conflicts = { "Nothing" } },
				},
				Collections = { Set = { Clues = { "Letter", "Gone" }, Needed = 3, Entry = "None", Event = "Boom" } },
			})
			for _, expected in
				{
					"'Letter' fits only one",
					"'Photo' fits only one",
					"'Photo' both supports and contradicts 'Dream'",
					"'Lost' is not an entry",
					"no theory 'Alien'",
					"no other clue 'Nothing'",
					"No clue supports the theory 'Bus'",
					"no clue 'Gone'",
					"'Set' can never be complete",
					"no entry 'None'",
					"event 'Boom'",
				}
			do
				expect(env.warnings).toContain(expected)
			end
			expect(string.find(env.warnings, "'Tape'")).toBeNil()
		end)

		it("gives two players two versions of one letter, and tells neither", function()
			local letter = {
				Title = "Letter",
				Text = "Unreadable",
				Set = "Letter",
				Versions = { Calm = { Text = "calm" }, Afraid = { Title = "LETTER", Text = "afraid" } },
			}
			local env = boot(
				{},
				{ Letter = letter },
				{ Perception = { Seed = 1, Sets = { Letter = { Versions = { Calm = {}, Afraid = {} } } } } }
			)
			expect(env.warnings).toBe("")
			local a, b = env.runtime:addPlayer({ Name = "A" }), env.runtime:addPlayer({ Name = "B" })
			local perception = env.kernel:GetModule("Perception")
			perception:SetVersion(a, "Letter", "Calm")
			perception:SetVersion(b, "Letter", "Afraid")
			env.journal:Add("Photo", a)
			env.journal:Add("Letter", a)
			local function page(player)
				return env.latest("Journal.Update", player)[2]
			end
			expect(page(a)).toEqual({ Id = "Letter", Title = "Letter", Text = "calm" })
			expect(page(b)).toEqual({ Id = "Letter", Title = "LETTER", Text = "afraid" })
			perception:SetVersion(a, "Letter", "Afraid") -- the page changes
			expect(page(a).Text).toBe("afraid")
			perception:SetVersion(a, "Letter", nil)
			expect(page(a).Text).toBe("Unreadable")
			local late = env.runtime:addPlayer({ Name = "C" })
			expect(page(late).Text == "calm" or page(late).Text == "afraid").toBe(true)
			expect(env.journal:GetAll()[2].Text).toBe("Unreadable")

			expect(boot({}, { Letter = letter }).warnings).toContain("need the Perception module")
		end)

		it("the example in examples/TwoStories is read, chosen and shown without warnings", function()
			local runtime = t.newRuntime({ Geometry = true, Sourcemap = "examples/TwoStories/sourcemap.json" })
			runtime:require("ServerScriptService.Demo.Map").Build(runtime.workspace)
			local profile = runtime:require("ServerScriptService.Demo.GameProfile")
			for _, name in { "Narrative", "Suspense", "EventDirector", "DynamicEvents" } do
				profile.ModuleSettings[name].AutoTick = false
			end
			local warnings = {}
			local Logger = runtime:require("ReplicatedStorage.HorrorKit.Core.Logger")
			local logger = Logger.new({ UseDefaultSink = false })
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
			local player = runtime:addPlayer({ Name = "Citra", Local = true })
			local client = runtime:require("StarterPlayer.StarterPlayerScripts.HorrorKitClient.ClientBoot").Run({
				Logger = logger,
				Timeout = 1,
				ControllersContainer = runtime:find("StarterPlayer.StarterPlayerScripts.HorrorKitClient.Controllers"),
			})
			expect(client.Success).toBe(true)
			local map = runtime.workspace.TwoStories
			for _, name in { "Letter", "Photo", "Ticket", "Scratches", "Calendar" } do
				local position = map:FindFirstChild(name).Position
				runtime:placeCharacter(player, Vector3.new(position.X * 0.8, 3, position.Z * 0.8))
				expect({ kernel:GetModule("Interaction"):TryInteract(player, map:FindFirstChild(name)) }).toEqual({
					true,
				})
			end
			expect(#client.Kernel.State:Get("Journal.Entries")).toBe(6)
			local gui = player.PlayerGui.TwoStoriesDemo
			expect(gui.Pages.Visible).toBe(true)
			expect(gui.Choice.Visible).toBe(false)
			local narrative = kernel:GetModule("Narrative")
			expect(#narrative:GetConflicts()).toBe(1)
			narrative:OpenChoice()
			expect(gui.Choice.Visible).toBe(true)
			client.Kernel:GetModule("GameplayController"):ChooseTheory("Alone")
			expect(narrative:GetTruth()).toBe("Alone")
			expect(client.Kernel.State:Get("Narrative.State").Result).toBe("Alone")
			expect(warnings).toEqual({})
		end)
	end)
end
