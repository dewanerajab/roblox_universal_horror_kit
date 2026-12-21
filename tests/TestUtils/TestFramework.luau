--[[
	TestFramework
	Minimal describe / it / expect runner for Lune. No external dependencies.

	Spec files return a function that receives a context:
		return function(t)
			t.describe("Thing", function()
				t.it("works", function()
					t.expect(1 + 1).toBe(2)
				end)
			end)
		end
]]

local TestFramework = {}

local function deepEqual(a, b, seen)
	if a == b then
		return true
	end
	if type(a) ~= "table" or type(b) ~= "table" then
		return false
	end
	seen = seen or {}
	if seen[a] == b then
		return true
	end
	seen[a] = b
	for key, value in a do
		if not deepEqual(value, b[key], seen) then
			return false
		end
	end
	for key in b do
		if a[key] == nil then
			return false
		end
	end
	return true
end

local function show(value)
	if type(value) == "string" then
		return string.format("%q", value)
	end
	if type(value) ~= "table" then
		return tostring(value)
	end
	local parts = {}
	local count = 0
	for key, inner in value do
		count += 1
		if count > 12 then
			table.insert(parts, "...")
			break
		end
		table.insert(parts, tostring(key) .. "=" .. (if type(inner) == "table" then "{...}" else tostring(inner)))
	end
	return "{" .. table.concat(parts, ", ") .. "}"
end

local function fail(message)
	error({ __testFailure = true, message = message }, 0)
end

function TestFramework.expect(actual)
	local e = {}
	function e.toBe(expected)
		if actual ~= expected then
			fail(string.format("expected %s to be %s", show(actual), show(expected)))
		end
	end
	function e.never_toBe(expected)
		if actual == expected then
			fail(string.format("expected value not to be %s", show(expected)))
		end
	end
	function e.toEqual(expected)
		if not deepEqual(actual, expected) then
			fail(string.format("expected %s to deep-equal %s", show(actual), show(expected)))
		end
	end
	function e.toBeNil()
		if actual ~= nil then
			fail(string.format("expected nil, got %s", show(actual)))
		end
	end
	function e.toBeTruthy()
		if not actual then
			fail(string.format("expected truthy, got %s", show(actual)))
		end
	end
	function e.toBeFalsy()
		if actual then
			fail(string.format("expected falsy, got %s", show(actual)))
		end
	end
	function e.toContain(item)
		if type(actual) == "string" then
			if not string.find(actual, item, 1, true) then
				fail(string.format("expected %s to contain %s", show(actual), show(item)))
			end
		elseif type(actual) ~= "table" or not table.find(actual, item) then
			fail(string.format("expected %s to contain %s", show(actual), show(item)))
		end
	end
	function e.toHaveLength(length)
		if #actual ~= length then
			fail(string.format("expected length %d, got %d (%s)", length, #actual, show(actual)))
		end
	end
	-- actual must be a function; passes if it errors (and the message contains `fragment`).
	function e.toThrow(fragment)
		local ok, err = pcall(actual)
		if ok then
			fail("expected function to throw")
		end
		if fragment and not string.find(tostring(err), fragment, 1, true) then
			fail(string.format("expected error containing %s, got %s", show(fragment), show(tostring(err))))
		end
	end
	function e.never_toThrow()
		local ok, err = pcall(actual)
		if not ok then
			fail("expected function not to throw, got: " .. tostring(err))
		end
	end
	return e
end

--[[
	Runs one spec function. Returns { passed, failed, failures = {{name, message}} }.
]]
function TestFramework.run(specName, spec, extraContext)
	local results = { passed = 0, failed = 0, failures = {}, names = {} }
	local stack = {}
	local tests = {}

	local context = {
		expect = TestFramework.expect,
		describe = function(name, body)
			table.insert(stack, name)
			body()
			table.remove(stack)
		end,
		it = function(name, body)
			local fullName = table.concat(stack, " > ") .. " > " .. name
			table.insert(tests, { name = fullName, body = body })
		end,
	}
	for key, value in extraContext or {} do
		context[key] = value
	end

	local ok, err = pcall(spec, context)
	if not ok then
		results.failed += 1
		table.insert(results.failures, { name = specName .. " (load)", message = tostring(err) })
		return results
	end

	for _, test in tests do
		local passed, testError = xpcall(test.body, function(e)
			if type(e) == "table" and e.__testFailure then
				return e.message
			end
			return debug.traceback(tostring(e), 2)
		end)
		if passed then
			results.passed += 1
			table.insert(results.names, { name = test.name, ok = true })
		else
			results.failed += 1
			table.insert(results.failures, { name = test.name, message = tostring(testError) })
			table.insert(results.names, { name = test.name, ok = false })
		end
	end
	return results
end

return TestFramework
