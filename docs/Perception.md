# Perception

> Not yet tested in Roblox Studio, see [Status.md](Status.md).

The same object can look different to each player. One sees four people in the
photograph, a teammate sees five, and neither knows until they talk about it.

```lua
Modules = { Perception = true }
```

## Setting it up

1. Tag the object `HK_ChangeObject` and give it an `HK_Id`. Something only some
   players see also gets `HK_Hidden = true`. For a move, mark the other place with
   a part tagged `HK_ChangeTarget` that has its own `HK_Id`.
2. Write the versions in the profile:

```lua
Perception = {
	Sets = {
		FamilyPhoto = {
			Assign = "Split",
			Versions = {
				Four = {},   -- as it is on the map
				Five = { Changes = {
					{ Kind = "Texture", Object = "Photo", Value = "rbxassetid://1" },
				} },
			},
		},
	},
}
```

Kinds: `Move` (`To`), `Show`, `Hide`, `LightOn`, `LightOff`, `Text` and `Texture`
(`Value`).

| Assign | Who sees which version |
|---|---|
| `Split` (default) | Spread evenly, so two players always differ |
| `Random` | By `Weight` |
| `Role` | The version whose `Roles` contains the player's role |
| `Sanity` | The lowest `MaxSanity` the player is still under; left again 5 points above it |
| `Manual` | The map as it is, until the game calls `SetVersion(player, set, version)` |

With `Role` and `Sanity`, a version without `Roles` and `MaxSanity` is for everyone
else.

## Good to know

- Only the look differs. The server, monsters and server ray casts keep the real
  object. Use this for things that do not decide where players can go or what they
  must do; the server log warns about exits, objectives and the like.
- A player can walk through an object that is hidden for them, and teammates may
  see that.
- A new version appears only while that player does not see the object. The client
  checks this with the real camera.
- Each client is told its own version only. Objects with `HK_Hidden` do exist in
  every client, so a modified client could find them.
- Moved objects should be anchored.
- Versions are chosen again when a session ends (`ReshuffleOnSessionEnd`).
- Rooms that change per player between visits: `Mode = "Player"` in
  EnvironmentalMemory.md. Another module can add its own changes with
  `SetLayer(player, name, changes)`.
