--!strict
-- A cabin with five things to read.

local Lighting = game:GetService("Lighting")

local Map = { Name = "TwoStories" }

local WALL, WOOD = Color3.fromRGB(98, 80, 62), Color3.fromRGB(70, 50, 34)
local PAPER = Color3.fromRGB(222, 212, 184)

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

local function clue(parent: Instance, entry: string, size: Vector3, position: Vector3, color: Color3)
	local item = part(parent, entry, size, position, color)
	item:SetAttribute("HK_Action", "Document")
	item:SetAttribute("HK_Entry", entry)
	item:SetAttribute("HK_Prompt", "Read")
	item:AddTag("HK_Interactable")
end

function Map.Build(parent: Instance)
	local map = Instance.new("Model")
	map.Name = Map.Name

	part(map, "Floor", Vector3.new(40, 1, 40), Vector3.new(0, -0.5, 0), WOOD)
	part(map, "Roof", Vector3.new(40, 1, 40), Vector3.new(0, 12.5, 0), WOOD)
	part(map, "North", Vector3.new(40, 12, 1), Vector3.new(0, 6, -20), WALL)
	part(map, "South", Vector3.new(40, 12, 1), Vector3.new(0, 6, 20), WALL)
	part(map, "West", Vector3.new(1, 12, 40), Vector3.new(-20, 6, 0), WALL)
	part(map, "East", Vector3.new(1, 12, 40), Vector3.new(20, 6, 0), WALL)
	part(map, "Table", Vector3.new(8, 3, 4), Vector3.new(0, 1.5, -10), WOOD)
	part(map, "Shelf", Vector3.new(2, 4, 6), Vector3.new(-18, 2, 4), WOOD)
	part(map, "Door", Vector3.new(5, 9, 0.4), Vector3.new(10, 4.5, 19.3), WOOD)

	clue(map, "Letter", Vector3.new(1, 0.1, 1.4), Vector3.new(-2, 3.05, -10), PAPER)
	clue(map, "Photo", Vector3.new(0.1, 1.6, 2), Vector3.new(19.4, 5, 0), Color3.fromRGB(150, 140, 124))
	clue(map, "Ticket", Vector3.new(0.5, 0.1, 1), Vector3.new(-18, 4.05, 4), Color3.fromRGB(200, 120, 90))
	clue(map, "Scratches", Vector3.new(1, 1.4, 0.1), Vector3.new(10, 3, 19.05), Color3.fromRGB(28, 20, 14))
	clue(map, "Calendar", Vector3.new(1.8, 2.4, 0.1), Vector3.new(-8, 5, -19.4), PAPER)

	local lamp = part(map, "Lamp", Vector3.new(1.5, 0.5, 1.5), Vector3.new(0, 11.7, -2), Color3.fromRGB(255, 220, 160))
	local light = Instance.new("PointLight")
	light.Range = 36
	light.Brightness = 1.6
	light.Parent = lamp
	lamp:SetAttribute("HK_Id", "Lamp")
	lamp:AddTag("HK_Light")

	local spawn = Instance.new("SpawnLocation")
	spawn.Size = Vector3.new(4, 0.2, 4)
	spawn.CFrame = CFrame.new(0, 0.1, 10)
	spawn.Color = WOOD
	spawn.Anchored = true
	spawn.Parent = map

	Lighting.ClockTime = 0
	Lighting.Brightness = 0.5
	Lighting.Ambient = Color3.fromRGB(16, 16, 20)
	Lighting.OutdoorAmbient = Color3.fromRGB(16, 16, 20)
	map.Parent = parent
end

return Map
