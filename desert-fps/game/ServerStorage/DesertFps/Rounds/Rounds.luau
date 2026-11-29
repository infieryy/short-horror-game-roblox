--!strict
-- A match. Server only: it decides when a round starts and who won it.
--
-- The lobby (Lobby/Lobby) decides who fights whom and where, and calls Rounds.play with the two sides and
-- an arena of the town. Several matches go on at once, each in an arena of its own; nothing here is shared
-- between them. A match is rounds until one side has won RoundConfig.WinRounds of them. A round:
--   ready   the arena is closed, that part of the town is whole again, both sides stand at their spawns with
--           full health and what they carry (Shop/Shop), and cannot move, shoot or throw. The shop is open.
--           It lasts RoundConfig.Ready, or until all have said they are done buying, and always ends on a
--           countdown of RoundConfig.Go
--   fight   until one side is down, or the time is up
--   over    the result shows; then the next round, the sides at the other ends
-- After the last round ("done") the result of the match shows, and Rounds.play returns it.
-- A side can be a bot (Bot/Bot): it stands where a player would in everything below.
--
-- Clients read a match from attributes on ReplicatedStorage.DesertFps.Matches.<id> (Client/RoundClient):
--   Phase "starting" (before its first round) | "ready" | "fight" | "over" | "done", Until (server time the phase ends, 0 if it has no end), Round,
--   ScoreA, ScoreB, Arena (its name), Winner ("A", "B" or "" for nobody) and Reason (a key of
--   RoundConfig.Words.Reasons) of the last round or of the match, View (where it is watched from), Bot
--   (whether a side is a bot), Mode (a key of LobbyConfig.Modes), NameA and NameB (who is on each side).
-- A duelist carries the attributes "Match" (the id) and "Team" ("A" or "B") for as long as they are in one.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("DesertFps")
local Config = require(Shared.Rounds.RoundConfig)
local DesertFps = script.Parent.Parent
local Arena = require(script.Parent.Arena)
local Bodies = require(script.Parent.Bodies)
local Bot = require(DesertFps.Bot.Bot)
local Combat = require(DesertFps.Combat.Combat)
local Fights = require(DesertFps.Combat.Fights)
local Shop = require(DesertFps.Shop.Shop)
local Structure = require(DesertFps.Destruction.Structure)
local UtilityService = require(DesertFps.Utility.UtilityService)
local WeaponService = require(DesertFps.Weapons.WeaponService)

local Rounds = {}

-- Called when someone goes from a match that is not over (they left the game, or gave it up), while they
-- are still listed in it.
Rounds.Left = {} :: { (who: any, m: any) -> () }

export type Team = { key: string, players: { any }, score: number }
export type Match = {
	id: number,
	mode: string,
	arena: string,
	teams: { Team },
	-- Everyone who started it, on either side, whether or not they are still in it; the side of each; and
	-- those who went before it was over.
	started: { any },
	sides: { [any]: string },
	quit: { [any]: true },
	state: Configuration,
	phase: string,
	round: number,
	site: Arena.Site?,
	swapped: boolean, -- side A stands at B's end this round
	ends: number, -- when the fight is over if nobody has won it (os.clock)
	called: boolean, -- called off: it ends at once with no winner
	draws: number, -- rounds in a row that nobody won
	held: { [Model]: true }, -- bodies held still for the countdown
	-- What each of them did in it.
	kills: { [any]: number },
	deaths: { [any]: number },
	wonRounds: { [any]: number },
}
-- What Rounds.play is told: the two sides, where, and what kind of match it is (a key of LobbyConfig.Modes).
export type Spec = { a: { any }, b: { any }, arena: string, mode: string }
-- How a match ended. `winner` is "A", "B" or nil; `reason` is "rounds" (played out), "left" (the other
-- side went), "draw" (too many rounds nobody won) or "called" (called off).
export type Result = {
	match: Match,
	winner: string?,
	reason: string,
	scores: { number },
	rounds: number,
}

