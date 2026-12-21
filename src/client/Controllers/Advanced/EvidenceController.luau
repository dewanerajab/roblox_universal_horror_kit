--!strict
--[[
	EvidenceController (client)
	Keeps the team journal in client State "Evidence.Journal"
	({ Found, RuledOut, Possible, GuessesLeft, Status, Answer? }) and sends
	requests: controller:Guess(kind), controller:RuleOut(type, bool).
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CoreTypes = require(ReplicatedStorage.HorrorKit.Types.CoreTypes)

local context: CoreTypes.ModuleContext? = nil

local EvidenceController = {
	Name = "EvidenceController",
	Dependencies = { "RemoteClient" },
}

local function fire(name: string, ...: any): boolean
	if not context then
		return false
	end
	local client = context.GetModule("RemoteClient")
	if not client:Has(name) then
		return false
	end
	client:Fire(name, ...)
	return true
end

function EvidenceController.Guess(_self: any, kind: string): boolean
	return fire("Evidence.Guess", kind)
end

function EvidenceController.RuleOut(_self: any, evidence: string, value: boolean): boolean
	return fire("Evidence.RuleOut", evidence, value == true)
end

function EvidenceController.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	local client = moduleContext.GetModule("RemoteClient")
	if client:Has("Evidence.Update") then
		moduleContext.Trove:Add(client:On("Evidence.Update", function(journal: any)
			if type(journal) == "table" then
				moduleContext.State:Set("Evidence.Journal", journal)
			end
		end))
	end
end

function EvidenceController.Destroy(_self: any)
	context = nil
end

return EvidenceController
