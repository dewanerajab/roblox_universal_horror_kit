--!strict
--[[
	Stamina (server, opt-in: Modules = { Stamina = true })  — Survival
	Server-authoritative sprinting. The client only asks to sprint
	("Stamina.Sprint"(true/false)); the server decides the WalkSpeed.

	While a player wants to sprint, is moving (Humanoid.MoveDirection) and
	has stamina, the server sets SprintSpeed and drains stamina. At 0 the
	player is exhausted and cannot sprint again until stamina reaches
	MinToSprint. Stamina regenerates after RegenDelay seconds without sprinting.

	API: stamina:Get/Set/Add/GetLevel (see MeterModule), stamina:SetSprinting(player, bool),
	     stamina:IsSprinting(player), stamina:IsExhausted(player)
	Events: Stamina.Changed/LevelChanged/ReachedMin/ReachedMax,
	        Stamina.SprintChanged(player, sprinting)
	Remotes: Stamina.Sprint(boolean) client -> server, Stamina.Update(value, level) to the owner

	Settings (ModuleSettings.Stamina): Max (100), Initial (100), Levels,
	TickInterval, AutoTick, Replicate, plus
		WalkSpeed 16, SprintSpeed 24, DrainPerSecond 20, RegenPerSecond 15,
		RegenDelay 1, MinToSprint 25
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local MeterModule = require(script.Parent.Parent.Parent.Core.MeterModule)
local Schema = require(ReplicatedStorage.HorrorKit.Utilities.Schema)

local wants: { [Player]: any } = {}
local active: { [Player]: any } = {}
local exhausted: { [Player]: any } = {}
local sinceSprint: { [Player]: number } = {}
local cfg = {
	WalkSpeed = 16,
	SprintSpeed = 24,
	DrainPerSecond = 20,
	RegenPerSecond = 15,
	RegenDelay = 1,
	MinToSprint = 25,
}

local function humanoidOf(player: Player): Humanoid?
	local character = player.Character
	return if character then character:FindFirstChildOfClass("Humanoid") else nil
end

local Stamina

local function setActive(player: Player, value: boolean)
	if (active[player] == true) == value then
		return
	end
	active[player] = value or nil
	local humanoid = humanoidOf(player)
	if humanoid then
		humanoid.WalkSpeed = if value then cfg.SprintSpeed else cfg.WalkSpeed
	end
	local context = Stamina.Context
	if context then
		context.Events:Publish("Stamina.SprintChanged", player, value)
	end
end

Stamina = MeterModule.create({
	Name = "Stamina",
	Dependencies = { "RemoteManager" },
	Defaults = {
		Max = 100,
		Initial = 100,
		Levels = {
			{ Name = "Exhausted", Min = 0 },
			{ Name = "Tired", Min = 25 },
			{ Name = "Rested", Min = 60 },
		},
	},
	ExtraSettings = {
		WalkSpeed = Schema.Number({ Optional = true, Min = 0, Max = 1000 }),
		SprintSpeed = Schema.Number({ Optional = true, Min = 0, Max = 1000 }),
		DrainPerSecond = Schema.Number({ Optional = true, Min = 0, Max = 1000 }),
		RegenPerSecond = Schema.Number({ Optional = true, Min = 0, Max = 1000 }),
		RegenDelay = Schema.Number({ Optional = true, Min = 0, Max = 60 }),
		MinToSprint = Schema.Number({ Optional = true, Min = 0 }),
	},
	OnInit = function(module, context)
		local s = context.Settings
		cfg.WalkSpeed = s.WalkSpeed or 16
		cfg.SprintSpeed = s.SprintSpeed or 24
		cfg.DrainPerSecond = s.DrainPerSecond or 20
		cfg.RegenPerSecond = s.RegenPerSecond or 15
		cfg.RegenDelay = s.RegenDelay or 1
		cfg.MinToSprint = s.MinToSprint or 25
		wants, active, exhausted, sinceSprint = {}, {}, {}, {}
		local remotes = context.GetModule("RemoteManager")
		remotes:DeclareEvent("Stamina.Sprint", {
			ClientCanFire = true,
			Args = { Schema.Boolean() },
			RateLimit = { Rate = 10, Burst = 15 },
		})
		remotes:OnServerEvent("Stamina.Sprint", function(player: Player, value: boolean)
			module:SetSprinting(player, value)
		end)
		context.Trove:Add(context.Events:Subscribe("Player.Leaving", function(player: Player)
			wants[player], active[player], exhausted[player], sinceSprint[player] = nil, nil, nil, nil
		end))
		context.Trove:Add(context.Events:Subscribe("Player.CharacterAdded", function(player: Player)
			active[player] = nil
		end))
	end,
	OnTick = function(module, player, dt)
		local value = module.Meter:Get(player) or 0
		if exhausted[player] and value >= cfg.MinToSprint then
			exhausted[player] = nil
		end
		local humanoid = humanoidOf(player)
		local moving = humanoid ~= nil and humanoid.Health > 0 and humanoid.MoveDirection.Magnitude > 0.1
		local sprint = wants[player] == true and moving and not exhausted[player] and value > 0
		setActive(player, sprint)
		if sprint then
			sinceSprint[player] = 0
			local new = module.Meter:Add(player, -cfg.DrainPerSecond * dt, "Sprint")
			if new and new <= 0 then
				exhausted[player] = true
				setActive(player, false)
			end
		else
			local since = (sinceSprint[player] or math.huge) + dt
			sinceSprint[player] = since
			if since >= cfg.RegenDelay and value < module.Meter.Max then
				module.Meter:Add(player, cfg.RegenPerSecond * dt, "Regen")
			end
		end
	end,
})

function Stamina.SetSprinting(self: any, player: Player, value: boolean)
	if not self.Meter or self.Meter:Get(player) == nil then
		return
	end
	wants[player] = value == true or nil
	if not value then
		setActive(player, false)
	end
end

function Stamina.IsSprinting(_self: any, player: Player): boolean
	return active[player] == true
end

function Stamina.IsExhausted(_self: any, player: Player): boolean
	return exhausted[player] == true
end

return Stamina
