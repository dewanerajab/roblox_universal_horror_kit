--!strict
--[[
	Stealth (server, opt-in: Modules = { Stealth = true })
	Hiding spots and noise, connected to AI.

	Hiding: a place tagged HK_HidingSpot (capacity HK_Capacity, default 1).
	With Interaction enabled, also tag it HK_Interactable with
	HK_Action = "Hide": interacting hides the player there, interacting
	again (or moving the character away, or dying) unhides them.
	While hidden, AI cannot see or target the player (AI visibility filter),
	unless an entity is chasing that player and is within RevealDistance
	when they try to hide (then Hide fails with "Seen").
	The character gets the attribute HK_Hidden = true; moving or animating
	the character into the spot is up to the game (listen to Stealth.Hidden).

	Noise: stealth:MakeNoise(position, radius, source?) alerts every entity
	within radius (AI:Alert -> Search at that position).

	API: Hide(player, spotInstance) --> (ok, reason?), Unhide(player) --> ok,
	     IsHidden(player), GetSpot(player), GetOccupants(spotInstance),
	     MakeNoise(position, radius, source?) --> number of entities alerted
	Reasons: NotTracked, NoCharacter, NotASpot, Disabled, Full, TooFar, Seen
	Events: Stealth.Hidden(player, spot), Stealth.Revealed(player, spot, reason),
	        Stealth.Noise(position, radius, source)
	Remote to the owner: Stealth.Update(hidden)
	Settings: MaxHideDistance (10), RevealDistance (15), UnhideDistance (8)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)

local context: CoreTypes.ModuleContext? = nil
local hidden: { [Player]: any } = {}
local hiddenAt: { [Player]: Vector3 } = {}
local settings = { MaxHideDistance = 10, RevealDistance = 15, UnhideDistance = 8 }

local Stealth = {
	Name = "Stealth",
	Dependencies = { "PlayerManager", "MapRegistry", "RemoteManager" },
	OptionalDependencies = { "AI", "Entities", "Interaction" },
	SettingsSchema = Schema.Record({
		MaxHideDistance = Schema.Number({ Optional = true, Min = 1, Max = 100 }),
		RevealDistance = Schema.Number({ Optional = true, Min = 0, Max = 1000 }),
		UnhideDistance = Schema.Number({ Optional = true, Min = 1, Max = 1000 }),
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

local function setHiddenAttribute(player: Player, value: boolean)
	local character = player.Character
	if character then
		character:SetAttribute("HK_Hidden", value)
	end
end

function Stealth.IsHidden(_self: any, player: Player): boolean
	return hidden[player] ~= nil
end

function Stealth.GetSpot(_self: any, player: Player): any?
	return hidden[player]
end

function Stealth.GetOccupants(_self: any, spotInstance: Instance): { Player }
	local result = {}
	for player, spot in hidden do
		if spot.Instance == spotInstance then
			table.insert(result, player)
		end
	end
	return result
end

local function chasedClosely(player: Player): boolean
	local moduleContext = ctx()
	if not moduleContext.HasModule("AI") or not moduleContext.HasModule("Entities") then
		return false
	end
	local ai = moduleContext.GetModule("AI")
	local root = rootOf(player)
	for _, entity in moduleContext.GetModule("Entities"):GetAll() do
		local brain = ai:GetBrain(entity)
		if brain and brain.Data.Target == player and root then
			if ai:DistanceTo(entity, root.Position) <= settings.RevealDistance then
				return true
			end
		end
	end
	return false
end

function Stealth.Unhide(_self: any, player: Player, reason: string?): boolean
	local spot = hidden[player]
	if not spot then
		return false
	end
	hidden[player] = nil
	hiddenAt[player] = nil
	setHiddenAttribute(player, false)
	local moduleContext = ctx()
	moduleContext.Events:Publish("Stealth.Revealed", player, spot, reason or "Left")
	moduleContext.GetModule("RemoteManager"):FireClient("Stealth.Update", player, false)
	return true
end

function Stealth.Hide(_self: any, player: Player, spotInstance: Instance): (boolean, string?)
	assert(context, "Stealth is not running")
	local moduleContext = ctx()
	if not moduleContext.GetModule("PlayerManager"):IsActive(player) then
		return false, "NotTracked"
	end
	local root = rootOf(player)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not root or not humanoid or humanoid.Health <= 0 then
		return false, "NoCharacter"
	end
	local map = moduleContext.GetModule("MapRegistry")
	local spot = map:Find(spotInstance, "HidingSpot")
	if not spot then
		return false, "NotASpot"
	end
	if not map:IsEnabled(spot) then
		return false, "Disabled"
	end
	local capacity = spot.Instance:GetAttribute("HK_Capacity") or 1
	if hidden[player] ~= spot and #Stealth.GetOccupants(Stealth, spot.Instance) >= capacity then
		return false, "Full"
	end
	local position = map:GetPosition(spot)
	if not position or (position - root.Position).Magnitude > settings.MaxHideDistance then
		return false, "TooFar"
	end
	if chasedClosely(player) then
		return false, "Seen"
	end
	if hidden[player] then
		Stealth.Unhide(Stealth, player, "Moved")
	end
	hidden[player] = spot
	hiddenAt[player] = root.Position
	setHiddenAttribute(player, true)
	moduleContext.Events:Publish("Stealth.Hidden", player, spot)
	moduleContext.GetModule("RemoteManager"):FireClient("Stealth.Update", player, true)
	return true
end

function Stealth.MakeNoise(_self: any, position: Vector3, radius: number, source: any?): number
	assert(context, "Stealth is not running")
	local moduleContext = ctx()
	moduleContext.Events:Publish("Stealth.Noise", position, radius, source)
	if not moduleContext.HasModule("AI") or not moduleContext.HasModule("Entities") then
		return 0
	end
	local ai = moduleContext.GetModule("AI")
	local alerted = 0
	for _, entity in moduleContext.GetModule("Entities"):GetAll() do
		if ai:DistanceTo(entity, position) <= radius and ai:Alert(entity, position) then
			alerted += 1
		end
	end
	return alerted
end

-- Unhides players whose character moved away from where they hid.
function Stealth.Check(_self: any)
	for player in table.clone(hidden) do
		local root = rootOf(player)
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if not root or not humanoid or humanoid.Health <= 0 then
			Stealth.Unhide(Stealth, player, "Died")
		elseif (root.Position - hiddenAt[player]).Magnitude > settings.UnhideDistance then
			Stealth.Unhide(Stealth, player, "Moved")
		end
	end
end

function Stealth.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	hidden = {}
	hiddenAt = {}
	local s = moduleContext.Settings
	settings.MaxHideDistance = s.MaxHideDistance or 10
	settings.RevealDistance = s.RevealDistance or 15
	settings.UnhideDistance = s.UnhideDistance or 8

	moduleContext.GetModule("RemoteManager"):DeclareEvent("Stealth.Update")
	local events = moduleContext.Events
	moduleContext.Trove:Add(events:Subscribe("Player.Leaving", function(player: Player)
		hidden[player] = nil
		hiddenAt[player] = nil
	end))
	moduleContext.Trove:Add(events:Subscribe("Player.CharacterAdded", function(player: Player)
		if hidden[player] then
			Stealth.Unhide(Stealth, player, "Respawned")
		end
	end))
	moduleContext.Trove:Add(events:Subscribe("Combat.PlayerDied", function(player: Player)
		Stealth.Unhide(Stealth, player, "Died")
	end))

	if moduleContext.HasModule("AI") then
		moduleContext.Trove:Add(moduleContext.GetModule("AI"):AddVisibilityFilter(function(_entity, player: Player)
			return hidden[player] == nil
		end))
	end
	if moduleContext.HasModule("Interaction") then
		moduleContext.GetModule("Interaction"):RegisterAction("Hide", {
			Handler = function(player: Player, object: any)
				if hidden[player] and hidden[player].Instance == object.Instance then
					Stealth.Unhide(Stealth, player, "Left")
				else
					Stealth.Hide(Stealth, player, object.Instance)
				end
			end,
		})
	end
end

function Stealth.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	moduleContext.Trove:Add(task.spawn(function()
		while true do
			task.wait(0.5)
			Stealth.Check(Stealth)
		end
	end))
end

function Stealth.Destroy(_self: any)
	hidden = {}
	hiddenAt = {}
	context = nil
end

return Stealth
