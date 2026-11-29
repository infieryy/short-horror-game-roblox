--!strict
-- What a record's numbers mean: the level its experience makes, the rank its rating is, and how a match
-- moves a rating. Used by the server (Profile/Profile) and by the screen (Client/LobbyClient).

local Config = require(script.Parent.ProfileConfig)

local Progress = {}

-- The level that much experience makes, how far into it the player is, and how much the level takes.
function Progress.level(xp: number): (number, number, number)
	local level, need = 1, Config.Level.First
	local left = math.max(0, xp)
	while left >= need do
		left -= need
		level += 1
		need += Config.Level.Step
	end
	return level, left, need
end

-- What a rating is called.
function Progress.rank(rating: number): string
	local title = Config.Ranks[1].Title
	for _, rank in Config.Ranks do
		if rating >= rank.At then
			title = rank.Title
		end
	end
	return title
end

-- How much a match moves a rating: `mine` and `theirs` are the two sides' ratings, `score` is 1 for a win,
-- 0 for a loss and 0.5 for neither.
function Progress.moved(mine: number, theirs: number, score: number): number
	local expected = 1 / (1 + 10 ^ ((theirs - mine) / 400))
	return math.round(Config.K * (score - expected))
end

return Progress
