--!strict
-- The duel. Server only: it decides who fights, where, when a round starts and who won it.
--
-- With too few players to fight, everyone practises: they stand at the practice spawn among the target
-- dummies, come back a moment after dying, and what they break stands up again by itself (DevConfig).
-- With enough, the first in line are drawn into two sides and play a match: rounds until one side has won
-- RoundConfig.WinRounds of them. A round:
--   ready   the arena is closed, the town is whole again, both sides stand at their spawns with full health
--           and what they carry (Shop/Shop), and cannot move, shoot or throw. The shop is open. It lasts
--           RoundConfig.Ready, or until both have said they are done buying, and always ends on a
--           countdown of RoundConfig.Go
--   fight   until one side is down, or the time is up
--   over    the result shows; then the next round, the sides at the other ends
-- After the last round ("done") the result of the match shows, and the two go to the back of the line.
-- Anyone else waits on the bench with no body, watching the arena from above.
-- Someone with nobody to fight can ask for a bot (the Duel remote: "bot", true): the match is the same, with
-- a bot (Bot/Bot) as side B, and goes on, match after match, until they ask to leave it or another player
-- can be fought. A bot stands where a player would in everything below.
--
-- Clients read all of it from attributes on ReplicatedStorage.DesertFps.Round (Client/RoundClient):
--   Phase "practice" | "ready" | "fight" | "over" | "done", Until (server time the phase ends, 0 if it has no
--   end), Round, ScoreA, ScoreB, Arena (its name), Winner ("A", "B" or "" for nobody) and Reason (a key of
--   RoundConfig.Words.Reasons) of the last round or match, View (where the bench watches from), Bot
--   (whether the match is against a bot).
-- A player's side is their own attribute "Team" ("A" or "B"), nil on the bench and in practice.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("DesertFps")
local Config = require(Shared.Rounds.RoundConfig)
local CombatConfig = require(Shared.Combat.CombatConfig)
local DesertFps = script.Parent.Parent
local Arena = require(script.Parent.Arena)
local Bot = require(DesertFps.Bot.Bot)
local Combat = require(DesertFps.Combat.Combat)
local Dummies = require(DesertFps.Combat.Dummies)
local Shop = require(DesertFps.Shop.Shop)
local Structure = require(DesertFps.Destruction.Structure)
local UtilityService = require(DesertFps.Utility.UtilityService)
local WeaponService = require(DesertFps.Weapons.WeaponService)

local Rounds = {}

-- What practice is like (DevConfig).
export type Practice = { Dummies: { Dummies.Spot }?, RebuildSeconds: number?, TestHooks: boolean? }

type Team = { key: string, players: { Player }, score: number }
type Match = {
	teams: { Team },
	round: number,
	site: Arena.Site?,
	swapped: boolean, -- side A stands at B's end this round
	ends: number, -- when the fight is over if nobody has won it (os.clock)
	called: boolean, -- called off (a test): it ends at once with no winner
	-- For a match against a bot: whether it should still go on.
	wanted: (() -> boolean)?,
}

-- How often the state of a round is looked at.
local TICK = 0.1
-- What two bots that fight each other are called (a test).
local BOTS = "Bot"
-- Seconds a body may take to arrive before a round goes on without it.
local ARRIVE = 15
-- Studs a body stands above the street while it is held there for the countdown.
local HOVER = 0.1

local practice: Practice = {}
local state: Configuration
local phase = "practice"
local line: { Player } = {} -- everyone, in the order they will be drawn for a match
local match: Match? = nil
local roundsPlayed = 0 -- over every match: where the duel has got to in RoundConfig.Arenas
local held: { [Model]: true } = {} -- bodies held still for the countdown
local arriving: { [Player]: true } = {} -- players whose new body is on its way
local wantsBot: { [Player]: boolean } = {} -- players who asked to fight a bot
local botsOnly = false -- a test: bots fight each other

local function set(name: string, seconds: number?)
	phase = name
	state:SetAttribute("Until", if seconds then workspace:GetServerTimeNow() + seconds else 0)
	state:SetAttribute("Phase", name)
end

local function living(player: Player): (Model?, Humanoid?)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if character and humanoid and humanoid.Health > 0 and character:IsDescendantOf(workspace) then
		return character, humanoid
	end
	return nil, nil
end

