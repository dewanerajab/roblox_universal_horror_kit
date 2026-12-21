--!strict
--[[
	DialogueController (client)
	Shows server-driven dialogue. The current line is in client State
	"Dialogue.Current" = { Dialogue, Node, Speaker, Text, Choices = { { Index, Text } } }
	(nil when no dialogue is open), so a UI can bind to it.

		controller:Choose(index)   -- a choice's Index, or 0 to continue a line without choices
		controller:Close()
	Client events: Dialogue.Show(view), Dialogue.End(reason)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CoreTypes = require(ReplicatedStorage.HorrorKit.Types.CoreTypes)

local context: CoreTypes.ModuleContext? = nil

local DialogueController = {
	Name = "DialogueController",
	Dependencies = { "RemoteClient" },
}

local function remotes(): any?
	if not context then
		return nil
	end
	local client = context.GetModule("RemoteClient")
	return if client:Has("Dialogue.Choose") then client else nil
end

function DialogueController.Choose(_self: any, index: number): boolean
	local client = remotes()
	if not client or not context or context.State:Get("Dialogue.Current") == nil then
		return false
	end
	client:Fire("Dialogue.Choose", index)
	return true
end

function DialogueController.Close(_self: any): boolean
	local client = remotes()
	if not client then
		return false
	end
	client:Fire("Dialogue.Close")
	return true
end

function DialogueController.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	local client = moduleContext.GetModule("RemoteClient")
	if not client:Has("Dialogue.Show") then
		return
	end
	moduleContext.Trove:Add(client:On("Dialogue.Show", function(view: any)
		if type(view) == "table" and type(view.Text) == "string" then
			moduleContext.State:Set("Dialogue.Current", view)
			moduleContext.Events:Publish("Dialogue.Show", view)
		end
	end))
	moduleContext.Trove:Add(client:On("Dialogue.End", function(reason: any)
		moduleContext.State:Set("Dialogue.Current", nil)
		moduleContext.Events:Publish("Dialogue.End", reason)
	end))
end

function DialogueController.Destroy(_self: any)
	context = nil
end

return DialogueController
