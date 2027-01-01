--[[
	Release manifest generator (run by tools/Scripts/release.sh, from the
	project root, after the test suite):

		lune run tools/Scripts/manifest.luau <test log> <output json>

	Records:
	  - framework name and version (from shared/Constants), release date, toolchain (rokit.toml)
	  - every source/doc/test/tool file with size and SHA-256
	  - every server module (group, path, dependencies, optional dependencies,
	    EnabledByDefault), every client controller, every preset
	  - test results parsed from the test log
	  - pending features (docs/FeatureCoverage.md) and pending Studio tests (docs/Status.md)
	Module data is read by loading the real ModuleScripts in the test runtime,
	so it cannot drift from the code.
]]

local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local datetime = require("@lune/datetime")

local Runtime = require("../../tests/TestUtils/Runtime")

local testLogPath = process.args[1]
local outputPath = process.args[2]
assert(testLogPath and outputPath, "usage: lune run tools/Scripts/manifest.luau <test log> <output json>")

-- Files ----------------------------------------------------------------------

local ROOTS = { "src", "games", "examples", "docs", "tests", "tools" }
local ROOT_FILES =
	{ "default.project.json", "rokit.toml", "selene.toml", "stylua.toml", "README.md", "CHANGELOG.md", "LICENSE" }
local SKIP = {
	["tools/Validation/globalTypes.d.luau"] = true,
	["games/YangMemanggil/sourcemap.json"] = true,
	["examples/EnvironmentalMemory/sourcemap.json"] = true,
	["examples/UncannyMimic/sourcemap.json"] = true,
	["examples/EmptyHouse/sourcemap.json"] = true,
	["examples/TwoStories/sourcemap.json"] = true,
} -- generated, not shipped

