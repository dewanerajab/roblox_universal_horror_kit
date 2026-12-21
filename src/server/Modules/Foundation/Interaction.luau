--!strict
--[[
	Interaction (server, opt-in: Modules = { Interaction = true })
	Server-authoritative interaction foundation for HK_Interactable objects.

	Input paths (both end in TryInteract on the server):
	  - ProximityPrompt.Triggered (prompts created automatically when
	    CreatePrompts is true; Roblox reports the triggering player)
	  - RemoteEvent "Interaction.Request"(instance) for custom client input

	Server checks, in order: player tracked and alive, instance is a tracked
	and enabled Interactable, player within HK_MaxDistance (+ tolerance),
	per-player cooldown, action registered, action CanInteract. The client
	never decides the outcome.

	Other modules register what an action does (Dependencies = { "Interaction" }):

		function Doors:Init(context)
			context.GetModule("Interaction"):RegisterAction("OpenDoor", {
				CanInteract = function(player, object) return true end,  -- optional
				Handler = function(player, object) ... end,
			})
		end

	The map designer then tags a part HK_Interactable with HK_Action = "OpenDoor".

	Settings (ModuleSettings.Interaction):
		DefaultMaxDistance  number (default 10)
		DistanceTolerance   number added for latency (default 2)
		DefaultCooldown     seconds (default 0.5)
		CreatePrompts       boolean (default true)

	Events published:
		Interaction.Performed(player, object, action)
		Interaction.Rejected(player, instance, reason)
	Remote to the client: "Interaction.Result"(instance, ok, reason?)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)

export type Action = {
	Handler: (player: Player, object: any) -> ...any,
	CanInteract: ((player: Player, object: any) -> (boolean, string?))?,
}

local context: CoreTypes.ModuleContext? = nil
local actions: { [string]: Action } = {}
local lastUse: { [Player]: { [Instance]: number } } = {}
local prompts: { [Instance]: ProximityPrompt } = {}
local clock: () -> number = os.clock
local settings = {
	DefaultMaxDistance = 10,
	DistanceTolerance = 2,
	DefaultCooldown = 0.5,
	CreatePrompts = true,
}

local Interaction = {
	Name = "Interaction",
	Dependencies = { "MapRegistry", "PlayerManager", "RemoteManager" },
	SettingsSchema = Schema.Record({
		DefaultMaxDistance = Schema.Number({ Optional = true, Min = 1, Max = 100 }),
		DistanceTolerance = Schema.Number({ Optional = true, Min = 0, Max = 20 }),
		DefaultCooldown = Schema.Number({ Optional = true, Min = 0, Max = 60 }),
		CreatePrompts = Schema.Boolean({ Optional = true }),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

-- For tests: replace the clock used for cooldowns.
function Interaction.SetClock(_self: any, newClock: () -> number)
	clock = newClock
end

function Interaction.RegisterAction(_self: any, name: string, action: Action)
	assert(context, "Interaction is not running")
	assert(type(name) == "string" and #name > 0, "Action name must be a non-empty string")
	assert(type(action) == "table" and type(action.Handler) == "function", "Action needs a Handler function")
	assert(actions[name] == nil, "Action '" .. name .. "' is already registered")
	actions[name] = action
end

function Interaction.HasAction(_self: any, name: string): boolean
	return actions[name] ~= nil
end

local function characterRoot(player: Player): BasePart?
	local character = player.Character
	if not character then
		return nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.Health <= 0 then
		return nil
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root
	end
	return nil
end

--[[
	Validates and performs an interaction. Returns (true) or (false, reason).
	Reasons: NotTracked, NotInteractable, Disabled, NoCharacter, TooFar,
	Cooldown, UnknownAction, Denied, HandlerError.
]]
function Interaction.TryInteract(_self: any, player: Player, instance: any): (boolean, string?)
	assert(context, "Interaction is not running")
	local moduleContext = ctx()
	local map = moduleContext.GetModule("MapRegistry")

	local function finish(ok: boolean, reason: string?, object: any?): (boolean, string?)
		if typeof(instance) == "Instance" then
			moduleContext.GetModule("RemoteManager"):FireClient("Interaction.Result", player, instance, ok, reason)
		end
		if ok then
			moduleContext.Events:Publish(
				"Interaction.Performed",
				player,
				object,
				object.Instance:GetAttribute("HK_Action")
			)
		else
			moduleContext.Logger:Debug("%s interaction rejected: %s", player.Name, tostring(reason))
			moduleContext.Events:Publish("Interaction.Rejected", player, instance, reason)
		end
		return ok, reason
	end

	if not moduleContext.GetModule("PlayerManager"):IsActive(player) then
		return finish(false, "NotTracked")
	end
	local object = if typeof(instance) == "Instance" then map:Find(instance, "Interactable") else nil
	if not object then
		return finish(false, "NotInteractable")
	end
	if not map:IsEnabled(object) then
		return finish(false, "Disabled")
	end
	local root = characterRoot(player)
	if not root then
		return finish(false, "NoCharacter")
	end
	local position = map:GetPosition(object)
	local maxDistance = (object.Instance:GetAttribute("HK_MaxDistance") or settings.DefaultMaxDistance)
		+ settings.DistanceTolerance
	if not position or (root.Position - position).Magnitude > maxDistance then
		return finish(false, "TooFar")
	end
	local now = clock()
	local cooldown = object.Instance:GetAttribute("HK_Cooldown") or settings.DefaultCooldown
	local uses = lastUse[player] or {}
	lastUse[player] = uses
	local last = uses[object.Instance]
	if last and now - last < cooldown then
		return finish(false, "Cooldown")
	end
	local actionName = object.Instance:GetAttribute("HK_Action")
	local action = actions[actionName]
	if not action then
		moduleContext.Logger:Warn(
			"No action registered for HK_Action '%s' on %s",
			tostring(actionName),
			object.Instance:GetFullName()
		)
		return finish(false, "UnknownAction")
	end
	if action.CanInteract then
		local allowed, why = action.CanInteract(player, object)
		if not allowed then
			return finish(false, why or "Denied")
		end
	end
	uses[object.Instance] = now
	local ok, err = xpcall(action.Handler, debug.traceback, player, object)
	if not ok then
		moduleContext.Logger:Error("Action '%s' failed: %s", tostring(actionName), tostring(err))
		return finish(false, "HandlerError")
	end
	return finish(true, nil, object)
end

local function createPrompt(object: any)
	local instance = object.Instance
	local parent: Instance? = nil
	if instance:IsA("BasePart") or instance:IsA("Attachment") then
		parent = instance
	elseif instance:IsA("Model") then
		parent = (instance :: Model).PrimaryPart
	end
	if not parent or prompts[instance] then
		return
	end
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "HK_Prompt"
	prompt.ActionText = instance:GetAttribute("HK_Prompt") or "Interact"
	prompt.ObjectText = instance.Name
	prompt.MaxActivationDistance = instance:GetAttribute("HK_MaxDistance") or settings.DefaultMaxDistance
	prompt.HoldDuration = instance:GetAttribute("HK_HoldDuration") or 0
	prompt.RequiresLineOfSight = false
	prompt.Triggered:Connect(function(player: Player)
		Interaction.TryInteract(Interaction, player, instance)
	end)
	prompt.Parent = parent
	prompts[instance] = prompt
end

local function removePrompt(object: any)
	local prompt = prompts[object.Instance]
	if prompt then
		prompts[object.Instance] = nil
		prompt:Destroy()
	end
end

function Interaction.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	actions = {}
	lastUse = {}
	prompts = {}
	local s = moduleContext.Settings
	settings = {
		DefaultMaxDistance = s.DefaultMaxDistance or 10,
		DistanceTolerance = s.DistanceTolerance or 2,
		DefaultCooldown = s.DefaultCooldown or 0.5,
		CreatePrompts = s.CreatePrompts ~= false,
	}

	local remotes = moduleContext.GetModule("RemoteManager")
	remotes:DeclareEvent("Interaction.Request", {
		ClientCanFire = true,
		Args = { Schema.Instance() },
		RateLimit = { Rate = 5, Burst = 10 },
	})
	remotes:DeclareEvent("Interaction.Result")
	remotes:OnServerEvent("Interaction.Request", function(player: Player, instance: Instance)
		Interaction.TryInteract(Interaction, player, instance)
	end)

	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Leaving", function(player: Player)
		lastUse[player] = nil
	end))
end

function Interaction.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	if not settings.CreatePrompts then
		return
	end
	local map = moduleContext.GetModule("MapRegistry")
	for _, object in map:GetAll("Interactable") do
		createPrompt(object)
	end
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Map.ObjectAdded", function(object: any)
		if object.Kind == "Interactable" then
			createPrompt(object)
		end
	end))
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Map.ObjectRemoved", function(object: any)
		if object.Kind == "Interactable" then
			removePrompt(object)
		end
	end))
end

function Interaction.Destroy(_self: any)
	for _, prompt in prompts do
		prompt:Destroy()
	end
	prompts = {}
	actions = {}
	lastUse = {}
	context = nil
end

return Interaction
