--!strict
--[[
	Looks
	What it takes to make an object (a BasePart or a Model) disappear without
	removing it, and how it looked before. The server writes the look down in
	HKLook_ attributes when it hides something, so that a client can show the
	object to one player only (Perception).

		for item, properties in Looks.Hidden(object) do ... end      -- values that hide it
		Looks.Remember(item, { Transparency = 0.2 })
		for item, properties in Looks.Remembered(object) do ... end  -- values that show it again
]]

export type Look = { [Instance]: { [string]: any } }

local Looks = {}

local PREFIX = "HKLook_"
local PROPERTIES = { "Transparency", "CanCollide", "CanTouch", "CanQuery", "Enabled" }
-- Everything with an Enabled property that can be seen or used.
local SWITCHED = {
	"Light",
	"LayerCollector",
	"ParticleEmitter",
	"Beam",
	"Trail",
	"Fire",
	"Smoke",
	"Sparkles",
	"Highlight",
	"ProximityPrompt",
}

local function itemsOf(object: Instance): { Instance }
	local items = object:GetDescendants()
	table.insert(items, object)
	return items
end

function Looks.Hidden(object: Instance): Look
	local look: Look = {}
	for _, item in itemsOf(object) do
		if item:IsA("BasePart") then
			look[item] = { Transparency = 1, CanCollide = false, CanTouch = false, CanQuery = false }
		elseif item:IsA("Decal") then
			look[item] = { Transparency = 1 }
		else
			for _, className in SWITCHED do
				if item:IsA(className) then
					look[item] = { Enabled = false }
					break
				end
			end
		end
	end
	return look
end

function Looks.Remember(item: Instance, properties: { [string]: any })
	for name, value in properties do
		item:SetAttribute(PREFIX .. name, value)
	end
end

function Looks.Forget(item: Instance)
	for _, name in PROPERTIES do
		if item:GetAttribute(PREFIX .. name) ~= nil then
			item:SetAttribute(PREFIX .. name, nil)
		end
	end
end

-- Empty for an object that is not hidden.
function Looks.Remembered(object: Instance): Look
	local look: Look = {}
	for _, item in itemsOf(object) do
		for _, name in PROPERTIES do
			local value = item:GetAttribute(PREFIX .. name)
			if value ~= nil then
				local properties = look[item] or {}
				properties[name] = value
				look[item] = properties
			end
		end
	end
	return look
end

return Looks