-- Gives the player a body. With `at`, a new one stands there (a spot on the street) and is held still until
-- release(). Without, they get one at the practice spawn unless they have a living one already. Returns
-- whether they have a body now.
local function stand(player: Player, at: CFrame?): boolean
	-- One body at a time: a second call waits for the first body to arrive.
	while arriving[player] do
		task.wait()
	end
	if player.Parent ~= Players then
		return false
	elseif not at and living(player) then
		return true
	end
	arriving[player] = true
	player.ReplicationFocus = nil
	local loaded = pcall(player.LoadCharacter, player)
	arriving[player] = nil
	local character = player.Character
	if not (loaded and character) then
		return false
	end
	if at then
		local humanoid = character:WaitForChild("Humanoid", ARRIVE)
		local root = character:WaitForChild("HumanoidRootPart", ARRIVE)
		if not (humanoid and humanoid:IsA("Humanoid") and root and root:IsA("BasePart")) then
			return false
		end
		root.Anchored = true
		held[character] = true
		character:PivotTo(at * CFrame.new(0, humanoid.HipHeight + root.Size.Y / 2 + HOVER, 0))
	end
	return true
end

local function release()
	for character in held do
		local root = character:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") then
			root.Anchored = false
		end
	end
	table.clear(held)
end

-- Takes the player's body away: they watch the arena from above until they are drawn.
local function bench(player: Player, site: Arena.Site?)
	local character = player.Character
	if character then
		character:Destroy()
		player.Character = nil
	end
	player.ReplicationFocus = if site then site.focus else nil
end

local function teamOf(player: Player): Team?
	if match then
		for _, team in match.teams do
			if table.find(team.players, player) then
				return team
			end
		end
	end
	return nil
end

local function enough(): boolean
	return #line >= 2 * Config.TeamSize
end

-- How many of a side are alive, and the health and armor they have left between them.
local function strength(team: Team): (number, number, number)
	local alive, health, armor = 0, 0, 0
	for _, player in team.players do
		local character, humanoid = living(player)
		if character and humanoid then
			alive += 1
			health += humanoid.Health
			armor += (character:GetAttribute("Armor") :: number?) or 0
		end
	end
	return alive, health, armor
end

-- Whether the match cannot go on as it is: a side has left, or it was called off.
local function broken(m: Match): boolean
	if m.wanted and not m.wanted() then
		m.called = true
	end
	return m.called or #m.teams[1].players == 0 or #m.teams[2].players == 0
end

-- The first in line who has asked to fight a bot.
local function botAsker(): Player?
	for _, player in line do
		if wantsBot[player] then
			return player
		end
	end
	return nil
end

-- The side that has nobody left in the game, if one has: the other wins the match.
local function gone(m: Match): Team?
	for _, team in m.teams do
		if #team.players == 0 then
			return team
		end
	end
	return nil
end

local function other(m: Match, team: Team): Team
	return if m.teams[1] == team then m.teams[2] else m.teams[1]
end

-- Waits that long, or until `stop` says so. Returns whether it waited the whole time.
local function pause(seconds: number, stop: (() -> boolean)?): boolean
	local ends = os.clock() + seconds
	while os.clock() < ends do
		if stop and stop() then
			return false
		end
		task.wait(TICK)
	end
	return true
end

