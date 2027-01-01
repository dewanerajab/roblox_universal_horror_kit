--!strict
--[[
	RadioPanel (client)
	Shows the last radio messages in the lower left corner, and the current
	objective above them. Also shows a figure's line as a caption.

	True and false messages arrive the same way and look the same; the client
	does not know which is which. The player has no way to write here.

	Client State: "Radio.Messages" = { { Id, From, Text } }, oldest first.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CoreTypes = require(ReplicatedStorage.HorrorKit.Types.CoreTypes)
local Ui = require(script.Parent._Ui)

type Message = { Id: number, From: string, Text: string }

local MAX_MESSAGES = 5
local CAPTION_TIME = 4

local messages: { Message } = {}
local captionId = 0

local RadioPanel = {
	Name = "RadioPanel",
	Dependencies = { "RemoteClient", "GameplayController", "MimicController" },
}

function RadioPanel.Init(_self: any, context: CoreTypes.ModuleContext)
	messages = {}
	captionId = 0
	local remotes = context.GetModule("RemoteClient")
	if not remotes:Has("Radio.Message") then
		return
	end

	local gui = Ui.Screen("Radio", 5)
	context.Trove:Add(gui)
	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(0, 1)
	panel.Position = UDim2.new(0, 16, 1, -16)
	panel.Size = UDim2.new(0.3, 120, 0, 0)
	panel.AutomaticSize = Enum.AutomaticSize.Y
	panel.BackgroundColor3 = Ui.Back
	panel.BackgroundTransparency = 0.25
	panel.BorderSizePixel = 0
	panel.Parent = gui
	Ui.Pad(panel, 10)
	Ui.Stack(panel, 6)
	local objective = Ui.Text(panel, "Objective", 16, Ui.Muted)
	objective.LayoutOrder = 0
	local lines: { TextLabel } = {}
	for index = 1, MAX_MESSAGES do
		local line = Ui.Text(panel, "Line" .. index, 20, Ui.Signal)
		line.LayoutOrder = index
		line.Visible = false
		table.insert(lines, line)
	end

	local caption = Ui.Text(gui, "Caption", 26, Ui.Paper)
	caption.AnchorPoint = Vector2.new(0.5, 1)
	caption.Position = UDim2.fromScale(0.5, 0.72)
	caption.Size = UDim2.new(0.6, 0, 0, 0)
	caption.TextXAlignment = Enum.TextXAlignment.Center
	caption.TextStrokeTransparency = 0.4

	context.Trove:Add(remotes:On("Radio.Message", function(message: Message)
		table.insert(messages, message)
		if #messages > MAX_MESSAGES then
			table.remove(messages, 1)
		end
		for index, line in lines do
			local shown = messages[index]
			line.Visible = shown ~= nil
			line.Text = if shown then shown.From .. ": " .. shown.Text else ""
		end
		context.State:Set("Radio.Messages", table.clone(messages))
	end))

	local function showObjective()
		local text = ""
		for _, item in context.State:Get("Objectives.List") or {} do
			if item.Status == "Active" then
				text = string.format("%s (%d/%d)", item.Text, item.Progress, item.Required)
				break
			end
		end
		objective.Text = text
		objective.Visible = text ~= ""
	end
	context.Trove:Add(context.State:OnChanged("Objectives.List", showObjective))
	showObjective()

	context.Trove:Add(context.Events:Subscribe("Mimic.Line", function(text: string)
		captionId += 1
		local id = captionId
		caption.Text = text
		context.Trove:Add(task.delay(CAPTION_TIME, function()
			if captionId == id then
				caption.Text = ""
			end
		end))
	end))
end

return RadioPanel
