--!strict
-- The shop: what a duelist is paid, what there is to buy and what it costs. The server keeps the credits and
-- decides every purchase (ServerStorage Shop/Shop); the client shows the prices (Client/LoadoutMenu).
-- It works as in Valorant, the game's reference: buying is done before a round, at the spawn; what is bought
-- is kept from round to round until its owner dies, and whoever dies starts the next round with Start alone.
-- In practice there is no shop: everything is carried and every attachment is free.
return {
	Credits = {
		-- At the start of a match.
		Start = 800,
		-- For a round won. For a round lost: Loss, and LossMore on top for each round lost in a row before
		-- it, up to LossMost. A round nobody won pays both sides Loss.
		Win = 3000,
		Loss = 1900,
		LossMore = 500,
		LossMost = 2900,
		-- For each kill.
		Kill = 200,
		-- Nobody holds more than this.
		Most = 9000,
	},

	-- What a duelist has at the start of a match, and again after dying: the weapon of each slot. No armor,
	-- no utility.
	Start = { secondary = "pistol", melee = "knife" },

	-- Weapons to buy, in the order the shop shows them: the slot each goes in, its price, and what the shop
	-- says of it.
	Weapons = {
		{ Name = "rifle", Slot = "primary", Price = 2900, About = "Automatic. One shot to the head kills, at any range. Goes through a wall." },
	},
	-- Armor to buy (CombatConfig.Armor), in the order the shop shows it. Buying one brings the armor up to
	-- that much; it is refused to someone who already has as much.
	Armor = {
		{ Name = "light", Price = 400, About = "Takes the first 25 damage. Kept while you live, as worn as it is." },
		{ Name = "heavy", Price = 1000, About = "Takes the first 50 damage. Kept while you live, as worn as it is." },
	},
	-- Utility to buy (UtilityConfig), one charge at a time, up to the Charges it has there. A bought charge
	-- is kept until it is thrown; it does not come back by itself.
	Utility = {
		{ Name = "recon", Price = 300, About = "Thrown, it sticks and shows you every enemy it can see, through walls." },
		{ Name = "flash", Price = 200, About = "Bounces, then blinds everyone who can see it. Look away from your own." },
		{ Name = "frag", Price = 300, About = "Bounces, then goes off: hurts anyone near with no cover, and breaks the town." },
	},
	-- Attachments (AttachmentConfig). One is bought for the weapon it is put on, and goes when that weapon
	-- does. One that is bought can be taken off and put back for nothing, while the shop is open.
	Attachments = {
		suppressor = 300,
		compensator = 200,
		reddot = 200,
		scope = 400,
		foregrip = 200,
		laser = 150,
		magazine = 250,
	},

	-- Purchases a player may ask for: one every AskInterval seconds.
	AskInterval = 0.1,
	-- The key that says "I am done buying" (RoundConfig.Go).
	ReadyKey = Enum.KeyCode.F,

	-- What the screen says.
	Words = {
		Title = "BUY",
		Credits = "CREDITS",
		Weapons = "WEAPON",
		Armor = "ARMOR",
		Utility = "UTILITY",
		Owned = "OWNED",
		Ready = "READY",
		Waiting = "READY: WAITING FOR THE OTHER SIDE",
		Keys = "%s  BUY     %s  READY",
		Paid = "+%s CREDITS",
		Closed = "THE SHOP IS CLOSED",
		Hint = "%s closes. What you buy is yours until you die.",
	},
}
