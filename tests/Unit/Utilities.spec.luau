-- Unit tests: Signal, Trove, TableUtil, Semver, Schema, StateMachine
local task = require("@lune/task")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect
	local runtime = t.newRuntime()
	local function load(name)
		return runtime:require("ReplicatedStorage.HorrorKit.Utilities." .. name)
	end
	local Signal = load("Signal")
	local Trove = load("Trove")
	local TableUtil = load("TableUtil")
	local Semver = load("Semver")
	local Schema = load("Schema")
	local StateMachine = load("StateMachine")
	local RateLimiter = load("RateLimiter")

	describe("Signal", function()
		it("fires listeners in connection order with arguments", function()
			local signal = Signal.new()
			local log = {}
			signal:Connect(function(a, b)
				table.insert(log, "first:" .. a .. b)
			end)
			signal:Connect(function(a)
				table.insert(log, "second:" .. a)
			end)
			signal:Fire("x", "y")
			expect(log).toEqual({ "first:xy", "second:x" })
		end)

		it("disconnects and reports listener count", function()
			local signal = Signal.new()
			local calls = 0
			local connection = signal:Connect(function()
				calls += 1
			end)
			expect(signal:GetListenerCount()).toBe(1)
			connection:Disconnect()
			connection:Disconnect() -- idempotent
			signal:Fire()
			expect(calls).toBe(0)
			expect(connection.Connected).toBe(false)
			expect(signal:GetListenerCount()).toBe(0)
		end)

		it("Once fires a single time", function()
			local signal = Signal.new()
			local calls = 0
			signal:Once(function()
				calls += 1
			end)
			signal:Fire()
			signal:Fire()
			expect(calls).toBe(1)
		end)

		it("isolates listener errors", function()
			local errors = {}
			local signal = Signal.new(function(message)
				table.insert(errors, message)
			end)
			local reached = false
			signal:Connect(function()
				error("boom")
			end)
			signal:Connect(function()
				reached = true
			end)
			signal:Fire()
			expect(reached).toBe(true)
			expect(#errors).toBe(1)
			expect(errors[1]).toContain("boom")
		end)

		it("Wait returns fired values and times out", function()
			local signal = Signal.new()
			task.delay(0.01, function()
				signal:Fire(7)
			end)
			expect(signal:Wait(1)).toBe(7)
			local started = os.clock()
			local value = signal:Wait(0.05)
			expect(value).toBeNil()
			expect(os.clock() - started < 1).toBe(true)
			expect(signal:GetListenerCount()).toBe(0)
		end)

		it("Destroy disconnects everything and rejects new listeners", function()
			local signal = Signal.new()
			signal:Connect(function() end)
			signal:Destroy()
			expect(signal:GetListenerCount()).toBe(0)
			local connection = signal:Connect(function() end)
			expect(connection.Connected).toBe(false)
		end)
	end)

	describe("Trove", function()
		it("cleans functions, connections and destroyables in reverse order", function()
			local trove = Trove.new()
			local order = {}
			trove:Add(function()
				table.insert(order, "fn")
			end)
			local signal = Signal.new()
			trove:Add(signal:Connect(function() end))
			trove:Add({
				Destroy = function()
					table.insert(order, "destroy")
				end,
			})
			expect(trove:Count()).toBe(3)
			local errors = trove:Clean()
			expect(#errors).toBe(0)
			expect(order).toEqual({ "destroy", "fn" })
			expect(signal:GetListenerCount()).toBe(0)
			expect(trove:Count()).toBe(0)
		end)

		it("rejects unsupported resources", function()
			local trove = Trove.new()
			expect(function()
				trove:Add(42)
			end).toThrow("unsupported")
		end)

		it("keeps cleaning when one resource errors", function()
			local trove = Trove.new()
			local cleaned = false
			trove:Add(function()
				cleaned = true
			end)
			trove:Add(function()
				error("bad cleanup")
			end)
			local errors = trove:Clean()
			expect(cleaned).toBe(true)
			expect(#errors).toBe(1)
		end)

		it("cancels threads", function()
			local trove = Trove.new()
			local ran = false
			trove:Add(task.delay(0.02, function()
				ran = true
			end))
			trove:Clean()
			task.wait(0.05)
			expect(ran).toBe(false)
		end)
	end)

	describe("TableUtil", function()
		it("DeepCopy copies nested tables and keeps cycles", function()
			local original = { a = { b = 1 } }
			original.self = original
			local copy = TableUtil.DeepCopy(original)
			expect(copy.a.b).toBe(1)
			expect(copy.a == original.a).toBe(false)
			expect(copy.self == copy).toBe(true)
		end)

		it("DeepMerge merges dictionaries and replaces arrays", function()
			local merged = TableUtil.DeepMerge(
				{ a = { x = 1, y = 2 }, list = { 1, 2, 3 } },
				{ a = { y = 5 }, list = { 9 } }
			)
			expect(merged).toEqual({ a = { x = 1, y = 5 }, list = { 9 } })
		end)

		it("DeepFreeze freezes nested tables", function()
			local value = TableUtil.DeepFreeze({ a = { b = 1 } })
			expect(table.isfrozen(value.a)).toBe(true)
			expect(function()
				value.a.b = 2
			end).toThrow()
		end)

		it("GetPath reads dotted paths", function()
			expect(TableUtil.GetPath({ a = { b = { c = 3 } } }, "a.b.c")).toBe(3)
			expect(TableUtil.GetPath({ a = 1 }, "a.b.c")).toBeNil()
		end)
	end)

	describe("Semver", function()
		it("parses and compares", function()
			expect(Semver.Parse("1.2.3")).toEqual({ Major = 1, Minor = 2, Patch = 3 })
			expect(Semver.Parse("nope")).toBeNil()
			expect(Semver.Compare(Semver.Parse("1.2.3"), Semver.Parse("1.10.0"))).toBe(-1)
		end)

		it("evaluates ranges", function()
			expect(Semver.Satisfies("0.1.5", "^0.1.0")).toBe(true)
			expect(Semver.Satisfies("0.2.0", "^0.1.0")).toBe(false)
			expect(Semver.Satisfies("1.4.0", "^1.2.0")).toBe(true)
			expect(Semver.Satisfies("2.0.0", "^1.2.0")).toBe(false)
			expect(Semver.Satisfies("1.2.9", "~1.2.3")).toBe(true)
			expect(Semver.Satisfies("1.3.0", "~1.2.3")).toBe(false)
			expect(Semver.Satisfies("3.0.0", ">=1.0.0")).toBe(true)
			expect(Semver.Satisfies("1.0.0", "1.0.0")).toBe(true)
			expect(Semver.Satisfies("1.0.0", "*")).toBe(true)
			expect(Semver.IsValidRange("=>1.0")).toBe(false)
		end)
	end)

	describe("Schema", function()
		local schema = Schema.Record({
			Name = Schema.String({ MinLength = 1 }),
			Count = Schema.Number({ Integer = true, Min = 0, Max = 10 }),
			Mode = Schema.Enum({ "A", "B" }),
			Tags = Schema.Array(Schema.String(), { Optional = true }),
			Flags = Schema.Map(Schema.String(), Schema.Boolean(), { Optional = true }),
		})

		it("accepts valid values", function()
			local ok, errors =
				Schema.Validate(schema, { Name = "x", Count = 3, Mode = "A", Tags = { "a" }, Flags = { f = true } })
			expect(ok).toBe(true)
			expect(#errors).toBe(0)
		end)

		it("reports every problem with its path", function()
			local ok, errors = Schema.Validate(schema, { Name = "", Count = 1.5, Mode = "C", Extra = 1, Tags = { 1 } })
			expect(ok).toBe(false)
			local joined = table.concat(errors, "\n")
			expect(joined).toContain("Name: must be at least 1 characters")
			expect(joined).toContain("Count: must be an integer")
			expect(joined).toContain("Mode: must be one of [A, B]")
			expect(joined).toContain("Extra: unknown field")
			expect(joined).toContain("Tags.1: expected string")
		end)

		it("reports missing required fields and runs custom checks", function()
			local custom = Schema.String({
				Check = function(value)
					return if value == "bad" then "is bad" else nil
				end,
			})
			local _, missing = Schema.Validate(schema, {})
			expect(table.concat(missing, "\n")).toContain("Name: is required")
			local ok, errors = Schema.Validate(custom, "bad")
			expect(ok).toBe(false)
			expect(errors[1]).toContain("is bad")
		end)
	end)

	describe("StateMachine", function()
		local definition = {
			Initial = "Idle",
			Transitions = { Idle = { "Chase" }, Chase = { "Idle", "Attack" }, Attack = { "Idle" } },
		}

		it("follows allowed transitions and fires Changed", function()
			local machine = StateMachine.new(definition)
			local changes = {}
			machine.Changed:Connect(function(new, old)
				table.insert(changes, old .. ">" .. new)
			end)
			expect(machine:Transition("Chase")).toBe(true)
			expect(machine:Transition("Attack")).toBe(true)
			local ok, reason = machine:Transition("Chase")
			expect(ok).toBe(false)
			expect(reason).toContain("not allowed")
			expect(changes).toEqual({ "Idle>Chase", "Chase>Attack" })
		end)

		it("rejects invalid definitions", function()
			expect(function()
				StateMachine.new({ Initial = "X", Transitions = { A = { "B" } } })
			end).toThrow("Invalid StateMachine definition")
		end)
	end)
	describe("RateLimiter", function()
		it("allows a burst, then refills at the rate, per key", function()
			local now = 0
			local limiter = RateLimiter.new({
				Rate = 2,
				Burst = 3,
				Clock = function()
					return now
				end,
			})
			local allowed = 0
			for _ = 1, 5 do
				if limiter:Check("a") then
					allowed += 1
				end
			end
			expect(allowed).toBe(3)
			expect(limiter:Check("b")).toBe(true)
			now += 0.5 -- one token back
			expect(limiter:Check("a")).toBe(true)
			expect(limiter:Check("a")).toBe(false)
			limiter:Forget("a")
			expect(limiter:Check("a")).toBe(true)
		end)

		it("rejects invalid options", function()
			expect(function()
				RateLimiter.new({ Rate = 0 })
			end).toThrow("positive")
		end)
	end)

	describe("Schema (Phase 2 additions)", function()
		it("rejects infinite numbers unless allowed", function()
			expect((Schema.Validate(Schema.Number(), math.huge))).toBe(false)
			expect((Schema.Validate(Schema.Number({ AllowInfinite = true }), math.huge))).toBe(true)
		end)

		it("checks Instances and their class", function()
			local part = runtime.Instance.new("Part")
			expect((Schema.Validate(Schema.Instance(), part))).toBe(true)
			expect((Schema.Validate(Schema.Instance({ ClassName = "BasePart" }), part))).toBe(true)
			local _, errors = Schema.Validate(Schema.Instance({ ClassName = "Model" }), part)
			expect(errors[1]).toContain("expected a Model")
			_, errors = Schema.Validate(Schema.Instance(), { fake = true })
			expect(errors[1]).toContain("expected Instance")
		end)
	end)

	describe("MapTags", function()
		it("defines every tag in Constants.Tags with common attributes", function()
			local MapTags = runtime:require("ReplicatedStorage.HorrorKit.Config.MapTags")
			local Constants = runtime:require("ReplicatedStorage.HorrorKit.Constants.Constants")
			for kind, tag in Constants.Tags do
				local definition = MapTags.ByKind[kind]
				expect(definition.Tag).toBe(tag)
				expect(MapTags.ByTag[tag]).toBe(definition)
				expect(definition.Attributes.HK_Id ~= nil).toBe(true)
			end
		end)
	end)
end
