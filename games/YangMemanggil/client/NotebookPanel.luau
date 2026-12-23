--!strict
--[[
	NotebookPanel (client)
	The team's notebook (Journal), opened with J or the button in the upper
	right corner, and the notice shown once when the game starts. Entries are
	listed in the order found; nothing is added up for the players.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local CoreTypes = require(ReplicatedStorage.HorrorKit.Types.CoreTypes)
local Ui = require(script.Parent._Ui)

local NOTICE = "Cerita ini fiksi. Desa, pantangan, dan tokohnya rekaan, dan sebagian terinspirasi cerita rakyat "
	.. "Kalimantan.\n\nPesan radio adalah bagian dari cerita. Pesan bernama temanmu belum tentu dari temanmu."

local NotebookPanel = {
	Name = "NotebookPanel",
	Dependencies = { "RemoteClient", "GameplayController" },
}

local function button(parent: Instance, name: string, text: string): TextButton
	local item = Instance.new("TextButton")
	item.Name = name
	item.Text = text
	item.Font = Enum.Font.SourceSans
	item.TextSize = 20
	item.TextColor3 = Ui.Signal
	item.BackgroundColor3 = Ui.Back
	item.BackgroundTransparency = 0.25
	item.BorderSizePixel = 0
	item.Parent = parent
	return item
end

local function showNotice(context: CoreTypes.ModuleContext)
	local gui = Ui.Screen("Notice", 20)
	context.Trove:Add(gui)
	gui.IgnoreGuiInset = true
	local back = Instance.new("Frame")
	back.Size = UDim2.fromScale(1, 1)
	back.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
	back.BorderSizePixel = 0
	back.Parent = gui
	local text = Ui.Text(back, "Text", 24, Ui.Paper)
	text.AnchorPoint = Vector2.new(0.5, 0.5)
	text.Position = UDim2.fromScale(0.5, 0.42)
	text.Size = UDim2.new(0.7, 0, 0, 0)
	text.TextXAlignment = Enum.TextXAlignment.Center
	text.Text = NOTICE
	local start = button(back, "Start", "Mulai")
	start.AnchorPoint = Vector2.new(0.5, 0)
	start.Position = UDim2.fromScale(0.5, 0.7)
	start.Size = UDim2.fromOffset(180, 48)
	start.Modal = true -- frees the mouse in first person
	context.Trove:Add(start.Activated:Connect(function()
		gui:Destroy()
	end))
end

function NotebookPanel.Init(_self: any, context: CoreTypes.ModuleContext)
	if not context.GetModule("RemoteClient"):Has("Radio.Message") then
		return -- not in the chapter (the lobby has no radio)
	end
	showNotice(context)

	local gui = Ui.Screen("Notebook", 10)
	context.Trove:Add(gui)
	local open = button(gui, "Open", "Buku catatan (J)")
	-- Mid-height: Roblox's player list covers the top-right corner.
	open.AnchorPoint = Vector2.new(1, 0.5)
	open.Position = UDim2.new(1, -16, 0.5, 0)
	open.Size = UDim2.fromOffset(170, 44)

	local page = Instance.new("ScrollingFrame")
	page.Name = "Page"
	page.AnchorPoint = Vector2.new(0.5, 0.5)
	page.Position = UDim2.fromScale(0.5, 0.5)
	page.Size = UDim2.fromScale(0.5, 0.7)
	page.CanvasSize = UDim2.new()
	page.AutomaticCanvasSize = Enum.AutomaticSize.Y
	page.BackgroundColor3 = Ui.Paper
	page.BorderSizePixel = 0
	page.Visible = false
	page.Parent = gui
	Ui.Pad(page, 20)
	Ui.Stack(page, 12)
	local constraint = Instance.new("UISizeConstraint")
	constraint.MinSize = Vector2.new(300, 220)
	constraint.Parent = page
	local empty = Ui.Text(page, "Empty", 20, Ui.Ink)
	empty.Text = "Belum ada temuan."

	local labels: { TextLabel } = {}
	local function refresh()
		local entries = context.State:Get("Journal.Entries") or {}
		empty.Visible = #entries == 0
		while #labels > #entries do -- the journal was reset
			local label = table.remove(labels)
			if label then
				label:Destroy()
			end
		end
		for index = #labels + 1, #entries do
			local entry = entries[index]
			local label = Ui.Text(page, "Entry" .. index, 20, Ui.Ink)
			label.LayoutOrder = index
			label.Text = entry.Title .. "\n" .. entry.Text
			table.insert(labels, label)
		end
	end
	context.Trove:Add(context.State:OnChanged("Journal.Entries", refresh))
	refresh()

	local function toggle()
		page.Visible = not page.Visible
		open.Modal = page.Visible
		open.Text = if page.Visible then "Tutup (J)" else "Buku catatan (J)"
	end
	context.Trove:Add(open.Activated:Connect(toggle))
	context.Trove:Add(UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		if not processed and input.KeyCode == Enum.KeyCode.J then
			toggle()
		end
	end))
end

return NotebookPanel
