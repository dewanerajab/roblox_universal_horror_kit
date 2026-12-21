# Module Lifecycle

Every module moves through the same lifecycle, managed by the Kernel:

```
Register ──► Init ──► Start ──► Stop ──► Destroy
```

| Step | Called | Order | Use it to |
|---|---|---|---|
| Register | `kernel:RegisterModule(def)` (ModuleLoader does it for you) | registration | declare the module; nothing runs |
| Init | `Init(self, context)` | dependency order | create state, subscribe to events, read settings. Dependencies are already initialized. |
| Start | `Start(self, context)` | dependency order, after **all** Inits | begin behaviour (loops, spawning, timers). Dependencies are already started. |
| Stop | `Stop(self)` | reverse order | stop behaviour (server shutdown) |
| Destroy | `Destroy(self)` | reverse order | release everything; the module Trove is cleaned right after |

## Module states

`Constants.ModuleState`:

| State | Meaning |
|---|---|
| Registered | known to the Kernel, not run yet |
| Disabled | turned off by the GameProfile |
| Skipped | not run: a required dependency is missing, disabled, failed or on a cycle (`Reason` says which) |
| Initializing / Initialized | Init running / done |
| Starting / Started | Start running / done |
| Stopping / Stopped | Stop running / done |
| Destroyed | Destroy done, Trove cleaned |
| Failed | Init, Start or settings validation raised an error |

Every change is published as `Kernel.ModuleStateChanged(name, newState, oldState)`.

## Kernel states

`Idle → Starting → Running → Stopping → Stopped`, or `Starting → Failed` when
the Abort policy triggers.

- `Start()` runs once. A second call logs a warning and returns the first report.
- Calling `Start()` from inside a module errors.
- `RegisterModule()` after `Start()` errors.
- `Stop()` is safe to call more than once.

## Failure handling

Set `FailurePolicy` in the GameProfile (or `Kernel.new({ FailurePolicy = ... })`):

- **Isolate** (default): the failing module becomes `Failed`. If it already ran
  Init, its `Destroy` is called and its Trove cleaned. Every module that
  requires it (directly or transitively) becomes `Skipped`; initialized
  dependents are destroyed. Everything else keeps running.
- **Abort**: started modules are stopped and every initialized module is
  destroyed (reverse order). The Kernel enters `Failed` and the server
  publishes `HK_Ready = false`.

Errors never escape `Kernel:Start()`; they are returned in the `KernelReport`:

```lua
{
	Success = false,
	State = "Running",
	Order = { "Health", "Sanity", "Fear" },
	Started = { "Health", "Sanity" },
	Disabled = { "Combat" },
	Skipped = { Fear = "dependency 'Sanity' failed" },
	Failed = { Sanity = "Sanity.Init failed: ..." },
	UnknownProfileModules = {},
	Errors = { "Sanity.Init failed: ..." },
	DurationMs = 1.4,
}
```

## Yielding

Init and Start may yield, but a long yield delays every module after it. The
Kernel logs a warning when a lifecycle call runs longer than
`SlowCallWarning` seconds (default 5). Put long-running work in
`task.spawn` inside Start and register the thread in `context.Trove`.

## Cleanup

Everything added to `context.Trove` is released after `Destroy`:
functions are called, connections disconnected, threads cancelled, Instances
and objects with `:Destroy()` destroyed.

```lua
function Fear:Init(context)
	context.Trove:Add(context.Events:Subscribe("Player.Died", onDied))
	context.Trove:Add(Players.PlayerRemoving:Connect(onRemoving))
end
```
