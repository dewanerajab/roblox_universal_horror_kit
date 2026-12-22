--!strict
--[[
	HallucinationController (client)
	Shows hallucinations the server sends to this player only
	("Hallucination.Show"(id, data)). Everything it creates is local: other
	players never see it and it does not touch the server's world.

	Built-in presenters by data.Kind:
	  Figure  clones ReplicatedStorage[data.Folder][data.Template] into the
	          workspace at data.Position, facing the player; removed after
	          data.Duration, or early when the camera looks at it (VanishOnLook)
	  Screen  a ColorCorrectionEffect (Desaturate, Tint) or BlurEffect (Blur)
	          under the camera for data.Duration
	  Custom  nothing by default
	Replace or add one: controller:SetPresenter(kind, fn(id, data) -> (cleanup?, watchedInstance?))
	(the watched instance vanishes when looked at if data.VanishOnLook)

	Client State: "Hallucination.Active" = number of hallucinations on screen.
	controller:Tick(dt) advances timers; it runs automatically unless
	controller.AutoRun is set to false (tests).
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

local CoreTypes = require(ReplicatedStorage.HorrorKit.Types.CoreTypes)

type Presenter = (id: string, data: any) -> ((() -> ())?, Instance?)
type Active = { remaining: number, cleanup: (() -> ())?, figure: Instance? }

local LOOK_DOT = 0.92

local context: CoreTypes.ModuleContext? = nil
local active: { Active } = {}
local presenters: { [string]: Presenter } = {}
local running = false

local HallucinationController = {
	Name = "HallucinationController",
	Dependencies = { "RemoteClient" },
	AutoRun = true,
}

local function setCount()
	if context then
		context.State:Set("Hallucination.Active", #active)
	end
end

local function playerRoot(): BasePart?
	local character = Players.LocalPlayer and Players.LocalPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function presentFigure(_id: string, data: any): ((() -> ())?, Instance?)
	local folder = type(data.Folder) == "string" and ReplicatedStorage:FindFirstChild(data.Folder)
	local template = folder and type(data.Template) == "string" and folder:FindFirstChild(data.Template)
	if not template or typeof(data.Position) ~= "Vector3" then
		return nil, nil
	end
	local clone = template:Clone()
	local position: Vector3 = data.Position
	local root = playerRoot()
	local facing = if root
		then CFrame.lookAt(position, Vector3.new(root.Position.X, position.Y, root.Position.Z))
		else CFrame.new(position)
	if clone:IsA("Model") then
		clone:PivotTo(facing)
	elseif clone:IsA("BasePart") then
		clone.CFrame = facing
	end
	clone.Parent = workspace
	return function()
		clone:Destroy()
	end, clone
end

local function presentScreen(_id: string, data: any): ((() -> ())?, Instance?)
	local camera = workspace.CurrentCamera
	if not camera then
		return nil, nil
	end
	local intensity = if type(data.Intensity) == "number" then math.clamp(data.Intensity, 0, 1) else 0.6
	local effect: Instance
	if data.Effect == "Blur" then
		local blur = Instance.new("BlurEffect")
		blur.Size = 24 * intensity
		effect = blur
	else
		local color = Instance.new("ColorCorrectionEffect")
		if data.Effect == "Tint" then
			color.TintColor = Color3.new(1, 1 - 0.6 * intensity, 1 - 0.6 * intensity)
		else
			color.Saturation = -intensity
		end
		effect = color
	end
	effect.Name = "HK_Hallucination"
	effect.Parent = camera
	return function()
		effect:Destroy()
	end, nil
end

local function isLookedAt(figure: Instance): boolean
	local camera = workspace.CurrentCamera
	if not camera then
		return false
	end
	local position = if figure:IsA("Model")
		then figure:GetPivot().Position
		elseif figure:IsA("BasePart") then figure.Position
		else nil
	if not position then
		return false
	end
	local toFigure = position - camera.CFrame.Position
	if toFigure.Magnitude < 0.01 then
		return true
	end
	return camera.CFrame.LookVector:Dot(toFigure.Unit) >= LOOK_DOT
end

local function remove(index: number)
	local entry = table.remove(active, index) :: Active
	if entry.cleanup then
		entry.cleanup()
	end
end

function HallucinationController.SetPresenter(_self: any, kind: string, fn: Presenter?)
	presenters[kind] = fn :: Presenter
end

function HallucinationController.GetActiveCount(_self: any): number
	return #active
end

function HallucinationController.Tick(_self: any, dt: number)
	for index = #active, 1, -1 do
		local entry = active[index]
		entry.remaining -= dt
		if entry.remaining <= 0 or (entry.figure and isLookedAt(entry.figure)) then
			remove(index)
		end
	end
	setCount()
end

function HallucinationController.Clear(_self: any)
	for index = #active, 1, -1 do
		remove(index)
	end
	setCount()
end

function HallucinationController.Init(self: any, moduleContext: CoreTypes.ModuleContext)
	context = moduleContext
	active = {}
	presenters = { Figure = presentFigure, Screen = presentScreen }
	running = false
	local client = moduleContext.GetModule("RemoteClient")
	if not client:Has("Hallucination.Show") then
		return
	end
	moduleContext.Trove:Add(client:On("Hallucination.Show", function(id: any, data: any)
		if type(id) ~= "string" or type(data) ~= "table" or type(data.Kind) ~= "string" then
			return
		end
		local presenter = presenters[data.Kind]
		if not presenter then
			return
		end
		local ok, cleanup, watched = pcall(presenter, id, data)
		if not ok then
			moduleContext.Logger:Warn("Hallucination presenter '%s' failed: %s", data.Kind, tostring(cleanup))
			return
		end
		local figure: Instance? = if data.VanishOnLook and typeof(watched) == "Instance" then watched else nil
		table.insert(active, {
			remaining = if type(data.Duration) == "number" then data.Duration else 3,
			cleanup = cleanup,
			figure = figure,
		})
		setCount()
		if self.AutoRun and not running then
			running = true
			task.spawn(function()
				while running and #active > 0 do
					HallucinationController.Tick(HallucinationController, task.wait())
				end
				running = false
			end)
		end
	end))
end

function HallucinationController.Destroy(_self: any)
	running = false
	HallucinationController.Clear(HallucinationController)
	context = nil
end

return HallucinationController
