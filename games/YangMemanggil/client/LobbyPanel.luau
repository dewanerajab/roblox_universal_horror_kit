--!strict
--[[
	LobbyPanel (client)
	The list of rooms (boats) and, inside a room, its members and controls.
	Opened with R or the button on the left; opens by itself when the player
	boards a boat. Everything here is a request; the server decides.

	Client State: "Rooms.List" = the last Rooms.Update.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local CoreTypes = require(ReplicatedStorage.HorrorKit.Types.CoreTypes)
local Ui = require(script.Parent._Ui)

type Member = { UserId: number, Name: string, Ready: boolean }
type Room = {
	Id: string,
	Phase: string,
	Access: string,
	Limit: number,
	Choice: string,
	Leader: number?,
	TimeLeft: number,
	Members: { Member },
}

local MAX_LIMIT = 6
local MESSAGE_TIME = 4
local CHAPTERS: { [string]: string } = { Chapter1 = "Chapter 1: Desa Lembah Riam" }
local DENIED: { [string]: string } = {
	Full = "Perahu itu sudah penuh.",
	Busy = "Perahu itu sedang bersiap berangkat.",
	FriendsOnly = "Perahu itu khusus teman ketua regu.",
	NotReady = "Masih ada anggota yang belum siap.",
	NotLeader = "Hanya ketua regu yang bisa melakukan itu.",
	BadLimit = "Batas pemain tidak boleh kurang dari jumlah anggota.",
	AlreadyInRoom = "Kamu sudah berada di perahu lain.",
	TravelFailed = "Perahu gagal berangkat. Coba lagi sebentar.",
}

local LobbyPanel = {
	Name = "LobbyPanel",
	Dependencies = { "RemoteClient" },
}

local function button(parent: Instance, name: string, text: string, width: number, onPress: () -> ()): TextButton
	local item = Instance.new("TextButton")
	item.Name = name
	item.Text = text
	item.Font = Enum.Font.SourceSans
	item.TextSize = 20
	item.TextColor3 = Ui.Signal
	item.BackgroundColor3 = Color3.fromRGB(44, 50, 46)
	item.BorderSizePixel = 0
	item.Size = UDim2.fromOffset(width, 40)
	item.Parent = parent
	item.Activated:Connect(onPress)
	return item
end

local function row(parent: Instance, name: string, order: number): Frame
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.LayoutOrder = order
	frame.Size = UDim2.new(1, 0, 0, 40)
	frame.BackgroundTransparency = 1
	frame.Parent = parent
	return frame
end

-- A line of text with buttons at its right end.
local function line(parent: Instance, name: string, order: number, text: string, color: Color3): Frame
	local frame = row(parent, name, order)
	local label = Ui.Text(frame, "Label", 20, color)
	label.AutomaticSize = Enum.AutomaticSize.None
	label.Size = UDim2.new(1, -130, 1, 0)
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.TextTruncate = Enum.TextTruncate.AtEnd
	label.TextWrapped = false
	label.Text = text
	return frame
end

local function atRight(item: GuiObject)
	item.AnchorPoint = Vector2.new(1, 0)
	item.Position = UDim2.fromScale(1, 0)
end

local function controls(parent: Instance, name: string, order: number): Frame
	local frame = row(parent, name, order)
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.Padding = UDim.new(0, 8)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = frame
	return frame
end

local function describe(room: Room): string
	local state = if room.Phase ~= "Waiting"
		then "berangkat"
		elseif #room.Members == 0 then "kosong"
		else string.format("%d/%d", #room.Members, room.Limit)
	local leader = room.Members[1]
	local name = if leader then "  ·  " .. leader.Name else ""
	local access = if room.Access == "Friends" then "  ·  khusus teman" else ""
	return string.format("Perahu %s  ·  %s%s%s", room.Id, state, name, access)
end

function LobbyPanel.Init(_self: any, context: CoreTypes.ModuleContext)
	local remotes = context.GetModule("RemoteClient")
	if not remotes:Has("Rooms.Update") then
		return
	end
	local me = (Players.LocalPlayer :: Player).UserId

	local gui = Ui.Screen("Lobby", 10)
	context.Trove:Add(gui)
	local page = Instance.new("ScrollingFrame")
	page.Name = "Page"
	page.AnchorPoint = Vector2.new(0, 0.5)
	page.Position = UDim2.new(0, 16, 0.5, 0)
	page.Size = UDim2.fromScale(0.36, 0.7)
	page.CanvasSize = UDim2.new()
	page.AutomaticCanvasSize = Enum.AutomaticSize.Y
	page.ScrollBarThickness = 6
	page.BackgroundColor3 = Ui.Back
	page.BackgroundTransparency = 0.1
	page.BorderSizePixel = 0
	page.Visible = false
	page.Parent = gui
	Ui.Pad(page, 14)
	local constraint = Instance.new("UISizeConstraint")
	constraint.MinSize = Vector2.new(360, 240)
	constraint.MaxSize = Vector2.new(520, 620)
	constraint.Parent = page

	local notice = Ui.Text(gui, "Notice", 24, Ui.Paper)
	notice.AnchorPoint = Vector2.new(0.5, 0)
	notice.Position = UDim2.fromScale(0.5, 0.12)
	notice.Size = UDim2.new(0.6, 0, 0, 0)
	notice.TextXAlignment = Enum.TextXAlignment.Center
	notice.TextStrokeTransparency = 0.4

	local open: TextButton
	local function toggle(visible: boolean)
		page.Visible = visible
		open.Modal = visible -- frees the mouse in first person
		open.Text = if visible then "Tutup (R)" else "Daftar room (R)"
	end
	open = button(gui, "Open", "Daftar room (R)", 170, function()
		toggle(not page.Visible)
	end)
	open.AnchorPoint = Vector2.new(0, 1)
	open.Position = UDim2.new(0, 16, 1, -16)
	context.Trove:Add(UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		if not processed and input.KeyCode == Enum.KeyCode.R then
			toggle(not page.Visible)
		end
	end))

	local messageId = 0
	local countdownText = ""
	local function say(text: string)
		messageId += 1
		local id = messageId
		notice.Text = text
		context.Trove:Add(task.delay(MESSAGE_TIME, function()
			if messageId == id then
				notice.Text = countdownText
			end
		end))
	end

	local content: Frame -- rebuilt on every update
	local function clear()
		if content then
			content:Destroy()
		end
		content = Instance.new("Frame")
		content.Name = "Content"
		content.BackgroundTransparency = 1
		content.AutomaticSize = Enum.AutomaticSize.Y
		content.Size = UDim2.fromScale(1, 0)
		content.Parent = page
		Ui.Stack(content, 6)
	end

	local function showList(rooms: { Room })
		Ui.Text(content, "Title", 26, Ui.Paper).Text = "Pilih perahu"
		for index, room in rooms do
			local item = line(content, "Room" .. room.Id, index, describe(room), Ui.Signal)
			if room.Phase == "Waiting" and #room.Members < room.Limit then
				atRight(button(item, "Join", "Naik", 110, function()
					remotes:Fire("Rooms.Join", room.Id)
				end))
			end
		end
	end

	local function showRoom(room: Room)
		local leads = room.Leader == me
		local waiting = room.Phase == "Waiting"
		Ui.Text(content, "Title", 26, Ui.Paper).Text = "Perahu " .. room.Id
		local chapter = Ui.Text(content, "Chapter", 20, Ui.Muted)
		chapter.LayoutOrder = 1
		chapter.Text = CHAPTERS[room.Choice] or room.Choice

		local ready, allReady = false, true
		for index, member in room.Members do
			local state = if member.UserId == room.Leader then "ketua" elseif member.Ready then "siap" else "belum siap"
			local item =
				line(content, "Member" .. index, 1 + index, string.format("%s  ·  %s", member.Name, state), Ui.Signal)
			if member.UserId == me then
				ready = member.Ready
			elseif leads and room.Phase ~= "Departing" then
				atRight(button(item, "Kick", "Keluarkan", 110, function()
					remotes:Fire("Rooms.Kick", member.UserId)
				end))
			end
			allReady = allReady and member.Ready
		end

		if leads and waiting then
			local options = controls(content, "Options", 20)
			button(options, "Fewer", "-", 40, function()
				remotes:Fire("Rooms.Configure", { Limit = math.max(1, room.Limit - 1) })
			end)
			button(options, "Limit", "Batas " .. room.Limit, 90, function() end).LayoutOrder = 1
			button(options, "More", "+", 40, function()
				remotes:Fire("Rooms.Configure", { Limit = math.min(MAX_LIMIT, room.Limit + 1) })
			end).LayoutOrder =
				2
			local friends = room.Access == "Friends"
			button(options, "Access", if friends then "Khusus teman" else "Terbuka", 130, function()
				remotes:Fire("Rooms.Configure", { Access = if friends then "Open" else "Friends" })
			end).LayoutOrder =
				3
		end
		if room.Phase ~= "Departing" then
			local actions = controls(content, "Actions", 21)
			if not leads then
				button(actions, "Ready", if ready then "Batal siap" else "Siap", 130, function()
					remotes:Fire("Rooms.Ready", not ready)
				end)
			elseif waiting then
				local go = button(actions, "Depart", "Berangkat", 130, function()
					remotes:Fire("Rooms.Depart")
				end)
				go.TextColor3 = if allReady then Ui.Paper else Ui.Muted
			end
			button(actions, "Leave", "Turun", 110, function()
				remotes:Fire("Rooms.Leave")
			end).LayoutOrder = 1
		end
	end

	local currentRoom: string? = nil
	local function refresh(rooms: { Room })
		local mine: Room? = nil
		for _, room in rooms do
			for _, member in room.Members do
				if member.UserId == me then
					mine = room
				end
			end
		end
		clear()
		if mine then
			showRoom(mine)
		else
			showList(rooms)
		end
		local id = if mine then mine.Id else nil
		if id ~= currentRoom then
			currentRoom = id
			toggle(id ~= nil)
		end
		local previous = countdownText
		countdownText = if mine and mine.Phase == "Countdown"
			then "Berangkat dalam " .. mine.TimeLeft
			elseif mine and mine.Phase == "Departing" then "Menuju Desa Lembah Riam..."
			else ""
		if countdownText ~= previous then
			messageId += 1
			notice.Text = countdownText
		end
	end

	context.Trove:Add(remotes:On("Rooms.Update", function(rooms: { Room })
		context.State:Set("Rooms.List", rooms)
		refresh(rooms)
	end))
	context.Trove:Add(remotes:On("Rooms.Denied", function(reason: string)
		local text = DENIED[reason]
		if text then
			say(text)
		end
	end))
end

return LobbyPanel
