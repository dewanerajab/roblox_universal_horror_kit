--!strict
--[[
	LobbyMap
	A greybox of the search team's base: a river bank with the Posko tent and
	three boards, and a dock with six boats, one per room. Built only when the
	place has no "YM_Lobby" model, so a real map can replace it.

	What Lobby needs from the map, per boat (id "1" to "6"):
		Boats["<id>"].Deck      part the members stand on
		Boats["<id>"].Landing   part on the dock where they get off
		Boats["<id>"].Deck.Status.Text   label with the room's state
		a part tagged HK_Interactable, HK_Action "BoardBoat", HK_Group "<id>"
	and spawn points in the group "Lobby".

	The map stands far away from the chapter's map, so both can be in the
	place while editing.
]]

local Lighting = game:GetService("Lighting")

local WOOD = Color3.fromRGB(112, 90, 66)
local DARK_WOOD = Color3.fromRGB(70, 54, 40)
local GRASS = Color3.fromRGB(62, 78, 52)
local LEAF = Color3.fromRGB(38, 52, 34)
local WATER = Color3.fromRGB(74, 78, 66)
local TARP = Color3.fromRGB(150, 84, 44)
local PAPER = Color3.fromRGB(212, 203, 178)
local INK = Color3.fromRGB(38, 34, 28)
local LAMP = Color3.fromRGB(255, 214, 150)

local ORIGIN = CFrame.new(3000, 0, 0)

local LobbyMap = { Name = "YM_Lobby", WaterLevel = -4 }

local function part(parent: Instance, name: string, size: Vector3, offset: CFrame, color: Color3): Part
	local item = Instance.new("Part")
	item.Name = name
	item.Size = size
	item.CFrame = ORIGIN * offset
	item.Color = color
	item.Material = Enum.Material.Wood
	item.Anchored = true
	item.Parent = parent
	return item
end

local function invisible(parent: Instance, name: string, size: Vector3, offset: CFrame, collide: boolean): Part
	local item = part(parent, name, size, offset, PAPER)
	item.Transparency = 1
	item.CanCollide = collide
	item.CanTouch = false
	item.CanQuery = false
	return item
end

-- Text on the side of a part that faces +Z before `item` is turned.
local function writing(item: Part, title: string, body: string)
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Back
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 50
	gui.Parent = item
	local function label(name: string, y: number, height: number, size: number, text: string)
		local text_ = Instance.new("TextLabel")
		text_.Name = name
		text_.Position = UDim2.fromScale(0.06, y)
		text_.Size = UDim2.fromScale(0.88, height)
		text_.BackgroundTransparency = 1
		text_.Font = Enum.Font.SourceSans
		text_.TextSize = size
		text_.TextColor3 = INK
		text_.TextWrapped = true
		text_.TextXAlignment = Enum.TextXAlignment.Left
		text_.TextYAlignment = Enum.TextYAlignment.Top
		text_.Text = text
		text_.Parent = gui
	end
	label("Title", 0.06, 0.18, 46, title)
	label("Body", 0.26, 0.7, 32, body)
end

local function board(parent: Instance, name: string, x: number, title: string, body: string)
	part(parent, "PostA", Vector3.new(0.5, 8, 0.5), CFrame.new(x - 4.5, 4, 8), DARK_WOOD)
	part(parent, "PostB", Vector3.new(0.5, 8, 0.5), CFrame.new(x + 4.5, 4, 8), DARK_WOOD)
	local sheet = part(parent, name, Vector3.new(9, 6, 0.3), CFrame.new(x, 5, 8.3), PAPER)
	sheet.Material = Enum.Material.SmoothPlastic
	writing(sheet, title, body)
end

local function lamp(parent: Instance, x: number, z: number)
	part(parent, "LampPost", Vector3.new(0.4, 9, 0.4), CFrame.new(x, 4.5, z), DARK_WOOD)
	local bulb = part(parent, "Lamp", Vector3.new(0.9, 0.9, 0.9), CFrame.new(x, 9.2, z), LAMP)
	bulb.Material = Enum.Material.Neon
	local light = Instance.new("PointLight")
	light.Color = LAMP
	light.Range = 26
	light.Brightness = 1.2
	light.Parent = bulb
end

local function boat(parent: Instance, id: string, side: number, z: number)
	local model = Instance.new("Model")
	model.Name = id
	model.Parent = parent
	local x = side * 14
	local deck = part(model, "Deck", Vector3.new(8, 1, 16), CFrame.new(x, -1.5, z), WOOD)
	part(model, "RailOut", Vector3.new(0.5, 2, 16), CFrame.new(x + side * 4, -0.2, z), DARK_WOOD)
	part(model, "RailIn", Vector3.new(0.5, 1.2, 16), CFrame.new(x - side * 4, -0.6, z), DARK_WOOD)
	part(model, "Bow", Vector3.new(8, 2, 0.5), CFrame.new(x, -0.2, z - 8), DARK_WOOD)
	part(model, "Stern", Vector3.new(8, 2, 0.5), CFrame.new(x, -0.2, z + 8), DARK_WOOD)
	invisible(model, "Landing", Vector3.new(2, 0.2, 2), CFrame.new(side * 3.5, 0.1, z), false)

	local post = part(model, "Tiang perahu " .. id, Vector3.new(0.8, 4, 0.8), CFrame.new(side * 6.4, 2, z), DARK_WOOD)
	post:SetAttribute("HK_Action", "BoardBoat")
	post:SetAttribute("HK_Group", id)
	post:SetAttribute("HK_Prompt", "Naik perahu " .. id)
	post:AddTag("HK_Interactable")

	local sign = Instance.new("BillboardGui")
	sign.Name = "Status"
	sign.Size = UDim2.fromScale(9, 2.4)
	sign.StudsOffsetWorldSpace = Vector3.new(0, 7, 0)
	sign.MaxDistance = 90
	sign.Parent = deck
	local text = Instance.new("TextLabel")
	text.Name = "Text"
	text.Size = UDim2.fromScale(1, 1)
	text.BackgroundTransparency = 1
	text.Font = Enum.Font.SourceSansBold
	text.TextScaled = true
	text.TextColor3 = PAPER
	text.TextStrokeTransparency = 0.4
	text.Text = "Perahu " .. id
	text.Parent = sign
