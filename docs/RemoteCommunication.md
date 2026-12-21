# Remote Communication

All server ↔ client traffic in HorrorKit goes through **RemoteManager**
(server) and **RemoteClient** (client). Modules never create RemoteEvents
themselves.

## Server authority

The client is never the source of truth for damage, inventory ownership,
item transactions, objective completion, permissions, AI decisions or any
critical state. Clients send *requests*; the server validates and decides.

## Declaring remotes (server, in Init)

```lua
-- Dependencies = { "RemoteManager" }
local Schema = require(game:GetService("ReplicatedStorage").HorrorKit.Utilities.Schema)

function Doors:Init(context)
	local remotes = context.GetModule("RemoteManager")

	-- client -> server
	remotes:DeclareEvent("Door.Open", {
		ClientCanFire = true,
		Args = { Schema.Instance({ ClassName = "BasePart" }) },
		RateLimit = { Rate = 2, Burst = 4 },   -- default Rate 10, Burst 20
	})
	remotes:OnServerEvent("Door.Open", function(player, door) ... end)

	-- server -> client (ClientCanFire defaults to false)
	remotes:DeclareEvent("Door.Opened")

	-- client -> server request with a reply
	remotes:DeclareFunction("Door.GetState", { Args = { Schema.String({ MaxLength = 32 }) } })
	remotes:SetFunctionHandler("Door.GetState", function(player, id) return "Open" end)
end

remotes:FireClient("Door.Opened", player, door)
remotes:FireClients("Door.Opened", players, door)
remotes:FireAllClients("Door.Opened", door)
```

Rules:

- Names use `Domain.Action`. One handler per remote.
- Declarations are **locked** when RemoteManager starts (after every module's
  Init). Remotes cannot be created later at runtime.
- Server → client RemoteFunction invokes are not supported (a client could
  hang the server thread).
- Remotes live in `ReplicatedStorage.HorrorKitRemotes`, created by the server.

## Validation pipeline (every client request)

| Step | Rejection reason (`GetStats()` key) |
|---|---|
| sender is a Player | `InvalidSender` |
| sender is tracked by PlayerManager (when enabled) | `UntrackedPlayer` |
| remote accepts client traffic | `ClientNotAllowed` |
| per-player token bucket | `RateLimited` |
| argument count ≤ declared `Args` | `TooManyArguments` |
| each argument matches its Schema (NaN and ±inf rejected for numbers) | `InvalidArguments` |
| handler exists | `NoHandler` |
| handler runs in `xpcall` | `HandlerError` (logged, nothing sent to the client) |

Accepted requests count as `Accepted`. Rejections are logged once per
player/remote/reason so a spamming client cannot flood the output. Rate-limit
state is forgotten when the player leaves.

Always give strings a `MaxLength` and numbers a `Min`/`Max`. An `Instance`
argument only proves the instance exists on the server; check ownership or
distance before acting on it (Interaction does this for you).

## Client side

```lua
-- client controller, Dependencies = { "RemoteClient" }
local remotes = context.GetModule("RemoteClient")
remotes:Fire("Door.Open", door)
context.Trove:Add(remotes:On("Door.Opened", function(door) end))
local ok, state = remotes:Invoke("Door.GetState", "main")   -- never throws
remotes:Has("Door.Open")
```

Unknown names error immediately (typo protection).

## Boot handshake

After the server Kernel starts, `RuntimePublisher` creates
`ReplicatedStorage.HorrorKitRuntime` with attributes `HK_FrameworkVersion`,
`HK_PublicConfig` (JSON of `ConfigManager:GetPublicConfig()`) and `HK_Ready`.
`ClientBoot` waits for it (max 30 s, never forever) before starting client
controllers. Only the public config is ever sent; `ModuleSettings` and other
server fields stay on the server.

## Not yet implemented

State replication helpers (syncing chosen StateManager keys to clients) are
planned with Player Synchronization in Phase 5.
