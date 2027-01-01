--!strict
--[[
	Unseen (server, opt-in: Modules = { Unseen = true, Proximity = true })
	Changes things in the world only while nobody is looking: a door that was
	closed is open when the player turns around.

		unseen:Move("Door3", door, openCFrame, {
			Delay = 3,          -- seconds before the first try (default 0)
			MaxDistance = 90,   -- wait until a living player is this close (default: any distance)
			OnApplied = function() audio:PlayAt("DoorCreak", door) end,
		}) -> boolean           -- false when that id is already waiting

		unseen:Change("Writing", object, function() show(object) end, {
			To = cframe,        -- where the object will be, when it also moves
			Points = { v3 },    -- other places that must be out of sight too
			When = function() return roomIsEmpty end, -- wait until this is true as well
			Delay, MaxDistance, OnApplied -- as above
		}) -> boolean           -- object: a BasePart or a Model

		unseen:IsWaiting(id) -> boolean
		unseen:Cancel(id)

	An object counts as seen when, for any living player, its old or new place is
	closer than MinDistance, or is inside the view angle with a clear line from
	the head. The server does not know the camera, so the direction the
	character faces is used. That matches first-person games; in third person
	set ViewAngle = 180, which leaves only cover as a reason to be unseen.

	Settings (all optional):
		Interval = 0.25      seconds between checks
		MinDistance = 10     never change anything this close to a player
		SightRange = 200     further away counts as unseen
		ViewAngle = 75       degrees to each side of the facing direction
		AutoTick = true      false: call Tick() yourself

	Events: Unseen.Applied(id, object)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HorrorKit = ReplicatedStorage.HorrorKit
local CoreTypes = require(HorrorKit.Types.CoreTypes)
local Schema = require(HorrorKit.Utilities.Schema)

export type Options = { Delay: number?, MaxDistance: number?, OnApplied: (() -> ())? }
export type ChangeOptions = Options & { To: CFrame?, Points: { Vector3 }?, When: (() -> boolean)? }

type Change = {
	Id: string,
	Object: PVInstance,
	Apply: () -> (),
	To: CFrame?,
	Points: { Vector3 }?,
	When: (() -> boolean)?,
	ReadyAt: number,
	MaxDistance: number,
	OnApplied: (() -> ())?,
}

local HEAD_OFFSET = Vector3.new(0, 1.5, 0)

local context: CoreTypes.ModuleContext? = nil
local waiting: { Change } = {}
local clock: () -> number = os.clock
local settings = { Interval = 0.25, MinDistance = 10, SightRange = 200, ViewAngle = 75 }

local Unseen = {
	Name = "Unseen",
	Dependencies = { "PlayerManager", "Proximity" },
	SettingsSchema = Schema.Record({
		Interval = Schema.Number({ Optional = true, Min = 0.05, Max = 10 }),
		MinDistance = Schema.Number({ Optional = true, Min = 0, Max = 500 }),
		SightRange = Schema.Number({ Optional = true, Min = 1, Max = 5000 }),
		ViewAngle = Schema.Number({ Optional = true, Min = 1, Max = 180 }),
		AutoTick = Schema.Boolean({ Optional = true }),
	}),
}

local function ctx(): CoreTypes.ModuleContext
	assert(context, "Unseen is not running")
	return context
end

function Unseen.SetClock(_self: any, newClock: () -> number)
	clock = newClock
end

local function find(id: string): number?
	for index, change in waiting do
		if change.Id == id then
			return index
		end
	end
	return nil
end

local function boxOf(object: PVInstance): (CFrame, Vector3)
	if object:IsA("Model") then
		return object:GetBoundingBox()
	end
	local part = object :: BasePart
	return part.CFrame, part.Size
end

-- The centre and two opposite corners, for the old and the new place.
local function pointsOf(change: Change): { Vector3 }
	local box, size = boxOf(change.Object)
	local corner = size * 0.45
	local places = { box }
	if change.To then
		table.insert(places, change.To * change.Object:GetPivot():ToObjectSpace(box))
	end
	local points: { Vector3 } = if change.Points then table.clone(change.Points) else {}
	for _, cframe in places do
		table.insert(points, cframe.Position)
		table.insert(points, (cframe * CFrame.new(corner)).Position)
		table.insert(points, (cframe * CFrame.new(-corner)).Position)
	end
	return points
end

local function sees(player: Player, position: Vector3, change: Change, points: { Vector3 }): boolean
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return false
	end
	local proximity = ctx().GetModule("Proximity")
	local eye = position + HEAD_OFFSET
	local look = root.CFrame.LookVector
	local widest = math.cos(math.rad(settings.ViewAngle))
	for _, point in points do
		local offset = point - eye
		local flat = Vector3.new(offset.X, 0, offset.Z)
		local distance = flat.Magnitude
		if distance < settings.MinDistance then
			return true
		end
		if distance <= settings.SightRange and look:Dot(flat / distance) >= widest then
			local hit = proximity:Raycast(eye, offset)
			if not hit or hit.Instance == change.Object or hit.Instance:IsDescendantOf(change.Object) then
				return true
			end
		end
	end
	return false
end

local function canApply(change: Change): boolean
	local proximity = ctx().GetModule("Proximity")
	if change.When and not change.When() then
		return false
	end
	local points = pointsOf(change)
	local centre = (boxOf(change.Object)).Position
	local near = false
	for _, player in ctx().GetModule("PlayerManager"):GetPlayers() do
		local position = proximity:GetPosition(player)
		if position then
			if sees(player, position, change, points) then
				return false
			end
			near = near or (centre - position).Magnitude <= change.MaxDistance
		end
	end
	return near
end

function Unseen.Change(_self: any, id: string, object: PVInstance, apply: () -> (), options: ChangeOptions?): boolean
	if find(id) then
		return false
	end
	local opts: ChangeOptions = options or {}
	table.insert(waiting, {
		Id = id,
		Object = object,
		Apply = apply,
		To = opts.To,
		Points = opts.Points,
		When = opts.When,
		ReadyAt = clock() + (opts.Delay or 0),
		MaxDistance = opts.MaxDistance or math.huge,
		OnApplied = opts.OnApplied,
	})
	return true
end

function Unseen.Move(_self: any, id: string, part: BasePart, to: CFrame, options: Options?): boolean
	local opts: Options = options or {}
	return Unseen.Change(Unseen, id, part, function()
		part.CFrame = to
	end, { To = to, Delay = opts.Delay, MaxDistance = opts.MaxDistance, OnApplied = opts.OnApplied })
end

function Unseen.IsWaiting(_self: any, id: string): boolean
	return find(id) ~= nil
end

function Unseen.Cancel(_self: any, id: string)
	local index = find(id)
	if index then
		table.remove(waiting, index)
	end
end

function Unseen.Tick(_self: any)
	local now = clock()
	for _, change in table.clone(waiting) do
		if now >= change.ReadyAt and canApply(change) then
			Unseen.Cancel(Unseen, change.Id)
			change.Apply()
			if change.OnApplied then
				local ok, err = pcall(change.OnApplied :: any)
				if not ok then
					ctx().Logger:Error("Unseen change '%s' OnApplied failed: %s", change.Id, tostring(err))
				end
			end
			ctx().Events:Publish("Unseen.Applied", change.Id, change.Object)
		end
	end
end

function Unseen.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	waiting = {}
	local s = moduleContext.Settings
	settings = {
		Interval = s.Interval or 0.25,
		MinDistance = s.MinDistance or 10,
		SightRange = s.SightRange or 200,
		ViewAngle = s.ViewAngle or 75,
	}
end

function Unseen.Start(_self: any, moduleContext: CoreTypes.ModuleContext)
	if moduleContext.Settings.AutoTick ~= false then
		moduleContext.Trove:Add(task.spawn(function()
			while true do
				task.wait(settings.Interval)
				Unseen.Tick(Unseen)
			end
		end))
	end
end

function Unseen.Destroy(_self: any)
	waiting = {}
	context = nil
end

return Unseen
