--!strict
--[[
	TestMap
	A greybox of Area 2 for the first playtest: a hall, six rows of three
	houses, hedges that break the line of sight, and everything the modules
	need (tags and attributes, docs/MapIntegration.md). It is built only when
	the place has no "Area2TestMap" model, so a real map can replace it.
	Layout only; look, sound and light come later.
]]

local Lighting = game:GetService("Lighting")

local Area2 = require(script.Parent.Area2)

local WOOD = Color3.fromRGB(92, 72, 52)
local DARK_WOOD = Color3.fromRGB(60, 46, 34)
local LEAF = Color3.fromRGB(38, 52, 34)
local CLOTH = Color3.fromRGB(150, 146, 136)
local RAINCOAT = Color3.fromRGB(52, 58, 54)

local TestMap = { Name = "Area2TestMap" }

type Finding = { House: number, Entry: string, Prompt: string }
-- What can be documented inside the houses, per row.
local FINDINGS: { [number]: Finding } = {
	[1] = { House = 2, Entry = "Plates", Prompt = "Foto meja makan" },
	[2] = { House = 1, Entry = "Peephole", Prompt = "Foto pintu" },
	[3] = { House = 1, Entry = "Bell", Prompt = "Foto lonceng" },
	[4] = { House = 2, Entry = "Wardrobe", Prompt = "Foto lemari" },
	[5] = { House = 3, Entry = "Stove", Prompt = "Foto tungku" },
	[6] = { House = 2, Entry = "YusranNote", Prompt = "Foto kertas" },
}

local function part(parent: Instance, name: string, size: Vector3, cframe: CFrame, color: Color3): Part
	local item = Instance.new("Part")
	item.Name = name
	item.Size = size
	item.CFrame = cframe
	item.Color = color
	item.Material = Enum.Material.Wood
	item.Anchored = true
	item.Parent = parent
	return item
end

local function invisible(parent: Instance, name: string, size: Vector3, cframe: CFrame): Part
	local item = part(parent, name, size, cframe, CLOTH)
	item.Transparency = 1
	item.CanCollide = false
	item.CanTouch = false
	item.CanQuery = false
	return item
end

local function zone(parent: Instance, id: string, label: string, size: Vector3, cframe: CFrame)
	local item = invisible(parent, "Zone_" .. id, size, cframe)
	item:SetAttribute("HK_Id", id)
	item:SetAttribute("HK_Label", label)
	item:AddTag("HK_Zone")
end

local function document(item: Part, entry: string, prompt: string)
	item:SetAttribute("HK_Action", "Document")
	item:SetAttribute("HK_Entry", entry)
	item:SetAttribute("HK_Prompt", prompt)
	item:SetAttribute("HK_HoldDuration", 1)
	item:AddTag("HK_Interactable")
end

local function glimpseSpot(parent: Instance, cframe: CFrame, group: string?)
	local item = invisible(parent, "GlimpseSpot", Vector3.new(1, 0.2, 1), cframe)
	if group then
		item:SetAttribute("HK_Group", group)
		item:SetAttribute("HK_Enabled", false) -- Chapter1 enables it with the finding
	end
	item:AddTag("HK_GlimpseSpot")
end

local function writing(item: Part, text: string)
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 50
	gui.Parent = item
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.TextColor3 = Color3.fromRGB(225, 222, 210)
	label.TextScaled = true
	label.Text = text
	label.Parent = gui
end

