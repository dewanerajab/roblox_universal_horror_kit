--!strict
--[[
	Radio (server, opt-in: Modules = { Radio = true })
	One-way messages written by the game and sent to chosen players. It is not
	a chat channel: clients cannot send anything. How a message is shown is up to
	the game's client code.

	A message may be authentic (it reports something its sender really did) or
	a mimic. The server records which; clients receive the same remote with
	the same fields either way, never the origin and never a UserId. The one
	exception is opt-in: with MimicHintChance, that share of the mimics carries
	Hint = true, for a small visible tell. A modified client can read it too.

		radio:Send({
			To = { citra },                 -- { Player }; the sender is not added
			From = raka,                    -- Player, or a string such as "Posko"
			Text = "aku masih di {zone}",
			Values = { zone = "balai" },    -- string or Player per placeholder
			Mimic = true,                   -- default false
			Kind = "Delayed",               -- optional label for logs
		}) --> (ok, reason?)

	Player names are shown through GetLabel: the DisplayName, or a callsign
	("Regu 2", fixed per player for the session) with NameMode = "Callsign".

	Settings (ModuleSettings.Radio):
		NameMode        "DisplayName" (default) | "Callsign"
		CallsignFormat  string.format pattern (default "Regu %d")
		MimicHintChance share of mimics marked for the client, 0 to 1 (default 0)
		LogSize         records kept on the server (default 200)

	API: Send(message), GetLabel(player), GetLog() --> { record } (server only)
	Reasons: SenderGone, NoRecipients, MissingValue
	Event (server only): Radio.Sent(record) with
		{ From, SenderUserId?, Text, Mimic, Kind, To, At }
		SenderUserId is set only for authentic player messages.
	Remote: Radio.Message({ Id, From, Text, Hint? }); Id counts per recipient, so it
	        does not reveal messages sent to others.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Rng = require(HorrorKit.Utilities.Rng)
local Schema = require(HorrorKit.Utilities.Schema)

export type Message = {
	To: { Player },
	From: Player | string,
	Text: string,
	Values: { [string]: Player | string }?,
	Mimic: boolean?,
	Kind: string?,
}

export type Record = {
	From: string,
	SenderUserId: number?,
	Text: string,
	Mimic: boolean,
	Kind: string,
	To: { Player },
	At: number,
}

local context: CoreTypes.ModuleContext? = nil
local log: { Record } = {}
local callsigns: { [number]: number } = {}
local callsignCount = 0
local sentTo: { [Player]: number } = {}
local nameMode = "DisplayName"
local callsignFormat = "Regu %d"
local logSize = 200
local hintChance = 0
local rng = Rng.new(1)

local Radio = {
	Name = "Radio",
	Dependencies = { "PlayerManager", "RemoteManager" },
	SettingsSchema = Schema.Record({
		NameMode = Schema.Enum({ "DisplayName", "Callsign" }, { Optional = true }),
		CallsignFormat = Schema.String({ Optional = true, MinLength = 1, MaxLength = 40 }),
		MimicHintChance = Schema.Number({ Optional = true, Min = 0, Max = 1 }),
		LogSize = Schema.Number({ Optional = true, Integer = true, Min = 1, Max = 5000 }),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	assert(context, "Radio is not running")
	return context
end

local function callsignOf(player: Player): number
	local number = callsigns[player.UserId]
	if not number then
		callsignCount += 1
		number = callsignCount
		callsigns[player.UserId] = number
	end
	return number
end

function Radio.GetLabel(_self: any, player: Player): string
	if nameMode == "Callsign" then
		return string.format(callsignFormat, callsignOf(player))
	end
	return player.DisplayName
end

function Radio.Send(_self: any, message: Message): (boolean, string?)
	local moduleContext = ctx()
	local manager = moduleContext.GetModule("PlayerManager")
	local mimic = message.Mimic == true

	local from: string
	local senderUserId: number? = nil
	local sender = message.From
	if type(sender) == "string" then
		from = sender
	else
		if not manager:IsActive(sender) then
			return false, "SenderGone"
		end
		from = Radio.GetLabel(Radio, sender)
		senderUserId = if mimic then nil else sender.UserId
	end

	local values: { [string]: Player | string } = message.Values or {}
	local missing = false
	local text = string.gsub(message.Text, "{(%w+)}", function(key: string): string
		local value = values[key]
		if value == nil then
			missing = true
			return ""
		end
		return if type(value) == "string" then value else Radio.GetLabel(Radio, value)
	end)
	if missing then
		moduleContext.Logger:Warn("Radio text '%s' misses a value", message.Text)
		return false, "MissingValue"
	end

	local recipients: { Player } = {}
	for _, player in message.To do
		if manager:IsActive(player) and not table.find(recipients, player) then
			table.insert(recipients, player)
		end
	end
	if #recipients == 0 then
		return false, "NoRecipients"
	end

	local hint = if mimic and rng:NextNumber() < hintChance then true else nil
	local remotes = moduleContext.GetModule("RemoteManager")
	for _, player in recipients do
		local id = (sentTo[player] or 0) + 1
		sentTo[player] = id
		remotes:FireClient("Radio.Message", player, { Id = id, From = from, Text = text, Hint = hint })
	end
	local record: Record = {
		From = from,
		SenderUserId = senderUserId,
		Text = text,
		Mimic = mimic,
		Kind = message.Kind or "Message",
		To = recipients,
		At = os.clock(),
	}
	table.insert(log, record)
	if #log > logSize then
		table.remove(log, 1)
	end
	moduleContext.Events:Publish("Radio.Sent", record)
	return true, nil
end

function Radio.GetLog(_self: any): { Record }
	return table.clone(log)
end

function Radio.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	log = {}
	callsigns = {}
	callsignCount = 0
	sentTo = {}
	nameMode = moduleContext.Settings.NameMode or "DisplayName"
	callsignFormat = moduleContext.Settings.CallsignFormat or "Regu %d"
	hintChance = moduleContext.Settings.MimicHintChance or 0
	rng = Rng.new()
	logSize = moduleContext.Settings.LogSize or 200
	moduleContext.GetModule("RemoteManager"):DeclareEvent("Radio.Message")
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Joined", function(player: Player)
		callsignOf(player) -- numbered in join order
	end))
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Leaving", function(player: Player)
		sentTo[player] = nil
	end))
end

function Radio.Destroy(_self: any)
	log = {}
	sentTo = {}
	context = nil
end

return Radio
