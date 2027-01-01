--!strict
--[[
	Rooms (server, opt-in: Modules = { Rooms = true })
	A fixed number of rooms inside one lobby server. Players gather in a room,
	its leader starts a countdown, and the room departs as one group. What
	departing means (usually a teleport, see PlaceTravel) is up to the game.

	The first player in an empty room leads it. When the leader leaves, the
	member who has been there longest takes over. The leader counts as ready;
	everyone else must be ready before the countdown can start. Anyone leaving
	or taking back "ready" stops the countdown.

	Settings (ModuleSettings.Rooms):
		Count       number of rooms, with the ids "1", "2", ... (default 6)
		MaxPlayers  upper limit per room (default 6)
		Countdown   seconds (default 5)
		Choices     { string }: what a leader may choose, first is the default
		            (default { "Default" })
		AutoTick    default true

	API (every request returns ok, reason?):
		Join(player, id)            may yield (friend check)
		Leave(player)
		SetReady(player, ready)
		Configure(leader, { Access?, Limit?, Choice? })   Access "Open" | "Friends"
		Kick(leader, userId)
		Depart(leader)              starts the countdown
		Reopen(id)                  back to waiting, e.g. after a failed teleport
		GetRoomId(player) --> string?, GetMembers(id) --> { Player }
		GetSnapshot(id), GetSnapshots()
		SetFriendCheck(fn), SetClock(fn), Tick()
	Reasons: UnknownRoom, AlreadyInRoom, NotInRoom, NotLeader, Full, Busy,
	         FriendsOnly, NotReady, BadLimit, BadChoice, NotAMember, NotTracked
	Events: Rooms.Joined(player, id)
	        Rooms.Left(player, id, reason)   reason "Left" | "Kicked" | "Disconnected"
	        Rooms.Changed(id)
	        Rooms.Departing(id, members, choice)
	Remotes from clients: Rooms.Join(id), Rooms.Leave(), Rooms.Ready(boolean),
	        Rooms.Configure(options), Rooms.Kick(userId), Rooms.Depart()
	Remotes to clients: Rooms.Update({ Snapshot }), Rooms.Denied(reason)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)

export type Phase = "Waiting" | "Countdown" | "Departing"
export type Options = { Access: string?, Limit: number?, Choice: string? }
export type Snapshot = {
	Id: string,
	Phase: Phase,
	Access: string,
	Limit: number,
	Choice: string,
	Leader: number?, -- UserId
	TimeLeft: number,
	Members: { { UserId: number, Name: string, Ready: boolean } },
}
type Room = {
	Id: string,
	Phase: Phase,
	Access: string,
	Limit: number,
	Choice: string,
	Members: { Player }, -- in the order they joined; the first one leads
	Ready: { [Player]: boolean },
	EndsAt: number,
	LastSecond: number,
}

local context: CoreTypes.ModuleContext? = nil
local rooms: { Room } = {}
local byId: { [string]: Room } = {}
local roomOf: { [Player]: Room } = {}
local clock: () -> number = os.clock
local maxPlayers, countdown = 6, 5
local choices: { string } = { "Default" }

local function defaultFriendCheck(player: Player, leader: Player): boolean
	local ok, friends = pcall(function()
		return player:IsFriendsWithAsync(leader.UserId)
	end)
	return ok and friends == true
end
local friendCheck: (player: Player, leader: Player) -> boolean = defaultFriendCheck

local Rooms = {
	Name = "Rooms",
	Dependencies = { "PlayerManager", "RemoteManager" },
	SettingsSchema = Schema.Record({
		Count = Schema.Number({ Optional = true, Integer = true, Min = 1, Max = 50 }),
		MaxPlayers = Schema.Number({ Optional = true, Integer = true, Min = 1, Max = 50 }),
		Countdown = Schema.Number({ Optional = true, Min = 0, Max = 60 }),
		Choices = Schema.Array(Schema.String({ MinLength = 1, MaxLength = 64 }), { Optional = true }),
		AutoTick = Schema.Boolean({ Optional = true }),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	assert(context, "Rooms is not running")
	return context
end

local function snapshot(room: Room): Snapshot
	local members = {}
	for index, player in room.Members do
		table.insert(members, {
			UserId = player.UserId,
			Name = player.DisplayName,
			Ready = index == 1 or room.Ready[player] == true,
		})
	end
	local leader = room.Members[1]
	return {
		Id = room.Id,
		Phase = room.Phase,
		Access = room.Access,
		Limit = room.Limit,
		Choice = room.Choice,
		Leader = if leader then leader.UserId else nil,
		TimeLeft = if room.Phase == "Countdown" then math.max(0, math.ceil(room.EndsAt - clock())) else 0,
		Members = members,
	}
end

function Rooms.GetSnapshot(_self: any, id: string): Snapshot?
	local room = byId[id]
	return if room then snapshot(room) else nil
end

function Rooms.GetSnapshots(_self: any): { Snapshot }
	local list = {}
	for _, room in rooms do
		table.insert(list, snapshot(room))
	end
	return list
end

function Rooms.GetRoomId(_self: any, player: Player): string?
	local room = roomOf[player]
	return if room then room.Id else nil
end

function Rooms.GetMembers(_self: any, id: string): { Player }
	local room = byId[id]
	return if room then table.clone(room.Members) else {}
end

-- For tests: replace the clock or the friend lookup.
function Rooms.SetClock(_self: any, newClock: () -> number)
	clock = newClock
end

function Rooms.SetFriendCheck(_self: any, check: ((player: Player, leader: Player) -> boolean)?)
	friendCheck = check or defaultFriendCheck
end

local function changed(room: Room)
	ctx().Events:Publish("Rooms.Changed", room.Id)
	ctx().GetModule("RemoteManager"):FireAllClients("Rooms.Update", Rooms.GetSnapshots(Rooms))
end

local function reset(room: Room)
	room.Phase = "Waiting"
	room.Access = "Open"
	room.Limit = maxPlayers
	room.Choice = choices[1]
	room.Ready = {}
end

local function stopCountdown(room: Room)
	if room.Phase == "Countdown" then
		room.Phase = "Waiting"
	end
end

local function remove(player: Player, reason: string)
	local room = roomOf[player]
	if not room then
		return
	end
	roomOf[player] = nil
	room.Ready[player] = nil
	local index = table.find(room.Members, player)
	if index then
		table.remove(room.Members, index)
	end
	stopCountdown(room)
	if #room.Members == 0 then
		reset(room)
	end
	ctx().Events:Publish("Rooms.Left", player, room.Id, reason)
	changed(room)
end

-- Checks that do not yield; run before and after the friend lookup.
local function canJoin(player: Player, room: Room?): (boolean, string?)
	if not ctx().GetModule("PlayerManager"):IsActive(player) then
		return false, "NotTracked"
	elseif not room then
		return false, "UnknownRoom"
	elseif roomOf[player] then
		return false, "AlreadyInRoom"
	elseif room.Phase ~= "Waiting" then
		return false, "Busy"
	elseif #room.Members >= room.Limit then
		return false, "Full"
	end
	return true, nil
end

function Rooms.Join(_self: any, player: Player, id: string): (boolean, string?)
	local room = byId[id]
	local ok, reason = canJoin(player, room)
	if not ok then
		return false, reason
	end
	local leader = room.Members[1]
	if leader and room.Access == "Friends" then
		if not friendCheck(player, leader) then
			return false, "FriendsOnly"
		end
		-- The lookup may have yielded: the room can be different by now.
		ok, reason = canJoin(player, room)
		if not ok then
			return false, reason
		elseif room.Members[1] ~= leader then
			return false, "Busy"
		end
	end
	roomOf[player] = room
	table.insert(room.Members, player)
	ctx().Events:Publish("Rooms.Joined", player, room.Id)
	changed(room)
	return true, nil
end

function Rooms.Leave(_self: any, player: Player): (boolean, string?)
	local room = roomOf[player]
	if not room then
		return false, "NotInRoom"
	elseif room.Phase == "Departing" then
		return false, "Busy"
	end
	remove(player, "Left")
	return true, nil
end

function Rooms.SetReady(_self: any, player: Player, ready: boolean): (boolean, string?)
	local room = roomOf[player]
	if not room then
		return false, "NotInRoom"
	elseif room.Phase == "Departing" then
		return false, "Busy"
	end
	if ready then
		room.Ready[player] = true
	else
		room.Ready[player] = nil
	end
	if not ready and room.Members[1] ~= player then
		stopCountdown(room)
	end
	changed(room)
	return true, nil
end

-- The room a player leads, while it can still be changed.
local function ledBy(player: Player): (Room?, string?)
	local room = roomOf[player]
	if not room then
		return nil, "NotInRoom"
	elseif room.Members[1] ~= player then
		return nil, "NotLeader"
	elseif room.Phase == "Departing" then
		return nil, "Busy"
	end
	return room, nil
end

function Rooms.Configure(_self: any, player: Player, options: Options): (boolean, string?)
	local room, reason = ledBy(player)
	if not room then
		return false, reason
	elseif room.Phase ~= "Waiting" then
		return false, "Busy"
	end
	local limit = options.Limit or room.Limit
	if limit % 1 ~= 0 or limit < #room.Members or limit > maxPlayers then
		return false, "BadLimit"
	elseif options.Choice and not table.find(choices, options.Choice) then
		return false, "BadChoice"
	end
	room.Limit = limit
	room.Choice = options.Choice or room.Choice
	room.Access = options.Access or room.Access
	changed(room)
	return true, nil
end

function Rooms.Kick(_self: any, player: Player, userId: number): (boolean, string?)
	local room, reason = ledBy(player)
	if not room then
		return false, reason
	end
	for _, member in room.Members do
		if member.UserId == userId and member ~= player then
			remove(member, "Kicked")
			return true, nil
		end
	end
	return false, "NotAMember"
end

function Rooms.Depart(_self: any, player: Player): (boolean, string?)
	local room, reason = ledBy(player)
	if not room then
		return false, reason
	elseif room.Phase ~= "Waiting" then
		return false, "Busy"
	end
	for index, member in room.Members do
		if index > 1 and not room.Ready[member] then
			return false, "NotReady"
		end
	end
	room.Phase = "Countdown"
	room.EndsAt = clock() + countdown
	room.LastSecond = math.ceil(countdown)
	changed(room)
	return true, nil
end

function Rooms.Reopen(_self: any, id: string): boolean
	local room = byId[id]
	if not room or room.Phase ~= "Departing" then
		return false
	end
	room.Phase = "Waiting"
	room.Ready = {}
	changed(room)
	return true
end

function Rooms.Tick(_self: any)
	local now = clock()
	for _, room in rooms do
		if room.Phase ~= "Countdown" then
			continue
		end
		if now >= room.EndsAt then
			room.Phase = "Departing"
			changed(room)
			ctx().Events:Publish("Rooms.Departing", room.Id, table.clone(room.Members), room.Choice)
		else
			local second = math.ceil(room.EndsAt - now)
			if second ~= room.LastSecond then
				room.LastSecond = second
				changed(room)
			end
		end
	end
end

function Rooms.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	local s = moduleContext.Settings
	maxPlayers = s.MaxPlayers or 6
	countdown = s.Countdown or 5
	choices = if s.Choices and #s.Choices > 0 then s.Choices else { "Default" }
	rooms = {}
	byId = {}
	roomOf = {}
	for index = 1, s.Count or 6 do
		local room: Room = {
			Id = tostring(index),
			Phase = "Waiting",
			Access = "Open",
			Limit = maxPlayers,
			Choice = choices[1],
			Members = {},
			Ready = {},
			EndsAt = 0,
			LastSecond = 0,
		}
		table.insert(rooms, room)
		byId[room.Id] = room
	end

	local remotes = moduleContext.GetModule("RemoteManager")
	remotes:DeclareEvent("Rooms.Update")
	remotes:DeclareEvent("Rooms.Denied")
	local function request(
		name: string,
		args: { Schema.SchemaNode },
		handler: (player: Player, ...any) -> (boolean, string?)
	)
		remotes:DeclareEvent(name, { ClientCanFire = true, Args = args, RateLimit = { Rate = 4, Burst = 8 } })
		remotes:OnServerEvent(name, function(player: Player, ...: any)
			local ok, reason = handler(player, ...)
			if not ok then
				remotes:FireClient("Rooms.Denied", player, reason)
			end
		end)
	end
	request("Rooms.Join", { Schema.String({ MinLength = 1, MaxLength = 8 }) }, function(player, id)
		return Rooms.Join(Rooms, player, id)
	end)
	request("Rooms.Leave", {}, function(player)
		return Rooms.Leave(Rooms, player)
	end)
	request("Rooms.Ready", { Schema.Boolean() }, function(player, ready)
		return Rooms.SetReady(Rooms, player, ready)
	end)
	request("Rooms.Configure", {
		Schema.Record({
			Access = Schema.Enum({ "Open", "Friends" }, { Optional = true }),
			Limit = Schema.Number({ Optional = true, Integer = true, Min = 1, Max = 50 }),
			Choice = Schema.String({ Optional = true, MinLength = 1, MaxLength = 64 }),
		}),
	}, function(player, options)
		return Rooms.Configure(Rooms, player, options)
	end)
	request("Rooms.Kick", { Schema.Number({ Integer = true }) }, function(player, userId)
		return Rooms.Kick(Rooms, player, userId)
	end)
	request("Rooms.Depart", {}, function(player)
		return Rooms.Depart(Rooms, player)
	end)

	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Joined", function(player: Player)
		remotes:FireClient("Rooms.Update", player, Rooms.GetSnapshots(Rooms))
	end))
	moduleContext.Trove:Add(moduleContext.Events:Subscribe("Player.Leaving", function(player: Player)
		remove(player, "Disconnected")
	end))
end

function Rooms.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	if moduleContext.Settings.AutoTick ~= false then
		moduleContext.Trove:Add(task.spawn(function()
			while true do
				task.wait(0.2)
				Rooms.Tick(Rooms)
			end
		end))
	end
end

function Rooms.Destroy(_self: any)
	rooms = {}
	byId = {}
	roomOf = {}
	friendCheck = defaultFriendCheck
	context = nil
end

return Rooms
