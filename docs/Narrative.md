# Narrative

> Not yet tested in Roblox Studio, see [Status.md](Status.md).

A story whose clues fit more than one explanation. You list the theories and what
each clue speaks for and against. Players only ever see the clues, as pages in the
Journal; what they mean is for the players to argue about. Opt-in:
`Modules = { Narrative = true, Journal = true }`.

```lua
Modules = { Journal = true, Narrative = true, Interaction = true, Perception = true },
ModuleSettings = {
	Journal = {
		Entries = {
			Letter = { Title = "A letter", Text = "..." },
			Photo = { Title = "A photograph", Text = "..." },
			Tape = { Title = "A tape", Text = "..." },
			LastPage = { Title = "A torn page", Text = "..." },
		},
	},
	Narrative = {
		Theories = {
			Haunted = { Title = "The house did it" },
			Crime = { Title = "Somebody did it" },
			Dream = { Title = "It never happened" },
		},
		Clues = { -- by the id of the Journal entry
			Letter = { Supports = { "Haunted", "Crime" } },
			Photo = { Supports = { "Crime", "Dream" }, Contradicts = { "Haunted" } },
			Tape = { Supports = { "Haunted", "Dream" }, Conflicts = { "Letter" } },
		},
		Collections = {
			Family = { Clues = { "Letter", "Photo", "Tape" }, Needed = 2, Entry = "LastPage", Event = "Knock" },
		},
		Ending = "Team",
	},
}
```

## Clues on the map

Any object can be a clue: a plate too many on the table, scratches on a door. Tag it
`HK_Interactable` with `HK_Action = "Document"` and `HK_Entry` = the id. Examining it
writes its page into the team's notebook. `Journal:Add(id, player)` does the same
from a script.

## Two versions of one letter

Two players can read the same letter differently. Perception decides who gets which
version, and the page in the Journal follows it:

```lua
Perception = { Sets = { Letter = { Assign = "Split", Versions = { Calm = {}, Afraid = {} } } } },
Journal = { Entries = { Letter = {
	Title = "A letter", Text = "The ink has run.", -- for a player without a version
	Set = "Letter",
	Versions = {
		Calm = { Text = "We leave on Tuesday." },
		Afraid = { Text = "It leaves on Tuesday." },
	},
} } },
```

Give the versions `Changes` to make the object on the map differ as well. With
`Assign = "Sanity"` the page changes when the player's sanity does. Mark the clue with
everything that any of its versions speaks for.

## Conflicts and collections

- `Conflicts` links two clues that cannot both be true. When both are found,
  `Narrative.Conflict(a, b)` is published on the server. The kit does not say which one
  is wrong, in the game or in the log. `ShowConflicts = true` also sends the pairs to
  the clients, if your notebook should draw a line between them.
- `Collections` complete when `Needed` of their clues are found (all by default). They
  can add a page and run an EventDirector event, and publish `Narrative.Collected`.

## The end

`narrative:OpenChoice()` shows the titles of the theories to all players. Each one
chooses, and can change their mind until everybody has chosen, `ChoiceTime` is over or
the game calls `Conclude()`. Then `Narrative.Concluded(theory, truth)` is published.

| `Ending` | What is true |
|---|---|
| `Open` (default) | Nothing. `truth` is nil and nobody is told that they were wrong |
| `Team` | What the team chose. Build the last scene from it |
| `Fixed` | The theory in `Truth` |
| `Random` | One theory per session. `GetTruth()` tells your game which, from the start |

On the client, `State:Get("Narrative.State")` has what to draw, and
`GameplayController:ChooseTheory(id)` sends the choice. Before the choice opens,
clients do not know that there are theories.

## Checks at the start

The log warns when a clue fits only one theory, when no clue supports a theory, when a
clue both supports and contradicts one, and about ids that do not exist. Set
`Decisive = true` on a clue that is meant to settle the matter.

A new session (`Session.Started`) forgets the clues and empties the Journal.

`examples/TwoStories` is a cabin with five clues, a letter in two versions, a small
notebook and the choice, paced by Suspense. Build it with
`rojo build examples/TwoStories/default.project.json -o build/TwoStoriesDemo.rbxl`.