-- How often the state of a round is looked at.
local TICK = 0.1
-- Seconds the bodies may take to arrive before a round goes on without them.
local ARRIVE = 15

local folder: Folder
local matches: { Match } = {}
local byPlayer: { [any]: Match } = {}
local nextId = 0

local function set(m: Match, name: string, seconds: number?)
	m.phase = name
	m.state:SetAttribute("Until", if seconds then workspace:GetServerTimeNow() + seconds else 0)
	m.state:SetAttribute("Phase", name)
end

local function teamOf(m: Match, who: any): Team?
	for _, team in m.teams do
		if table.find(team.players, who) then
			return team
		end
	end
	return nil
end

local function other(m: Match, team: Team): Team
	return if m.teams[1] == team then m.teams[2] else m.teams[1]
end

local function duelists(m: Match): { any }
	local all = {}
	for _, team in m.teams do
		table.move(team.players, 1, #team.players, #all + 1, all)
	end
	return all
end

-- How many of a side are alive, and the health and armor they have left between them.
local function strength(team: Team): (number, number, number)
	local alive, health, armor = 0, 0, 0
	for _, player in team.players do
		local character, humanoid = Bodies.living(player)
		if character and humanoid then
			alive += 1
			health += humanoid.Health
			armor += (character:GetAttribute("Armor") :: number?) or 0
		end
	end
	return alive, health, armor
end

-- The side that has nobody left in the match, if one has: the other wins it.
local function gone(m: Match): Team?
	for _, team in m.teams do
		if #team.players == 0 then
			return team
		end
	end
	return nil
end

-- Whether the match cannot go on as it is: a side has left, or it was called off.
local function broken(m: Match): boolean
	return m.called or gone(m) ~= nil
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

local function release(m: Match)
	for character in m.held do
		Bodies.release(character)
	end
	table.clear(m.held)
end

local function names(team: Team): string
	local all = {}
	for _, player in team.players do
		table.insert(all, player.DisplayName)
	end
	return table.concat(all, " & ")
end

-- One round. Returns the side that won it (nil for nobody) and why.
local function round(m: Match): (Team?, string)
	local fighting = duelists(m)
	for _, player in fighting do
		WeaponService.setSafe(player, true)
	end
	Structure.restore(Arena.inside(m.arena))
	UtilityService.clear(fighting)
	local site = Arena.close(m.arena)
	m.site = site
	m.round += 1
	m.swapped = ((m.round - 1) // Config.SwapEvery) % 2 == 1
	m.state:SetAttribute("View", site.view)

	-- Everyone to their end, at once; the countdown starts when they are all there.
	local coming = 0
	for _, team in m.teams do
		local spots = if (team.key == "A") ~= m.swapped then site.spots.A else site.spots.B
		local theirs = if (team.key == "A") ~= m.swapped then site.spots.B else site.spots.A
		for index, player in team.players do
			if Bot.is(player) then
				-- A bot is told the round: the ground, who it fights, where they start.
				local enemies = other(m, team).players
				player:brief({ rect = site.rect, enemy = enemies[1], enemies = enemies, enemyHome = theirs[1].Position, state = m.state })
			end
			coming += 1
			task.spawn(function()
				local character = Bodies.stand(player, spots[(index - 1) % #spots + 1], true)
				if character then
					m.held[character] = true
				end
				coming -= 1
			end)
		end
	end
	pause(ARRIVE, function()
		return coming == 0
	end)

	m.state:SetAttribute("Round", m.round)
	set(m, "ready", Config.Ready)
	Shop.setOpen(m, true)
	local whole = pause(Config.Ready - Config.Go, function()
		return broken(m) or Shop.ready(m)
	end)
	if not whole then
		-- All are done buying: straight to the countdown.
		m.state:SetAttribute("Until", workspace:GetServerTimeNow() + Config.Go)
	end
	pause(Config.Go, function()
		return broken(m)
	end)
	Shop.setOpen(m, false)
	release(m)
	for _, player in fighting do
		WeaponService.setSafe(player, false)
	end

	m.ends = os.clock() + Config.Fight
	set(m, "fight", Config.Fight)
	while true do
		local left = gone(m)
		if left then
			return other(m, left), "left"
		elseif m.called then
			return nil, "draw"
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

-- Takes someone out of their match: they have left the game, or given the match up. With nobody left on
-- their side the other side wins it.
function Rounds.leave(who: any)
	local m = byPlayer[who]
	if not m then
		return
	end
	m.quit[who] = true
	for _, heard in Rounds.Left do
		heard(who, m)
	end
	byPlayer[who] = nil
	local team = teamOf(m, who)
	if team then
		table.remove(team.players, table.find(team.players, who) :: number)
	end
	Fights.leave(who)
	Shop.close(who)
	WeaponService.setSafe(who, false)
	who:SetAttribute("Match", nil)
	who:SetAttribute("Team", nil)
end

-- The match someone is in, if they are in one.
function Rounds.of(who: any): Match?
	return byPlayer[who]
end

-- Every match going on now, oldest first.
function Rounds.matches(): { Match }
	return matches
end

-- Calls a match off: it ends at once with no winner.
function Rounds.call(m: Match)
	m.called = true
end

-- Plays a match to its end, and returns how it ended. The arena must be free (Arena.overlap) and nobody on
-- either side in another match. It takes minutes: call it in a thread of its own.
function Rounds.play(spec: Spec): Result
	nextId += 1
	local state = Instance.new("Configuration")
	state.Name = tostring(nextId)
	local teams: { Team } = { { key = "A", players = table.clone(spec.a), score = 0 }, { key = "B", players = table.clone(spec.b), score = 0 } }
	local m: Match = {
		id = nextId,
		mode = spec.mode,
		arena = spec.arena,
		teams = teams,
		started = {},
		sides = {},
		quit = {},
		state = state,
		phase = "starting",
		round = 0,
		site = nil,
		swapped = false,
		ends = 0,
		called = false,
		draws = 0,
		held = {},
		kills = {},
		deaths = {},
		wonRounds = {},
	}
	local withBot = false
	for _, team in teams do
		for _, player in team.players do
			table.insert(m.started, player)
			m.sides[player] = team.key
			byPlayer[player] = m
			Fights.enter(player, m, team.key)
			player:SetAttribute("Match", m.id)
			player:SetAttribute("Team", team.key)
			withBot = withBot or Bot.is(player)
		end
	end
	for name, value in {
		Phase = "starting",
		Until = 0,
		Round = 0,
		ScoreA = 0,
		ScoreB = 0,
		Arena = Arena.title(spec.arena),
		Winner = "",
		Reason = "",
		View = CFrame.identity,
		Bot = withBot,
		Mode = spec.mode,
		NameA = names(teams[1]),
		NameB = names(teams[2]),
	} :: { [string]: any } do
		state:SetAttribute(name, value)
	end
	state.Parent = folder
	table.insert(matches, m)
	Shop.begin(m, m.started)

	local won: Team? = nil
	local reason = "rounds"
	while not (won or m.called) do
		local winner, why = round(m)
		if winner then
			winner.score += 1
			m.draws = 0
			state:SetAttribute("Score" .. winner.key, winner.score)
			for _, player in winner.players do
				m.wonRounds[player] = (m.wonRounds[player] or 0) + 1
			end
		else
			m.draws += 1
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
		state:SetAttribute("Reason", why)
		local left = gone(m)
		if left then
			won, reason = other(m, left), "left"
		elseif winner and winner.score >= Config.WinRounds then
			won = winner
		elseif m.draws >= Config.Draws then
			reason = "draw"
			break
		elseif not m.called then
			set(m, "over", Config.After)
			pause(Config.After, function()
				return broken(m)
			end)
			left = gone(m)
			if left then
				won, reason = other(m, left), "left"
			end
		end
	end
	if m.called then
		reason = "called"
	else
		state:SetAttribute("Winner", if won then won.key else "")
		if reason ~= "rounds" then
			state:SetAttribute("Reason", reason)
		end
		set(m, "done", Config.MatchAfter)
		pause(Config.MatchAfter, function()
			return m.called
		end)
	end

	-- The match is over: its part of the town is opened and put right for whoever is next, and its
	-- duelists are nobody's enemies any more. The lobby takes them from here.
	release(m)
	local last = duelists(m)
	for _, player in last do
		byPlayer[player] = nil
		Fights.leave(player)
		WeaponService.setSafe(player, false)
		player:SetAttribute("Match", nil)
		player:SetAttribute("Team", nil)
	end
	Shop.finish(m)
	if m.site then
		Arena.open(m.site)
	end
	Structure.restore(Arena.inside(m.arena))
	UtilityService.clear(m.started)
	table.remove(matches, table.find(matches, m) :: number)
	state:Destroy()
	return {
		match = m,
		winner = if won then won.key else nil,
		reason = reason,
		scores = { teams[1].score, teams[2].score },
		rounds = m.round,
	}
end

-- A hook for test scripts (DevConfig.TestHooks): ServerStorage.DesertFps.DevRound:Invoke(what, ...). It
-- speaks of the match that began last. (DevLobby, in Lobby/Lobby, starts one.)
--   "state"                  what that match is doing now; `matches` is how many are going on
--   "hurt", who, amount, by  takes that much off a player (or a body), as a shot to the body from `by` (if
--                            given) would; returns what was taken
--   "clock", seconds         the fight under way ends in that many seconds if nobody wins it first
--   "score", a, b            sets the rounds each side has won
--   "restart"                calls the match off
local function testHook()
	local hook = Instance.new("BindableFunction")
	hook.Name = "DevRound"
	hook.OnInvoke = function(what: string, first: any, second: any, third: any): any
		local m = matches[#matches]
		if what == "state" then
			local teams = {}
			if m then
				for _, team in m.teams do
					local all = {}
					for _, player in team.players do
						table.insert(all, player.Name)
					end
					teams[team.key] = { players = all, score = team.score }
				end
			end
			return {
				matches = #matches,
				id = if m then m.id else nil,
				state = if m then m.state else nil,
				phase = if m then m.phase else "lobby",
				round = if m then m.round else 0,
				arena = if m then m.arena else nil,
				swapped = if m then m.swapped else false,
				left = if m then m.ends - os.clock() else 0,
				teams = teams,
			}
		elseif what == "hurt" then
			-- `first` is a player, or a body (a bot's, a dummy's).
			local character = if typeof(first) == "Instance" and first:IsA("Model") then first else (first :: Player).Character
			if character then
				return Combat.damage(character, second, { attacker = third, weapon = "rifle", zone = "body", from = character:GetPivot().Position })
			end
		elseif what == "clock" and m and m.phase == "fight" then
			m.ends = os.clock() + first
			m.state:SetAttribute("Until", workspace:GetServerTimeNow() + first)
		elseif what == "score" and m then
			m.teams[1].score, m.teams[2].score = first, second
			m.state:SetAttribute("ScoreA", first)
			m.state:SetAttribute("ScoreB", second)
		elseif what == "restart" and m then
			m.called = true
		end
		return nil
	end
	hook.Parent = DesertFps
end

function Rounds.start(hooks: boolean?)
	-- Bodies are given by the lobby and by a match, not by Roblox: they decide when and where.
	Players.CharacterAutoLoads = false

	folder = Instance.new("Folder")
	folder.Name = "Matches"
	folder.Parent = Shared

	-- Who killed whom in a match, for what the lobby makes of it afterwards.
	table.insert(Combat.Died, function(victim, hit)
		local dead = Fights.owner(victim)
		local m = dead and byPlayer[dead]
		if not (m and dead) then
			return
		end
		m.deaths[dead] = (m.deaths[dead] or 0) + 1
		local killer = hit.attacker
		if killer and killer ~= dead and byPlayer[killer] == m then
			m.kills[killer] = (m.kills[killer] or 0) + 1
		end
	end)
	Players.PlayerRemoving:Connect(Rounds.leave)
	Bot.start()
	if hooks then
		testHook()
	end
end

return Rounds