local files = {}
local function addFile(path)
	if SKIP[path] then
		return
	end
	local content = fs.readFile(path)
	table.insert(files, { Path = path, Bytes = #content, Sha256 = serde.hash("sha256", content) })
end
local function walk(dir)
	local entries = fs.readDir(dir)
	table.sort(entries)
	for _, name in entries do
		local path = dir .. "/" .. name
		if fs.isDir(path) then
			walk(path)
		else
			addFile(path)
		end
	end
end
for _, root in ROOTS do
	walk(root)
end
for _, path in ROOT_FILES do
	addFile(path)
end

-- Modules, controllers, presets ---------------------------------------------

local function list(value)
	local result = {}
	for _, item in value or {} do
		table.insert(result, item)
	end
	table.sort(result)
	return result
end

local function pathOf(instance)
	local parts = {}
	local current = instance
	while current and current.ClassName ~= "DataModel" do
		table.insert(parts, 1, current.Name)
		current = current.Parent
	end
	return table.concat(parts, ".")
end

local server = Runtime.new()
local modules = {}
local function collectModules(container, group)
	if not container then
		return
	end
	local children = container:GetChildren()
	table.sort(children, function(a, b)
		return a.Name < b.Name
	end)
	for _, child in children do
		if child.ClassName == "ModuleScript" then
			local definition = server:requireInstance(child)
			table.insert(modules, {
				Name = definition.Name,
				Group = group,
				Instance = pathOf(child),
				Dependencies = list(definition.Dependencies),
				OptionalDependencies = list(definition.OptionalDependencies),
				EnabledByDefault = definition.EnabledByDefault == true,
			})
		elseif child.ClassName == "Folder" then
			collectModules(child, child.Name)
		end
	end
end
collectModules(server:find("ServerScriptService.HorrorKitServer.Core.Services"), "Services")
collectModules(server:find("ServerScriptService.HorrorKitServer.Modules"), "Modules")

local presets = {}
local presetFolder = server:find("ServerScriptService.HorrorKitServer.Profiles.Presets")
for _, child in presetFolder:GetChildren() do
	local profile = server:requireInstance(child)
	local enabled = {}
	for name, on in profile.Modules do
		if on then
			table.insert(enabled, name)
		end
	end
	table.sort(enabled)
	table.insert(presets, {
		Name = child.Name,
		Title = profile.Name,
		GameMode = profile.GameMode,
		MaxPlayers = profile.Settings.MaxPlayers,
		FrameworkVersion = profile.FrameworkVersion,
		Modules = enabled,
	})
end
table.sort(presets, function(a, b)
	return a.Name < b.Name
end)

local client = Runtime.new({ Environment = "Client" })
local controllers = {}
local function collectControllers(container, group)
	if not container then
		return
	end
	for _, child in container:GetChildren() do
		if child.ClassName == "ModuleScript" then
			local definition = client:requireInstance(child)
			table.insert(controllers, {
				Name = definition.Name,
				Group = group,
				Dependencies = list(definition.Dependencies),
				OptionalDependencies = list(definition.OptionalDependencies),
			})
		elseif child.ClassName == "Folder" then
			collectControllers(child, child.Name)
		end
	end
end
collectControllers(client:find("StarterPlayer.StarterPlayerScripts.HorrorKitClient.Controllers"), "Controllers")
table.sort(controllers, function(a, b)
	return a.Name < b.Name
end)

local Constants = server:require("ReplicatedStorage.HorrorKit.Constants.Constants")

-- Tests ----------------------------------------------------------------------

local specs = {}
local passed, failed = 0, 0
for line in string.gmatch(fs.readFile(testLogPath), "[^\n]+") do
	local status, file, p, f = string.match(line, "^(%u+) (tests/%S+)%s+%((%d+) passed, (%d+) failed%)")
	if status then
		table.insert(specs, { File = file, Status = status, Passed = tonumber(p), Failed = tonumber(f) })
		passed += tonumber(p) :: number
		failed += tonumber(f) :: number
	end
end
assert(#specs > 0, "no test results found in " .. testLogPath)

-- Pending lists from the docs (single source of truth) ----------------------

local pendingFeatures, partialFeatures = {}, {}
for line in string.gmatch(fs.readFile("docs/FeatureCoverage.md"), "[^\n]+") do
	local item, status = string.match(line, "^| ([^|]-) | (%u+) |")
	if item and status == "PENDING" then
		table.insert(pendingFeatures, item)
	elseif item and status == "PARTIAL" then
		table.insert(partialFeatures, item)
	end
end

local pendingStudio = {}
local status = fs.readFile("docs/Status.md")
local section = string.match(status, "## Pending Studio integration tests(.-)\n## ")
for number, text in string.gmatch(section or "", "\n(%d+)%. ([^\n]+)") do
	table.insert(pendingStudio, number .. ". " .. text)
end

-- selene: allow(manual_table_clone)
local toolchain = {}
for name, spec in string.gmatch(fs.readFile("rokit.toml"), '\n([%w%-]+) = "([^"]+)"') do
	toolchain[name] = spec
end

local manifest = {
	Framework = Constants.FRAMEWORK_NAME,
	Version = Constants.FRAMEWORK_VERSION,
	Generated = datetime.now():toIsoDate(),
	Toolchain = toolchain,
	RojoProject = "default.project.json",
	Containers = {
		["ReplicatedStorage.HorrorKit"] = "src/shared",
		["ServerScriptService.HorrorKitServer"] = "src/server",
		["StarterPlayer.StarterPlayerScripts.HorrorKitClient"] = "src/client",
	},
	Modules = modules,
	Controllers = controllers,
	Presets = presets,
	Tests = {
		Total = passed + failed,
		Passed = passed,
		Failed = failed,
		Specs = specs,
		Environment = "Lune (simulated Roblox DataModel), outside Roblox Studio",
	},
	PendingStudioTests = pendingStudio,
	PendingFeatures = pendingFeatures,
	PartialFeatures = partialFeatures,
	Files = files,
}

fs.writeFile(outputPath, serde.encode("json", manifest, true))
print(
	string.format(
		"manifest: %s %s, %d files, %d modules, %d controllers, %d presets, tests %d/%d passed",
		manifest.Framework,
		manifest.Version,
		#files,
		#modules,
		#controllers,
		#presets,
		passed,
		passed + failed
	)
)
