--!strict
-- A dim hall full of pillars: cover in every direction.

local Map = { Name = "Hall" }

local SIZE, GAP = 160, 20

local function part(parent: Instance, name: string, size: Vector3, position: Vector3, color: Color3): Part
	local item = Instance.new("Part")
	item.Name = name
	item.Size = size
	item.Position = position
	item.Color = color
	item.Anchored = true
	item.Parent = parent
	return item
end

function Map.Build(parent: Instance)
	local map = Instance.new("Model")
	map.Name = Map.Name
	local stone, floor = Color3.fromRGB(110, 106, 100), Color3.fromRGB(70, 66, 62)
	part(map, "Floor", Vector3.new(SIZE, 1, SIZE), Vector3.new(0, -0.5, 0), floor)
	part(map, "Ceiling", Vector3.new(SIZE, 1, SIZE), Vector3.new(0, 16.5, 0), stone)
	for _, side in { -1, 1 } do
		part(map, "Wall", Vector3.new(SIZE, 16, 1), Vector3.new(0, 8, side * SIZE / 2), stone)
		part(map, "Wall", Vector3.new(1, 16, SIZE), Vector3.new(side * SIZE / 2, 8, 0), stone)
	end
	local reach = SIZE / 2 - GAP / 2
	for x = -reach, reach, GAP do
		for z = -reach, reach, GAP do
			part(map, "Pillar", Vector3.new(6, 16, 3), Vector3.new(x, 8, z), stone)
			if (x + z) % (GAP * 2) == 0 then
				local lamp = part(
					map,
					"Lamp",
					Vector3.new(2, 0.4, 2),
					Vector3.new(x + GAP / 2, 15.8, z + GAP / 2),
					Color3.fromRGB(255, 226, 170)
				)
				local light = Instance.new("PointLight")
				light.Range = 28
				light.Brightness = 1.2
				light.Parent = lamp
			end
		end
	end
	local spawn = Instance.new("SpawnLocation")
	spawn.Size = Vector3.new(4, 0.2, 4)
	spawn.Position = Vector3.new(0, 0.1, 0)
	spawn.Color = floor
	spawn.Anchored = true
	spawn.Parent = map
	map.Parent = parent
end

return Map
