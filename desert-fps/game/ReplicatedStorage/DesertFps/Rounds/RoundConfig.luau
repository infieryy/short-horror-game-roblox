--!strict
-- A duel: who fights, how long a round is, where it is fought and how it reads. The server runs it
-- (ServerStorage Rounds/Rounds); the client shows it (Client/RoundClient). Times are seconds.
return {
	-- Players on a side. The plan has two spawn cells a side, for 2v2; only 1 has been played.
	TeamSize = 1,
	-- The first side to win this many rounds wins the match (the owner: "make it first to 7").
	WinRounds = 7,

	-- A round. Ready: both stand at their spawns and can look round and buy (Shop/ShopConfig), but not move,
	-- shoot or throw; once both have said they are done buying it is cut short to its last Go seconds, the
	-- countdown. Fight: until one side is down or the time is up. After: the result shows before the next
	-- round. MatchAfter: the same after the last round of a match, before the next match.
	Ready = 20,
	Go = 3,
	Fight = 90,
	After = 4,
	MatchAfter = 8,
	-- When the time is up the side with more health left wins the round; level on health, the side with more
	-- armor; level on both, nobody (the owner agreed to "the player with more health winning").

	-- Where it is fought: arenas of the town plan (plan/town.py ARENAS: market, teahouse, dyeworks, cistern,
	-- courtyard), in this order. The duel stays in one for RoundsEach rounds and then moves to the next; a
	-- new match carries on from where the last one stopped. Only the Market Square is listed: the others
	-- close and spawn the same way (build/tests/test_rounds.luau stands a round in each) but nobody has
	-- fought in them yet.
	Arenas = { "market" },
	RoundsEach = 2,
	-- The sides change ends every this many rounds, so each fights from both.
	SwapEvery = 1,

	-- What closes an arena for a round. Along each open side stands an unseen wall, Height tall, that bodies
	-- cannot pass and shots can (there is nobody beyond it). Where a street crosses the line a Curtain shows
	-- that it is closed: the town's turquoise, half see-through. (At 0.72 it could not be made out against
	-- the walls' own turquoise band.)
	Barrier = {
		Folder = "Arena",
		Height = 80,
		Thickness = 2,
		Curtain = { Height = 12, Thickness = 0.3, Color = Color3.fromRGB(72, 196, 186), Transparency = 0.45 },
	},
	-- Which way a side faces at its spawn: of Ways directions round the spot, the one it can see furthest
	-- along at eye height (Eye studs above the street), inside the arena. Facing the middle of the arena put
	-- the west side of the Market Square a stride from a house wall.
	Facing = { Ways = 16, Eye = 5.5, Far = 200 },
	-- Someone waiting for the next duel has no body and looks down on the arena from this high, this far
	-- back from its middle (as a share of its shorter side).
	Bench = { Height = 90, Back = 0.9 },

	-- The key that asks for a duel against a bot, in practice, and leaves one.
	BotKey = Enum.KeyCode.P,

	-- What the screen says. %d is the round's number, or the rounds to win; %s is a key.
	Words = {
		Practice = "PRACTICE",
		NoOpponent = "WAITING FOR AN OPPONENT",
		DuelBot = "%s  DUEL A BOT",
		LeaveBot = "%s  LEAVE",
		Bench = "WAITING FOR THE NEXT DUEL",
		Round = "ROUND %d",
		FirstTo = "FIRST TO %d",
		Fight = "FIGHT",
		Won = "ROUND WON",
		Lost = "ROUND LOST",
		Draw = "DRAW",
		Over = "ROUND OVER",
		Victory = "VICTORY",
		Defeat = "DEFEAT",
		MatchOver = "MATCH OVER",
		-- Why a round ended as it did, under the result.
		Reasons = {
			kill = "",
			time = "TIME UP: MORE HEALTH LEFT",
			draw = "NOTHING BETWEEN YOU",
			left = "OPPONENT LEFT",
		},
		-- The same, read by the side that lost the round, where it reads differently.
		ReasonsLost = { time = "TIME UP: LESS HEALTH LEFT" },
	},
	-- How long FIGHT stays up.
	FightShown = 1.2,
}
