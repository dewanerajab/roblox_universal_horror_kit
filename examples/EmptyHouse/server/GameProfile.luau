--!strict
--[[
	A house where nobody is seen: a light that goes out before the player
	arrives, footprints that come closer, and a lamp on the road whose flicker
	sometimes means something. Times are short, to try it quickly.

	There are no sounds, because those need assets of your own. With Audio
	enabled, add for example:
		Traces.Kitchen = { Kind = "Sound", Zone = "House", Sounds = { "Plates" } }
		Anticipation.Cues.Bell = { Cue = { Kind = "Sound", Sound = "Bell" }, ... }
]]

return {
	Name = "EmptyHouseDemo",
	Version = "1.0.0",
	Modules = {
		Proximity = true,
		Unseen = true,
		Traces = true,
		Anticipation = true,
		EventDirector = true,
		DynamicEvents = true,
	},
	ModuleSettings = {
		Traces = {
			StartDelay = 3,
			Traces = {
				Window = { Kind = "Light", Object = "HouseLamp", Zone = "House", OffAt = 40, MinGap = 5, MaxGap = 10 },
				Prints = {
					Kind = "Marks",
					Objects = { "Print1", "Print2", "Print3", "Print4", "Print5", "Print6" },
					MinGap = 3,
					MaxGap = 8,
				},
			} :: { [string]: any },
		},
		Anticipation = {
			MaxFalse = 2,
			Cues = {
				RoadLamp = {
					Cue = { Kind = "Event", Event = "RoadFlicker" },
					MinWait = 5,
					MaxWait = 12,
					Results = {
						Door = { Changes = { { Kind = "Move", Object = "Door", To = "DoorOpen" } } },
						Dark = { Event = "Outage" },
						Nothing = { Weight = 2 },
					} :: { [string]: any },
				},
			},
		},
		EventDirector = {
			Interval = 15,
			Events = {
				RoadLamp = { Weight = 1 },
				RoadFlicker = { Weight = 0 },
				Outage = { Weight = 0 },
			},
		},
		DynamicEvents = {
			Events = {
				RoadFlicker = { Kind = "LightsFlicker", Group = "Road", Duration = 1.5, Interval = 0.1 },
				Outage = { Kind = "PowerOutage", Duration = 6 },
			},
		},
	} :: { [string]: any },
}