end

local function buildBank(parent: Instance)
	local bank = Instance.new("Folder")
	bank.Name = "Bank"
	bank.Parent = parent
	local ground = part(bank, "Ground", Vector3.new(130, 8, 70), CFrame.new(0, -4, 35), GRASS)
	ground.Material = Enum.Material.Grass
	part(bank, "TreesBack", Vector3.new(130, 26, 4), CFrame.new(0, 13, 68), LEAF)
	part(bank, "TreesLeft", Vector3.new(4, 26, 70), CFrame.new(-63, 13, 35), LEAF)
	part(bank, "TreesRight", Vector3.new(4, 26, 70), CFrame.new(63, 13, 35), LEAF)

	for _, corner in { Vector3.new(-9, 0, -7), Vector3.new(9, 0, -7), Vector3.new(-9, 0, 7), Vector3.new(9, 0, 7) } do
		part(bank, "TentPole", Vector3.new(0.5, 9, 0.5), CFrame.new(corner + Vector3.new(-36, 4.5, 34)), DARK_WOOD)
	end
	local roof = part(bank, "Tenda posko", Vector3.new(20, 0.4, 16), CFrame.new(-36, 9.2, 34), TARP)
	roof.Material = Enum.Material.Fabric
	part(bank, "Meja posko", Vector3.new(8, 3, 3), CFrame.new(-36, 1.5, 34), WOOD)
	local radio =
		part(bank, "Radio posko", Vector3.new(1.6, 1, 1), CFrame.new(-34, 3.5, 34), Color3.fromRGB(40, 44, 42))
	radio.Material = Enum.Material.Metal

	board(
		bank,
		"Papan orang hilang",
		-20,
		"DICARI: DAMAR ARIPIN",
		"31 tahun, petugas pendataan.\nLokasi terakhir: Desa Lembah Riam.\nLaporan terakhir: dua hari lalu, pukul 18.00.\n“Semua aman. Besok saya turun.”"
	)
	board(
		bank,
		"Papan peta",
		20,
		"PETA SUNGAI",
		"1. Desa Lembah Riam\n2. (belum dipetakan)\n3. (belum dipetakan)\n4. (belum dipetakan)\n5. (belum dipetakan)"
	)
	board(bank, "Buku keberangkatan", 34, "BUKU KEBERANGKATAN", "Belum ada regu yang kembali.")

	for _, x in { -11, 11 } do
		lamp(bank, x, 4)
	end
	for index = 1, 12 do
		local column, row = (index - 1) % 6, (index - 1) // 6
		local spawn =
			invisible(bank, "Spawn", Vector3.new(3, 0.2, 3), CFrame.new((column - 2.5) * 5, 0.1, 34 + row * 6), false)
		spawn:SetAttribute("HK_Group", "Lobby")
		spawn:AddTag("HK_PlayerSpawn")
	end
end

local function buildRiver(parent: Instance)
	local river = Instance.new("Folder")
	river.Name = "River"
	river.Parent = parent
	local water = part(river, "Water", Vector3.new(420, 1, 200), CFrame.new(0, LobbyMap.WaterLevel - 0.5, -100), WATER)
	water.Material = Enum.Material.Glass
	water.Transparency = 0.15
	water.CanCollide = false
	part(river, "FarBank", Vector3.new(420, 34, 6), CFrame.new(0, 13, -202), LEAF)
	part(river, "BankLeft", Vector3.new(6, 34, 200), CFrame.new(-150, 13, -100), LEAF)
	part(river, "BankRight", Vector3.new(6, 34, 200), CFrame.new(150, 13, -100), LEAF)
end

function LobbyMap.Build(parent: Instance): Model
	local map = Instance.new("Model")
	map.Name = LobbyMap.Name
	map:SetAttribute("WaterLevel", ORIGIN.Position.Y + LobbyMap.WaterLevel)
	buildBank(map)
	buildRiver(map)

	local dock = Instance.new("Folder")
	dock.Name = "Dock"
	dock.Parent = map
	part(dock, "Dermaga", Vector3.new(14, 1, 76), CFrame.new(0, -0.5, -37), WOOD)
	for _, z in { -26, -48, -70 } do
		lamp(dock, 0, z)
	end

	local boats = Instance.new("Folder")
	boats.Name = "Boats"
	boats.Parent = map
	for index = 1, 6 do
		local side = if index % 2 == 1 then -1 else 1
		boat(boats, tostring(index), side, -15 - (index - 1) // 2 * 22)
	end
	map.Parent = parent
	return map
end

-- Late afternoon, clearer than the village.
function LobbyMap.ApplyLight()
	Lighting.ClockTime = 16.6
	Lighting.Brightness = 2
	Lighting.Ambient = Color3.fromRGB(110, 106, 98)
	Lighting.OutdoorAmbient = Color3.fromRGB(150, 144, 130)
	Lighting.FogColor = Color3.fromRGB(150, 146, 132)
	Lighting.FogStart = 80
	Lighting.FogEnd = 420
end

return table.freeze(LobbyMap)
