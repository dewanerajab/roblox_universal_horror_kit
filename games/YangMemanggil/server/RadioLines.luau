--!strict
--[[
	RadioLines
	Casual "aku/kamu" radio lines in the approved style: lower case, no full
	stop, assembled from an optional opener, a body and an optional closer.
	Only text; who says it, to whom and whether it is true is decided by
	Chapter1. Never put directions for the players' task in a mimic line.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Rng = require(ReplicatedStorage.HorrorKit.Utilities.Rng)

-- { body, openers that fit, closers that fit }
type Line = { Body: string, Open: { string }, Close: { string } }

local function line(body: string, open: { string }?, close: { string }?): Line
	return { Body = body, Open = open or {}, Close = close or {} }
end

local POOLS: { [string]: { Line } } = {
	-- True: something the sender just did.
	Arrived = {
		line("aku udah di {place}", { "oke", "nah" }, { "ya", "nih" }),
		line("nyampe {place}", { "nah", "oke" }, { "nih" }),
	},
	RowDone = {
		line("{place} udah", { "oke", "nah" }, { "ya", "ya, lanjut" }),
	},
	Plates = {
		line("piringnya kelebihan satu, kufoto", { "eh", "hmm" }, { "ya" }),
	},
	Separated = {
		line("bentar aku nyusul", { "eh", "oke" }, { "ya" }),
		line("kalian di sebelah mana", { "eh", "hmm" }, { "ya" }),
	},
	Reunited = {
		line("nah ketemu"),
		line("oke aku bareng kalian", nil, { "ya" }),
	},
	Left = {
		line("aku keluar dulu", { "oke", "bentar" }, { "ya" }),
		line("di sini kosong, pindah", { "hmm", "oke" }, { "ya" }),
	},
	-- Mimic: was true minutes ago. Being late is its one and only oddity.
	Delayed = {
		line("aku masih di {place}", { "eh", "bentar" }, { "nih", "kok" }),
		line("nyampe {place}", { "nah", "oke" }, { "nih" }),
	},
	-- Solo play: from the boat, not from a teammate.
	SoloBoat = {
		line("mesinnya kumatikan dulu ya"),
		line("kamu udah balik? tadi kulihat kamu di dermaga"),
	},
}

local PART_CHANCE = 0.35 -- openers and closers are left out more often than not
local FORMAL_CHANCE = 0.12 -- even true messages are sometimes too formal

local RadioLines = {}

-- Returns the text and which body was used, so callers can avoid repeating it.
function RadioLines.Pick(rng: Rng.Rng, pool: string, avoid: string?): (string, string)
	local options: { Line } = {}
	for _, option in POOLS[pool] do
		if option.Body ~= avoid or #POOLS[pool] == 1 then
			table.insert(options, option)
		end
	end
	local chosen = rng:Pick(options) :: Line
	local text = chosen.Body
	if #chosen.Open > 0 and rng:NextNumber() < PART_CHANCE then
		text = (rng:Pick(chosen.Open) :: string) .. " " .. text
	end
	if #chosen.Close > 0 and rng:NextNumber() < PART_CHANCE then
		text = text .. " " .. (rng:Pick(chosen.Close) :: string)
	end
	if pool ~= "Delayed" and pool ~= "SoloBoat" and rng:NextNumber() < FORMAL_CHANCE then
		text = string.gsub(text, "udah", "sudah")
	end
	return text, chosen.Body
end

RadioLines.Pools = POOLS

-- What the figure in Familiar Stranger may say.
RadioLines.Stranger = table.freeze({
	"Lagi cari apa?",
	"Udah ketemu?",
	"Yang lain di mana?",
	"Kita tadi lewat sini, kan?",
})

return table.freeze(RadioLines)
