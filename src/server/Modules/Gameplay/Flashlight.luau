--!strict
--[[
	Flashlight (server, opt-in: Modules = { Flashlight = true })  — Survival
	A battery-powered flashlight per player. The meter value is the battery
	charge. The client asks to switch it ("Flashlight.Toggle"(on)); the server
	creates a SpotLight named HK_Flashlight in the character (so every client
	sees it), drains the battery while it is on and switches it off at 0.

	API: flashlight:Get/Set/Add/GetLevel (see MeterModule),
	     flashlight:SetOn(player, on) --> (ok, reason?)  reasons: NotTracked, NoCharacter, Empty
	     flashlight:IsOn(player), flashlight:Recharge(player, amount)
	Events: Flashlight.Changed/LevelChanged/ReachedMin/ReachedMax,
	        Flashlight.Toggled(player, on)
	Remotes: Flashlight.Toggle(boolean) client -> server, Flashlight.Update(value, level)

	Settings (ModuleSettings.Flashlight): Max (100), Initial (100), Levels,
	TickInterval, AutoTick, Replicate, plus
		DrainPerSecond 1, Brightness 2, Range 40, Angle 45
	Example battery item (Inventory):
		inventory:RegisterUse("Battery", function(player) flashlight:Recharge(player, 50) end)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local MeterModule = require(script.Parent.Parent.Parent.Core.MeterModule)
local Schema = require(ReplicatedStorage.HorrorKit.Utilities.Schema)

local LIGHT_NAME = "HK_Flashlight"

local lights: { [Player]: SpotLight } = {}
local cfg = { DrainPerSecond = 1, Brightness = 2, Range = 40, Angle = 45 }

local Flashlight

local function lightParent(player: Player): Instance?
	local character = player.Character
	if not character then
		return nil
	end
	return character:FindFirstChild("Head") or character:FindFirstChild("HumanoidRootPart")
end

local function switchOff(player: Player)
	local light = lights[player]
	if not light then
		return
	end
	lights[player] = nil
	light:Destroy()
	local character = player.Character
	if character then
		character:SetAttribute("HK_FlashlightOn", false)
	end
	local context = Flashlight.Context
	if context then
		context.Events:Publish("Flashlight.Toggled", player, false)
	end
end

Flashlight = MeterModule.create({
	Name = "Flashlight",
	Dependencies = { "RemoteManager" },
	Defaults = {
		Max = 100,
		Initial = 100,
		Levels = {
			{ Name = "Empty", Min = 0 },
			{ Name = "Low", Min = 1 },
			{ Name = "Ok", Min = 25 },
			{ Name = "Full", Min = 75 },
		},
	},
	ExtraSettings = {
		DrainPerSecond = Schema.Number({ Optional = true, Min = 0, Max = 1000 }),
		Brightness = Schema.Number({ Optional = true, Min = 0, Max = 100 }),
		Range = Schema.Number({ Optional = true, Min = 0, Max = 60 }),
		Angle = Schema.Number({ Optional = true, Min = 0, Max = 180 }),
	},
	OnInit = function(module, context)
		local s = context.Settings
		cfg.DrainPerSecond = s.DrainPerSecond or 1
		cfg.Brightness = s.Brightness or 2
		cfg.Range = s.Range or 40
		cfg.Angle = s.Angle or 45
		lights = {}
		local remotes = context.GetModule("RemoteManager")
		remotes:DeclareEvent("Flashlight.Toggle", {
			ClientCanFire = true,
			Args = { Schema.Boolean() },
			RateLimit = { Rate = 4, Burst = 6 },
		})
		remotes:OnServerEvent("Flashlight.Toggle", function(player: Player, on: boolean)
			module:SetOn(player, on)
		end)
		context.Trove:Add(context.Events:Subscribe("Player.Leaving", switchOff))
		context.Trove:Add(context.Events:Subscribe("Player.CharacterAdded", function(player: Player)
			-- The old light died with the old character.
			lights[player] = nil
		end))
		context.Trove:Add(function()
			for player in table.clone(lights) do
				switchOff(player)
			end
		end)
	end,
	OnTick = function(module, player, dt)
		if not lights[player] then
			return
		end
		local value = module.Meter:Add(player, -cfg.DrainPerSecond * dt, "Drain")
		if not value or value <= 0 then
			switchOff(player)
		end
	end,
})

function Flashlight.SetOn(self: any, player: Player, on: boolean): (boolean, string?)
	local value = self.Meter and self.Meter:Get(player)
	if value == nil then
		return false, "NotTracked"
	end
	if not on then
		switchOff(player)
		return true
	end
	if lights[player] then
		return true
	end
	if value <= 0 then
		return false, "Empty"
	end
	local parent = lightParent(player)
	if not parent then
		return false, "NoCharacter"
	end
	local light = Instance.new("SpotLight")
	light.Name = LIGHT_NAME
	light.Brightness = cfg.Brightness
	light.Range = cfg.Range
	light.Angle = cfg.Angle
	light.Parent = parent
	lights[player] = light;
	(player.Character :: Model):SetAttribute("HK_FlashlightOn", true)
	self.Context.Events:Publish("Flashlight.Toggled", player, true)
	return true
end

function Flashlight.IsOn(_self: any, player: Player): boolean
	local light: any = lights[player]
	return light ~= nil
end

function Flashlight.Recharge(self: any, player: Player, amount: number): number?
	return self.Meter:Add(player, amount, "Recharge")
end

return Flashlight
