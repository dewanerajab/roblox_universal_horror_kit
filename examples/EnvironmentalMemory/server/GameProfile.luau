--!strict
-- Two rooms that change between visits. Times are short, to try it quickly.

return {
	Name = "EnvironmentalMemoryDemo",
	Version = "1.0.0",
	Modules = {
		Proximity = true,
		Unseen = true,
		EnvironmentalMemory = true,
		EventDirector = true,
		DynamicEvents = true,
	},
	ModuleSettings = {
		EventDirector = {
			Interval = 3600, -- only when the players come back
			Events = { Flicker = { Weight = 0 } },
		},
		DynamicEvents = {
			Events = { Flicker = { Kind = "LightsFlicker", Duration = 1.5, Interval = 0.1, Group = "Study" } },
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
				Study = {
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