--[[
	A 16 x 14 stud house on origin (floor centre, front towards -Z): door gap
	at the front, window at the back.
]]
local function house(parent: Instance, origin: CFrame, row: number, open: boolean): Model
	local model = Instance.new("Model")
	model.Name = "House"
	model.Parent = parent
	local function wall(name: string, x: number, y: number, z: number, px: number, py: number, pz: number)
		part(model, name, Vector3.new(x, y, z), origin * CFrame.new(px, py, pz), WOOD)
	end
	wall("Floor", 16, 0.4, 14, 0, 0.2, 0)
	wall("Left", 0.5, 10, 14, -7.75, 5.4, 0)
	wall("Right", 0.5, 10, 14, 7.75, 5.4, 0)
	wall("FrontLeft", 5.5, 10, 0.5, -5, 5.4, -6.75)
	wall("FrontRight", 5.5, 10, 0.5, 5, 5.4, -6.75)
	wall("FrontTop", 4.5, 2.5, 0.5, 0, 9.15, -6.75)
	wall("BackLeft", 5.5, 10, 0.5, -5, 5.4, 6.75)
	wall("BackRight", 5.5, 10, 0.5, 5, 5.4, 6.75)
	wall("BackBottom", 4.5, 2.5, 0.5, 0, 1.65, 6.75)
	wall("BackTop", 4.5, 2.5, 0.5, 0, 9.15, 6.75)
	part(model, "Roof", Vector3.new(18, 0.6, 16), origin * CFrame.new(0, 10.7, 0), DARK_WOOD)

	-- Hinged on the left, opens inwards.
	local closed = origin * CFrame.new(0, 4.15, -6.75)
	local opened = origin * CFrame.new(-2.1, 4.15, -6.4) * CFrame.Angles(0, math.rad(-95), 0) * CFrame.new(2.2, 0, 0)
	local door = part(model, "Door", Vector3.new(4.4, 7.4, 0.3), if open then opened else closed, DARK_WOOD)
	if not open then
		door:SetAttribute("YM_Row", row)
		door:SetAttribute("YM_To", opened)
		door:SetAttribute("YM_Sound", "DoorCreak")
		door:AddTag("YM_Change")
	end
	return model
end

-- origin: middle of the row's street side, houses along its X axis.
local function buildRow(parent: Instance, row: number, origin: CFrame)
	local id = "Row" .. row
	local folder = Instance.new("Folder")
	folder.Name = id
	folder.Parent = parent
	for index = 1, 3 do
		local at = origin * CFrame.new((index - 2) * 24, 0, 12)
		-- Inside, a step behind the back window, facing out.
		glimpseSpot(folder, at * CFrame.new(0, 0.4, 5) * CFrame.Angles(0, math.pi, 0), id)
		local finding = FINDINGS[row]
		local model = house(folder, at, row, finding.House == index)
		if finding.House == index then
			local item = part(
				model,
				Area2.Entries[finding.Entry].Title,
				Vector3.new(3, 2.5, 1.5),
				at * CFrame.new(-5, 1.65, 2),
				DARK_WOOD
			)
			document(item, finding.Entry, finding.Prompt)
		end
	end
	local post = part(folder, "Angka kapur", Vector3.new(1.6, 7, 1), origin * CFrame.new(-34, 3.5, 2), DARK_WOOD)
	writing(post, tostring(Area2.Rows[row]))
	document(post, id, "Foto angka kapur")
	zone(folder, "deret" .. row, "deret " .. row, Vector3.new(78, 24, 36), origin * CFrame.new(-1, 10, 8))
end

local function buildHall(parent: Instance)
	local hall = Instance.new("Folder")
	hall.Name = "Hall"
	hall.Parent = parent
	local function wall(name: string, size: Vector3, position: Vector3)
		part(hall, name, size, CFrame.new(position), WOOD)
	end
	wall("Floor", Vector3.new(30, 0.4, 22), Vector3.new(0, 0.2, 0))
	wall("Left", Vector3.new(0.5, 12, 22), Vector3.new(-14.75, 6.4, 0))
	wall("Right", Vector3.new(0.5, 12, 22), Vector3.new(14.75, 6.4, 0))
	for _, z in { -10.75, 10.75 } do
		wall("SideA", Vector3.new(11.5, 12, 0.5), Vector3.new(-9, 6.4, z))
		wall("SideB", Vector3.new(11.5, 12, 0.5), Vector3.new(9, 6.4, z))
		wall("Lintel", Vector3.new(6.5, 3.5, 0.5), Vector3.new(0, 10.65, z))
	end
	part(hall, "Roof", Vector3.new(33, 0.6, 25), CFrame.new(0, 12.7, 0), DARK_WOOD)
	local paper = part(hall, "Kertas hasil", Vector3.new(4, 2.8, 2), CFrame.new(-8, 1.8, 5), DARK_WOOD)
	document(paper, "ResultPaper", "Foto kertas hasil")
	local rope = part(hall, "Tali simpul", Vector3.new(0.6, 7, 0.6), CFrame.new(8, 3.9, 5), CLOTH)
	document(rope, "KnotRope", "Foto tali simpul")
	glimpseSpot(hall, CFrame.new(0, 0.4, -8))
	glimpseSpot(hall, CFrame.new(0, 0.4, 8) * CFrame.Angles(0, math.pi, 0))
	zone(hall, "balai", "balai", Vector3.new(36, 24, 28), CFrame.new(0, 10, 0))
