--!strict
--[[
	CutsceneController (client)
	Plays the camera and subtitle part of server cutscenes (Cutscene.Play).
	The camera becomes Scriptable, moves to each step's CFrame (tweened over
	Tween seconds), and returns to the character when the server ends the
	scene (Cutscene.End).

	Client State: "Cutscene.Playing" (id or nil), "Cutscene.Subtitle"
	({ Speaker, Text } or nil).
	controller:Skip() asks the server to skip (when the scene is skippable).
	controller:Tick(dt) advances the local timeline; it runs automatically
	unless controller.AutoRun is set to false (tests).
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")

local CoreTypes = require(ReplicatedStorage.HorrorKit.Types.CoreTypes)

type Scene =
	{ id: string, steps: { any }, elapsed: number, nextStep: number, subtitleUntil: number?, skippable: boolean }

local context: CoreTypes.ModuleContext? = nil
local scene: Scene? = nil
local savedFieldOfView: number? = nil

local CutsceneController = {
	Name = "CutsceneController",
	Dependencies = { "RemoteClient" },
	AutoRun = true,
}

local function camera(): Camera?
	return workspace.CurrentCamera
end

local function applyStep(step: any)
	local moduleContext = context :: CoreTypes.ModuleContext
	local cam = camera()
	if cam and typeof(step.CFrame) == "CFrame" then
		if type(step.Tween) == "number" and step.Tween > 0 then
			TweenService:Create(cam, TweenInfo.new(step.Tween, Enum.EasingStyle.Sine), { CFrame = step.CFrame }):Play()
		else
			cam.CFrame = step.CFrame
		end
		if type(step.FieldOfView) == "number" then
			cam.FieldOfView = step.FieldOfView
		end
	end
	if type(step.Subtitle) == "string" then
		moduleContext.State:Set("Cutscene.Subtitle", { Speaker = step.Speaker, Text = step.Subtitle })
		local current = scene :: Scene
		current.subtitleUntil = current.elapsed + (if type(step.Duration) == "number" then step.Duration else 3)
	end
end

function CutsceneController.Tick(_self: any, dt: number)
	local current = scene
	if not current or not context then
		return
	end
	current.elapsed += dt
	while current.steps[current.nextStep] and current.steps[current.nextStep].At <= current.elapsed do
		applyStep(current.steps[current.nextStep])
		current.nextStep += 1
	end
	if current.subtitleUntil and current.elapsed >= current.subtitleUntil then
		current.subtitleUntil = nil
		context.State:Set("Cutscene.Subtitle", nil)
	end
end

local function finish()
	scene = nil
	local cam = camera()
	if cam then
		cam.CameraType = Enum.CameraType.Custom
		if savedFieldOfView then
			cam.FieldOfView = savedFieldOfView
		end
		local character = Players.LocalPlayer and Players.LocalPlayer.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if humanoid then
			cam.CameraSubject = humanoid
		end
	end
	savedFieldOfView = nil
	if context then
		context.State:Set("Cutscene.Playing", nil)
		context.State:Set("Cutscene.Subtitle", nil)
	end
end

function CutsceneController.Skip(_self: any): boolean
	if not scene or not scene.skippable or not context then
		return false
	end
	local client = context.GetModule("RemoteClient")
	if not client:Has("Cutscene.Skip") then
		return false
	end
	client:Fire("Cutscene.Skip")
	return true
end

function CutsceneController.Init(self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	scene = nil
	local client = moduleContext.GetModule("RemoteClient")
	if not client:Has("Cutscene.Play") then
		return
	end
	moduleContext.Trove:Add(client:On("Cutscene.Play", function(id: any, data: any)
		if type(id) ~= "string" or type(data) ~= "table" or type(data.Steps) ~= "table" then
			return
		end
		local cam = camera()
		if cam then
			savedFieldOfView = savedFieldOfView or cam.FieldOfView
			cam.CameraType = Enum.CameraType.Scriptable
		end
		local newScene: Scene =
			{ id = id, steps = data.Steps, elapsed = 0, nextStep = 1, skippable = data.Skippable == true }
		scene = newScene
		moduleContext.State:Set("Cutscene.Playing", id)
		CutsceneController.Tick(CutsceneController, 0)
		if self.AutoRun then
			task.spawn(function()
				while scene == newScene do
					CutsceneController.Tick(CutsceneController, task.wait())
				end
			end)
		end
	end))
	moduleContext.Trove:Add(client:On("Cutscene.End", function(id: any)
		if scene and scene.id == id then
			finish()
		end
	end))
end

function CutsceneController.Destroy(_self: any)
	if scene then
		finish()
	end
	context = nil
end

return CutsceneController
