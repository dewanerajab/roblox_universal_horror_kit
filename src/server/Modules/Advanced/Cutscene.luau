--!strict
--[[
	Cutscene (server, opt-in: Modules = { Cutscene = true })
	Server-started cutscenes with a timeline. The server decides who watches,
	freezes them, runs gameplay steps (events, sounds) and ends the scene;
	the client (CutsceneController) moves the camera and shows subtitles.

		ModuleSettings = {
			Cutscene = {
				Cutscenes = {
					Intro = {
						Length = 8, Skippable = true, FreezePlayers = true,
						Steps = {
							{ At = 0, Camera = "IntroCam1" },                 -- HK_CameraPoint with HK_Id = "IntroCam1"
							{ At = 0.5, Subtitle = "The house has been empty for years.", Duration = 3 },
							{ At = 4, Camera = "IntroCam2", Tween = 3 },      -- glide over 3 seconds
							{ At = 5, Sound = "Creak" },                      -- Audio library key, played for the watchers
							{ At = 7.5, Event = "IntroDone" },                -- publishes Cutscene.Event("IntroDone", "Intro")
						},
					},
				},
			},
		}

	Camera points are map objects tagged HK_CameraPoint (the part's CFrame
	is the camera CFrame; optional HK_FieldOfView). They are resolved when
	the cutscene starts, so the client never needs to find them.

	Skipping ("Cutscene.Skip" remote) ends the scene for that player when
	Skippable. If every watcher skips, the remaining Event steps still run
	so game logic does not miss them.

	API: Play(id, players?) --> (ok, reason?), Stop(id, reason?), Skip(player) --> ok,
	     IsWatching(player), Tick(dt)
	Reasons: UnknownCutscene, MissingCamera, NoPlayers, Busy
	Events: Cutscene.Started(id, players), Cutscene.Event(name, id), Cutscene.Ended(id, reason)
	Remotes: Cutscene.Play(id, data), Cutscene.End(id, reason) to watchers; Cutscene.Skip() from them
	Settings: Cutscenes, AutoTick (true)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)

type Running = {
	id: string,
	def: { [string]: any },
	watchers: { [Player]: boolean },
	elapsed: number,
	nextStep: number,
	steps: { { [string]: any } },
}

local context: CoreTypes.ModuleContext? = nil
local cutscenes: { [string]: { [string]: any } } = {}
local running: { [string]: Running } = {}
local watching: { [Player]: string } = {}
local frozen: { [Player]: { WalkSpeed: number, JumpHeight: number, JumpPower: number } } = {}
local autoTick = true

local Cutscene = {
	Name = "Cutscene",
	Dependencies = { "PlayerManager", "RemoteManager", "MapRegistry" },
	OptionalDependencies = { "Audio" },
	SettingsSchema = Schema.Record({
		AutoTick = Schema.Boolean({ Optional = true }),
		Cutscenes = Schema.Map(
			Schema.String({ MinLength = 1, MaxLength = 64 }),
			Schema.Record({
				Length = Schema.Number({ Min = 0, Max = 600 }),
				Skippable = Schema.Boolean({ Optional = true }),
				FreezePlayers = Schema.Boolean({ Optional = true }),
				Steps = Schema.Array(Schema.Record({
					At = Schema.Number({ Min = 0, Max = 600 }),
					Camera = Schema.String({ Optional = true, MinLength = 1 }),
					Tween = Schema.Number({ Optional = true, Min = 0, Max = 60 }),
					Subtitle = Schema.String({ Optional = true, MaxLength = 500 }),
					Speaker = Schema.String({ Optional = true, MaxLength = 64 }),
					Duration = Schema.Number({ Optional = true, Min = 0, Max = 60 }),
					Sound = Schema.String({ Optional = true, MinLength = 1 }),
					Event = Schema.String({ Optional = true, MinLength = 1 }),
				})),
			}),
			{ Optional = true }
		),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

local function humanoidOf(player: Player): Humanoid?
	local character = player.Character
	return if character then character:FindFirstChildOfClass("Humanoid") else nil
end

local function freeze(player: Player)
	local humanoid = humanoidOf(player)
	if humanoid and not frozen[player] then
		frozen[player] =
			{ WalkSpeed = humanoid.WalkSpeed, JumpHeight = humanoid.JumpHeight, JumpPower = humanoid.JumpPower }
		humanoid.WalkSpeed = 0
		humanoid.JumpHeight = 0
		humanoid.JumpPower = 0
	end
end

local function unfreeze(player: Player)
	local saved = frozen[player]
	frozen[player] = nil
	local humanoid = humanoidOf(player)
	if saved and humanoid then
		humanoid.WalkSpeed = saved.WalkSpeed
		humanoid.JumpHeight = saved.JumpHeight
		humanoid.JumpPower = saved.JumpPower
	end
end

function Cutscene.IsWatching(_self: any, player: Player): boolean
	return watching[player] ~= nil
end

local function release(player: Player, id: string, reason: string)
	if watching[player] ~= id then
		return
	end
	watching[player] = nil
	unfreeze(player)
	ctx().GetModule("RemoteManager"):FireClient("Cutscene.End", player, id, reason)
end

local function runStep(scene: Running, step: { [string]: any })
	local moduleContext = ctx()
	if step.Event then
		moduleContext.Events:Publish("Cutscene.Event", step.Event, scene.id)
	end
	if step.Sound and moduleContext.HasModule("Audio") then
		for player in scene.watchers do
			moduleContext.GetModule("Audio"):PlayFor(player, step.Sound)
		end
	end
end

function Cutscene.Stop(_self: any, id: string, reason: string?): boolean
	local scene = running[id]
	if not scene then
		return false
	end
	running[id] = nil
	for player in scene.watchers do
		release(player, id, reason or "Finished")
	end
	ctx().Events:Publish("Cutscene.Ended", id, reason or "Finished")
	return true
end

function Cutscene.Play(_self: any, id: string, players: { Player }?): (boolean, string?)
	assert(context, "Cutscene is not running")
	local moduleContext = ctx()
	local def = cutscenes[id]
	if not def then
		return false, "UnknownCutscene"
	end
	if running[id] then
		return false, "Busy"
	end
	local manager = moduleContext.GetModule("PlayerManager")
	local list = {}
	for _, player in players or manager:GetPlayers() do
		if manager:IsActive(player) and not watching[player] then
			table.insert(list, player)
		end
	end
	if #list == 0 then
		return false, "NoPlayers"
	end

	-- Resolve camera points now so a missing one fails before anything starts.
	local map = moduleContext.GetModule("MapRegistry")
	local steps: { { [string]: any } } = table.clone(def.Steps)
	table.sort(steps, function(a: any, b: any)
		return a.At < b.At
	end)
	local clientSteps = {}
	for _, step in steps do
		local clientStep: { [string]: any } = {
			At = step.At,
			Tween = step.Tween,
			Subtitle = step.Subtitle,
			Speaker = step.Speaker,
			Duration = step.Duration,
		}
		if step.Camera then
			local point = map:GetById("CameraPoint", step.Camera)
			local cframe = point and map:GetCFrame(point)
			if not cframe then
				moduleContext.Logger:Error("Cutscene '%s' needs camera point '%s'", id, step.Camera)
				return false, "MissingCamera"
			end
			clientStep.CFrame = cframe
			clientStep.FieldOfView = point.Instance:GetAttribute("HK_FieldOfView")
		end
		if clientStep.CFrame or clientStep.Subtitle then
			table.insert(clientSteps, clientStep)
		end
	end

	local scene: Running = { id = id, def = def, watchers = {}, elapsed = 0, nextStep = 1, steps = steps }
	running[id] = scene
	local remotes = moduleContext.GetModule("RemoteManager")
	for _, player in list do
		scene.watchers[player] = true
		watching[player] = id
		if def.FreezePlayers ~= false then
			freeze(player)
		end
		remotes:FireClient("Cutscene.Play", player, id, {
			Length = def.Length,
			Skippable = def.Skippable ~= false,
			Steps = clientSteps,
		})
	end
	moduleContext.Events:Publish("Cutscene.Started", id, list)
	Cutscene.Tick(Cutscene, 0) -- steps at 0 run immediately
	return true
end

function Cutscene.Tick(_self: any, dt: number)
	for id, scene in table.clone(running) do
		scene.elapsed += dt
		while scene.steps[scene.nextStep] and scene.steps[scene.nextStep].At <= scene.elapsed do
			runStep(scene, scene.steps[scene.nextStep])
			scene.nextStep += 1
		end
		if scene.elapsed >= scene.def.Length then
			Cutscene.Stop(Cutscene, id, "Finished")
		end
	end
end

function Cutscene.Skip(_self: any, player: Player): boolean
	local id = watching[player]
	local scene = id and running[id]
	if not id or not scene or scene.def.Skippable == false then
		return false
	end
	scene.watchers[player] = nil
	release(player, id, "Skipped")
	if next(scene.watchers) == nil then
		-- Nobody is watching: run the remaining gameplay steps now, then end.
		while scene.steps[scene.nextStep] do
			local step = scene.steps[scene.nextStep]
			if step.Event then
				ctx().Events:Publish("Cutscene.Event", step.Event, id)
			end
			scene.nextStep += 1
		end
		Cutscene.Stop(Cutscene, id, "Skipped")
	end
	return true
end

function Cutscene.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	cutscenes = moduleContext.Settings.Cutscenes or {}
	autoTick = moduleContext.Settings.AutoTick ~= false
	running, watching, frozen = {}, {}, {}
	local remotes = moduleContext.GetModule("RemoteManager")
	remotes:DeclareEvent("Cutscene.Play")
	remotes:DeclareEvent("Cutscene.End")
	remotes:DeclareEvent("Cutscene.Skip", { ClientCanFire = true, RateLimit = { Rate = 2, Burst = 3 } })
	remotes:OnServerEvent("Cutscene.Skip", function(player: Player)
		Cutscene.Skip(Cutscene, player)
	end)
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Leaving", function(player: Player)
		local id = watching[player]
		if id and running[id] then
			running[id].watchers[player] = nil
		end
		watching[player] = nil
		frozen[player] = nil
	end))
	moduleContext.Trove:Add(function()
		for id in table.clone(running) do
			Cutscene.Stop(Cutscene, id, "Shutdown")
		end
	end)
end

function Cutscene.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	if autoTick then
		moduleContext.Trove:Add(task.spawn(function()
			while true do
				Cutscene.Tick(Cutscene, task.wait(0.05))
			end
		end))
	end
end

function Cutscene.Destroy(_self: any)
	running, watching, frozen = {}, {}, {}
	context = nil
end

return Cutscene
