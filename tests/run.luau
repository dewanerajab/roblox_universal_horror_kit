--[[
	Test runner. Run from the project root:
		tools/Scripts/test.sh            (generates sourcemap.json, then runs this)
		lune run tests/run.luau [filter] [--verbose]

	Discovers tests/Unit/*.spec.luau and tests/Integration/*.spec.luau. Each
	spec receives the TestFramework context plus:
		t.Runtime      the Runtime class (fresh DataModel per call to Runtime.new)
		t.newRuntime() shorthand for Runtime.new()
	Exits with code 1 if any test fails.
]]

local fs = require("@lune/fs")
local process = require("@lune/process")

local Runtime = require("./TestUtils/Runtime")
local TestFramework = require("./TestUtils/TestFramework")

local filter = nil
local verbose = false
for _, arg in process.args do
	if arg == "--verbose" then
		verbose = true
	else
		filter = arg
	end
end

local specs = {}
for _, folder in { "tests/Unit", "tests/Integration" } do
	if fs.isDir(folder) then
		local entries = fs.readDir(folder)
		table.sort(entries)
		for _, entry in entries do
			if string.match(entry, "%.spec%.luau$") and (filter == nil or string.find(entry, filter, 1, true)) then
				table.insert(specs, folder .. "/" .. entry)
			end
		end
	end
end

local totalPassed, totalFailed = 0, 0
local allFailures = {}

for _, path in specs do
	local spec = require("../" .. string.gsub(path, "%.luau$", ""))
	local results = TestFramework.run(path, spec, {
		Runtime = Runtime,
		newRuntime = function(options)
			return Runtime.new(options)
		end,
	})
	totalPassed += results.passed
	totalFailed += results.failed
	print(
		string.format(
			"%s %s  (%d passed, %d failed)",
			if results.failed == 0 then "PASS" else "FAIL",
			path,
			results.passed,
			results.failed
		)
	)
	if verbose then
		for _, entry in results.names do
			print(string.format("    %s %s", if entry.ok then "ok  " else "FAIL", entry.name))
		end
	end
	for _, failure in results.failures do
		table.insert(allFailures, { file = path, name = failure.name, message = failure.message })
	end
end

if #allFailures > 0 then
	print("\nFailures:")
	for _, failure in allFailures do
		print(
			string.format(
				"\n  [%s] %s\n    %s",
				failure.file,
				failure.name,
				string.gsub(failure.message, "\n", "\n    ")
			)
		)
	end
end

print(
	string.format(
		"\n%d spec files, %d tests: %d passed, %d failed",
		#specs,
		totalPassed + totalFailed,
		totalPassed,
		totalFailed
	)
)
process.exit(if totalFailed == 0 and #specs > 0 then 0 else 1)
