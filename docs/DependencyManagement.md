# Dependency Management

## Declaring

```lua
return {
	Name = "Hallucination",
	Dependencies = { "Sanity" },             -- required
	OptionalDependencies = { "AudioHorror" } -- nice to have
}
```

Validation at registration (ModuleRegistry):

- arrays of valid module names only
- no self-dependency, no duplicates
- a name cannot be both required and optional

## Resolution (DependencyResolver)

When the Kernel starts:

1. **Enabled check**: each module is enabled or disabled (GameProfile `Modules`
   map, else `EnabledByDefault`).
2. **Skip propagation**: an enabled module whose required dependency is
   missing, disabled or skipped is skipped with a reason. Repeats until stable,
   so chains (`C → B → disabled A`) are handled.
3. **Cycle detection**: depth-first search over required and optional edges
   of runnable modules. Each cycle is reported once as a path
   (`A -> B -> C -> A`); its members are skipped, then step 2 runs again for
   their dependents.
4. **Ordering**: Kahn's topological sort. Ties keep registration order, so the
   order is deterministic across runs.

Optional dependencies only affect order: if the optional module runs, it is
initialized first; if it is absent or disabled, the dependent still runs.

## Runtime failures

If a module fails during Init/Start under the Isolate policy, every module
that requires it (transitively) is skipped with reason
`dependency '<name>' failed`. Modules that only list it as optional keep running.

## What counts as an error in the report

| Situation | Module state | In `report.Errors` | `Success` |
|---|---|---|---|
| dependency disabled by profile | Skipped | no (intended configuration) | unaffected |
| dependency not registered | Skipped | yes | false |
| circular dependency | Skipped | yes | false |
| dependency failed at runtime | Skipped | the failure is | false |
| profile lists an unknown module | — | warning only (`UnknownProfileModules`) | unaffected |

## Accessing dependencies

```lua
function Hallucination:Start(context)
	local sanity = context.GetModule("Sanity")       -- guaranteed running
	if context.HasModule("AudioHorror") then         -- optional
		self.audio = context.GetModule("AudioHorror")
	end
	context.GetModule("Combat")                      -- error: not declared
end
```
