--!strict
--[[
	Jumpscare (server, opt-in: Modules = { Jumpscare = true })
	The server decides when a jumpscare happens; the client only presents it
	(JumpscareController). Jumpscares are data, defined in the profile:

		ModuleSettings = {
			Jumpscare = {
				MinInterval = 20,                       -- seconds between scares per player
				Definitions = {
					LockerFace = {
						Image = "rbxassetid://123",       -- optional full-screen image
						Sound = "rbxassetid://456",       -- optional sound
						Duration = 1.2,                   -- seconds on screen
						FearAmount = 35,                  -- added to Fear if enabled
						Volume = 1,
					},
				},
			},
		}

	Respects Settings.EnableJumpscares = false (every Trigger is refused), so
	one profile switch turns all jumpscares off (accessibility).

	API (Dependencies or OptionalDependencies = { "Jumpscare" }):
		jumpscare:Trigger(player, id, { Force = false }) --> (ok, reason?)
		jumpscare:TriggerMany(players, id)

	Reasons: Disabled, UnknownJumpscare, NotTracked, Cooldown.
	Events: Jumpscare.Triggered(player, id)
	Remote to the client: Jumpscare.Play(id, definition)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)

local ASSET = "^rbxassetid://%d+$"

local context: CoreTypes.ModuleContext? = nil
local definitions: { [string]: { [string]: any } } = {}
local lastScare: { [Player]: number } = {}
local minInterval = 20
local enabled = true
local clock: () -> number = os.clock

local Jumpscare = {
	Name = "Jumpscare",
	Dependencies = { "PlayerManager", "RemoteManager" },
	OptionalDependencies = { "Fear" },
	SettingsSchema = Schema.Record({
		MinInterval = Schema.Number({ Optional = true, Min = 0, Max = 3600 }),
		Definitions = Schema.Map(
			Schema.String({ MinLength = 1, MaxLength = 64 }),
			Schema.Record({
				Image = Schema.String({ Optional = true, Pattern = ASSET }),
				Sound = Schema.String({ Optional = true, Pattern = ASSET }),
				Duration = Schema.Number({ Optional = true, Min = 0.05, Max = 10 }),
				FearAmount = Schema.Number({ Optional = true, Min = 0, Max = 1000 }),
				Volume = Schema.Number({ Optional = true, Min = 0, Max = 10 }),
			}),
			{ Optional = true }
		),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

function Jumpscare.SetClock(_self: any, newClock: () -> number)
	clock = newClock
end

function Jumpscare.Has(_self: any, id: string): boolean
	return definitions[id] ~= nil
end

function Jumpscare.Trigger(_self: any, player: Player, id: string, options: { Force: boolean? }?): (boolean, string?)
	assert(context, "Jumpscare is not running")
	if not enabled then
		return false, "Disabled"
	end
	local definition = definitions[id]
	if not definition then
		return false, "UnknownJumpscare"
	end
	local moduleContext = ctx()
	if not moduleContext.GetModule("PlayerManager"):IsActive(player) then
		return false, "NotTracked"
	end
	local now = clock()
	local last = lastScare[player]
	local force = options ~= nil and options.Force == true
	if not force and last and now - last < minInterval then
		return false, "Cooldown"
	end
	lastScare[player] = now
	moduleContext.GetModule("RemoteManager"):FireClient("Jumpscare.Play", player, id, {
		Image = definition.Image,
		Sound = definition.Sound,
		Duration = definition.Duration or 1,
		Volume = definition.Volume or 1,
	})
	if definition.FearAmount and moduleContext.HasModule("Fear") then
		moduleContext.GetModule("Fear"):Add(player, definition.FearAmount, "Jumpscare")
	end
	moduleContext.Events:Publish("Jumpscare.Triggered", player, id)
	return true
end

-- Triggers for several players; returns the players that were scared.
function Jumpscare.TriggerMany(_self: any, players: { Player }, id: string): { Player }
	local scared = {}
	for _, player in players do
		if Jumpscare.Trigger(Jumpscare, player, id) then
			table.insert(scared, player)
		end
	end
	return scared
end

function Jumpscare.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	lastScare = {}
	definitions = moduleContext.Settings.Definitions or {}
	minInterval = moduleContext.Settings.MinInterval or 20
	enabled = true
	if moduleContext.Config then
		enabled = moduleContext.Config:Get("Settings.EnableJumpscares") ~= false
	end
	moduleContext.GetModule("RemoteManager"):DeclareEvent("Jumpscare.Play")
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Leaving", function(player: Player)
		lastScare[player] = nil
	end))
	if not enabled then
		moduleContext.Logger:Info("Jumpscares are disabled by Settings.EnableJumpscares")
	end
end

function Jumpscare.Destroy(_self: any)
	lastScare = {}
	context = nil
end

return Jumpscare