-- The arena the duel is in after that many rounds.
local function arenaAfter(played: number): string
	local arenas = Config.Arenas
	return arenas[(played // Config.RoundsEach) % #arenas + 1]
end

-- One round. Returns the side that won it (nil for nobody) and why.
local function round(m: Match): (Team?, string)
	WeaponService.setSafe(true)
	Structure.restore()
	UtilityService.clear()
	local site = Arena.close(arenaAfter(roundsPlayed))
	m.site = site
	m.round += 1
	m.swapped = ((m.round - 1) // Config.SwapEvery) % 2 == 1
	roundsPlayed += 1
	state:SetAttribute("View", site.view)
	for _, player in line do
		if not teamOf(player) then
			bench(player, site)
		end
	end

	-- Everyone to their end, at once; the countdown starts when they are all there.
	local coming = 0
	for _, team in m.teams do
		local spots = if (team.key == "A") ~= m.swapped then site.spots.A else site.spots.B
		local theirs = if (team.key == "A") ~= m.swapped then site.spots.B else site.spots.A
		for index, player in team.players do
			if Bot.is(player) then
				-- A bot is told the round: the ground, who it fights, where they start.
				(player :: any):brief({ rect = site.rect, enemy = other(m, team).players[1], enemyHome = theirs[1].Position })
			end
			coming += 1
			task.spawn(function()
				stand(player, spots[(index - 1) % #spots + 1])
				coming -= 1
			end)
		end
	end
	pause(ARRIVE, function()
		return coming == 0
	end)

	state:SetAttribute("Round", m.round)
	state:SetAttribute("Arena", site.title)
	set("ready", Config.Ready)
	Shop.setOpen(true)
	local whole = pause(Config.Ready - Config.Go, function()
		return broken(m) or Shop.ready()
	end)
	if not whole then
		-- Both are done buying: straight to the countdown.
		state:SetAttribute("Until", workspace:GetServerTimeNow() + Config.Go)
	end
	pause(Config.Go, function()
		return broken(m)
	end)
	Shop.setOpen(false)
	release()
	WeaponService.setSafe(false)

	m.ends = os.clock() + Config.Fight
	set("fight", Config.Fight)
	while true do
		local left = gone(m)
		if left then
			return other(m, left), "left"
		elseif broken(m) then
			return nil, "draw" -- called off, or a match against a bot that is no longer wanted
		end
		local a, b = m.teams[1], m.teams[2]
		local aliveA, healthA, armorA = strength(a)
		local aliveB, healthB, armorB = strength(b)
		if aliveA == 0 or aliveB == 0 then
			return if aliveA > 0 then a elseif aliveB > 0 then b else nil, if aliveA + aliveB > 0 then "kill" else "draw"
		end
		if os.clock() >= m.ends then
			if healthA ~= healthB then
				return if healthA > healthB then a else b, "time"
			elseif armorA ~= armorB then
				return if armorA > armorB then a else b, "time"
			end
			return nil, "draw"
		end
		task.wait(TICK)
	end
end

-- A match between two sides, to its end. `wanted`, for a match against a bot: whether it should still go on.
local function play(teams: { Team }, wanted: (() -> boolean)?)
	local m: Match = { teams = teams, round = 0, site = nil, swapped = false, ends = 0, called = false, wanted = wanted }
	match = m
	state:SetAttribute("Bot", wanted ~= nil)
	Structure.setRebuild(nil)
	Dummies.stop()
	for _, team in teams do
		for _, player in team.players do
			player:SetAttribute("Team", team.key)
		end
	end
	state:SetAttribute("ScoreA", 0)
	state:SetAttribute("ScoreB", 0)
	state:SetAttribute("Winner", "")
	state:SetAttribute("Reason", "")
	local duelists = {}
	for _, team in teams do
		table.move(team.players, 1, #team.players, #duelists + 1, duelists)
	end
	Shop.begin(duelists)

	local won: Team? = nil
	while not (won or m.called) do
		local winner, reason = round(m)
		if winner then
			winner.score += 1
			state:SetAttribute("Score" .. winner.key, winner.score)
		end
		-- Everyone is paid for the round, and keeps what they carry if they lived through it.
		local results: { [Player]: Shop.Result } = {}
		for _, team in teams do
			for _, player in team.players do
				results[player] = if not winner then "drawn" elseif team == winner then "won" else "lost"
			end
		end
		Shop.settle(results)
		state:SetAttribute("Winner", if winner then winner.key else "")
		state:SetAttribute("Reason", reason)
		local left = gone(m)
		if left then
			won = other(m, left)
		elseif winner and winner.score >= Config.WinRounds then
			won = winner
		elseif not m.called then
			set("over", Config.After)
			pause(Config.After, function()
				return broken(m)
			end)
			left = gone(m)
			if left then
				won = other(m, left)
				state:SetAttribute("Reason", "left")
			end
		end
	end
	if won then
		state:SetAttribute("Winner", won.key)
		set("done", Config.MatchAfter)
		pause(Config.MatchAfter)
	end

	-- The two leave the arena and go to the back of the line; the town is opened and put right for whoever
	-- is next.
	release()
	WeaponService.setSafe(false)
	for _, team in teams do
		for _, player in team.players do
			player:SetAttribute("Team", nil)
			bench(player, nil)
			local at = table.find(line, player)
			if at then
				table.remove(line, at)
				table.insert(line, player)
			end
		end
	end
	match = nil
	state:SetAttribute("Bot", false)
	Shop.finish()
	Arena.open()
	Structure.restore()
	UtilityService.clear()
end

-- Practice, until there are enough players to fight.
local function train()
	Structure.setRebuild(practice.RebuildSeconds)
	if practice.Dummies then
		Dummies.start(practice.Dummies)
	end
	state:SetAttribute("Round", 0)
	set("practice")
	for _, player in line do
		task.spawn(stand, player)
	end
	while not (enough() or botAsker() or botsOnly) do
		task.wait(TICK)
	end
	Dummies.stop()
end

local function run()
	while true do
		if enough() then
			local teams: { Team } = { { key = "A", players = {}, score = 0 }, { key = "B", players = {}, score = 0 } }
			for index = 1, 2 * Config.TeamSize do
				table.insert(teams[(index - 1) % 2 + 1].players, line[index])
			end
			play(teams)
		elseif botAsker() or botsOnly then
			-- Against a bot: the one who asked is side A. (In a test, a second bot is.)
			local asker = botAsker()
			local a: any = asker or Bot.new(BOTS .. " A")
			local b: any = Bot.new(if asker then nil else BOTS .. " B")
			play({ { key = "A", players = { a }, score = 0 }, { key = "B", players = { b }, score = 0 } }, function(): boolean
				if asker then
					return wantsBot[asker] == true and not enough()
				end
				return botsOnly
			end)
			for _, each in { a, b } do
				if Bot.is(each) then
					each:Destroy()
				end
			end
		else
			train()
		end
	end
end

local function onPlayer(player: Player)
	table.insert(line, player)
	player.CharacterAdded:Connect(function(character)
		local humanoid = character:WaitForChild("Humanoid", ARRIVE)
		if not (humanoid and humanoid:IsA("Humanoid")) then
			return
		end
		humanoid.Died:Once(function()
			-- In practice the dead come back by themselves. In a match the next round stands them up.
			task.wait(CombatConfig.RespawnSeconds)
			if phase == "practice" and player.Character == character then
				stand(player)
			end
		end)
	end)
	if phase == "practice" then
		task.spawn(stand, player)
	else
		bench(player, match and match.site)
	end
end

local function onLeft(player: Player)
	arriving[player] = nil
	wantsBot[player] = nil
	local at = table.find(line, player)
	if at then
		table.remove(line, at)
	end
	local team = teamOf(player)
	if team then
		table.remove(team.players, table.find(team.players, player) :: number)
	end
end

-- A hook for test scripts (DevConfig.TestHooks): ServerStorage.DesertFps.DevRound:Invoke(what, ...)
--   "state"                  what the duel is doing now
--   "hurt", player, amount, by   takes that much off the player, as a shot to the body from `by` (if given) would
--   "clock", seconds         the fight under way ends in that many seconds if nobody wins it first
--   "score", a, b            sets the rounds each side has won
--   "arenas", { names }, each   fights in those arenas from the next round on, `each` rounds in one
--   "restart"                calls the match under way off; a new one starts from nothing, in the first arena
--   "bots", on               bots fight each other, match after match, while nobody else is to be fought
local function testHook()
	local hook = Instance.new("BindableFunction")
	hook.Name = "DevRound"
	hook.OnInvoke = function(what: string, first: any, second: any, third: any): any
		local m = match
		if what == "state" then
			local teams = {}
			if m then
				for _, team in m.teams do
					local names = {}
					for _, player in team.players do
						table.insert(names, player.Name)
					end
					teams[team.key] = { players = names, score = team.score }
				end
			end
			local waiting = {}
			for _, player in line do
				table.insert(waiting, player.Name)
			end
			return {
				phase = phase,
				round = if m then m.round else 0,
				arena = if m and m.site then m.site.key else nil,
				swapped = if m then m.swapped else false,
				left = if m then m.ends - os.clock() else 0,
				teams = teams,
				line = waiting,
			}
		elseif what == "hurt" then
			local character = (first :: Player).Character
			if character then
				return Combat.damage(character, second, { attacker = third, weapon = "rifle", zone = "body", from = character:GetPivot().Position })
			end
		elseif what == "clock" and m and phase == "fight" then
			m.ends = os.clock() + first
			state:SetAttribute("Until", workspace:GetServerTimeNow() + first)
		elseif what == "score" and m then
			m.teams[1].score, m.teams[2].score = first, second
			state:SetAttribute("ScoreA", first)
			state:SetAttribute("ScoreB", second)
		elseif what == "arenas" then
			Config.Arenas = first
			Config.RoundsEach = second or Config.RoundsEach
		elseif what == "restart" and m then
			m.called = true
			roundsPlayed = 0
		elseif what == "bots" then
			botsOnly = first == true
		end
		return nil
	end
	hook.Parent = DesertFps
end

function Rounds.start(how: Practice)
	practice = how
	-- Bodies are given here, not by Roblox: a round decides when and where.
	Players.CharacterAutoLoads = false

	state = Instance.new("Configuration")
	state.Name = "Round"
	for name, value in { Phase = "practice", Until = 0, Round = 0, ScoreA = 0, ScoreB = 0, Arena = "", Winner = "", Reason = "", View = CFrame.identity, Bot = false } :: { [string]: any } do
		state:SetAttribute(name, value)
	end
	state.Parent = Shared

	Players.PlayerAdded:Connect(onPlayer)
	for _, player in Players:GetPlayers() do
		onPlayer(player)
	end
	Players.PlayerRemoving:Connect(onLeft)
	if how.TestHooks then
		testHook()
	end

	-- From a client: Duel ("bot", whether they want to fight one).
	Bot.start()
	local duel = Instance.new("RemoteEvent")
	duel.Name = "Duel"
	duel.OnServerEvent:Connect(function(player: Player, what: unknown, on: unknown)
		if what == "bot" and typeof(on) == "boolean" then
			wantsBot[player] = on
		end
	end)
	duel.Parent = Shared:WaitForChild("Remotes")
	task.spawn(run)
end

return Rounds
