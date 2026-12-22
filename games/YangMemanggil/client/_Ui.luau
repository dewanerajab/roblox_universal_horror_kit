--!strict
--[[
	_Ui: shared look of the radio, notebook and captions.
	Kept unlike Roblox chat on purpose: dark field equipment, one column of
	text, no avatars and no input box.
]]

local Players = game:GetService("Players")

local Ui = {}

Ui.Back = Color3.fromRGB(16, 18, 17)
Ui.Paper = Color3.fromRGB(212, 203, 178)
Ui.Ink = Color3.fromRGB(38, 34, 28)
Ui.Signal = Color3.fromRGB(196, 214, 178)
Ui.Muted = Color3.fromRGB(140, 150, 134)

function Ui.Screen(name: string, order: number): ScreenGui
	local gui = Instance.new("ScreenGui")
	gui.Name = name
	gui.ResetOnSpawn = false
	gui.DisplayOrder = order
	gui.Parent = (Players.LocalPlayer :: Player):WaitForChild("PlayerGui")
	return gui
end

function Ui.Text(parent: Instance, name: string, size: number, color: Color3): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.SourceSans
	label.TextSize = size
	label.TextColor3 = color
	label.TextWrapped = true
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextYAlignment = Enum.TextYAlignment.Top
	label.AutomaticSize = Enum.AutomaticSize.Y
	label.Size = UDim2.new(1, 0, 0, 0)
	label.Text = ""
	label.Parent = parent
	return label
end

function Ui.Stack(parent: Instance, gap: number)
	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, gap)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = parent
end

function Ui.Pad(parent: Instance, amount: number)
	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, amount)
	padding.PaddingBottom = UDim.new(0, amount)
	padding.PaddingLeft = UDim.new(0, amount)
	padding.PaddingRight = UDim.new(0, amount)
	padding.Parent = parent
end

return table.freeze(Ui)
