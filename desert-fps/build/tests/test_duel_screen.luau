-- Test: what a duelist's own screen says through one round (Client/RoundClient, Client/Hud). Run on a CLIENT
-- of a playtest with two players, on both clients at once, while a round is getting ready or just before:
-- it watches the next "ready", "fight" and result, for up to 60 seconds, and something else has to make the
-- round end (test_rounds or test_shop running on the server, or DevRound's "hurt"). Start it in a task.spawn
-- and read the result from `shared`. Returns one line per check, each starting "ok" or "WRONG":
--   getting ready: the banner names the round, the line under it names the shop's keys, the clock counts
--   the fight: FIGHT, then no banner, the clock still counting
--   the result: ROUND WON or VICTORY to the winner, ROUND LOST or DEFEAT to the loser, DRAW to both if it was
--     nobody's; this side's rounds on the left of the clock and the other's on the right
-- The loser's banner once read nothing at all (a table where its text should be) while every server test
-- passed: this is the test that sees it.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.DesertFps.Rounds.RoundConfig)
local Words = Config.Words
local player = Players.LocalPlayer
-- The match the player is in, as the server tells it; in none, its phase reads "lobby".
local state = {
	GetAttribute = function(_, name: string): any
		local id = player:GetAttribute("Match")
		local match = if id then ReplicatedStorage.DesertFps.Matches:FindFirstChild(tostring(id)) else nil
		if match then
			return match:GetAttribute(name)
		end
		return if name == "Phase" then "lobby" else nil
	end,
}
local gui = player:WaitForChild("PlayerGui"):WaitForChild("Hud")

local lines = {}
local function check(right: boolean, what: string)
	table.insert(lines, (if right then "ok     " else "WRONG  ") .. what)
end

local function phase(): string
	return state:GetAttribute("Phase")
end

-- What a label of the duel reads, "" if it is not shown.
local function reads(name: string): string
	local label = gui:FindFirstChild(name, true)
	return if label and label:IsA("TextLabel") and label.Visible then label.Text else ""
end

local function reach(names: { string }, most: number): boolean
	local ends = os.clock() + most
	while os.clock() < ends do
		if table.find(names, phase()) then
			return true
		end
		task.wait(0.05)
	end
	return false
end

local mine = player:GetAttribute("Team")
if not mine then
	return "WRONG  this player is on no side: run it during a match"
end

-- Getting ready. If a round is under way, the next one.
if phase() ~= "ready" then
	reach({ "over", "done" }, 60)
	check(reach({ "ready" }, 40), "a round comes to its getting ready")
end
task.wait(0.3)
local round = state:GetAttribute("Round")
check(reads("BannerTitle") == string.format(Words.Round, round), `the banner reads "{reads("BannerTitle")}"`)
check(string.find(reads("BannerLine"), "B", 1, true) ~= nil, `under it: "{reads("BannerLine")}"`)
check(string.match(reads("Clock"), "^%d:%d%d$") ~= nil, `the clock reads {reads("Clock")}`)

-- The fight.
check(reach({ "fight" }, Config.Ready + 5), "the fight begins")
task.wait(0.2)
check(reads("BannerTitle") == Words.Fight, `the banner reads "{reads("BannerTitle")}"`)
task.wait(Config.FightShown + 0.5)
if phase() == "fight" then
	check(reads("BannerTitle") == "", "and is taken down")
	check(string.match(reads("Clock"), "^%d:%d%d$") ~= nil, `the clock reads {reads("Clock")}`)
end

-- The result.
check(reach({ "over", "done" }, 60), "the round ends")
task.wait(0.3)
local done = phase() == "done"
local winner = state:GetAttribute("Winner")
local expected = if winner == ""
	then Words.Draw
	elseif winner == mine then (if done then Words.Victory else Words.Won)
	else (if done then Words.Defeat else Words.Lost)
check(reads("BannerTitle") == expected, `side {mine}, winner "{winner}": the banner reads "{reads("BannerTitle")}"`)
local own = state:GetAttribute("Score" .. mine)
local theirs = state:GetAttribute("Score" .. (if mine == "A" then "B" else "A"))
check(reads("Mine") == tostring(own) and reads("Theirs") == tostring(theirs), `the score reads {reads("Mine")} : {reads("Theirs")}`)

return table.concat(lines, "\n")
