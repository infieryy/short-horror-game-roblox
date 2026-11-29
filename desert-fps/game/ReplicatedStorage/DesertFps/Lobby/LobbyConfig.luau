--!strict
-- The lobby: where everyone is who is not in a match, how a match is asked for, and how it reads. The server
-- runs it (ServerStorage Lobby/Lobby); the client shows it (Client/LobbyClient). Times are seconds.
-- The place itself, a caravan camp outside the town's south gate, is built by Lobby/LobbyBuilder from
-- assets/buildings/lobby.py and LobbyPlace below.
return {
	-- The kinds of match. Size is players on a side. A mode with Bot is fought against bots, at once.
	Modes = {
		duel = { Title = "1 v 1", Size = 1 },
		pairs = { Title = "2 v 2", Size = 2 },
		bot = { Title = "DUEL A BOT", Size = 1, Bot = true },
	},
	-- The order they are listed in.
	Order = { "duel", "pairs", "bot" },

	-- A pad starts its match this long after both of its sides are full; stepping off stops it.
	PadSeconds = 3,
	-- A body counts as on a pad up to this many studs above it.
	PadHeight = 7,
	-- How often the pads and the lines are looked at.
	Tick = 0.2,
	-- How good the bot is for someone who has not said: a key of BotConfig.Skills. Choices lists them all.
	BotSkill = "normal",
	BotSkills = { "easy", "normal", "hard" },
	-- A player's asking (the Duel remote) is heard this often at most.
	AskInterval = 0.25,

	-- Keys. Menu opens the lobby's menu. Watching a match: Next and Previous change which, Back returns.
	Keys = {
		Menu = Enum.KeyCode.M,
		Next = Enum.KeyCode.E,
		Previous = Enum.KeyCode.Q,
		Back = Enum.KeyCode.X,
	},

	-- Where the lobby stands (Workspace.Lobby), for the builder: the north-west corner of its ground, at the
	-- top of the sand, in studs; its -Z is north, towards the town wall. The gate of the town is at X -792.
	Place = {
		Folder = "Lobby",
		Origin = CFrame.new(-852, 0.6, 196),
		-- Its ground in cells of 8 studs (east, south), to match assets/buildings/lobby.py.
		Columns = 15,
		Rows = 10,
	},

	-- On the screen, in pixels under the line at the top: the player's level and rank (Card), and what their
	-- last match did to their record (Summary), which stays up for Time.
	Card = 96,
	Summary = { Below = 150, Time = 12 },
	-- A pad's sign: how wide and high it is, in studs.
	Sign = Vector2.new(22, 6.6),

	-- A name over every head in the lobby: how far it is seen, and how high over the head it floats.
	Plate = { Distance = 90, Above = 2.6, Width = 220, Height = 54 },

	-- What the screen says. %s is a key, a mode's title or a name; %d a number.
	Words = {
		Lobby = "LOBBY",
		Hint = "STAND ON A PAD TO DUEL   %s  MENU",
		Queued = "LOOKING FOR A MATCH: %s",
		NoArena = "MATCHED. WAITING FOR A FREE ARENA",
		Starts = "MATCH STARTS IN %d",
		Watching = "WATCHING   %s  NEXT   %s  BACK TO THE LOBBY",
		NothingOn = "NO MATCH IS BEING PLAYED",
		Town = "PRACTICE IN THE TOWN (TEST)",
		-- A pad's sign.
		PadFree = "STEP ON TO PLAY",
		PadWaiting = "%d / %d",
		PadStarts = "STARTS IN %d",
		PadNoArena = "WAITING FOR AN ARENA",
		PadBot = "STEP ON TO DUEL A BOT",
		-- The menu.
		Menu = {
			Play = "PLAY",
			Watch = "WATCH",
			Profile = "PROFILE",
			Top = "TOP PLAYERS",
			Find = "FIND A MATCH",
			Cancel = "STOP LOOKING",
			Skill = "BOT",
			Forfeit = "GIVE UP THE MATCH",
			Close = "%s closes",
			NoMatches = "Nobody is fighting right now.",
			Versus = "%s   %d : %d   %s",
		},
	},
}
