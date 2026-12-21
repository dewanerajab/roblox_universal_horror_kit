--!strict
--[[
	TagMapAdapter
	Default MapRegistry adapter. Feeds every instance carrying a HorrorKit
	CollectionService tag (Constants.Tags / MapTags) into the registry, and
	follows tags added or removed at runtime (streaming, spawned props,
	destroyed doors).

	It never uses Workspace paths, so it works with any map layout.
]]

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local MapTags = require(ReplicatedStorage.HorrorKit.Config.MapTags)

local TagMapAdapter = {}
TagMapAdapter.__index = TagMapAdapter

type TagMapAdapterData = {
	Name: string,
	_connections: { RBXScriptConnection },
}

export type TagMapAdapter = typeof(setmetatable({} :: TagMapAdapterData, TagMapAdapter))

function TagMapAdapter.new(): TagMapAdapter
	return setmetatable({ Name = "Tags", _connections = {} } :: TagMapAdapterData, TagMapAdapter)
end

function TagMapAdapter.Start(self: TagMapAdapter, registry: any)
	for tag, definition in MapTags.ByTag do
		local kind = definition.Kind
		table.insert(
			self._connections,
			CollectionService:GetInstanceAddedSignal(tag):Connect(function(instance: Instance)
				registry:Track(kind, instance, self.Name)
			end)
		)
		table.insert(
			self._connections,
			CollectionService:GetInstanceRemovedSignal(tag):Connect(function(instance: Instance)
				registry:Untrack(kind, instance)
			end)
		)
		for _, instance in CollectionService:GetTagged(tag) do
			registry:Track(kind, instance, self.Name)
		end
	end
end

function TagMapAdapter.Stop(self: TagMapAdapter)
	for _, connection in self._connections do
		connection:Disconnect()
	end
	table.clear(self._connections)
end

return TagMapAdapter
