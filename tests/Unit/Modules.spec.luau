-- Unit tests: ModuleRegistry, DependencyResolver, ModuleLoader
return function(t)
	local describe, it, expect = t.describe, t.it, t.expect
	local runtime = t.newRuntime()
	local ModuleRegistry = runtime:require("ReplicatedStorage.HorrorKit.Core.ModuleRegistry")
	local DependencyResolver = runtime:require("ReplicatedStorage.HorrorKit.Core.DependencyResolver")
	local ModuleLoader = runtime:require("ReplicatedStorage.HorrorKit.Core.ModuleLoader")

	describe("ModuleRegistry", function()
		it("registers modules in order", function()
			local registry = ModuleRegistry.new()
			registry:Register({ Name = "B" })
			registry:Register({ Name = "A", Dependencies = { "B" } })
			expect(registry:GetNames()).toEqual({ "B", "A" })
			expect(registry:Has("A")).toBe(true)
			expect(registry:Count()).toBe(2)
		end)

		it("rejects duplicates", function()
			local registry = ModuleRegistry.new()
			registry:Register({ Name = "A" })
			expect(function()
				registry:Register({ Name = "A" })
			end).toThrow("already registered")
		end)

		it("rejects invalid definitions", function()
			local cases = {
				{ nil, "must be a table" },
				{ { Name = "1bad" }, "module Name must match" },
				{ { Name = "A", Init = 5 }, "A.Init must be a function" },
				{ { Name = "A", Dependencies = { "A" } }, "cannot depend on itself" },
				{ { Name = "A", Dependencies = { "B", "B" } }, "lists B twice" },
				{
					{ Name = "A", Dependencies = { "B" }, OptionalDependencies = { "B" } },
					"both required and optional",
				},
				{ { Name = "A", Dependencies = "B" }, "must be an array" },
				{ { Name = "A", EnabledByDefault = "yes" }, "EnabledByDefault must be a boolean" },
			}
			for _, case in cases do
				local ok, errors = ModuleRegistry.ValidateDefinition(case[1])
				expect(ok).toBe(false)
				expect(table.concat(errors, "; ")).toContain(case[2])
			end
		end)

		it("refuses registration once locked", function()
			local registry = ModuleRegistry.new()
			registry:Lock()
			expect(function()
				registry:Register({ Name = "A" })
			end).toThrow("locked")
		end)
	end)

	describe("DependencyResolver", function()
		local function resolve(nodes, enabled)
			return DependencyResolver.Resolve(nodes, enabled and function(name)
				return enabled[name] ~= false
			end)
		end

		it("orders dependencies before dependents", function()
			local result = resolve({
				{ Name = "Fear", Dependencies = { "Sanity" } },
				{ Name = "Sanity", Dependencies = { "Health" } },
				{ Name = "Health" },
			})
			expect(result.Order).toEqual({ "Health", "Sanity", "Fear" })
		end)

		it("keeps registration order for independent modules", function()
			local result = resolve({ { Name = "C" }, { Name = "A" }, { Name = "B" } })
			expect(result.Order).toEqual({ "C", "A", "B" })
		end)

		it("skips modules with missing, disabled or skipped dependencies", function()
			local result = resolve({
				{ Name = "A", Dependencies = { "Missing" } },
				{ Name = "B", Dependencies = { "Off" } },
				{ Name = "Off" },
				{ Name = "C", Dependencies = { "B" } },
				{ Name = "D" },
			}, { Off = false })
			expect(result.Order).toEqual({ "D" })
			expect(result.Disabled).toEqual({ "Off" })
			expect(result.Skipped.A).toContain("missing module 'Missing'")
			expect(result.Skipped.B).toContain("disabled module 'Off'")
			expect(result.Skipped.C).toContain("skipped module 'B'")
		end)

		it("detects circular dependencies and skips their dependents", function()
			local result = resolve({
				{ Name = "A", Dependencies = { "B" } },
				{ Name = "B", Dependencies = { "C" } },
				{ Name = "C", Dependencies = { "A" } },
				{ Name = "D", Dependencies = { "A" } },
				{ Name = "E" },
			})
			expect(#result.Cycles).toBe(1)
			expect(table.concat(result.Cycles[1], " -> ")).toBe("A -> B -> C -> A")
			expect(result.Skipped.A).toContain("circular dependency")
			expect(result.Skipped.D).toContain("skipped module 'A'")
			expect(result.Order).toEqual({ "E" })
		end)

		it("detects cycles through optional dependencies", function()
			local result = resolve({
				{ Name = "A", OptionalDependencies = { "B" } },
				{ Name = "B", Dependencies = { "A" } },
			})
			expect(#result.Cycles).toBe(1)
			expect(#result.Order).toBe(0)
		end)

		it("uses optional dependencies for ordering only", function()
			local result = resolve({
				{ Name = "Fear", OptionalDependencies = { "Audio", "Ghost" } },
				{ Name = "Audio" },
			})
			expect(result.Order).toEqual({ "Audio", "Fear" })
			local withoutAudio = resolve({
				{ Name = "Fear", OptionalDependencies = { "Audio" } },
				{ Name = "Audio" },
			}, { Audio = false })
			expect(withoutAudio.Order).toEqual({ "Fear" })
		end)

		it("finds transitive dependents", function()
			local nodes = {
				{ Name = "A" },
				{ Name = "B", Dependencies = { "A" } },
				{ Name = "C", Dependencies = { "B" } },
				{ Name = "D", OptionalDependencies = { "A" } },
			}
			expect(DependencyResolver.GetDependents(nodes, "A")).toEqual({ "B", "C" })
		end)
	end)

	describe("ModuleLoader", function()
		local FakeInstance = require("../TestUtils/FakeInstance")
		local function moduleScript(name, file, parent)
			local instance = FakeInstance.new("ModuleScript", name)
			instance._FilePath = "tests/Fixtures/Modules/" .. file .. ".luau"
			instance.Parent = parent
			return instance
		end

		local function container()
			local root = FakeInstance.new("Folder", "Modules")
			local gameplay = FakeInstance.new("Folder", "Gameplay")
			gameplay.Parent = root
			moduleScript("Alpha", "Alpha", gameplay)
			local beta = moduleScript("Beta", "Beta", root)
			moduleScript("Inner", "Submodule", beta) -- private submodule
			moduleScript("_Helper", "Submodule", root) -- ignored by prefix
			return root
		end

		it("discovers only top-level, non-underscored ModuleScripts", function()
			local found = ModuleLoader.Discover(container())
			local names = {}
			for _, instance in found do
				table.insert(names, instance.Name)
			end
			expect(names).toEqual({ "Beta", "Alpha" })
		end)

		it("loads valid modules", function()
			local result = ModuleLoader.LoadFromContainer(container())
			expect(#result.Errors).toBe(0)
			expect(#result.Definitions).toBe(2)
			expect(result.Sources.Alpha.Name).toBe("Alpha")
		end)

		it("reports broken, invalid and duplicate modules without throwing", function()
			local root = container()
			moduleScript("Broken", "Broken", root)
			moduleScript("NotAModule", "NotAModule", root)
			moduleScript("Zeta", "DuplicateAlpha", root)
			local result = ModuleLoader.LoadFromContainer(root)
			local joined = table.concat(result.Errors, "\n")
			expect(#result.Errors).toBe(3)
			expect(joined).toContain("fixture failed to load")
			expect(joined).toContain("is not a valid module")
			expect(joined).toContain("Module name 'Alpha' is used by both")
			expect(#result.Definitions).toBe(2)
		end)
	end)
end
