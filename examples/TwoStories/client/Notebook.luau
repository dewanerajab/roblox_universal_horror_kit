--!strict
--[[
	Notebook (client, example)
	The pages found so far on the left, and the choice of theories in the
	middle once it opens. Plain on purpose: a game draws its own.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CoreTypes = require(ReplicatedStorage.HorrorKit.Types.CoreTypes)

local INK, PAPER = Color3.fromRGB(226, 220, 204), Color3.fromRGB(20, 20, 22)

local Notebook = {
	Name = "Notebook",
	Dependencies = { "GameplayController" },
}

local function column(parent: Instance, name: string, size: UDim2, position: UDim2, anchor: Vector2): Frame
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.Size = size
	frame.AutomaticSize = Enum.AutomaticSize.Y
	frame.Position = position
	frame.AnchorPoint = anchor
	frame.BackgroundColor3 = PAPER
	frame.BackgroundTransparency = 0.25
	frame.BorderSizePixel = 0
	frame.Visible = false
	frame.Parent = parent
	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 6)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = frame
	local padding = Instance.new("UIPadding")
	for _, side in { "PaddingTop", "PaddingBottom", "PaddingLeft", "PaddingRight" } do
		(padding :: any)[side] = UDim.new(0, 12)
	end
	padding.Parent = frame
	return frame
end

local function style(item: any, order: number, text: string, size: number)
	item.Name = "Line"
	item.LayoutOrder = order
	item.Size = UDim2.fromScale(1, 0)
	item.AutomaticSize = Enum.AutomaticSize.Y
	item.BackgroundTransparency = 1
	item.Font = Enum.Font.SourceSans
	item.TextSize = size
	item.TextColor3 = INK
	item.TextWrapped = true
	item.TextXAlignment = Enum.TextXAlignment.Left
	item.Text = text
end

local function line(parent: Instance, order: number, text: string, size: number)
	local item = Instance.new("TextLabel")
	style(item, order, text, size)
	item.Parent = parent
end

local function clear(parent: Instance)
	for _, child in parent:GetChildren() do
		if child.Name == "Line" then
			child:Destroy()
		end
	end
end

function Notebook.Start(_self: any, context: CoreTypes.ModuleContext)
	local gui = Instance.new("ScreenGui")
	gui.Name = "TwoStoriesDemo"
	gui.ResetOnSpawn = false
	gui.Parent = (Players.LocalPlayer :: Player):WaitForChild("PlayerGui")
	context.Trove:Add(gui)
	local pages = column(gui, "Pages", UDim2.fromOffset(300, 0), UDim2.new(0, 16, 0.5, 0), Vector2.new(0, 0.5))
	local choice = column(gui, "Choice", UDim2.fromOffset(420, 0), UDim2.fromScale(0.5, 0.5), Vector2.new(0.5, 0.5))

	local function showPages()
		clear(pages)
		local entries = context.State:Get("Journal.Entries") or {}
		for index, entry in entries do
			line(pages, index * 2, entry.Title, 20)
			line(pages, index * 2 + 1, entry.Text, 17)
		end
		pages.Visible = #entries > 0
	end

	local function showChoice()
		clear(choice)
		local state = context.State:Get("Narrative.State") or {}
		choice.Visible = state.Open == true or state.Ended == true
		if state.Open then
			line(choice, 0, string.format("What happened here? (%d of %d chose)", state.Voted, state.Players), 22)
			for index, theory in state.Theories do
				local item = Instance.new("TextButton")
				style(item, index, string.format("%s  (%d)", theory.Title, state.Votes[theory.Id]), 20)
				item.BackgroundTransparency = 0.6
				item.BackgroundColor3 = Color3.fromRGB(90, 84, 72)
				item.Modal = true -- frees the mouse in first person
				item.Parent = choice
				item.Activated:Connect(function()
					context.GetModule("GameplayController"):ChooseTheory(theory.Id)
				end)
			end
		elseif state.Ended then
			local title = "You could not say."
			for _, theory in state.Theories do
				if theory.Id == state.Result then
					title = theory.Title .. "."
				end
			end
			line(choice, 0, title, 22)
		end
	end

	context.Trove:Add(context.State:OnChanged("Journal.Entries", showPages))
	context.Trove:Add(context.State:OnChanged("Narrative.State", showChoice))
	showPages()
	showChoice()
end

return Notebook
