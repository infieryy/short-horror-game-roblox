--!strict
-- The bot: a duelist the server plays (Bot/Bot). It has a body like a player's, the same weapons with the
-- same recoil and spread, the same shop and the same utility; these numbers are how well it uses them.
-- Angles are degrees, distances studs, times seconds.
return {
	Name = "Bot",
	-- How good it is: a key of Skills.
	Skill = "hard",
	Skills = {
		--   Reaction  from first seeing an enemy to the first shot
		--   Turn      how fast it turns its aim, a second
		--   Error     how far off its aim is at first; it settles to Settled of that after Settle on target
		--   Head      how often it goes for the head and not the chest
		--   Control   how much of a spray's climb it pulls down against (1: all of it)
		--   Hearing   how far off it places a sound it heard, for each stud the sound is away
		easy = { Reaction = 0.55, Turn = 200, Error = 4, Settled = 0.6, Settle = 0.7, Head = 0.1, Control = 0.2, Hearing = 0.25 },
		normal = { Reaction = 0.36, Turn = 340, Error = 2.2, Settled = 0.5, Settle = 0.55, Head = 0.3, Control = 0.5, Hearing = 0.15 },
		hard = { Reaction = 0.22, Turn = 520, Error = 1.1, Settled = 0.4, Settle = 0.4, Head = 0.55, Control = 0.8, Hearing = 0.08 },
	},

	-- What it looks like: one colour for the skin, one for what it wears.
	Skin = Color3.fromRGB(176, 122, 92),
	Cloth = Color3.fromRGB(64, 52, 78),
	Folder = "Bots",

	-- How often it thinks; it aims and walks every frame.
	Think = 0.1,
	-- It sees what is within this angle of where it looks, to either side, and anything this near whichever
	-- way it looks.
	Sight = 80,
	Near = 10,
	-- It hears running feet this far off, and a shot anywhere.
	Steps = 70,
	-- What it has last learnt of the enemy is good for this long; after that it goes looking. A place it
	-- goes to look at is given up after Search if it has not got there.
	Trust = 7,
	Search = 45,
	-- It walks (silent) instead of running once it is this near where it thinks the enemy is, and has not
	-- seen them for Quiet.
	Sneak = 70,
	Quiet = 1.5,
	-- Where the two would meet: a cell is one if it is as far to walk from each start, give or take this.
	Front = 20,
	-- A way-point counts as reached within this, and the bot is stuck if it has not moved Stuck studs in
	-- StuckTime.
	Reach = 3,
	Stuck = 1.5,
	StuckTime = 0.9,

	-- Shooting. A burst is this many rounds by how far the target is (nearest first: { within, from, to }),
	-- then a pause of BurstPause on top of the weapon's own reset. It shoots only once its aim is within
	-- OnTarget of where it means to hit. Closer than Rush it shoots on the move; further off it stands
	-- still to shoot, and steps aside Strafe studs between bursts.
	Bursts = { { 25, 8, 14 }, { 60, 4, 6 }, { 1000, 2, 3 } },
	BurstPause = 0.12,
	OnTarget = 2.5,
	Rush = 18,
	Strafe = 5,
	-- With less than this share of a magazine left and nobody in sight it reloads.
	ReloadBelow = 0.4,
	-- Hurt to less than this, with the enemy in sight and further off than Rush, it breaks off to cover.
	Retreat = 30,

	-- Utility. Between two uses at least Between. A dart is thrown when the bot has heard nothing new for
	-- DartAfter and thinks the enemy within DartReach. A frag is thrown at where it knows the enemy to be
	-- (not older than Fresh) between FragNear and FragFar away, if a throw can be found that lands within
	-- FragMiss. A flash is thrown before it goes round a corner at an enemy within FlashFar.
	Between = 5,
	DartAfter = 4,
	DartReach = 100,
	Fresh = 2.5,
	FragNear = 26,
	FragFar = 80,
	FragMiss = 8,
	FlashFar = 65,
	-- It gets out of the way of a frag that will go off within this of it, after its reaction time.
	Clear = 6,

	-- Buying. It keeps enough to buy the rifle next round if it has none, unless saving would not get it one.
	Wants = {
		-- In this order, while there are the credits: { kind, name }. Attachments are for the rifle.
		{ "weapon", "rifle" },
		{ "armor", "heavy" },
		{ "armor", "light" },
		{ "utility", "flash" },
		{ "utility", "frag" },
		{ "utility", "recon" },
		{ "attachment", "compensator" },
		{ "attachment", "foregrip" },
		{ "utility", "flash" },
	},
}
