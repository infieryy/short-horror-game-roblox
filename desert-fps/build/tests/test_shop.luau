-- Test: the shop (Shop/Shop). Run on the SERVER of a playtest with two players (multiplayer_playtest), with
-- DevConfig.TestHooks on: it drives the running game through ServerStorage.DesertFps.DevShop and DevRound.
-- It starts a match between the two (DevLobby) and watches it from its first moment. It takes about a minute
-- and a half. Returns one line per check, each starting "ok" or "WRONG":
--   a match starts with the starting credits, a pistol and a knife, no armor and no utility
--   what can be paid for is bought and taken off the credits; what cannot, or is had already, is refused
--   nothing is bought once the fight has begun
--   a round pays the winner, the loser (more for each round lost in a row) and a kill; nobody holds more
--     than the most
--   whoever lived keeps what they carry, armor as it is; whoever died is back to the pistol and the knife
--   with both done buying the fight begins after the countdown; otherwise after the whole buying time
--   a new match starts everyone from the starting credits again
-- It leaves a match running in the Market Square.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Config = require(ReplicatedStorage.DesertFps.Shop.ShopConfig)
local RoundConfig = require(ReplicatedStorage.DesertFps.Rounds.RoundConfig)
local shop = ServerStorage.DesertFps.DevShop :: BindableFunction
local round = ServerStorage.DesertFps.DevRound :: BindableFunction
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

-- Calls every match off and starts one between the two players, from nothing.
local function again()
	for _, m in lobby:Invoke("state").matches do
		lobby:Invoke("calloff", m.id)
	end
	local ends = os.clock() + 30
	local everyone = Players:GetPlayers()
	while os.clock() < ends do
		local told = lobby:Invoke("state")
		if #told.matches == 0 and told.players[everyone[1].Name] == "lobby" and told.players[everyone[2].Name] == "lobby" then
			break
		end
		task.wait(0.1)
	end
	lobby:Invoke("duel", { everyone[1] }, { everyone[2] }, "market")
end
local Credits = Config.Credits

local lines = {}
local function check(right: boolean, what: string)
	table.insert(lines, (if right then "ok     " else "WRONG  ") .. what)
end

local function phase(): string
	return state:GetAttribute("Phase")
end

local function reach(name: string, most: number, number: number?): boolean
	local ends = os.clock() + most
	while os.clock() < ends do
		if phase() == name and (number == nil or state:GetAttribute("Round") == number) then
			return true
		end
		task.wait(0.05)
	end
	return false
end

-- Has both sides say they are done buying and waits for the fight of that round.
local function fight(number: number): boolean
	if not reach("ready", RoundConfig.After + 25, number) then
		return false
	end
	shop:Invoke("ready")
	return reach("fight", RoundConfig.Go + 3, number)
end

local function sides(): (Player, Player)
	local a, b
	for _, player in Players:GetPlayers() do
		if player:GetAttribute("Team") == "A" then
			a = player
		elseif player:GetAttribute("Team") == "B" then
			b = player
		end
	end
	return a, b
end

local function account(player: Player): any
	return shop:Invoke("state", player)
end

local function credits(player: Player): number
	return account(player).credits
end

local function armor(player: Player): number
	return (player.Character and player.Character:GetAttribute("Armor")) or -1
end

-- The weapon in the player's hand, as everyone sees it.
local function inHand(player: Player): string
	local tool = player.Character and player.Character:FindFirstChildOfClass("Tool")
	return if tool then tool.Name else ""
end

local function buy(player: Player, kind: string, name: string, slot: string?): boolean
	return shop:Invoke("buy", player, kind, name, slot) == true
end

if #Players:GetPlayers() < 2 then
	return "WRONG  needs two players: run it in a multiplayer playtest"
end

-- A fresh match.
again()
check(reach("ready", 30, 1), "a new match is at round 1, getting ready")
local a, b = sides()

-- 1. What a match starts with.
for _, player in { a, b } do
	local told = account(player)
	check(told.credits == Credits.Start, `{player.Name} starts with {told.credits} credits`)
	check(told.kit.weapons.secondary == "pistol" and told.kit.weapons.melee == "knife" and told.kit.weapons.primary == nil, "with a pistol and a knife, and no rifle")
	check(armor(player) == 0 and (told.kit.utility.recon or 0) == 0, "with no armor and no dart")
	check(inHand(player) == "pistol", "the pistol is in their hand")
end
check(account(a).open == true, "the shop is open while the round is getting ready")

-- 2. Buying.
check(not buy(a, "weapon", "rifle"), "A cannot pay for the rifle: refused")
check(credits(a) == Credits.Start, "and it cost nothing")
check(buy(a, "armor", "light") and credits(a) == Credits.Start - 400 and armor(a) == 25, `A buys light armor: 25 armor, {credits(a)} credits left`)
check(not buy(a, "armor", "light") and credits(a) == Credits.Start - 400, "light armor again is refused: A has as much")
check(buy(a, "utility", "recon") and credits(a) == Credits.Start - 700 and account(a).kit.utility.recon == 1, `A buys a recon dart: {credits(a)} credits left`)
check(not buy(a, "attachment", "laser", "secondary") and credits(a) == Credits.Start - 700, "A cannot pay for a laser: refused")
check(buy(b, "attachment", "reddot", "secondary") and credits(b) == Credits.Start - 200, `B buys a red dot for the pistol: {credits(b)} credits left`)
local told = account(b)
check(told.kit.attachments.secondary.optic == "reddot" and told.kit.owned.secondary.reddot == true, "it is on the pistol, and B's")
check(not buy(b, "attachment", "reddot", "secondary"), "the same red dot again is refused")
check(not buy(b, "attachment", "scope", "secondary"), "a scope does not go on a pistol: refused")
check(not buy(b, "attachment", "foregrip", "primary"), "nothing is bought for a weapon B does not have")
check(not buy(b, "weapon", "cannon") and not buy(b, "armor", "plate") and not buy(b, "hat", "tall"), "what the shop does not have is refused")
check(credits(b) == Credits.Start - 200, "and none of that cost anything")

