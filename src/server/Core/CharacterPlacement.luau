--!strict
--[[
	CharacterPlacement
	Player.CharacterAdded fires before the engine parents the character to
	Workspace and moves it to a SpawnLocation, so a PivotTo made in the handler
	is overwritten. RunWhenPlaced calls `callback` once the engine is done:
	at once if the character is already in the world, otherwise right after it
	is parented. The callback is skipped if the character is destroyed first.
]]

local CharacterPlacement = {}

function CharacterPlacement.RunWhenPlaced(character: Model, callback: () -> ())
	if character.Parent ~= nil then
		callback()
		return
	end
	character.AncestryChanged:Once(function()
		-- Deferred so the engine's own move to a SpawnLocation comes first.
		task.defer(function()
			if character.Parent ~= nil then
				callback()
			end
		end)
	end)
end

return table.freeze(CharacterPlacement)
