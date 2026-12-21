--!strict
--[[
	Puzzle (server, opt-in: Modules = { Puzzle = true })
	Server-checked puzzles. Answers never leave the server.

		ModuleSettings = {
			Puzzle = {
				Puzzles = {
					Safe = { Type = "Code", Code = "4815", MaxAttempts = 3, LockoutTime = 30 },
					Organ = { Type = "Sequence", Sequence = { "C", "E", "G" } },
					Gate = { Type = "Item", Item = "GateKey", ConsumeItem = true },
					Mirror = { Type = "Mirror" },   -- custom type, see RegisterType
				},
			},
		}

	Built-in types:
	  Code      input must equal Code exactly
	  Sequence  inputs must arrive in order; a wrong one restarts the sequence
	            (progress is shared by everyone, so co-op players can split it)
	  Item      the player must have Item (Inventory); ConsumeItem removes it
	Custom: puzzle:RegisterType("Mirror", function(state, player, input) return "Solved" | "Progress" | "Wrong" end)
	where state = { Id, Config, Progress, Data }.

	Wrong answers count per player; after MaxAttempts the player is locked
	out for LockoutTime seconds (default 30).

	Input paths:
	  - remote "Puzzle.Submit"(puzzleId, input) from the client (keypad UI)
	  - Interaction (when enabled): a part tagged HK_Interactable with
	    HK_Action = "PuzzleStep" and HK_Puzzle with HK_PuzzleId and HK_Step
	    submits HK_Step; HK_Action = "PuzzleItem" submits for Item puzzles
	  - puzzle:Submit(player, id, input) from server code

	Results: Solved, Progress, Wrong, LockedOut, AlreadySolved, UnknownPuzzle,
	         NotTracked, NoItem, BadInput
	API: Submit(player, id, input) --> (solved, result), Solve(id, player?), Reset(id),
	     IsSolved(id), GetProgress(id), RegisterType(name, fn), SetClock(fn)
	Events: Puzzle.Solved(id, player?), Puzzle.Progress(id, player, progress),
	        Puzzle.Failed(id, player, result), Puzzle.Reset(id)
	Remotes: Puzzle.Result(id, result) to the submitting player,
	         Puzzle.Solved(id) to every client
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)

export type PuzzleState = {
	Id: string,
	Config: { [string]: any },
	Solved: boolean,
	Progress: number,
	Data: { [string]: any },
}
export type Checker = (state: PuzzleState, player: Player, input: string) -> string

local context: CoreTypes.ModuleContext? = nil
local puzzles: { [string]: PuzzleState } = {}
local types: { [string]: Checker } = {}
local failures: { [Player]: { [string]: { count: number, lockedUntil: number? } } } = {}
local clock: () -> number = os.clock

local Puzzle = {
	Name = "Puzzle",
	Dependencies = { "PlayerManager", "RemoteManager", "MapRegistry" },
	OptionalDependencies = { "Inventory", "Interaction" },
	SettingsSchema = Schema.Record({
		Puzzles = Schema.Map(
			Schema.String({ MinLength = 1, MaxLength = 64 }),
			Schema.Record({
				Type = Schema.String({ MinLength = 1 }),
				Code = Schema.String({ Optional = true, MinLength = 1, MaxLength = 64 }),
				Sequence = Schema.Array(Schema.String({ MinLength = 1, MaxLength = 64 }), { Optional = true }),
				Item = Schema.String({ Optional = true, MinLength = 1 }),
				ConsumeItem = Schema.Boolean({ Optional = true }),
				MaxAttempts = Schema.Number({ Optional = true, Integer = true, Min = 1, Max = 1000 }),
				LockoutTime = Schema.Number({ Optional = true, Min = 0, Max = 3600 }),
			}, { AllowExtra = true }),
			{ Optional = true }
		),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	return context :: CoreTypes.ModuleContext
end

local BUILTIN: { [string]: Checker } = {
	Code = function(state, _player, input)
		return if input == state.Config.Code then "Solved" else "Wrong"
	end,
	Sequence = function(state, _player, input)
		local sequence: { string } = state.Config.Sequence
		if input == sequence[state.Progress + 1] then
			state.Progress += 1
			return if state.Progress >= #sequence then "Solved" else "Progress"
		end
		-- A wrong input restarts; it may itself be the first step.
		state.Progress = if input == sequence[1] then 1 else 0
		return "Wrong"
	end,
	Item = function(state, player, _input)
		local moduleContext = ctx()
		if not moduleContext.HasModule("Inventory") then
			return "NoItem"
		end
		local inventory = moduleContext.GetModule("Inventory")
		local item = state.Config.Item
		if not inventory:Has(player, item) then
			return "NoItem"
		end
		if state.Config.ConsumeItem then
			inventory:Remove(player, item, 1)
		end
		return "Solved"
	end,
}

function Puzzle.SetClock(_self: any, newClock: () -> number)
	clock = newClock
end

function Puzzle.RegisterType(_self: any, name: string, checker: Checker)
	assert(type(checker) == "function", "RegisterType needs a checker function")
	assert(types[name] == nil, "Puzzle type '" .. name .. "' already exists")
	types[name] = checker
end

function Puzzle.IsSolved(_self: any, id: string): boolean
	local state = puzzles[id]
	return state ~= nil and state.Solved
end

function Puzzle.GetProgress(_self: any, id: string): number?
	local state = puzzles[id]
	return if state then state.Progress else nil
end

local function markSolved(state: PuzzleState, player: Player?)
	state.Solved = true
	local moduleContext = ctx()
	moduleContext.Events:Publish("Puzzle.Solved", state.Id, player)
	moduleContext.GetModule("RemoteManager"):FireAllClients("Puzzle.Solved", state.Id)
end

function Puzzle.Solve(_self: any, id: string, player: Player?): boolean
	local state = puzzles[id]
	if not state or state.Solved then
		return false
	end
	markSolved(state, player)
	return true
end

function Puzzle.Reset(_self: any, id: string): boolean
	local state = puzzles[id]
	if not state then
		return false
	end
	state.Solved = false
	state.Progress = 0
	state.Data = {}
	for _, perPuzzle in failures do
		perPuzzle[id] = nil
	end
	ctx().Events:Publish("Puzzle.Reset", id)
	return true
end

local function attempt(player: Player, id: string, input: any): (boolean, string)
	local moduleContext = ctx()
	local state = puzzles[id]
	if not state then
		return false, "UnknownPuzzle"
	end
	if not moduleContext.GetModule("PlayerManager"):IsActive(player) then
		return false, "NotTracked"
	end
	if state.Solved then
		return false, "AlreadySolved"
	end
	if type(input) ~= "string" or #input > 64 then
		return false, "BadInput"
	end
	local perPlayer = failures[player] or {}
	failures[player] = perPlayer
	local record = perPlayer[id] or { count = 0 }
	perPlayer[id] = record
	local now = clock()
	if record.lockedUntil then
		if now < record.lockedUntil then
			return false, "LockedOut"
		end
		record.lockedUntil = nil
		record.count = 0
	end

	local checker = types[state.Config.Type]
	local ok, result = xpcall(checker, debug.traceback, state, player, input)
	if not ok then
		moduleContext.Logger:Error("Puzzle '%s' checker failed: %s", id, tostring(result))
		return false, "Wrong"
	end
	if result == "Solved" then
		record.count = 0
		markSolved(state, player)
		return true, "Solved"
	elseif result == "Progress" then
		moduleContext.Events:Publish("Puzzle.Progress", id, player, state.Progress)
		return false, "Progress"
	end
	if result == "Wrong" then
		record.count += 1
		local maxAttempts = state.Config.MaxAttempts
		if maxAttempts and record.count >= maxAttempts then
			record.lockedUntil = now + (state.Config.LockoutTime or 30)
		end
	end
	moduleContext.Events:Publish("Puzzle.Failed", id, player, result)
	return false, result
end

-- Checks an input. Returns (solved, result) and tells the player the result.
function Puzzle.Submit(_self: any, player: Player, id: string, input: any): (boolean, string)
	assert(context, "Puzzle is not running")
	local solved, result = attempt(player, id, input)
	if puzzles[id] then
		ctx().GetModule("RemoteManager"):FireClient("Puzzle.Result", player, id, result)
	end
	return solved, result
end

local function puzzlePart(object: any): (string?, string?)
	local found = ctx().GetModule("MapRegistry"):Find(object.Instance, "Puzzle")
	if not found then
		return nil, nil
	end
	return found.Instance:GetAttribute("HK_PuzzleId"), found.Instance:GetAttribute("HK_Step")
end

local function registerActions(moduleContext: CoreTypes.ModuleContext)
	local interaction = moduleContext.GetModule("Interaction")
	interaction:RegisterAction("PuzzleStep", {
		CanInteract = function(_player: Player, object: any): (boolean, string?)
			local id, step = puzzlePart(object)
			return id ~= nil and step ~= nil, "NotAPuzzleStep"
		end,
		Handler = function(player: Player, object: any)
			local id, step = puzzlePart(object)
			Puzzle.Submit(Puzzle, player, id :: string, step)
		end,
	})
	interaction:RegisterAction("PuzzleItem", {
		CanInteract = function(_player: Player, object: any): (boolean, string?)
			local id = puzzlePart(object)
			return id ~= nil, "NotAPuzzle"
		end,
		Handler = function(player: Player, object: any)
			local id = puzzlePart(object)
			Puzzle.Submit(Puzzle, player, id :: string, "")
		end,
	})
end

function Puzzle.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	types = table.clone(BUILTIN)
	puzzles = {}
	failures = {}
	for id, config in moduleContext.Settings.Puzzles or {} do
		if config.Type == "Code" and not config.Code then
			error("Puzzle '" .. id .. "' (Code) needs Code")
		elseif config.Type == "Sequence" and (not config.Sequence or #config.Sequence == 0) then
			error("Puzzle '" .. id .. "' (Sequence) needs a non-empty Sequence")
		elseif config.Type == "Item" and not config.Item then
			error("Puzzle '" .. id .. "' (Item) needs Item")
		end
		puzzles[id] = { Id = id, Config = config, Solved = false, Progress = 0, Data = {} }
	end

	local remotes = moduleContext.GetModule("RemoteManager")
	remotes:DeclareEvent("Puzzle.Submit", {
		ClientCanFire = true,
		Args = { Schema.String({ MinLength = 1, MaxLength = 64 }), Schema.String({ MaxLength = 64 }) },
		RateLimit = { Rate = 2, Burst = 4 },
	})
	remotes:DeclareEvent("Puzzle.Result")
	remotes:DeclareEvent("Puzzle.Solved")
	remotes:OnServerEvent("Puzzle.Submit", function(player: Player, id: string, input: string)
		Puzzle.Submit(Puzzle, player, id, input)
	end)
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Leaving", function(player: Player)
		failures[player] = nil
	end))
	if moduleContext.HasModule("Interaction") then
		registerActions(moduleContext)
	end
end

function Puzzle.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	-- Custom types are registered during other modules' Init.
	for id, state in puzzles do
		if not types[state.Config.Type] then
			error("Puzzle '" .. id .. "' uses unknown type '" .. tostring(state.Config.Type) .. "'")
		end
	end
	for _, object in moduleContext.GetModule("MapRegistry"):GetAll("Puzzle") do
		local id = object.Instance:GetAttribute("HK_PuzzleId")
		if id and not puzzles[id] then
			moduleContext.Logger:Warn("%s has unknown HK_PuzzleId '%s'", object.Instance:GetFullName(), tostring(id))
		end
	end
end

function Puzzle.Destroy(_self: any)
	puzzles = {}
	failures = {}
	context = nil
end

return Puzzle
