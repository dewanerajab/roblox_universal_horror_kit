--!strict
--[[
	Lobby (server, game module of YANG MEMANGGIL)
	Ties the Rooms module to the boats at the dock:
	  - "Naik" at a boat's post, or stepping aboard, joins its room
	  - joining (also from the panel) puts the player on the deck, leaving
	    puts them back on the dock, and walking off the deck leaves the room
	  - the sign above each boat shows the room's state
	  - a departing room travels to its chapter in a server of its own; if
	    that fails, whoever is still here can try again

	Settings (ModuleSettings.Lobby):
		BoardGrace   seconds a new member may be off the deck (default 3)
		AutoTick     default true

	API: SetClock(fn), Tick()
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)

local LobbyMap = require(script.Parent.Parent.LobbyMap)

type Boat = { Id: string, Deck: BasePart, Landing: BasePart, Label: TextLabel? }

-- Place of each chapter; nil means this place (StartMode tells them apart).
local CHAPTER_PLACES: { [string]: number } = {}
local MARGIN = 1.5 -- studs around the deck that still count as aboard
local HEIGHT = 12

local context: CoreTypes.ModuleContext? = nil
local boats: { [string]: Boat } = {}
local boardedAt: { [Player]: number } = {}
local boarding: { [Player]: boolean } = {} -- a join that may be yielding
local waterLevel = -math.huge
local boardGrace = 3
local clock: () -> number = os.clock

local Lobby = {
	Name = "Lobby",
	Dependencies = { "PlayerManager", "RemoteManager", "Interaction", "Spawn", "Rooms", "PlaceTravel" },
	SettingsSchema = Schema.Record({
		BoardGrace = Schema.Number({ Optional = true, Min = 0, Max = 30 }),
		AutoTick = Schema.Boolean({ Optional = true }),
	}),
}

local function get(name: string): any
	assert(context, "Lobby is not running")
	return context.GetModule(name)
end

-- For tests: replace the clock.
function Lobby.SetClock(_self: any, newClock: () -> number)
	clock = newClock
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	return if character then character:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
end

local function moveTo(player: Player, cframe: CFrame)
	local character = player.Character
	if character and rootOf(player) then
		character:PivotTo(cframe)
	end
end

local function placeOnDeck(player: Player, boat: Boat)
	local members = get("Rooms"):GetMembers(boat.Id)
	local slot = (table.find(members, player) or 1) - 1
	local offset = Vector3.new(if slot % 2 == 0 then -2 else 2, 3.5, (slot // 2 - 1) * 4)
	boardedAt[player] = clock()
	moveTo(player, boat.Deck.CFrame * CFrame.new(offset))
end

local function placeOnDock(player: Player, boat: Boat)
	moveTo(player, boat.Landing.CFrame * CFrame.new(0, 3, 0))
end

local function isAboard(position: Vector3, boat: Boat): boolean
	local at = boat.Deck.CFrame:PointToObjectSpace(position)
	local half = boat.Deck.Size / 2
	return math.abs(at.X) <= half.X + MARGIN and math.abs(at.Z) <= half.Z + MARGIN and at.Y > 0 and at.Y < HEIGHT
end

local function showStatus(id: string)
	local boat, room = boats[id], get("Rooms"):GetSnapshot(id)
	if not boat or not boat.Label or not room then
		return
	end
	local state = if room.Phase == "Departing"
		then "Berangkat"
		elseif room.Phase == "Countdown" then "Berangkat dalam " .. room.TimeLeft
		elseif #room.Members == 0 then "Kosong"
		else string.format(
			"%d/%d%s",
			#room.Members,
			room.Limit,
			if room.Access == "Friends" then ", khusus teman" else ""
		)
	boat.Label.Text = string.format("Perahu %s\n%s", id, state)
end

local function board(player: Player, id: string): boolean
	if boarding[player] then
		return false
	end
	boarding[player] = true
	local ok, reason = get("Rooms"):Join(player, id)
	boarding[player] = nil
	if not ok and context then
		get("RemoteManager"):FireClient("Rooms.Denied", player, reason)
	end
	return ok
end

local function depart(id: string, members: { Player }, chapter: string)
	local ok, reason = get("PlaceTravel"):Send(members, {
		PlaceId = CHAPTER_PLACES[chapter],
		Data = { Chapter = chapter },
	})
	if not ok and context then
		context.Logger:Warn("Boat %s could not depart: %s", id, tostring(reason))
		for _, player in get("Rooms"):GetMembers(id) do
			get("RemoteManager"):FireClient("Rooms.Denied", player, "TravelFailed")
		end
		get("Rooms"):Reopen(id)
	end
end

function Lobby.Tick(_self: any)
	local now = clock()
	for _, player in get("PlayerManager"):GetPlayers() do
		local root = rootOf(player)
		if not root then
			continue
		end
		local position = root.Position
		local id = get("Rooms"):GetRoomId(player)
		if id then
			local boat = boats[id]
			if boat and now - (boardedAt[player] or 0) >= boardGrace and not isAboard(position, boat) then
				if not get("Rooms"):Leave(player) then
					placeOnDeck(player, boat) -- departing: too late to get off
				end
			end
			continue
		end
		if position.Y < waterLevel then
			local cframe = get("Spawn"):GetSpawnCFrame(player)
			if cframe then
				moveTo(player, cframe)
			end
			continue
		end
		for _, boat in boats do
			if isAboard(position, boat) and not boarding[player] then
				task.spawn(function()
					if not board(player, boat.Id) and context and not get("Rooms"):GetRoomId(player) then
						placeOnDock(player, boat)
					end
				end)
				break
			end
		end
	end
end

function Lobby.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	boats = {}
	boardedAt = {}
	boarding = {}
	boardGrace = moduleContext.Settings.BoardGrace or 3

	local map = Workspace:FindFirstChild(LobbyMap.Name)
	local folder = map and map:FindFirstChild("Boats")
	assert(map and folder, "The place has no lobby map (YM_Lobby)")
	local level = map:GetAttribute("WaterLevel")
	waterLevel = if type(level) == "number" then level else -math.huge
	for _, model in folder:GetChildren() do
		local deck, landing = model:FindFirstChild("Deck"), model:FindFirstChild("Landing")
		if deck and landing then
			local sign = deck:FindFirstChild("Status")
			boats[model.Name] = {
				Id = model.Name,
				Deck = deck :: BasePart,
				Landing = landing :: BasePart,
				Label = if sign then sign:FindFirstChild("Text") :: TextLabel? else nil,
			}
		else
			moduleContext.Logger:Warn("Boat %s has no Deck or Landing", model.Name)
		end
	end

	get("Interaction"):RegisterAction("BoardBoat", {
		CanInteract = function(player: Player): (boolean, string?)
			return get("Rooms"):GetRoomId(player) == nil, "AlreadyInRoom"
		end,
		Handler = function(player: Player, object: any)
			board(player, object.Group)
		end,
	})

	local function on(event: string, handler: (...any) -> ())
		moduleContext.Trove:Add(moduleContext.Events:Subscribe(event, handler))
	end
	on("Rooms.Joined", function(player: Player, id: string)
		if boats[id] then
			placeOnDeck(player, boats[id])
		end
	end)
	on("Rooms.Left", function(player: Player, id: string, reason: string)
		boardedAt[player] = nil
		if boats[id] and reason ~= "Disconnected" then
			placeOnDock(player, boats[id])
		end
	end)
	on("Rooms.Changed", showStatus)
	on("Rooms.Departing", function(id: string, members: { Player }, chapter: string)
		task.spawn(depart, id, members, chapter)
	end)
	on("PlaceTravel.Failed", function(player: Player)
		local id = get("Rooms"):GetRoomId(player)
		if id then
			get("RemoteManager"):FireClient("Rooms.Denied", player, "TravelFailed")
			get("Rooms"):Reopen(id)
		end
	end)
	on("Spawn.Positioned", function(player: Player)
		local id = get("Rooms"):GetRoomId(player)
		if id and boats[id] then
			placeOnDeck(player, boats[id]) -- respawned while in a room
		end
	end)
	on("Player.Leaving", function(player: Player)
		boardedAt[player], boarding[player] = nil, nil
	end)
end

function Lobby.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	for id in boats do
		showStatus(id)
	end
	if moduleContext.Settings.AutoTick ~= false then
		moduleContext.Trove:Add(task.spawn(function()
			while true do
				task.wait(0.5)
				Lobby.Tick(Lobby)
			end
		end))
	end
end

function Lobby.Destroy(_self: any)
	boats = {}
	boardedAt = {}
	context = nil
end

return Lobby