end

-- Ordinary things that look like people from the corner of the eye.
local function buildDecoys(parent: Instance)
	for _, position in { Vector3.new(14, 0, 24), Vector3.new(-32, 0, -46) } do
		part(parent, "LinePostA", Vector3.new(0.4, 7, 0.4), CFrame.new(position + Vector3.new(-5, 3.5, 0)), DARK_WOOD)
		part(parent, "LinePostB", Vector3.new(0.4, 7, 0.4), CFrame.new(position + Vector3.new(5, 3.5, 0)), DARK_WOOD)
		part(parent, "Clothesline", Vector3.new(10, 0.1, 0.1), CFrame.new(position + Vector3.new(0, 6.8, 0)), CLOTH)
		part(parent, "Shirt", Vector3.new(2.4, 3, 0.2), CFrame.new(position + Vector3.new(1, 5.2, 0)), CLOTH)
	end
	-- A raincoat starts on the first post and later hangs on the second.
	for index, places in
		{
			{ Vector3.new(-31, 0, 30), Vector3.new(-9, 0, -19) },
			{ Vector3.new(18, 0, -40), Vector3.new(9, 0, 19) },
		}
	do
		for _, place in places do
			part(parent, "CoatPost", Vector3.new(0.5, 7, 0.5), CFrame.new(place + Vector3.new(0, 3.5, 0)), DARK_WOOD)
		end
		local hook = Vector3.new(0, 3.6, -0.6)
		local coat = part(parent, "Raincoat", Vector3.new(2, 4.2, 0.8), CFrame.new(places[1] + hook), RAINCOAT)
		coat:SetAttribute("YM_After", index * 2)
		coat:SetAttribute("YM_To", CFrame.new(places[2] + hook))
		coat:AddTag("YM_Change")
	end
end

function TestMap.Build(parent: Instance): Model
	local map = Instance.new("Model")
	map.Name = TestMap.Name

	local ground = part(map, "Ground", Vector3.new(320, 2, 320), CFrame.new(0, -1, 0), LEAF)
	ground.Material = Enum.Material.Grass
	for row = 1, 6 do
		local side = if row <= 3 then -1 else 1
		local z = ((row - 1) % 3 - 1) * 80
		buildRow(map, row, CFrame.new(side * 82, 0, z - 8))
		if row % 3 ~= 0 then
			part(map, "Hedge", Vector3.new(96, 12, 3), CFrame.new(side * 82, 6, z + 40), LEAF)
		end
		part(map, "Hedge", Vector3.new(3, 12, 34), CFrame.new(side * 26, 6, z + 26), LEAF)
	end
	buildHall(map)
	buildDecoys(map)

	for index = 1, 6 do
		local position = Vector3.new((index - 3.5) * 5, 0.1, -110)
		local spawn =
			invisible(map, "Spawn", Vector3.new(3, 0.2, 3), CFrame.new(position) * CFrame.Angles(0, math.pi, 0))
		spawn:AddTag("HK_PlayerSpawn")
	end
	map.Parent = parent

	Lighting.ClockTime = 17.8
	Lighting.Brightness = 1
	Lighting.Ambient = Color3.fromRGB(100, 102, 106)
	Lighting.OutdoorAmbient = Color3.fromRGB(150, 153, 160)
	Lighting.FogColor = Color3.fromRGB(96, 102, 108)
	Lighting.FogStart = 20
	Lighting.FogEnd = 200
	return map
end

return table.freeze(TestMap)
