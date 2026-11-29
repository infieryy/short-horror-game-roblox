--!strict
-- A player's record: what is kept of them between visits, and what a match does to it. The server keeps it
-- (ServerStorage Profile/Profile); Profile/Progress works out a level and a rank from it on both sides.
return {
	-- Where it is saved (a data store), and the ordered store the list of top players is read from. Studio
	-- uses stores of its own (StudioSuffix), so a test never touches a real record.
	Store = "Profiles_v1",
	Board = "Rating_v1",
	StudioSuffix = "_studio",
	-- A record is saved when its player leaves, when the server closes, and this often meanwhile.
	Autosave = 120,
	-- Reading or writing a store is tried this many times, this long apart.
	Tries = 3,
	TryGap = 2,

	-- The rating everyone starts with, and how much one match between equals moves it (K). Only a match
	-- between people moves it: a side with a bot on it counts for nothing but experience.
	Rating = 1000,
	K = 32,
	-- A rank is a name for a stretch of ratings: At and above, up to the next.
	Ranks = {
		{ At = 0, Title = "Copper" },
		{ At = 900, Title = "Bronze" },
		{ At = 1000, Title = "Silver" },
		{ At = 1100, Title = "Gold" },
		{ At = 1250, Title = "Turquoise" },
		{ At = 1400, Title = "Obsidian" },
		{ At = 1600, Title = "Sun" },
	},

	-- Experience: for each round won, each kill, and the match's end. Against bots everything is worth Bot
	-- of that.
	Xp = { Round = 15, Kill = 10, Win = 120, Loss = 50, Draw = 60, Bot = 0.5 },
	-- Level 1 to 2 takes First experience, and each level after that Step more than the one before.
	Level = { First = 300, Step = 100 },

	-- The list of top players: how many, and how often it is read again.
	Top = 10,
	TopEvery = 120,

	-- What the screen says. %d is a number, %s a name.
	Words = {
		Level = "LEVEL %d",
		Rating = "RATING %d",
		Streak = "%d WINS IN A ROW",
		Unsaved = "NOT SAVED: THE RECORD COULD NOT BE READ",
		Summary = {
			Won = "VICTORY",
			Lost = "DEFEAT",
			Drawn = "NO WINNER",
			Rating = "RATING  %d  (%s)",
			Xp = "+%d EXPERIENCE",
			LevelUp = "LEVEL %d REACHED",
			Streak = "%d WINS IN A ROW",
			Unranked = "AGAINST A BOT: THE RATING DOES NOT MOVE",
		},
		Stats = {
			{ "wins", "WINS" },
			{ "losses", "LOSSES" },
			{ "kills", "KILLS" },
			{ "deaths", "DEATHS" },
			{ "streak", "WINS IN A ROW" },
			{ "best", "BEST RUN" },
			{ "botWins", "BOTS BEATEN" },
		},
	},
}
