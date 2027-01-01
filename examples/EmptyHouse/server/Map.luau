--!strict
-- A dark road (the player starts at z = 0) and a house at its end (z = -110).

local Lighting = game:GetService("Lighting")

local Map = { Name = "EmptyHouse" }

local HOUSE = -110 -- z of its centre
local WALL, WOOD = Color3.fromRGB(104, 98, 90), Color3.fromRGB(84, 60, 40)
local EARTH = Color3.fromRGB(58, 54, 46)

local function part(parent: Instance, name: string, size: Vector3, position: Vector3, color: Color3): Part
	local item = Instance.new("Part")
	item.Name = name
	item.Size = size
	item.CFrame = CFrame.new(position)
	item.Color = color
	item.Anchored = true
	item.Parent = parent
	return item
end

local function mark(item: Instance, tag: string, id: string)
	item:SetAttribute("HK_Id", id)
	item:AddTag(tag)
end

local function lamp(parent: Instance, id: string, group: string, position: Vector3, range: number): Part
	local item = part(parent, id, Vector3.new(1.5, 0.5, 1.5), position, Color3.fromRGB(255, 220, 160))
	local light = Instance.new("PointLight")
	light.Range = range
	light.Brightness = 2
	light.Parent = item
	item:SetAttribute("HK_Group", group)
	mark(item, "HK_Light", id)
	return item
end

function Map.Build(parent: Instance)
	local map = Instance.new("Model")
	map.Name = Map.Name

	part(map, "Ground", Vector3.new(160, 1, 200), Vector3.new(0, -0.5, -60), EARTH)
	-- The house: a doorway and a window towards the road.
	part(map, "HouseFloor", Vector3.new(30, 0.2, 24), Vector3.new(0, 0.1, HOUSE), WOOD)
	part(map, "HouseRoof", Vector3.new(32, 1, 26), Vector3.new(0, 12.5, HOUSE), WOOD)
	part(map, "HouseBack", Vector3.new(30, 12, 1), Vector3.new(0, 6, HOUSE - 12), WALL)
	part(map, "HouseLeft", Vector3.new(1, 12, 24), Vector3.new(-15, 6, HOUSE), WALL)
	part(map, "HouseRight", Vector3.new(1, 12, 24), Vector3.new(15, 6, HOUSE), WALL)
	part(map, "FrontLeft", Vector3.new(12, 12, 1), Vector3.new(-9, 6, HOUSE + 12), WALL)
	part(map, "AboveDoor", Vector3.new(6, 3, 1), Vector3.new(0, 10.5, HOUSE + 12), WALL)
	part(map, "BelowWindow", Vector3.new(12, 4, 1), Vector3.new(9, 2, HOUSE + 12), WALL)
	part(map, "AboveWindow", Vector3.new(12, 3, 1), Vector3.new(9, 10.5, HOUSE + 12), WALL)

	local door = part(map, "Door", Vector3.new(6, 9, 0.5), Vector3.new(0, 4.5, HOUSE + 12), WOOD)
	mark(door, "HK_ChangeObject", "Door")
	local open = part(map, "DoorOpen", Vector3.new(6, 9, 0.5), Vector3.new(-3, 4.5, HOUSE + 15), WOOD)
	open.CFrame *= CFrame.Angles(0, math.rad(90), 0)
	mark(open, "HK_ChangeTarget", "DoorOpen")

	local zone = part(map, "Zone", Vector3.new(30, 12, 24), Vector3.new(0, 6, HOUSE), WALL)
	zone.Transparency = 1
	zone.CanCollide = false
	zone.CanTouch = false
	zone.CanQuery = false
	mark(zone, "HK_Zone", "House")

	local inside = part(map, "HouseLamp", Vector3.new(1.5, 0.5, 1.5), Vector3.new(6, 11, HOUSE), WALL)
	local light = Instance.new("PointLight")
	light.Range = 30
	light.Brightness = 2
	light.Color = Color3.fromRGB(255, 190, 120)
	light.Parent = inside
	mark(inside, "HK_ChangeObject", "HouseLamp")

	for index = 1, 3 do
		local z = 20 - index * 30
		part(map, "Pole", Vector3.new(0.6, 14, 0.6), Vector3.new(12, 7, z), WOOD)
		lamp(map, "RoadLamp" .. index, "Road", Vector3.new(12, 14, z), 34)
	end
	-- They lead from the house towards the road.
	for index = 1, 6 do
		local side = if index % 2 == 0 then 0.7 else -0.7
		local print = part(
			map,
			"Print" .. index,
			Vector3.new(0.8, 0.05, 1.8),
			Vector3.new(side, 0.03, HOUSE + 14 + index * 9),
			Color3.fromRGB(30, 22, 18)
		)
		print.CanCollide = false
		print:SetAttribute("HK_Hidden", true)
		mark(print, "HK_ChangeObject", "Print" .. index)
	end

	local spawn = Instance.new("SpawnLocation")
	spawn.Size = Vector3.new(4, 0.2, 4)
	spawn.CFrame = CFrame.new(0, 0.1, 10)
	spawn.Color = EARTH
	spawn.Anchored = true
	spawn.Parent = map

	Lighting.ClockTime = 0
	Lighting.Brightness = 0.5
	Lighting.Ambient = Color3.fromRGB(18, 20, 28)
	Lighting.OutdoorAmbient = Color3.fromRGB(26, 28, 38)
	map.Parent = parent
end

return Map
