-- Test: the bot (Bot/Bot). Run on the SERVER of a playtest, alone in the lobby, with DevConfig.TestHooks on:
-- it has two bots fight each other (DevLobby's "bots") and watches them through DevBot. It takes up to three
-- minutes, mostly waiting for a round to be fought. Returns one line per check, each starting "ok" or "WRONG":
--   asked for, two bots are drawn into a match of their own: bodies at the two ends, held for the countdown
--   they buy while the round is getting ready, and say they are done (the fight begins early)
--   in the fight each leaves its spawn, and they find each other: shots are fired
--   the round is decided, and paid like any other
--   called off, the bots are gone and no match is left
-- It cannot tell how well a bot plays. That is watched.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local RoundConfig = require(ReplicatedStorage.DesertFps.Rounds.RoundConfig)
local ShopConfig = require(ReplicatedStorage.DesertFps.Shop.ShopConfig)
local round = ServerStorage.DesertFps.DevRound :: BindableFunction
local bot = ServerStorage.DesertFps.DevBot :: BindableFunction
local lobby = ServerStorage.DesertFps.DevLobby :: BindableFunction
-- The match that began last, as clients read it; in none, its phase reads "lobby".
local state = {
	GetAttribute = function(_, name: string): any
		local match = round:Invoke("state").state
		if match then
			return match:GetAttribute(name)
		end
		return if name == "Phase" then "lobby" else nil
	end,
}

local lines = {}
local function check(right: boolean, what: string)
	table.insert(lines, (if right then "ok     " else "WRONG  ") .. what)
end

local function reach(name: string, most: number): boolean
	local ends = os.clock() + most
	while os.clock() < ends do
		if state:GetAttribute("Phase") == name then
			return true
		end
		task.wait(0.05)
	end
	return false
end

lobby:Invoke("bots", true, "market")
check(reach("ready", 25), "asked for, two bots are drawn into a match: round 1 is getting ready")
check(state:GetAttribute("Bot") == true, "clients are told it is a match with bots")
local told = bot:Invoke("state")
check(#told == 2 and told[1].alive and told[2].alive, `there are {#told} bots, each with a body`)
local starts = { told[1].at, told[2].at }
check((starts[1] - starts[2]).Magnitude > 150, `they stand {math.round((starts[1] - starts[2]).Magnitude)} studs apart, at the two ends`)
local bodies = workspace.Bots:GetChildren()
check(#bodies == 2 and bodies[1].HumanoidRootPart.Anchored and bodies[2].HumanoidRootPart.Anchored, "both are held still for the countdown")

-- They buy and say they are done: the fight begins well before the buying time is up.
local from = os.clock()
check(reach("fight", RoundConfig.Ready + 3), "the fight begins")
local waited = os.clock() - from
check(waited < RoundConfig.Ready - 5, `early, both having said they are done buying ({math.round(waited)} s of {RoundConfig.Ready})`)
told = bot:Invoke("state")
for _, each in told do
	local bought = (each.armor or 0) > 0 or each.utility.flash + each.utility.frag + each.utility.recon > 0
	check(each.credits < ShopConfig.Credits.Start and bought, `{each.name} bought something: {each.credits} credits left, {each.armor} armor`)
end

-- Each leaves its spawn; they find each other.
task.wait(8)
told = bot:Invoke("state")
for index, each in told do
	local moved = if each.at then (each.at - starts[index]).Magnitude else 999
	check(moved > 25, `{each.name} has left its spawn ({if each.at then math.round(moved) .. " studs" else "and is dead"})`)
end
check(reach("over", RoundConfig.Fight + 5) or state:GetAttribute("Phase") == "done", "the round is decided")
told = bot:Invoke("state")
local shots = told[1].did.shots + told[2].did.shots
check(shots > 0, `{shots} shots were fired`)
local winner = state:GetAttribute("Winner")
check(winner == "A" or winner == "B" or state:GetAttribute("Reason") == "draw", `it went to "{winner}" ({state:GetAttribute("Reason")})`)
if winner ~= "" then
	local won = if winner == "A" then told[1] else told[2]
	check(won.credits >= ShopConfig.Credits.Win, `the winner was paid: {won.credits} credits`)
end

-- Called off.
lobby:Invoke("bots", false)
check(reach("lobby", RoundConfig.After + 20), "called off, no match is left")
task.wait(1)
check(#workspace.Bots:GetChildren() == 0 and #bot:Invoke("state") == 0, "the bots are gone")
local player = Players:GetPlayers()[1]
if player then
	check(player.Character ~= nil and player.Character:IsDescendantOf(workspace), "the player kept their body, in the lobby, all the while")
end

return table.concat(lines, "\n")
