--!strict
--[[
	Evidence (server, opt-in: Modules = { Evidence = true })
	Investigation gameplay: a hidden answer (the "kind" of haunting, killer,
	creature...) leaves some types of evidence. Players find evidence, the
	team journal narrows down the possible kinds, and the team makes a guess.

		ModuleSettings = {
			Evidence = {
				Types = { "ColdSpot", "Residue", "Voices", "Prints", "Static" },
				Kinds = {
					Shade = { "ColdSpot", "Prints", "Static" },
					Hollow = { "Residue", "Voices", "Static" },
					Mimic = { "ColdSpot", "Voices", "Prints" },
				},
				MaxGuesses = 1,
				ChooseOn = "Session",     -- "Start" | "Session" (new answer each session/round)
				Seed = nil,               -- optional, for a fixed answer order
			},
		}

	The answer stays on the server; clients only see the journal
	("Evidence.Update"(journal)) until the case is solved or failed.

	Finding evidence:
	  - Interaction: a part tagged HK_Interactable (HK_Action = "Investigate")
	    and HK_EvidenceSpot (HK_Evidence = "<type>"). Investigating finds the
	    evidence only when the answer has that type.
	  - evidence:Collect(player, type) from your own tools (e.g. a
	    thermometer item) after your own checks.

	Journal: { Found = {types}, RuledOut = {types}, Possible = {kinds},
	           GuessesLeft, Status = "Open" | "Solved" | "Failed", Answer? }
	Players can rule types out (shared): remote "Evidence.RuleOut"(type, bool).
	Guess: remote "Evidence.Guess"(kind) or evidence:Guess(player, kind).

	API: Investigate(player, spotInstance) --> (found, reason?), Collect(player, type) --> (ok, reason?),
	     Guess(player, kind) --> (correct, reason?), RuleOut(type, bool), GetJournal(),
	     GetPossibleKinds(), GetAnswer(), SetAnswer(kind), NewCase(kind?)
	Reasons: NotASpot, Nothing, AlreadyFound, UnknownType, UnknownKind, Closed, NoGuessesLeft, Wrong
	Events: Evidence.CaseOpened(), Evidence.Found(type, player), Evidence.WrongGuess(kind, player),
	        Evidence.Solved(kind, player), Evidence.Failed(answer)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)
local Rng = require(HorrorKit.Utilities.Rng)

local context: CoreTypes.ModuleContext? = nil
local types: { string } = {}
local kinds: { [string]: { string } } = {}
local answer: string? = nil
local found: { [string]: boolean } = {}
local ruledOut: { [string]: boolean } = {}
local guessesLeft = 1
local maxGuesses = 1
local status = "Open"
local rng = Rng.new(1)
local chooseOn = "Session"

local Evidence = {
	Name = "Evidence",
	Dependencies = { "PlayerManager", "RemoteManager", "MapRegistry" },
	OptionalDependencies = { "Interaction" },
	SettingsSchema = Schema.Record({
		Types = Schema.Array(Schema.String({ MinLength = 1, MaxLength = 64 })),
		Kinds = Schema.Map(Schema.String({ MinLength = 1, MaxLength = 64 }), Schema.Array(Schema.String())),
		MaxGuesses = Schema.Number({ Optional = true, Integer = true, Min = 1, Max = 100 }),
		ChooseOn = Schema.Enum({ "Start", "Session" }, { Optional = true }),
		Seed = Schema.Number({ Optional = true, Integer = true }),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

local function sortedKeys(set: { [string]: boolean }): { string }
	local list = {}
	for key in set do
		table.insert(list, key)
	end
	table.sort(list)
	return list
end

function Evidence.GetPossibleKinds(_self: any): { string }
	local result = {}
	for kind, list in kinds do
		local ok = true
		for evidence in found do
			if not table.find(list, evidence) then
				ok = false
			end
		end
		for evidence in ruledOut do
			if table.find(list, evidence) then
				ok = false
			end
		end
		if ok then
			table.insert(result, kind)
		end
	end
	table.sort(result)
	return result
end

function Evidence.GetJournal(_self: any): { [string]: any }
	return {
		Found = sortedKeys(found),
		RuledOut = sortedKeys(ruledOut),
		Possible = Evidence.GetPossibleKinds(Evidence),
		GuessesLeft = guessesLeft,
		Status = status,
		Answer = if status ~= "Open" then answer else nil,
	}
end

local function broadcast()
	ctx().GetModule("RemoteManager"):FireAllClients("Evidence.Update", Evidence.GetJournal(Evidence))
end

function Evidence.GetAnswer(_self: any): string?
	return answer
end

function Evidence.NewCase(_self: any, kind: string?)
	local names = {}
	for name in kinds do
		table.insert(names, name)
	end
	table.sort(names)
	answer = kind or rng:Pick(names)
	found, ruledOut = {}, {}
	guessesLeft = maxGuesses
	status = "Open"
	ctx().Events:Publish("Evidence.CaseOpened")
	broadcast()
end

function Evidence.SetAnswer(_self: any, kind: string)
	assert(kinds[kind], "Unknown kind '" .. tostring(kind) .. "'")
	Evidence.NewCase(Evidence, kind)
end

function Evidence.Collect(_self: any, player: Player?, evidence: string): (boolean, string?)
	assert(context, "Evidence is not running")
	if not table.find(types, evidence) then
		return false, "UnknownType"
	end
	if status ~= "Open" or not answer then
		return false, "Closed"
	end
	if not table.find(kinds[answer], evidence) then
		return false, "Nothing"
	end
	if found[evidence] then
		return false, "AlreadyFound"
	end
	found[evidence] = true
	ruledOut[evidence] = nil
	ctx().Events:Publish("Evidence.Found", evidence, player)
	broadcast()
	return true
end

function Evidence.Investigate(_self: any, player: Player, spotInstance: Instance): (boolean, string?)
	local spot = ctx().GetModule("MapRegistry"):Find(spotInstance, "EvidenceSpot")
	if not spot then
		return false, "NotASpot"
	end
	return Evidence.Collect(Evidence, player, spot.Instance:GetAttribute("HK_Evidence"))
end

function Evidence.RuleOut(_self: any, evidence: string, value: boolean): boolean
	if not table.find(types, evidence) or found[evidence] or status ~= "Open" then
		return false
	end
	if value then
		ruledOut[evidence] = true
	else
		(ruledOut :: any)[evidence] = nil
	end
	broadcast()
	return true
end

function Evidence.Guess(_self: any, player: Player?, kind: string): (boolean, string?)
	assert(context, "Evidence is not running")
	local moduleContext = ctx()
	if not kinds[kind] then
		return false, "UnknownKind"
	end
	if status ~= "Open" then
		return false, "Closed"
	end
	if guessesLeft <= 0 then
		return false, "NoGuessesLeft"
	end
	guessesLeft -= 1
	if kind == answer then
		status = "Solved"
		moduleContext.Events:Publish("Evidence.Solved", kind, player)
		broadcast()
		return true
	end
	moduleContext.Events:Publish("Evidence.WrongGuess", kind, player)
	if guessesLeft <= 0 then
		status = "Failed"
		moduleContext.Events:Publish("Evidence.Failed", answer)
	end
	broadcast()
	return false, "Wrong"
end

function Evidence.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	local s = moduleContext.Settings
	types = s.Types
	kinds = s.Kinds
	maxGuesses = s.MaxGuesses or 1
	chooseOn = s.ChooseOn or "Session"
	rng = Rng.new(s.Seed or os.time())
	answer = nil
	found, ruledOut = {}, {}
	guessesLeft = maxGuesses
	status = "Open"
	for kind, list in kinds do
		for _, evidence in list do
			if not table.find(types, evidence) then
				error("Kind '" .. kind .. "' uses unknown evidence type '" .. evidence .. "'")
			end
		end
	end
	if next(kinds) == nil then
		error("Evidence needs at least one kind")
	end

	local remotes = moduleContext.GetModule("RemoteManager")
	remotes:DeclareEvent("Evidence.Update")
	remotes:DeclareEvent("Evidence.Guess", {
		ClientCanFire = true,
		Args = { Schema.String({ MinLength = 1, MaxLength = 64 }) },
		RateLimit = { Rate = 1, Burst = 2 },
	})
	remotes:DeclareEvent("Evidence.RuleOut", {
		ClientCanFire = true,
		Args = { Schema.String({ MinLength = 1, MaxLength = 64 }), Schema.Boolean() },
		RateLimit = { Rate = 4, Burst = 8 },
	})
	remotes:OnServerEvent("Evidence.Guess", function(player: Player, kind: string)
		Evidence.Guess(Evidence, player, kind)
	end)
	remotes:OnServerEvent("Evidence.RuleOut", function(_player: Player, evidence: string, value: boolean)
		Evidence.RuleOut(Evidence, evidence, value)
	end)
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Joined", function(player: Player)
		remotes:FireClient("Evidence.Update", player, Evidence.GetJournal(Evidence))
	end))
	if chooseOn == "Session" then
		moduleContext.Trove:Add(moduleContext.Events:Subscribe("Session.Started", function()
			Evidence.NewCase(Evidence)
		end))
	end
	if moduleContext.HasModule("Interaction") then
		moduleContext.GetModule("Interaction"):RegisterAction("Investigate", {
			Handler = function(player: Player, object: any)
				Evidence.Investigate(Evidence, player, object.Instance)
			end,
		})
	end
end

function Evidence.Start(_self: any, _moduleContext: CoreTypes.ModuleContext)
	if chooseOn == "Start" or answer == nil then
		Evidence.NewCase(Evidence)
	end
end

function Evidence.Destroy(_self: any)
	answer = nil
	context = nil
end

return Evidence
