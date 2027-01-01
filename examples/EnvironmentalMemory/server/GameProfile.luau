--!strict
-- Two rooms that change between visits, and a note that two players read differently. Times are short, to try it quickly.

return {
	Name = "EnvironmentalMemoryDemo",
	Version = "1.0.0",
	Modules = {
		Proximity = true,
		Unseen = true,
		EnvironmentalMemory = true,
		EventDirector = true,
		DynamicEvents = true,
		Perception = true,
	},
	ModuleSettings = {
		EventDirector = {
			Interval = 3600, -- only when the players come back
			Events = { Flicker = { Weight = 0 } },
		},
		DynamicEvents = {
			Events = { Flicker = { Kind = "LightsFlicker", Duration = 1.5, Interval = 0.1, Group = "Study" } },
		},
		Perception = {
			Sets = {
				Note = {
					Assign = "Split",
					Versions = {
						Stay = { Changes = { { Kind = "Text", Object = "Note", Value = "JANGAN PERGI" } } },
						Leave = { Changes = { { Kind = "Text", Object = "Note", Value = "CEPAT PERGI" } } },
					},
				},
			} :: { [string]: any },
		},
		EnvironmentalMemory = {
			MinStay = 3,
			MinAway = 5,
			Zones = {
				Bedroom = {
					Stages = {
						{
							Visit = 2,
							Changes = {
								{ Kind = "Move", Object = "Chair", To = "ChairFacingWall" },
							} :: { any },
						},
						{
							Visit = 3,
							Changes = {
								{ Kind = "Move", Object = "Chair", To = "ChairByDoor" },
								{ Kind = "Show", Object = "Writing" },
							} :: { any },
						},
						{
							Visit = 4,
							Changes = {
								{ Kind = "Hide", Object = "Chair" },
								{ Kind = "LightOff", Object = "BedroomLamp" },
							} :: { any },
						},
					} :: { any },
				},
				Study = { -- every player has their own study
					Mode = "Player",
					Stages = {
						{ Visit = 2, Changes = { { Kind = "Hide", Object = "Painting" } } },
						{
							Visit = 3,
							OnReturn = "Flicker",
							Changes = { { Kind = "Move", Object = "Table", To = "TableAside" } },
						},
					} :: { any },
				},
			},
		},
	} :: { [string]: any },
}
