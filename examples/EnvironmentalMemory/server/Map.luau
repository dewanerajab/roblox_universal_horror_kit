--!strict
--[[
	Two rooms joined by a corridor whose doorways do not face each other, so
	that neither room can be seen from the other:

		Bedroom (x = -30)  |  corridor  |  Study (x = 30)
]]

local Map = { Name = "MemoryRooms" }

local WALL = Color3.fromRGB(120, 116, 108)
local WOOD = Color3.fromRGB(96, 68, 44)

local function part(parent: Instance, name: string, size: Vector3, cframe: CFrame, color: Color3): Part
	local item = Instance.new("Part")
	item.Name = name
	item.Size = size
	item.CFrame = cframe
	item.Color = color
	item.Anchored = true
	item.Parent = parent
	return item
end

local function mark(item: Instance, tag: string, id: string)
	item:SetAttribute("HK_Id", id)
	item:AddTag(tag)
end

local function lamp(parent: Instance, id: string, group: string, position: Vector3)
	local item = part(parent, id, Vector3.new(2, 0.5, 2), CFrame.new(position), Color3.fromRGB(255, 226, 170))
	local light = Instance.new("PointLight")
	light.Range = 32
	light.Brightness = 1.5
	light.Parent = item
	item:SetAttribute("HK_Group", group)
	mark(item, "HK_ChangeObject", id)
	item:AddTag("HK_Light")
end

local function zone(parent: Instance, id: string, x: number)
	local item = part(parent, "Zone_" .. id, Vector3.new(30, 14, 30), CFrame.new(x, 7, 0), WALL)
	item.Transparency = 1
	item.CanCollide = false
	item.CanTouch = false
	item.CanQuery = false
	mark(item, "HK_Zone", id)
end

local function write(item: Part, face: Enum.NormalId, line: string)
	local surface = Instance.new("SurfaceGui")
	surface.Face = face
	surface.Parent = item
	local text = Instance.new("TextLabel")
	text.Size = UDim2.fromScale(1, 1)
	text.BackgroundTransparency = 1
	text.TextScaled = true
	text.TextColor3 = Color3.fromRGB(120, 16, 16)
	text.Text = line
	text.Parent = surface
end

function Map.Build(parent: Instance)
	local map = Instance.new("Model")
	map.Name = Map.Name

	part(map, "Floor", Vector3.new(92, 1, 32), CFrame.new(0, -0.5, 0), WOOD)
	part(map, "Ceiling", Vector3.new(92, 1, 32), CFrame.new(0, 14.5, 0), WALL)
	part(map, "North", Vector3.new(92, 14, 1), CFrame.new(0, 7, -15.5), WALL)
	part(map, "South", Vector3.new(92, 14, 1), CFrame.new(0, 7, 15.5), WALL)
	part(map, "West", Vector3.new(1, 14, 32), CFrame.new(-45.5, 7, 0), WALL)
	part(map, "East", Vector3.new(1, 14, 32), CFrame.new(45.5, 7, 0), WALL)
	-- Doorways: at the south end of the bedroom, at the north end of the study.
	part(map, "BedroomWall", Vector3.new(1, 14, 25), CFrame.new(-14.5, 7, -2.5), WALL)
	part(map, "StudyWall", Vector3.new(1, 14, 25), CFrame.new(14.5, 7, 2.5), WALL)
	part(map, "Screen", Vector3.new(1, 14, 20), CFrame.new(0, 7, 0), WALL)

	local spawn = Instance.new("SpawnLocation")
	spawn.Size = Vector3.new(4, 0.2, 4)
	spawn.CFrame = CFrame.new(-7, 0.1, 0)
	spawn.Color = WALL
	spawn.Anchored = true
	spawn.Parent = map
	zone(map, "Bedroom", -30)
	zone(map, "Study", 30)
	lamp(map, "BedroomLamp", "Bedroom", Vector3.new(-30, 13.5, 0))
	lamp(map, "StudyLamp", "Study", Vector3.new(30, 13.5, 0))

	local seat = Vector3.new(3, 4, 3)
	local chair = part(map, "Chair", seat, CFrame.new(-36, 2, -6), WOOD)
	mark(chair, "HK_ChangeObject", "Chair")
	local facingWall = part(map, "ChairFacingWall", seat, CFrame.new(-43, 2, 0) * CFrame.Angles(0, 1.6, 0), WOOD)
	mark(facingWall, "HK_ChangeTarget", "ChairFacingWall")
	local byDoor = part(map, "ChairByDoor", seat, CFrame.new(-22, 2, 8), WOOD)
	mark(byDoor, "HK_ChangeTarget", "ChairByDoor")

	local writing = part(map, "Writing", Vector3.new(14, 5, 0.2), CFrame.new(-30, 7, -14.8), WALL)
	writing:SetAttribute("HK_Hidden", true)
	write(writing, Enum.NormalId.Back, "KAMU SUDAH PERNAH KE SINI")
	mark(writing, "HK_ChangeObject", "Writing")
	-- In the corridor: two players read two different notes.
	local note = part(map, "Note", Vector3.new(0.2, 4, 6), CFrame.new(-0.7, 6, 0), Color3.fromRGB(214, 206, 180))
	write(note, Enum.NormalId.Left, "...")
	mark(note, "HK_ChangeObject", "Note")

	local painting = part(map, "Painting", Vector3.new(0.3, 5, 7), CFrame.new(44.8, 7, 0), Color3.fromRGB(54, 74, 92))
	mark(painting, "HK_ChangeObject", "Painting")

	local table_ = Instance.new("Model")
	table_.Name = "Table"
	local top = part(table_, "Top", Vector3.new(7, 0.5, 4), CFrame.new(32, 3.2, 6), WOOD)
	part(table_, "Leg", Vector3.new(1, 3, 1), CFrame.new(32, 1.5, 6), WOOD)
	table_.PrimaryPart = top
	mark(table_, "HK_ChangeObject", "Table")
	table_.Parent = map
	local aside = part(map, "TableAside", Vector3.new(7, 0.5, 4), CFrame.new(40, 3.2, -10), WOOD)
	mark(aside, "HK_ChangeTarget", "TableAside")

	map.Parent = parent
end

return Map
