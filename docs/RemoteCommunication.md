# Remote Communication

## Status

| Part | Status |
|---|---|
| Server → client ready handshake (RuntimePublisher / ClientBoot) | Implemented (Phase 1), tested outside Studio |
| RemoteManager (validated RemoteEvents/RemoteFunctions, rate limits) | **Planned, Phase 2** |
| State replication to clients | **Planned, Phase 2** |

## Phase 1 handshake

After the server Kernel starts, `RuntimePublisher` creates
`ReplicatedStorage.HorrorKitRuntime` (Folder) with attributes:

| Attribute | Type | Meaning |
|---|---|---|
| `HK_FrameworkVersion` | string | HorrorKit version on the server |
| `HK_PublicConfig` | string (JSON) | `ConfigManager:GetPublicConfig()` |
| `HK_Ready` | boolean | `true` when the Kernel is Running; `false` after an Abort |

`ClientBoot` waits for this folder and `HK_Ready == true` for at most
`Constants.Runtime.ClientReadyTimeout` (30 s). It never waits forever: on
timeout it logs an error and returns `{ Success = false }`.

Attributes are written only by the server. A client can change them locally,
but that change never replicates back, so the server is unaffected.

## Server authority rules (apply to every module)

The client must never be the source of truth for: damage, inventory
ownership, item transactions, objective completion, player permissions, AI
decisions, or any critical gameplay state.

Phase 2 RemoteManager will enforce:

1. Remotes are declared by the server with a payload `Schema`; undeclared
   remotes cannot be created by modules at runtime.
2. Every client request is validated against its schema (types, ranges,
   lengths) before a handler runs. Invalid requests are dropped and logged.
3. Per-player, per-remote rate limits (token bucket).
4. Handlers receive the `Player` from Roblox, never a player passed in the
   payload.
5. Instances in payloads are checked for existence and ownership/distance
   before use.

The `Schema` utility used for GameProfile validation is the same one
RemoteManager will use for payloads.
