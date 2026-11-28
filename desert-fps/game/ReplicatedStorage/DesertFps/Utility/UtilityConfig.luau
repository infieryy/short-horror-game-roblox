--!strict
-- Utility: what a player throws to find enemies. Read by the server (what it does) and the client (how it
-- looks). Times are seconds, distances studs.
-- Until there are teams, everyone but the thrower is an enemy, the target dummies too.
return {
	-- The utility there is, in the order the display lists it. In practice everyone carries a full set; in a
	-- match a charge is bought (Shop/ShopConfig).
	Loadout = { "recon", "flash", "frag" },

	Utilities = {
		-- The recon dart. Thrown, it sticks in the first thing it meets. After a moment it pulses, and with each
		-- pulse every enemy it has a clear line to is outlined for its thrower, through walls. Everyone sees it
		-- pulse, the enemy is told they were seen, and one shot or slash knocks it out.
		recon = {
			Kind = "dart",
			Title = "Recon dart",
			Key = Enum.KeyCode.Q,
			-- The kit piece, and how many times as big as made it is in the game: at its true size a dart is
			-- lost on a wall across a square, and nobody could shoot it down.
			Model = "util_dart",
			Size = 1.6,
			-- In practice a used charge comes back after Recharge. A bought one does not.
			Charges = 2,
			Recharge = 25,
			-- Throwing: the weapon is put away for ThrowTime, the dart leaves, and the weapon is drawn again.
			ThrowTime = 0.3,
			-- Its flight: how fast it leaves, how hard it is pulled down (a quarter of what a body is, so it
			-- carries across a square), and how long it may fly before it is lost.
			Speed = 110,
			Gravity = 45,
			FlightMost = 3,
			-- Stuck: Arm until the first pulse, then Pulses of them, one every Every. Linger is how long it
			-- stays after the last.
			Arm = 0.7,
			Pulses = 3,
			Every = 1.3,
			Linger = 0.6,
			-- How far it sees, and how long someone it saw stays outlined.
			Radius = 80,
			Reveal = 1.5,
		},

		-- The flash. Thrown, it bounces off what it meets and pops when its Fuse runs out. Everyone with a
		-- clear line to it is blinded, the thrower too: for Blind seconds looking at it from close by, less
		-- from further off (Far of it at the edge of Radius), and Away of it with their back to it. Front is
		-- how far round it still counts as looked at (the cosine of the angle off the line of sight). A
		-- blinding shorter than Least is none at all.
		-- Its model is the smoke grenade's, tinted, until it has one of its own.
		flash = {
			Kind = "flash",
			Title = "Flash",
			Key = Enum.KeyCode.E,
			Model = "smoke",
			Size = 1.6,
			Tint = Color3.fromRGB(255, 244, 214),
			Charges = 2,
			Recharge = 25,
			ThrowTime = 0.3,
			Speed = 72,
			Gravity = 70,
			Bounce = 0.45,
			Fuse = 1.1,
			Radius = 110,
			Blind = 2.6,
			Far = 0.45,
			Front = 0.25,
			Away = 0.2,
			Least = 0.35,
			-- Of a blinding, the share at its end over which sight comes back.
			Fade = 0.45,
			Effect = "Pop",
			Sounds = { Throw = "Grenade Throw", Burst = "Flash Pop" },
		},

		-- The frag. Thrown, it bounces and goes off when its Fuse runs out. Anyone it has a clear line to within
		-- Radius is hurt, its thrower too: Damage beside it, falling to Edge at Radius; behind cover, nothing.
		-- Every piece of the town within Break comes apart at once.
		frag = {
			Kind = "frag",
			Title = "Frag",
			Key = Enum.KeyCode.G,
			Model = "smoke",
			Size = 1.6,
			Tint = Color3.fromRGB(150, 96, 84),
			Charges = 1,
			Recharge = 30,
			ThrowTime = 0.35,
			Speed = 64,
			Gravity = 70,
			Bounce = 0.4,
			Fuse = 1.9,
			Radius = 22,
			Damage = 130,
			Edge = 15,
			Break = 9,
			Effect = "Blast",
			Sounds = { Throw = "Grenade Throw", Burst = "Frag Blast" },
		},
	},

	-- How it looks.
	Look = {
		-- The dart's own light and the bubble of a pulse: the town's turquoise.
		Light = Color3.fromRGB(72, 196, 186),
		LightRange = 7,
		-- A pulse: a bubble at the dart that grows to PulseSize across in PulseTime and fades.
		PulseSize = 12,
		PulseTime = 0.45,
		-- Someone it saw: the colour of their outline, how see-through its inside is, and how long it takes
		-- to fade at the end.
		Enemy = Color3.fromRGB(232, 84, 76),
		Fill = 0.7,
		Fade = 0.3,
		-- A grenade tumbles this fast in flight (radians a second).
		Tumble = 9,
		-- Blinded, the screen is this colour.
		Blind = Color3.fromRGB(255, 252, 244),
	},

	-- How it sounds (Sound/SoundConfig): thrown, stuck, and each pulse, all heard where the dart is. Seen is
	-- heard by the thrower when a pulse sees someone, Spotted by whoever it saw.
	Sounds = { Throw = "Dart Throw", Stick = "Dart Stick", Pulse = "Dart Pulse", Seen = "Dart Seen", Spotted = "Spotted" },
}
