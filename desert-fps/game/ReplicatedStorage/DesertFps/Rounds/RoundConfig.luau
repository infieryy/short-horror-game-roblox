--!strict
-- A match: how long a round is, where it is fought and how it reads. The server runs it (ServerStorage
-- Rounds/Rounds); the client shows it (Client/RoundClient). Who fights whom is the lobby's (Lobby/LobbyConfig).
-- Times are seconds.
return {
	-- The first side to win this many rounds wins the match (the owner: "make it first to 7").
	WinRounds = 7,
	-- A match ends with no winner after this many rounds in a row that nobody won.
	Draws = 3,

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

	-- Where it is fought: arenas of the town plan (plan/town.py ARENAS). A match is played in one of them from
	-- its first round to its last, picked by chance from those no other match overlaps. The Tea House and the
	-- Cistern Hall share no ground, nor do the Courtyard House and the Dye Works, so two matches can go on at
	-- once; the Market Square crosses all four, and is played only while nothing else is.
	Arenas = { "teahouse", "cistern", "courtyard", "dyeworks", "market" },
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
	-- The player's camera is turned the same way when their body is stood there: Turns times, TurnGap apart,
	-- because the camera is still settling on the new body at first.
	Facing = { Ways = 16, Eye = 5.5, Far = 200, Turns = 4, TurnGap = 0.1 },
	-- Someone who watches a match has no body and looks down on the arena from this high, this far back from
	-- its middle (as a share of its shorter side).
	Bench = { Height = 90, Back = 0.9 },

	-- What the screen says. %d is the round's number, or the rounds to win.
	Words = {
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
			called = "CALLED OFF",
		},
		-- The same, read by the side that lost the round, where it reads differently.
		ReasonsLost = { time = "TIME UP: LESS HEALTH LEFT" },
	},
	-- How long FIGHT stays up.
	FightShown = 1.2,
}
