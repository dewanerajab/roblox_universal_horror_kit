--!strict
--[[
	Interactive Fog demo controls and live numbers. Keys change the fog on this
	client only.
	  1 Ground   2 FullBody   3 next preset   4 / 5 density - / +
	  6 / 7 radius - / +      8 on/off        9 reset
	  0 walk back and forth by itself (so another window can be watched)
]]
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Fog = require(ReplicatedStorage:WaitForChild("HorrorKit").Systems.InteractiveFog)

local player = Players.LocalPlayer
local presets = Fog:GetPresetNames()
local presetIndex = 0
local walking = false

local gui = Instance.new("ScreenGui")
gui.Name = "FogDemo"
gui.ResetOnSpawn = false
local label = Instance.new("TextLabel")
label.AnchorPoint = Vector2.new(0, 1)
label.Position = UDim2.new(0, 8, 1, -8)
label.Size = UDim2.fromOffset(620, 230)
label.BackgroundColor3 = Color3.new(0, 0, 0)
label.BackgroundTransparency = 0.45
label.TextColor3 = Color3.new(1, 1, 1)
label.Font = Enum.Font.Code
label.TextSize = 14
label.TextXAlignment = Enum.TextXAlignment.Left
label.TextYAlignment = Enum.TextYAlignment.Top
label.Parent = gui
gui.Parent = player:WaitForChild("PlayerGui")

local function autoWalk()
	local direction = 1
	while walking do
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if humanoid and root and root:IsA("BasePart") then
			humanoid:MoveTo(root.Position + Vector3.new(0, 0, 14 * direction))
			direction = -direction
		end
		task.wait(1.6)
	end
end

local actions: { [Enum.KeyCode]: () -> () } = {
	[Enum.KeyCode.One] = function()
		Fog:SetMode("Ground")
	end,
	[Enum.KeyCode.Two] = function()
		Fog:SetMode("FullBody")
	end,
	[Enum.KeyCode.Three] = function()
		presetIndex = presetIndex % #presets + 1
		Fog:ApplyPreset(presets[presetIndex])
	end,
	[Enum.KeyCode.Four] = function()
		Fog:SetDensity(math.max(Fog:GetConfig().Density - 0.1, 0))
	end,
	[Enum.KeyCode.Five] = function()
		Fog:SetDensity(math.min(Fog:GetConfig().Density + 0.1, 1))
	end,
	[Enum.KeyCode.Six] = function()
		Fog:SetRadius(math.max(Fog:GetConfig().FogRadius - 2, 4))
	end,
	[Enum.KeyCode.Seven] = function()
		Fog:SetRadius(math.min(Fog:GetConfig().FogRadius + 2, 40))
	end,
	[Enum.KeyCode.Eight] = function()
		Fog:SetEnabled(not Fog:GetConfig().Enabled)
	end,
	[Enum.KeyCode.Nine] = function()
		Fog:Reset()
	end,
	[Enum.KeyCode.Zero] = function()
		walking = not walking
		if walking then
			task.spawn(autoWalk)
		end
	end,
}

UserInputService.InputBegan:Connect(function(input, processed)
	local action = actions[input.KeyCode]
	if action and not processed then
		action()
	end
end)

while true do
	local stats = Fog:GetStats()
	local lines = {
		"1 Ground  2 FullBody  3 preset  4/5 density  6/7 radius  8 on/off  9 reset  0 auto-walk",
	}
	if stats then
		local config = Fog:GetConfig()
		table.insert(
			lines,
			string.format(
				"%s  density %.1f  radius %d  emitters %d/%d  updated %d/%d  script %.2f ms",
				config.FogMode,
				config.Density,
				config.FogRadius,
				stats.ActiveEmitters,
				stats.MaximumEmitters,
				stats.UpdatedPuffs,
				stats.Puffs,
				stats.UpdateMs
			)
		)
		for _, source in stats.Sources do
			table.insert(
				lines,
				string.format(
					"%-14s dist %4.0f  tier %d  speed %4.1f  disturbed %2d/%2d  pushed %.1f",
					source.Name .. (if source.Name == player.Name then "*" else ""),
					source.Distance,
					source.Tier,
					source.Speed,
					source.DisturbedPuffs,
					source.Puffs,
					source.LargestDisplacement
				)
			)
		end
	else
		table.insert(lines, "Fog is not running")
	end
	label.Text = table.concat(lines, "\n")
	task.wait(0.2)
end
