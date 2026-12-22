-- Phase 2 tests: PlayerManager, SessionManager, RemoteManager/RemoteClient,
-- MapRegistry/TagMapAdapter, Spawn, Interaction. Real source, fake DataModel.
local roblox = require("@lune/roblox")
local Vector3 = roblox.Vector3

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	-- Boots the server with the real built-in services and Foundation modules.
	local function boot(profileOverrides, options)
		options = options or {}
		local runtime = t.newRuntime()
		for _, setup in options.before or {} do
			setup(runtime)
		end
		local Logger = runtime:require("ReplicatedStorage.HorrorKit.Core.Logger")
		local logger = Logger.new({ Level = "Debug", UseDefaultSink = false })
		local records = {}
		logger:AddSink(function(record)
			table.insert(records, record)
		end)
		local profile = { Name = "Phase2", Version = "1.0.0" }
		for key, value in profileOverrides or {} do
			profile[key] = value
		end
		local ServerBoot = runtime:require("ServerScriptService.HorrorKitServer.Core.ServerBoot")
		local modules = options.modules
		if type(modules) == "function" then
			modules = modules(runtime)
		end
		local result = ServerBoot.Run({
			Profile = profile,
			ModulesContainer = runtime:find("ServerScriptService.HorrorKitServer.Modules"),
			Modules = modules,
			Logger = logger,
		})
		local kernel = result.Kernel
		local events = {}
		local function record(name)
			kernel.Events:Subscribe(name, function(...)
				table.insert(events, { name = name, args = table.pack(...) })
			end)
		end
		return {
			runtime = runtime,
			kernel = kernel,
			report = result.Report,
			logs = records,
			events = events,
			record = record,
			get = function(name)
				return kernel:GetModule(name)
			end,
		}
	end

	local function countEvents(env, name)
		local n = 0
		for _, event in env.events do
			if event.name == name then
				n += 1
			end
		end
		return n
	end

	local function part(runtime, name, position, tag, attributes, parent)
		local instance = runtime.Instance.new("Part")
		instance.Name = name
		instance.Position = position or Vector3.new(0, 0, 0)
		instance.CFrame = roblox.CFrame.new(instance.Position)
		for key, value in attributes or {} do
			instance:SetAttribute(key, value)
		end
		if tag then
			instance:AddTag(tag)
		end
		instance.Parent = parent or runtime.workspace
		return instance
	end

	describe("Built-in services", function()
		it("boot by default without listing them in the profile", function()
			local env = boot()
			expect(env.report.Success).toBe(true)
			for _, name in { "PlayerManager", "SessionManager", "RemoteManager", "MapRegistry" } do
				expect(env.kernel:GetModuleState(name)).toBe("Started")
			end
			expect(env.kernel:GetModuleState("Spawn")).toBe("Disabled")
			expect(env.kernel:GetModuleState("Interaction")).toBe("Disabled")
		end)

		it("can be disabled by the profile", function()
			local env = boot({ Modules = { SessionManager = false } })
			expect(env.kernel:GetModuleState("SessionManager")).toBe("Disabled")
			expect(env.report.Success).toBe(true)
		end)
	end)

	describe("PlayerManager", function()
		it("tracks joins and leaves and publishes events", function()
			local env = boot()
			env.record("Player.Joined")
			env.record("Player.Leaving")
			env.record("Player.Left")
			local players = env.get("PlayerManager")
			local p1 = env.runtime:addPlayer({ Name = "Ana" })
			local p2 = env.runtime:addPlayer({ Name = "Budi" })
			expect(players:GetCount()).toBe(2)
			expect(players:GetPlayers()).toEqual({ p1, p2 })
			expect(players:IsActive(p1)).toBe(true)
			env.runtime:removePlayer(p1)
			expect(players:IsActive(p1)).toBe(false)
			expect(players:GetPlayers()).toEqual({ p2 })
			expect(countEvents(env, "Player.Joined")).toBe(2)
			expect(countEvents(env, "Player.Leaving")).toBe(1)
			expect(env.events[#env.events].args[1]).toBe(p1.UserId)
		end)

		it("processes players already in the server at start", function()
			local early
			local env = boot(nil, {
				before = {
					function(runtime)
						early = runtime:addPlayer({ Name = "Early" })
					end,
				},
			})
			expect(env.get("PlayerManager"):IsActive(early)).toBe(true)
		end)

		it("cleans the per-player Trove when the player leaves", function()
			local env = boot()
			local players = env.get("PlayerManager")
			local player = env.runtime:addPlayer()
			local cleaned = false
			players:GetPlayerTrove(player):Add(function()
				cleaned = true
			end)
			env.runtime:removePlayer(player)
			expect(cleaned).toBe(true)
		end)

		it("kicks players beyond MaxPlayers when KickWhenFull is set", function()
			local env = boot({
				Settings = { MaxPlayers = 1 },
				ModuleSettings = { PlayerManager = { KickWhenFull = true, FullMessage = "Full" } },
			})
			env.runtime:addPlayer()
			local second = env.runtime:addPlayer()
			expect(env.get("PlayerManager"):GetCount()).toBe(1)
			expect(env.runtime.kicked[1].player).toBe(second)
			expect(env.runtime.kicked[1].message).toBe("Full")
			expect(env.get("PlayerManager"):IsFull()).toBe(true)
		end)

		it("cleans every record on kernel stop", function()
			local env = boot()
			local player = env.runtime:addPlayer()
			local cleaned = false
			env.get("PlayerManager"):GetPlayerTrove(player):Add(function()
				cleaned = true
			end)
			env.kernel:Stop()
			expect(cleaned).toBe(true)
		end)
	end)

	describe("SessionManager", function()
		it("moves to Lobby on start and drives phases through a session", function()
			local env = boot()
			local sessions = env.get("SessionManager")
			expect(env.kernel.State:GetPhase()).toBe("Lobby")
			local p1 = env.runtime:addPlayer()
			local session = sessions:StartSession()
			expect(session.Participants).toEqual({ p1 })
			expect(env.kernel.State:GetPhase()).toBe("InProgress")
			expect(function()
				sessions:StartSession()
			end).toThrow("already active")
			expect(sessions:EndSession("Escaped")).toBe(true)
			expect(session.EndReason).toBe("Escaped")
			expect(env.kernel.State:GetPhase()).toBe("Lobby")
			expect(sessions:EndSession()).toBe(false)
		end)

		it("auto-starts at MinPlayers, adds late joiners, ends when empty", function()
			local env = boot({
				ModuleSettings = { SessionManager = { AutoStart = "OnMinPlayers", MinPlayers = 2 } },
			})
			env.record("Session.Ended")
			local sessions = env.get("SessionManager")
			local p1 = env.runtime:addPlayer()
			expect(sessions:GetActiveSession()).toBeNil()
			local p2 = env.runtime:addPlayer()
			local session = sessions:GetActiveSession()
			expect(session.Participants).toEqual({ p1, p2 })
			local p3 = env.runtime:addPlayer()
			expect(sessions:IsParticipant(p3)).toBe(true)
			env.runtime:removePlayer(p1)
			env.runtime:removePlayer(p2)
			expect(session.Active).toBe(true)
			env.runtime:removePlayer(p3)
			expect(session.Active).toBe(false)
			expect(session.EndReason).toBe("Empty")
			expect(countEvents(env, "Session.Ended")).toBe(1)
		end)

		it("respects AllowLateJoin = false and ReturnToLobby = false", function()
			local env = boot({
				ModuleSettings = {
					SessionManager = { AllowLateJoin = false, ReturnToLobby = false, EndWhenEmpty = false },
				},
			})
			local sessions = env.get("SessionManager")
			env.runtime:addPlayer()
			sessions:StartSession()
			local late = env.runtime:addPlayer()
			expect(sessions:IsParticipant(late)).toBe(false)
			sessions:EndSession("Done")
			expect(env.kernel.State:GetPhase()).toBe("Ended")
		end)

		it("ends the active session on shutdown", function()
			local env = boot()
			env.runtime:addPlayer()
			local session = env.get("SessionManager"):StartSession()
			env.runtime:close()
			expect(session.EndReason).toBe("Shutdown")
		end)
	end)

	describe("RemoteManager and RemoteClient", function()
		local function remoteModule(Schema, received)
			return {
				Name = "Doors",
				Dependencies = { "RemoteManager" },
				Init = function(_, context)
					local remotes = context.GetModule("RemoteManager")
					remotes:DeclareEvent("Door.Knock", {
						ClientCanFire = true,
						Args = {
							Schema.String({ MaxLength = 10 }),
							Schema.Number({ Integer = true, Min = 1, Max = 5 }),
						},
						RateLimit = { Rate = 1, Burst = 6 },
					})
					remotes:OnServerEvent("Door.Knock", function(player, word, times)
						table.insert(received, { player = player, word = word, times = times })
					end)
					remotes:DeclareEvent("Door.Opened")
					remotes:DeclareFunction("Door.GetState", { Args = { Schema.String() } })
					remotes:SetFunctionHandler("Door.GetState", function(_, id)
						return if id == "main" then "Open" else "Closed", 2
					end)
					remotes:DeclareEvent("Door.Crash", { ClientCanFire = true })
					remotes:OnServerEvent("Door.Crash", function()
						error("handler bug")
					end)
				end,
			}
		end

		local function bootWithRemotes()
			local received = {}
			local env = boot({ Modules = { Doors = true } }, {
				modules = function(runtime)
					local Schema = runtime:require("ReplicatedStorage.HorrorKit.Utilities.Schema")
					return { remoteModule(Schema, received) }
				end,
			})
			local player = env.runtime:addPlayer({ Local = true })
			local ClientBoot = env.runtime:require("StarterPlayer.StarterPlayerScripts.HorrorKitClient.ClientBoot")
			local Logger = env.runtime:require("ReplicatedStorage.HorrorKit.Core.Logger")
			local client = ClientBoot.Run({ Logger = Logger.new({ UseDefaultSink = false }), Timeout = 1 })
			assert(client.Success, client.Error)
			return env, received, player, client.Kernel:GetModule("RemoteClient")
		end

		it("creates declared remotes in ReplicatedStorage", function()
			local env = bootWithRemotes()
			local folder = env.runtime:find("ReplicatedStorage.HorrorKitRemotes")
			expect(folder:FindFirstChild("Door.Knock").ClassName).toBe("RemoteEvent")
			expect(folder:FindFirstChild("Door.GetState").ClassName).toBe("RemoteFunction")
		end)

		it("delivers valid client events with the real sender", function()
			local env, received, player, client = bootWithRemotes()
			client:Fire("Door.Knock", "hello", 2)
			expect(#received).toBe(1)
			expect(received[1].player).toBe(player)
			expect(received[1].times).toBe(2)
			expect(env.get("RemoteManager"):GetStats().Accepted).toBe(1)
		end)

		it("drops invalid payloads, extra arguments and NaN/inf", function()
			local env, received, _, client = bootWithRemotes()
			client:Fire("Door.Knock", 123, 2)
			client:Fire("Door.Knock", "waytoolongword", 2)
			client:Fire("Door.Knock", "hi", 0 / 0)
			client:Fire("Door.Knock", "hi", math.huge)
			client:Fire("Door.Knock", "hi", 2, "extra")
			expect(#received).toBe(0)
			local stats = env.get("RemoteManager"):GetStats()
			expect(stats.InvalidArguments).toBe(4)
			expect(stats.TooManyArguments).toBe(1)
		end)

		it("rate limits each player", function()
			local env, received, _, client = bootWithRemotes()
			for _ = 1, 10 do
				client:Fire("Door.Knock", "spam", 1)
			end
			expect(#received).toBe(6)
			expect(env.get("RemoteManager"):GetStats().RateLimited).toBe(4)
			local warnings = 0
			for _, record in env.logs do
				if string.find(record.Message, "RateLimited", 1, true) then
					warnings += 1
				end
			end
			expect(warnings).toBe(1) -- logged once, not per request
		end)

		it("rejects client fires on server-to-client remotes and untracked senders", function()
			local env, received, player, client = bootWithRemotes()
			client:Fire("Door.Opened", "x")
			expect(env.get("RemoteManager"):GetStats().ClientNotAllowed).toBe(1)
			env.runtime:removePlayer(player)
			client:Fire("Door.Knock", "hi", 1)
			expect(#received).toBe(0)
			expect(env.get("RemoteManager"):GetStats().UntrackedPlayer).toBe(1)
		end)

		it("isolates handler errors", function()
			local env, _, _, client = bootWithRemotes()
			expect(function()
				client:Fire("Door.Crash")
			end).never_toThrow()
			expect(env.get("RemoteManager"):GetStats().HandlerError).toBe(1)
		end)

		it("supports functions and server-to-client events", function()
			local env, _, player, client = bootWithRemotes()
			local ok, state, number = client:Invoke("Door.GetState", "main")
			expect(ok).toBe(true)
			expect(state).toBe("Open")
			expect(number).toBe(2)
			local okBad, nothing = client:Invoke("Door.GetState", 5)
			expect(okBad).toBe(true)
			expect(nothing).toBeNil()
			local got = nil
			client:On("Door.Opened", function(value)
				got = value
			end)
			env.get("RemoteManager"):FireClient("Door.Opened", player, "front")
			expect(got).toBe("front")
			expect(function()
				client:Fire("Door.Unknown")
			end).toThrow("not declared")
		end)

		it("locks declarations after start", function()
			local env = bootWithRemotes()
			expect(function()
				env.get("RemoteManager"):DeclareEvent("Late.Remote")
			end).toThrow("declarations are locked")
		end)
	end)

	describe("MapRegistry and TagMapAdapter", function()
		it("tracks tagged instances present at start and validates them", function()
			local env = boot(nil, {
				before = {
					function(runtime)
						part(runtime, "SpawnA", nil, "HK_PlayerSpawn", { HK_Id = "A", HK_Group = "Red" })
						part(runtime, "BadDoor", nil, "HK_Interactable", {}) -- missing HK_Action
						part(runtime, "Typo", nil, "HK_Exit", { HK_Lockd = true })
						local template = runtime.Instance.new("Folder")
						template.Parent = runtime.game.ReplicatedStorage
						part(runtime, "Template", nil, "HK_PlayerSpawn", {}, template)
					end,
				},
			})
			local map = env.get("MapRegistry")
			expect(#map:GetAll("PlayerSpawn")).toBe(1) -- template outside Workspace ignored
			expect(map:GetById("PlayerSpawn", "A").Group).toBe("Red")
			expect(#map:GetGroup("PlayerSpawn", "Red")).toBe(1)
			local invalid = map:GetInvalid()
			expect(#invalid).toBe(1)
			expect(invalid[1].Errors[1]).toContain("HK_Action: is required")
			local typoWarned = false
			for _, record in env.logs do
				if string.find(record.Message, "HK_Lockd is not used", 1, true) then
					typoWarned = true
				end
			end
			expect(typoWarned).toBe(true)
			expect(#map:GetAll("Exit")).toBe(1)
		end)

		it("does not warn about attributes used by another tag on the same part", function()
			local env = boot(nil, {
				before = {
					function(runtime)
						local pickup = part(runtime, "Pickup", nil, "HK_ItemSpawn", {
							HK_ItemId = "Key",
							HK_Action = "PickupItem",
						})
						runtime.services.CollectionService:AddTag(pickup, "HK_Interactable")
					end,
				},
			})
			local map = env.get("MapRegistry")
			local pickup = map:GetAll("ItemSpawn")[1].Instance
			local _, _, warnings = map:Validate("ItemSpawn", pickup)
			expect(#warnings).toBe(0)
		end)

		it("follows tags added and removed at runtime", function()
			local env = boot()
			env.record("Map.ObjectAdded")
			env.record("Map.ObjectRemoved")
			local map = env.get("MapRegistry")
			local spawn = part(env.runtime, "Late", nil, "HK_PlayerSpawn")
			expect(#map:GetAll("PlayerSpawn")).toBe(1)
			spawn:RemoveTag("HK_PlayerSpawn")
			expect(#map:GetAll("PlayerSpawn")).toBe(0)
			spawn:AddTag("HK_PlayerSpawn")
			spawn:Destroy()
			expect(#map:GetAll("PlayerSpawn")).toBe(0)
			expect(countEvents(env, "Map.ObjectAdded")).toBe(2)
			expect(countEvents(env, "Map.ObjectRemoved")).toBe(2)
		end)

		it("rejects wrong classes and supports custom adapters", function()
			local gate
			local env = boot({ Modules = { LegacyMap = true } }, {
				before = {
					function(runtime)
						local folder = runtime.Instance.new("Folder")
						folder:AddTag("HK_PlayerSpawn")
						folder.Parent = runtime.workspace
						gate = part(runtime, "UntaggedGate", nil, nil) -- a map that cannot be tagged
					end,
				},
				modules = {
					{
						Name = "LegacyMap",
						Dependencies = { "MapRegistry" },
						Init = function(_, context)
							context.GetModule("MapRegistry"):AddAdapter({
								Name = "Legacy",
								Start = function(_, registry)
									registry:Track("Exit", gate, "Legacy")
								end,
							})
						end,
					},
				},
			})
			local map = env.get("MapRegistry")
			local invalid = map:GetInvalid()
			expect(#invalid).toBe(1)
			expect(invalid[1].Errors[1]).toContain("HK_PlayerSpawn must be one of")
			local exits = map:GetAll("Exit")
			expect(#exits).toBe(1)
			expect(exits[1].Source).toBe("Legacy")
			expect(exits[1].Instance.Name).toBe("UntaggedGate")
		end)
	end)

	describe("Spawn", function()
		it("positions new characters at enabled spawn points", function()
			local env = boot({ Modules = { Spawn = true }, ModuleSettings = { Spawn = { Strategy = "First" } } }, {
				before = {
					function(runtime)
						part(runtime, "Off", Vector3.new(50, 0, 0), "HK_PlayerSpawn", { HK_Enabled = false })
						part(runtime, "On", Vector3.new(10, 0, 0), "HK_PlayerSpawn")
					end,
				},
			})
			env.record("Spawn.Positioned")
			local player = env.runtime:addPlayer()
			local character = player:LoadCharacterAsync()
			local position = character:GetPivot().Position
			expect(position.X).toBe(10)
			expect(position.Y).toBe(3)
			expect(countEvents(env, "Spawn.Positioned")).toBe(1)
		end)

		it("uses groups and round robin, and reports missing spawns", function()
			local env = boot({
				Modules = { Spawn = true },
				ModuleSettings = { Spawn = { Strategy = "RoundRobin", AutoPosition = false } },
			}, {
				before = {
					function(runtime)
						part(runtime, "R1", Vector3.new(1, 0, 0), "HK_PlayerSpawn", { HK_Group = "Red" })
						part(runtime, "R2", Vector3.new(2, 0, 0), "HK_PlayerSpawn", { HK_Group = "Red" })
						part(runtime, "B1", Vector3.new(3, 0, 0), "HK_PlayerSpawn", { HK_Group = "Blue" })
					end,
				},
			})
			env.record("Spawn.NoSpawnPoint")
			local spawn = env.get("Spawn")
			local player = env.runtime:addPlayer()
			spawn:SetPlayerGroup(player, "Red")
			local first = spawn:PickSpawn(player).Instance.Name
			local second = spawn:PickSpawn(player).Instance.Name
			expect(first ~= second).toBe(true)
			expect(spawn:PickSpawn(player, "Blue").Instance.Name).toBe("B1")
			local character = player:LoadCharacterAsync()
			expect(spawn:PositionCharacter(player, character, "Green")).toBe(false)
			expect(countEvents(env, "Spawn.NoSpawnPoint")).toBe(1)
		end)
	end)

	describe("Interaction", function()
		local function bootInteraction(extraSettings)
			local performed = {}
			local env = boot({
				Modules = { Interaction = true, Lights = true },
				ModuleSettings = { Interaction = extraSettings or {} },
			}, {
				before = {
					function(runtime)
						part(runtime, "Switch", Vector3.new(0, 0, 0), "HK_Interactable", {
							HK_Action = "ToggleLight",
							HK_MaxDistance = 8,
							HK_Cooldown = 1,
							HK_Prompt = "Toggle",
						})
						part(runtime, "Mystery", Vector3.new(0, 0, 0), "HK_Interactable", { HK_Action = "Nobody" })
						part(runtime, "Locked", Vector3.new(0, 0, 0), "HK_Interactable", { HK_Action = "Locked" })
					end,
				},
				modules = {
					{
						Name = "Lights",
						Dependencies = { "Interaction" },
						Init = function(_, context)
							local interaction = context.GetModule("Interaction")
							interaction:RegisterAction("ToggleLight", {
								Handler = function(player, object)
									table.insert(performed, { player = player, id = object.Id })
								end,
							})
							interaction:RegisterAction("Locked", {
								CanInteract = function()
									return false, "NeedsKey"
								end,
								Handler = function() end,
							})
						end,
					},
				},
			})
			local now = 0
			env.get("Interaction"):SetClock(function()
				return now
			end)
			local switch = env.runtime.workspace:FindFirstChild("Switch")
			return env, switch, performed, function(seconds)
				now += seconds
			end
		end

		it("creates ProximityPrompts from map attributes", function()
			local env, switch = bootInteraction()
			local prompt = switch:FindFirstChild("HK_Prompt")
			expect(prompt.ClassName).toBe("ProximityPrompt")
			expect(prompt.ActionText).toBe("Toggle")
			expect(prompt.MaxActivationDistance).toBe(8)
			local _ = env
		end)

		it("performs an action through the prompt", function()
			local env, switch, performed = bootInteraction()
			local player = env.runtime:addPlayer()
			env.runtime:placeCharacter(player, Vector3.new(3, 0, 0))
			switch:FindFirstChild("HK_Prompt").Triggered:Fire(player)
			expect(#performed).toBe(1)
			expect(performed[1].player).toBe(player)
		end)

		it("enforces distance, cooldown, alive and registered actions", function()
			local env, switch, performed, advance = bootInteraction()
			local interaction = env.get("Interaction")
			local player = env.runtime:addPlayer()
			local ok, reason = interaction:TryInteract(player, switch)
			expect(reason).toBe("NoCharacter")
			env.runtime:placeCharacter(player, Vector3.new(100, 0, 0))
			ok, reason = interaction:TryInteract(player, switch)
			expect(reason).toBe("TooFar")
			env.runtime:placeCharacter(player, Vector3.new(9, 0, 0)) -- 8 + tolerance 2
			ok = interaction:TryInteract(player, switch)
			expect(ok).toBe(true)
			ok, reason = interaction:TryInteract(player, switch)
			expect(reason).toBe("Cooldown")
			advance(1.5)
			expect((interaction:TryInteract(player, switch))).toBe(true)
			_, reason = interaction:TryInteract(player, env.runtime.workspace.Mystery)
			expect(reason).toBe("UnknownAction")
			_, reason = interaction:TryInteract(player, env.runtime.workspace.Locked)
			expect(reason).toBe("NeedsKey")
			switch:SetAttribute("HK_Enabled", false)
			advance(5)
			_, reason = interaction:TryInteract(player, switch)
			expect(reason).toBe("Disabled")
			player.Character.Humanoid.Health = 0
			switch:SetAttribute("HK_Enabled", true)
			_, reason = interaction:TryInteract(player, switch)
			expect(reason).toBe("NoCharacter")
			expect(#performed).toBe(2)
		end)

		it("accepts client requests through the remote and reports results", function()
			local env, switch, performed = bootInteraction()
			local player = env.runtime:addPlayer({ Local = true })
			env.runtime:placeCharacter(player, Vector3.new(1, 0, 0))
			local ClientBoot = env.runtime:require("StarterPlayer.StarterPlayerScripts.HorrorKitClient.ClientBoot")
			local Logger = env.runtime:require("ReplicatedStorage.HorrorKit.Core.Logger")
			local client = ClientBoot.Run({ Logger = Logger.new({ UseDefaultSink = false }), Timeout = 1 })
			local remotes = client.Kernel:GetModule("RemoteClient")
			local results = {}
			remotes:On("Interaction.Result", function(instance, ok, reason)
				table.insert(results, { instance = instance, ok = ok, reason = reason })
			end)
			remotes:Fire("Interaction.Request", switch)
			remotes:Fire("Interaction.Request", "not an instance")
			local notTagged = env.runtime.Instance.new("Part", env.runtime.workspace)
			remotes:Fire("Interaction.Request", notTagged)
			expect(#performed).toBe(1)
			expect(#results).toBe(2)
			expect(results[1].ok).toBe(true)
			expect(results[2].reason).toBe("NotInteractable")
			expect(env.get("RemoteManager"):GetStats().InvalidArguments).toBe(1)
		end)

		it("removes prompts when an interactable is untagged", function()
			local env, switch = bootInteraction()
			switch:RemoveTag("HK_Interactable")
			expect(switch:FindFirstChild("HK_Prompt")).toBeNil()
			local _ = env
		end)
	end)

	describe("Resource cleanup", function()
		it("removes remotes, connections and prompts on shutdown", function()
			local env = boot({ Modules = { Interaction = true } }, {
				before = {
					function(runtime)
						part(runtime, "Switch", nil, "HK_Interactable", { HK_Action = "X" })
					end,
				},
			})
			env.runtime:close()
			expect(env.runtime.game.ReplicatedStorage:FindFirstChild("HorrorKitRemotes")).toBeNil()
			expect(env.runtime.workspace.Switch:FindFirstChild("HK_Prompt")).toBeNil()
			-- PlayerManager connections are gone: joining after shutdown is ignored.
			env.runtime:addPlayer()
			expect(env.kernel:GetModule("PlayerManager")).toBeNil()
		end)
	end)
end
