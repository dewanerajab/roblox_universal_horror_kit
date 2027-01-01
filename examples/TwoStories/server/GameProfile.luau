--!strict
--[[
	A cabin with five things to read and three explanations. Two players do not
	read the same letter. Suspense makes the lamp flicker, goes dark at its peak
	and then leaves the players alone. Times are short, to try it quickly.
]]

return {
	Name = "TwoStoriesDemo",
	Version = "1.0.0",
	Modules = {
		Interaction = true,
		Journal = true,
		Narrative = true,
		Perception = true,
		Suspense = true,
		EventDirector = true,
		DynamicEvents = true,
	},
	ModuleSettings = {
		Perception = {
			Sets = {
				Letter = { Assign = "Split", Versions = { Calm = {}, Afraid = {} } },
			} :: { [string]: any },
		},
		Journal = {
			Entries = {
				Letter = {
					Title = "A letter",
					Text = "The ink has run.",
					Set = "Letter",
					Versions = {
						Calm = { Text = "We leave on Tuesday. Do not wait for your brother." },
						Afraid = { Text = "It leaves on Tuesday. Do not let your brother wait for it." },
					},
				},
				Photo = { Title = "A photograph", Text = "Three people at a table. Four plates." },
				Ticket = { Title = "A bus ticket", Text = "Tuesday, one way, one passenger." },
				Scratches = { Title = "Scratches on the door", Text = "Deep, at the height of a child. On the inside." },
				Calendar = { Title = "A calendar", Text = "Every day is crossed out, also those to come." },
				LastPage = { Title = "A torn page", Text = "If you read this, you have been counted as well." },
			} :: { [string]: any },
		},
		Narrative = {
			Theories = {
				Left = { Title = "They left, and somebody stayed behind" },
				Visitor = { Title = "Something lived here with them" },
				Alone = { Title = "There was only ever one person here" },
			},
			Clues = {
				Letter = { Supports = { "Left", "Visitor" } },
				Photo = { Supports = { "Visitor", "Alone" } },
				Ticket = { Supports = { "Left", "Alone" }, Conflicts = { "Photo" } },
				Scratches = { Supports = { "Left", "Visitor" } },
				Calendar = { Supports = { "Visitor", "Alone" }, Contradicts = { "Left" } },
			} :: { [string]: any },
			Collections = {
				Family = { Clues = { "Letter", "Photo", "Ticket" }, Entry = "LastPage", Event = "Outage" },
				Everything = { Clues = { "Letter", "Photo", "Ticket", "Scratches", "Calendar" } },
			} :: { [string]: any },
			Ending = "Team",
			ChoiceTime = 45,
		},
		Suspense = {
			BuildTime = 60,
			ReliefTime = 20,
			PeakDelay = 4,
			PeakEvents = { { Event = "Outage" } },
		},
		EventDirector = {
			Interval = 6,
			Events = {
				Flicker = { Weight = 1, MinTension = 20 },
				Outage = { Weight = 0 },
			} :: { [string]: any },
		},
		DynamicEvents = {
			Events = {
				Flicker = { Kind = "LightsFlicker", Duration = 1, Interval = 0.1 },
				Outage = { Kind = "PowerOutage", Duration = 5 },
			},
		},
	} :: { [string]: any },
}
