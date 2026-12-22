--!strict
--[[
	Hallucination (server, opt-in: Modules = { Hallucination = true }, needs Sanity)
	Things only one player sees or hears, more often as their Sanity drops.
	The server decides who hallucinates what and when; the client
	(HallucinationController) shows it locally, so other players never see it
	and it has no effect on the world.

		ModuleSettings = {
			Hallucination = {
				Interval = 20,             -- seconds between rolls
				Chance = 0.5,              -- chance per roll for each player who can hallucinate
				ClientFolder = "HorrorKitHallucinations", -- ReplicatedStorage folder with figure models
				Visions = {
					Shadow = { Kind = "Figure", Template = "ShadowFigure", MaxSanity = 50, Weight = 2,
						Duration = 4, MinDistance = 15, MaxDistance = 30, Behind = true, VanishOnLook = true, FearAmount = 10 },
					Footsteps = { Kind = "Sound", Sound = "Footsteps", MaxSanity = 70, Weight = 3 },  -- Audio library key
					Static = { Kind = "Screen", Effect = "Desaturate", Intensity = 0.8, Duration = 2, MaxSanity = 30 },
					Mother = { Kind = "Custom", Data = { Line = "Come home." }, MaxSanity = 20 },  -- your presenter
				},
				OnDepleted = "Shadow",     -- shown at once when Sanity reaches 0 (optional)
			},
		}

	A vision can appear when the player's Sanity <= MaxSanity (default 50).
	Each roll picks one eligible vision by Weight; Cooldown (default 30) is
	per player and vision. Kinds:
	  Figure  a clone of ClientFolder[Template] placed MinDistance..MaxDistance
	          away (Behind: behind the character's facing); it disappears after
	          Duration or, with VanishOnLook, when the player looks at it
	  Sound   Audio:PlayFor(player, Sound) (needs Audio)
	  Screen  a short local screen effect: Desaturate, Blur or Tint (Intensity 0..1)
	  Custom  sends Data; register a client presenter for "Custom"
	FearAmount is added to Fear when the vision is shown (Fear optional).

	API: Trigger(player, id, force?) --> (ok, reason?), SetEnabled(bool), IsEnabled(), Tick(dt), SetSeed(seed)
	Reasons: UnknownVision, Disabled, NotTracked, NoCharacter, TooSane, Cooldown
	Events: Hallucination.Shown(player, id)
	Remote to the player only: Hallucination.Show(id, data)
	Settings: Enabled (true), Interval, Chance, ClientFolder, Visions, OnDepleted, AutoTick (true), Seed
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Rng = require(HorrorKit.Utilities.Rng)
local Schema = require(HorrorKit.Utilities.Schema)

local KINDS = { "Figure", "Sound", "Screen", "Custom" }
local EFFECTS = { "Desaturate", "Blur", "Tint" }

local context: CoreTypes.ModuleContext? = nil
local visions: { [string]: any } = {}
local enabled = true
local interval = 20
local chance = 0.5
local clientFolder = "HorrorKitHallucinations"
local onDepleted: string? = nil
local elapsed = 0
local now = 0
local lastShown: { [Player]: { [string]: number } } = {}
local rng = Rng.new(1)

local Hallucination = {
	Name = "Hallucination",
	Dependencies = { "PlayerManager", "RemoteManager", "Sanity" },
	OptionalDependencies = { "Audio", "Fear" },
	SettingsSchema = Schema.Record({
		Enabled = Schema.Boolean({ Optional = true }),
		AutoTick = Schema.Boolean({ Optional = true }),
		Seed = Schema.Number({ Optional = true, Integer = true }),
		Interval = Schema.Number({ Optional = true, Min = 1, Max = 3600 }),
		Chance = Schema.Number({ Optional = true, Min = 0, Max = 1 }),
		ClientFolder = Schema.String({ Optional = true, MinLength = 1 }),
		OnDepleted = Schema.String({ Optional = true, MinLength = 1 }),
		Visions = Schema.Map(
			Schema.String({ MinLength = 1, MaxLength = 64 }),
			Schema.Record({
				Kind = Schema.Enum(KINDS),
				MaxSanity = Schema.Number({ Optional = true, Min = 0 }),
				Weight = Schema.Number({ Optional = true, Min = 0, Max = 1000 }),
				Cooldown = Schema.Number({ Optional = true, Min = 0, Max = 3600 }),
				FearAmount = Schema.Number({ Optional = true, Min = 0 }),
				Duration = Schema.Number({ Optional = true, Min = 0.1, Max = 60 }),
				Template = Schema.String({ Optional = true, MinLength = 1 }),
				MinDistance = Schema.Number({ Optional = true, Min = 0, Max = 500 }),
				MaxDistance = Schema.Number({ Optional = true, Min = 0, Max = 500 }),
				Behind = Schema.Boolean({ Optional = true }),
				VanishOnLook = Schema.Boolean({ Optional = true }),
				Sound = Schema.String({ Optional = true, MinLength = 1 }),
				Effect = Schema.Enum(EFFECTS, { Optional = true }),
				Intensity = Schema.Number({ Optional = true, Min = 0, Max = 1 }),
				Data = Schema.Any({ Optional = true }),
			}),
			{ Optional = true }
		),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

-- A point around the player (behind their facing when Behind).
local function placeFigure(root: BasePart, config: any): Vector3
	local minDistance = config.MinDistance or 15
	local maxDistance = math.max(minDistance, config.MaxDistance or 30)
	local distance = minDistance + rng:NextNumber() * (maxDistance - minDistance)
	local direction: Vector3
	if config.Behind then
		local back = -root.CFrame.LookVector
		local spread = (rng:NextNumber() - 0.5) * math.rad(60)
		direction = CFrame.Angles(0, spread, 0):VectorToWorldSpace(back)
	else
		local angle = rng:NextNumber() * math.pi * 2
		direction = Vector3.new(math.cos(angle), 0, math.sin(angle))
	end
	return root.Position + Vector3.new(direction.X, 0, direction.Z).Unit * distance
end

function Hallucination.SetSeed(_self: any, seed: number)
	rng = Rng.new(seed)
end

function Hallucination.SetEnabled(_self: any, value: boolean)
	enabled = value
end

function Hallucination.IsEnabled(_self: any): boolean
	return enabled
end

function Hallucination.Trigger(_self: any, player: Player, id: string, force: boolean?): (boolean, string?)
	assert(context, "Hallucination is not running")
	local moduleContext = ctx()
	local config = visions[id]
	if not config then
		return false, "UnknownVision"
	end
	if not enabled then
		return false, "Disabled"
	end
	if not moduleContext.GetModule("PlayerManager"):IsActive(player) then
		return false, "NotTracked"
	end
	if not force then
		if moduleContext.GetModule("Sanity"):Get(player) > (config.MaxSanity or 50) then
			return false, "TooSane"
		end
		local shown = lastShown[player]
		if shown and shown[id] and now - shown[id] < (config.Cooldown or 30) then
			return false, "Cooldown"
		end
	end

	local data: { [string]: any } = { Kind = config.Kind, Duration = config.Duration or 3 }
	if config.Kind == "Figure" then
		local root = rootOf(player)
		if not root then
			return false, "NoCharacter"
		end
		data.Folder = clientFolder
		data.Template = config.Template
		data.Position = placeFigure(root, config)
		data.VanishOnLook = config.VanishOnLook ~= false
	elseif config.Kind == "Sound" then
		if moduleContext.HasModule("Audio") and config.Sound then
			moduleContext.GetModule("Audio"):PlayFor(player, config.Sound)
		end
	elseif config.Kind == "Screen" then
		data.Effect = config.Effect or "Desaturate"
		data.Intensity = config.Intensity or 0.6
	else
		data.Data = config.Data
	end

	local shown = lastShown[player] or {}
	lastShown[player] = shown
	shown[id] = now
	if config.Kind ~= "Sound" then
		moduleContext.GetModule("RemoteManager"):FireClient("Hallucination.Show", player, id, data)
	end
	if (config.FearAmount or 0) > 0 and moduleContext.HasModule("Fear") then
		moduleContext.GetModule("Fear"):Add(player, config.FearAmount, "Hallucination")
	end
	moduleContext.Events:Publish("Hallucination.Shown", player, id)
	return true
end

-- One roll per player: pick an eligible vision by weight.
local function roll(player: Player)
	if rng:NextNumber() >= chance then
		return
	end
	local sanity = ctx().GetModule("Sanity"):Get(player)
	local shown = lastShown[player] or {}
	local weights: { [string]: number } = {}
	for id, config in visions do
		local fresh = not shown[id] or now - shown[id] >= (config.Cooldown or 30)
		if sanity <= (config.MaxSanity or 50) and fresh and (config.Weight or 1) > 0 then
			weights[id] = config.Weight or 1
		end
	end
	local id = rng:Weighted(weights)
	if id then
		Hallucination.Trigger(Hallucination, player, id)
	end
end

function Hallucination.Tick(_self: any, dt: number)
	if not context then
		return
	end
	now += dt
	elapsed += dt
	if elapsed < interval then
		return
	end
	elapsed = 0
	if not enabled then
		return
	end
	for _, player in ctx().GetModule("PlayerManager"):GetPlayers() do
		roll(player)
	end
end

function Hallucination.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	local s = moduleContext.Settings
	visions = s.Visions or {}
	enabled = s.Enabled ~= false
	interval = s.Interval or 20
	chance = if s.Chance ~= nil then s.Chance else 0.5
	clientFolder = s.ClientFolder or "HorrorKitHallucinations"
	onDepleted = s.OnDepleted
	elapsed = 0
	now = 0
	lastShown = {}
	rng = Rng.new(s.Seed or os.time())
	if onDepleted and not visions[onDepleted] then
		error(string.format("OnDepleted names unknown vision '%s'", onDepleted))
	end
	for id, config in visions do
		if config.Kind == "Figure" and not config.Template then
			error(string.format("Vision '%s' (Figure) needs a Template", id))
		end
		if config.Kind == "Sound" and not config.Sound then
			error(string.format("Vision '%s' (Sound) needs a Sound", id))
		end
	end

	moduleContext.GetModule("RemoteManager"):DeclareEvent("Hallucination.Show")
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Sanity.Depleted", function(player: Player)
		if onDepleted then
			Hallucination.Trigger(Hallucination, player, onDepleted, true)
		end
	end))
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Leaving", function(player: Player)
		lastShown[player] = nil
	end))
end

function Hallucination.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	local folder = ReplicatedStorage:FindFirstChild(clientFolder)
	for id, config in visions do
		if config.Kind == "Figure" and not (folder and folder:FindFirstChild(config.Template)) then
			moduleContext.Logger:Warn(
				"Vision '%s': template '%s' not found in ReplicatedStorage.%s",
				id,
				config.Template,
				clientFolder
			)
		end
		if config.Kind == "Sound" and not moduleContext.HasModule("Audio") then
			moduleContext.Logger:Warn("Vision '%s' plays a sound but Audio is not enabled", id)
		end
	end
	if moduleContext.Settings.AutoTick ~= false then
		moduleContext.Trove:Add(task.spawn(function()
			while true do
				Hallucination.Tick(Hallucination, task.wait(1))
			end
		end))
	end
end

function Hallucination.Destroy(_self: any)
	lastShown = {}
	context = nil
end

return Hallucination