-- 3. The fight closes the shop.
local asked = os.clock()
shop:Invoke("ready")
check(reach("fight", RoundConfig.Go + 2, 1), "with both done buying the fight begins")
local waited = os.clock() - asked
check(math.abs(waited - RoundConfig.Go) < 1, `after the countdown: {math.round(waited * 10) / 10} s`)
check(account(a).open == false and not buy(b, "armor", "light"), "nothing is bought once it has")

-- 4. A round's pay, and who keeps what.
round:Invoke("hurt", b, 1000, a)
reach("over", 3, 1)
check(credits(a) == Credits.Start - 700 + Credits.Win + Credits.Kill, `A won and killed: {credits(a)} credits`)
check(credits(b) == Credits.Start - 200 + Credits.Loss, `B lost: {credits(b)} credits`)
told = account(b)
check(told.kit.attachments.secondary.optic == nil and next(told.kit.owned.secondary) == nil, "B died: the red dot is gone with the pistol it was on")
told = account(a)
check(told.kit.armor == 25 and told.kit.utility.recon == 1, "A lived: the armor and the dart are kept")

reach("ready", RoundConfig.After + 25, 2)
a, b = sides()
check(armor(a) == 25 and armor(b) == 0, "in round 2 A wears the armor, B none")
check(buy(a, "weapon", "rifle") and credits(a) == 3300 - 2900, `A buys the rifle: {credits(a)} credits left`)
task.wait(0.3)
check(inHand(a) == "rifle" and account(a).kit.weapons.primary == "rifle", "it is in A's hand")
check(not buy(a, "weapon", "rifle"), "a second rifle is refused")
check(buy(a, "attachment", "foregrip", "primary") and account(a).kit.attachments.primary.underbarrel == "foregrip", "A buys a foregrip for it")
check(buy(b, "armor", "heavy") and armor(b) == 50, "B buys heavy armor")
local aBefore, bBefore = credits(a), credits(b)

-- B wins round 2: A loses the rifle.
fight(2)
round:Invoke("hurt", a, 1000, b)
reach("over", 3, 2)
check(credits(b) == bBefore + Credits.Win + Credits.Kill, `B won and killed: {credits(b)} credits`)
check(credits(a) == aBefore + Credits.Loss, `A lost, the first in a row: {credits(a)} credits`)
check(account(a).kit.weapons.primary == nil and account(a).kit.armor == 0, "A died: no rifle, no armor")
check(account(b).kit.armor == 50, "B lived with the armor untouched")

-- B wins round 3 too: A's second loss in a row pays more.
aBefore, bBefore = credits(a), credits(b)
fight(3)
a, b = sides()
check(inHand(a) == "pistol", "in round 3 A is back to the pistol")
round:Invoke("hurt", a, 1000, b)
reach("over", 3, 3)
check(credits(a) == aBefore + Credits.Loss + Credits.LossMore, `A's second loss in a row pays more: {credits(a)} credits`)

-- Round 4 runs out of time with nobody hurt and as much armor on both (more armor would win it): both are
-- paid as for a loss, nobody past the most.
reach("ready", RoundConfig.After + 25, 4)
a, b = sides()
check(buy(a, "armor", "heavy") and armor(a) == 50, "A buys heavy armor, as much as B wears")
aBefore, bBefore = credits(a), credits(b)
fight(4)
round:Invoke("clock", 0.3)
reach("over", 3, 4)
check(state:GetAttribute("Winner") == "", "round 4 is nobody's")
check(credits(a) == math.min(aBefore + Credits.Loss, Credits.Most), `A is paid as for a loss: {credits(a)} credits`)
check(credits(b) == Credits.Most and bBefore + Credits.Loss > Credits.Most, `B would pass the most and holds it: {credits(b)} credits`)
check(account(b).kit.armor == 50, "both lived: B keeps the armor")

-- 5. Nobody says they are done: the whole buying time runs.
reach("ready", RoundConfig.After + 25, 5)
local from = os.clock()
check(reach("fight", RoundConfig.Ready + 3, 5), "with nobody done buying the fight still begins")
waited = os.clock() - from
check(math.abs(waited - RoundConfig.Ready) < 1.5, `after the whole buying time: {math.round(waited)} s`)

-- 6. A new match starts from nothing.
again()
reach("ready", 30, 1)
a, b = sides()
check(credits(a) == Credits.Start and credits(b) == Credits.Start, "a new match starts both at the starting credits")
check(account(b).kit.armor == 0 and account(a).kit.weapons.primary == nil and armor(b) == 0, "and the starting kit")

return table.concat(lines, "\n")
