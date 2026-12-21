# Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `GameProfile is invalid; server not started` followed by a list | Profile failed validation | Fix each listed field. Paths are dotted (`Settings.MaxPlayers: must be >= 1`). |
| `profile requires framework ^X but this is HorrorKit Y` | `FrameworkVersion` range does not include the running version | Update the profile range or the framework. |
| `Module 'X' is not listed in the GameProfile; disabled by default` | Module exists but the profile does not mention it | Add `X = true` to `Modules`, or set `EnabledByDefault = true` in the module. |
| `GameProfile lists module 'X' but no such module is registered` | Typo in `Modules`, or the ModuleScript is missing / failed to load | Check the name and the load errors above it. |
| `Skipped X: requires disabled module 'Y'` | Dependency turned off | Enable Y, or make it an `OptionalDependency`. |
| `Circular dependency: A -> B -> A` | Modules depend on each other | Move shared logic to a third module, or communicate through events. |
| `X tried to access 'Y' without declaring it as a dependency` | `context.GetModule("Y")` without declaring Y | Add Y to `Dependencies` or `OptionalDependencies`. |
| `X.Init has been running for over 5 seconds` | Init/Start yields | Move long work into `task.spawn` in Start; add the thread to `context.Trove`. |
| `Cannot register module after the Kernel has started` | Late registration | Register everything before `Kernel:Start()`. |
| `ModuleScript ... is not a valid module` | Returned table lacks a valid `Name`, or has non-function lifecycle fields | Fix the definition (see ModuleDevelopment.md). |
| Client: `Server runtime folder not found after 30 seconds` | Server failed to boot, or HorrorKitServer is missing | Check server output first. |
| Client: `Server did not report ready` | Server Kernel aborted (`FailurePolicy = "Abort"`) | Check server errors; `HK_Ready` is `false`. |
| `invalid event name 'x'` | Event names must be `Domain.Action` | Rename, e.g. `Fear.Changed`. |
| Tests: `sourcemap.json not found` | Ran `lune run tests/run.luau` directly | Use `tools/Scripts/test.sh` (generates the sourcemap). |
