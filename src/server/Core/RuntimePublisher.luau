--!strict
--[[
	RuntimePublisher
	Server -> client initialization handshake (Phase 1 foundation).

	After the server Kernel starts, the server creates
	ReplicatedStorage.HorrorKitRuntime (a Folder) carrying attributes:
		HK_FrameworkVersion  string  framework version running on the server
		HK_PublicConfig      string  JSON of ConfigManager:GetPublicConfig()
		HK_Ready             boolean true once the server Kernel is Running

	The folder replicates to every client automatically. Only the public
	config is written, never the full GameProfile. Clients only read these
	attributes; any client-side change is local and ignored by the server.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ConfigManager = require(ReplicatedStorage.HorrorKit.Core.ConfigManager)
local Constants = require(ReplicatedStorage.HorrorKit.Constants.Constants)

export type JsonEncoder = (value: any) -> string

local RuntimePublisher = {}

--[[
	Creates (or reuses) the runtime folder under `parent` and writes the
	public state. Returns the folder.
]]
function RuntimePublisher.Publish(
	parent: Instance,
	config: ConfigManager.ConfigManager,
	ready: boolean,
	encodeJson: JsonEncoder
): Folder
	local runtime = Constants.Runtime
	local existing = parent:FindFirstChild(runtime.FolderName)
	local folder: Folder
	if existing and existing:IsA("Folder") then
		folder = existing
	else
		if existing then
			existing:Destroy()
		end
		folder = Instance.new("Folder")
		folder.Name = runtime.FolderName
	end
	folder:SetAttribute(runtime.VersionAttribute, Constants.FRAMEWORK_VERSION)
	folder:SetAttribute(runtime.PublicConfigAttribute, encodeJson(config:GetPublicConfig()))
	folder:SetAttribute(runtime.ReadyAttribute, ready)
	folder.Parent = parent
	return folder
end

return table.freeze(RuntimePublisher)
