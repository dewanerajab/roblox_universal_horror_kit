--!strict
--[[
	JumpscareController (client)
	Presents jumpscares the server triggers (Jumpscare.Play). The default
	presenter shows the definition's Image full-screen for Duration seconds
	and plays its Sound locally. Replace it for custom visuals:

		context.GetModule("JumpscareController"):SetPresenter(function(id, definition) ... end)

	Every jumpscare is also published on the client EventManager as
	Jumpscare.Play(id, definition) so other controllers (camera shake, VFX)
	can react. Nothing here can trigger a jumpscare; only the server can.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")

local CoreTypes = require(ReplicatedStorage.HorrorKit.Types.CoreTypes)

type Presenter = (id: string, definition: { [string]: any }) -> ...any

local presenter: Presenter? = nil

local JumpscareController = {
	Name = "JumpscareController",
	Dependencies = { "RemoteClient" },
}

local function defaultPresenter(id: string, definition: { [string]: any }): ...any
	local duration = if type(definition.Duration) == "number" then definition.Duration else 1
	local player = Players.LocalPlayer
	local playerGui = player and player:FindFirstChildOfClass("PlayerGui")
	if type(definition.Image) == "string" and playerGui then
		local gui = Instance.new("ScreenGui")
		gui.Name = "HK_Jumpscare_" .. id
		gui.IgnoreGuiInset = true
		gui.DisplayOrder = 1000
		gui.ResetOnSpawn = false
		local image = Instance.new("ImageLabel")
		image.Size = UDim2.fromScale(1, 1)
		image.BackgroundTransparency = 1
		image.Image = definition.Image
		image.Parent = gui
		gui.Parent = playerGui
		task.delay(duration, function()
			gui:Destroy()
		end)
	end
	if type(definition.Sound) == "string" then
		local sound = Instance.new("Sound")
		sound.Name = "HK_Jumpscare_" .. id
		sound.SoundId = definition.Sound
		sound.Volume = if type(definition.Volume) == "number" then definition.Volume else 1
		sound.Parent = SoundService
		sound.Ended:Once(function()
			sound:Destroy()
		end)
		sound:Play()
	end
end

function JumpscareController.SetPresenter(_self: any, newPresenter: Presenter?)
	presenter = newPresenter
end

function JumpscareController.Init(_self: any, moduleContext: CoreTypes.ModuleContext)
	presenter = nil
	local remotes = moduleContext.GetModule("RemoteClient")
	if not remotes:Has("Jumpscare.Play") then
		return
	end
	moduleContext.Trove:Add(remotes:On("Jumpscare.Play", function(id: any, definition: any)
		if type(id) ~= "string" or type(definition) ~= "table" then
			return
		end
		moduleContext.Events:Publish("Jumpscare.Play", id, definition)
		local present = presenter or defaultPresenter
		local ok, err = pcall(present, id, definition)
		if not ok then
			moduleContext.Logger:Warn("Jumpscare presenter failed: %s", tostring(err))
		end
	end))
end

function JumpscareController.Destroy(_self: any)
	presenter = nil
end

return JumpscareController
