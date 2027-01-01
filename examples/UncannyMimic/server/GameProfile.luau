--!strict
-- Doubles with every quirk, and impostors that attack. Times are short, to try it quickly.

return {
	Name = "UncannyMimicDemo",
	Version = "1.0.0",
	Modules = {
		Proximity = true,
		Mimic = true,
		Entities = true,
		AI = true,
		AdvancedAI = true,
		Combat = true,
	},
	ModuleSettings = {
		Mimic = {
			DoubleDuration = 20,
			LevelGrowth = 0.2,
			Attack = { DisguiseTime = 15, HuntTime = 15, Damage = 20 },
		},
	} :: { [string]: any },
}
