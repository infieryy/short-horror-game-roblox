-- Test: a match (Rounds/Rounds). Run on the SERVER of a playtest with two players (multiplayer_playtest), with
-- DevConfig.TestHooks on: it drives the running game through ServerStorage.DesertFps.DevLobby, DevRound and
-- DevDamage. It takes about two minutes. Returns one line per check, each starting "ok" or "WRONG":
--   asked for, a match starts: the arena closes, both stand at their own ends, held still; the range's
--     dummies stay
--   the countdown ends: both are let go, and the clock runs
--   a wall broken in a round stays broken until the round is over and stands again for the next
--   killing one side gives the round to the other; the next round has the sides at the other ends, whole
--   time up gives the round to whoever has more health; level, to nobody
--   three rounds in a row that nobody wins end the match with no winner
--   each arena of the plan closes and stands both sides inside it
--   the side that reaches RoundConfig.WinRounds wins the match; both are back in the lobby, and their
--     records say who won
--   someone who gives a match up has lost it, and is back in the lobby at once
-- It leaves both players in the lobby.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Config = require(ReplicatedStorage.DesertFps.Rounds.RoundConfig)
local PlanData = require(ServerStorage.DesertFps.Plan.PlanData)
local TownBuilder = require(ServerStorage.DesertFps.Town.TownBuilder)
local hook = ServerStorage.DesertFps.DevRound :: BindableFunction
local lobby = ServerStorage.DesertFps.DevLobby :: BindableFunction
local shop = ServerStorage.DesertFps.DevShop :: BindableFunction
local profile = ServerStorage.DesertFps.DevProfile :: BindableFunction
local damage = ServerStorage.DesertFps.DevDamage :: BindableFunction
-- The match that began last, as clients read it; in none, its phase reads "lobby".
local state = {
	GetAttribute = function(_, name: string): any
		local match = hook:Invoke("state").state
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

local function phase(): string
	return state:GetAttribute("Phase")
end

-- Waits until the match is in that phase (of that round, if given). False if it is not within `most` seconds.
local function reach(name: string, most: number, round: number?): boolean
	local ends = os.clock() + most
	while os.clock() < ends do
		if phase() == name and (round == nil or state:GetAttribute("Round") == round) then
			return true
		end
		task.wait(0.05)
	end
	return false
end

-- Has both sides say they are done buying (or the buying time would run in full) and waits for the fight
-- of that round.
local function fight(round: number): boolean
	if not reach("ready", Config.After + 25, round) then
		return false
	end
	shop:Invoke("ready")
	return reach("fight", Config.Go + 3, round)
end

local function rootOf(player: Player): BasePart?
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function healthOf(player: Player): number
	local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	return if humanoid then humanoid.Health else 0
end

-- Which spawn cells of an arena a player stands on, "a" or "b"; nil if neither.
local function endOf(player: Player, arena: string): string?
	local root = rootOf(player)
	if not root then
		return nil
	end
	local plan = PlanData.towns.town.arenas[arena]
	for _, name in { "a", "b" } do
		for _, cell in plan["spawn_" .. name] do
			local middle = (TownBuilder.cellCorner(cell[1], cell[2]) * CFrame.new(4, 0, 4)).Position
			if (Vector3.new(root.Position.X, middle.Y, root.Position.Z) - middle).Magnitude < 2 then
				return name
			end
		end
	end
	return nil
end

-- Whether a player stands inside an arena's rectangle of cells.
local function inside(player: Player, arena: string): boolean
	local root = rootOf(player)
	local rect = PlanData.towns.town.arenas[arena].rect
	local lo = TownBuilder.cellCorner(rect[1], rect[2]).Position
	local hi = TownBuilder.cellCorner(rect[3] + 1, rect[4] + 1).Position
	return root ~= nil and root.Position.X > lo.X and root.Position.X < hi.X and root.Position.Z > lo.Z and root.Position.Z < hi.Z
end

-- Whether both players are in the lobby with a living body, within `most` seconds.
local function inLobby(most: number): boolean
	local ends = os.clock() + most
	while os.clock() < ends do
		local told = lobby:Invoke("state")
		local all = #told.matches == 0
		for _, player in Players:GetPlayers() do
			all = all and told.players[player.Name] == "lobby" and healthOf(player) > 0
		end
		if all then
			return true
		end
		task.wait(0.1)
	end
	return false
end

local everyone = Players:GetPlayers()
if #everyone < 2 then
	return "WRONG  needs two players: run it in a multiplayer playtest"
end
local a, b = everyone[1], everyone[2]
local function record(player: Player): any
	return profile:Invoke("state", player).record
end

-- 1. Asked for, a match starts.
for _, m in lobby:Invoke("state").matches do
	lobby:Invoke("calloff", m.id)
end
check(inLobby(30), "both players are in the lobby, with bodies")
local dummies = #workspace.Dummies:GetChildren()
local before = { a = record(a), b = record(b) }
lobby:Invoke("duel", { a }, { b }, "market")
check(reach("ready", 30, 1), "asked for, a match starts: round 1 is at its countdown")
check(a:GetAttribute("Team") == "A" and b:GetAttribute("Team") == "B" and a:GetAttribute("Match") == hook:Invoke("state").id, "each carries their side and the match")
local told = hook:Invoke("state")
check(told.arena == "market" and state:GetAttribute("Arena") == "Market Square", `it is fought in the Market Square ({told.arena})`)
check(#workspace.Dummies:GetChildren() == dummies and dummies > 0, `the range's {dummies} dummies stay`)
local walls, curtains = 0, 0
for _, part in workspace.Arena.market:GetChildren() do
	if part.Name == "Wall" then
		walls += 1
		check(part.CanCollide and not part.CanQuery and part.Transparency == 1 and math.max(part.Size.X, part.Size.Z) >= 319,
			`an unseen wall {math.max(part.Size.X, part.Size.Z)} studs long closes a side: bodies stop, shots pass`)
	elseif part.Name == "Curtain" then
		curtains += 1
	end
end
check(walls == 2 and curtains > 4, `the square is closed north and south: {walls} walls, {curtains} curtains over the streets`)
check(endOf(a, "market") == "a" and endOf(b, "market") == "b", "side A stands on A's cells, side B on B's")
check((rootOf(a) :: BasePart).Anchored and (rootOf(b) :: BasePart).Anchored, "both are held still for the countdown")
check(healthOf(a) == 100 and healthOf(b) == 100, "both have full health")
check(state:GetAttribute("ScoreA") == 0 and state:GetAttribute("ScoreB") == 0, "the score is 0 : 0")

-- 2. The countdown ends.
shop:Invoke("ready")
check(reach("fight", Config.Go + 3, 1), "both done buying, the countdown ends and the fight begins")
check(not (rootOf(a) :: BasePart).Anchored and not (rootOf(b) :: BasePart).Anchored, "both are let go")
local clock = state:GetAttribute("Until") - workspace:GetServerTimeNow()
check(clock > Config.Fight - 2 and clock <= Config.Fight, `the clock has {math.round(clock)} s on it`)

-- 3. A wall broken in the round, and one only damaged.
local kiosk = workspace.Buildings.MarketKiosk.Structure
local broken, cracked
for _, piece in kiosk:GetChildren() do
	if string.sub(piece.Name, 1, 4) == "wall" and (piece:GetAttribute("Health") or 0) > 0 then
		if not broken then
			broken = piece
		elseif not cracked then
			cracked = piece
		end
	end
end
local brokenAt, crackedAt, full = broken.WorldPivot.Position, cracked.WorldPivot.Position, cracked:GetAttribute("Health")
damage:Invoke(broken:FindFirstChildWhichIsA("BasePart", true), 1e6)
damage:Invoke(cracked:FindFirstChildWhichIsA("BasePart", true), full * 0.8)
local function pieceAt(at: Vector3): Instance?
	for _, piece in kiosk:GetChildren() do
		if piece:IsA("Model") and (piece.WorldPivot.Position - at).Magnitude < 0.05 and (piece:GetAttribute("Health") or 0) > 0 then
			return piece
		end
	end
	return nil
end
task.wait(1)
check(pieceAt(brokenAt) == nil, "a wall shot to nothing is down")
check((pieceAt(crackedAt) :: Instance):GetAttribute("Health") < full, "a wall shot at is damaged")

-- 4. Killing B gives the round to A.
check(hook:Invoke("hurt", b, 1000, a) > 0, "A's shot takes B's health")
check(reach("over", 2, 1), "with B dead the round is over")
check(state:GetAttribute("Winner") == "A" and state:GetAttribute("Reason") == "kill", "the round is A's, by a kill")
check(state:GetAttribute("ScoreA") == 1 and state:GetAttribute("ScoreB") == 0, "the score is 1 : 0")
check(pieceAt(brokenAt) == nil, "the broken wall is still down while the result shows")

check(reach("ready", Config.After + 20, 2), "round 2 comes to its countdown")
check(endOf(a, "market") == "b" and endOf(b, "market") == "a", "the sides have changed ends")
check(healthOf(a) == 100 and healthOf(b) == 100, "both are alive and whole")
local mended = pieceAt(crackedAt)
check(pieceAt(brokenAt) ~= nil, "the broken wall stands again")
check(mended ~= nil and mended:GetAttribute("Health") == full and mended:GetAttribute("Cracks") == nil, "the damaged wall is whole again")

-- 5. Time up: more health wins; level, nobody.
fight(2)
hook:Invoke("hurt", a, 80) -- A is left with less health than B
hook:Invoke("clock", 0.5)
check(reach("over", 3, 2), "when the time is up the round is over")
check(state:GetAttribute("Winner") == "B" and state:GetAttribute("Reason") == "time", `B has more health left and takes it ({state:GetAttribute("Winner")}, {state:GetAttribute("Reason")})`)
check(state:GetAttribute("ScoreA") == 1 and state:GetAttribute("ScoreB") == 1, "the score is 1 : 1")

fight(3)
hook:Invoke("clock", 0.5)
check(reach("over", 3, 3), "round 3 runs out of time with nobody hurt")
check(state:GetAttribute("Winner") == "" and state:GetAttribute("Reason") == "draw", "it is nobody's")
check(state:GetAttribute("ScoreA") == 1 and state:GetAttribute("ScoreB") == 1, "the score is still 1 : 1")

-- 6. Three rounds in a row that nobody wins end the match.
for round = 4, 1 + Config.Draws do
	fight(round)
	hook:Invoke("clock", 0.3)
	reach("over", 3, round)
end
fight(2 + Config.Draws)
hook:Invoke("clock", 0.3)
check(reach("done", 4), `after {Config.Draws} rounds in a row that nobody won the match is over`)
check(state:GetAttribute("Winner") == "" and state:GetAttribute("Reason") == "draw", "with no winner")
check(inLobby(Config.MatchAfter + 15), "and both are back in the lobby")
check(record(a).draws == before.a.draws + 1 and record(a).rating == before.a.rating, "it is a draw in the record, and between equals the rating stays")

-- 7. Every other arena of the plan: a match is stood in each, and called off.
local kept = record(a)
for _, arena in { "teahouse", "dyeworks", "cistern", "courtyard" } do
	lobby:Invoke("duel", { a }, { b }, arena)
	reach("ready", 30, 1)
	local ends = { endOf(a, arena), endOf(b, arena) }
	check(
		ends[1] ~= nil and ends[2] ~= nil and ends[1] ~= ends[2] and inside(a, arena) and inside(b, arena),
		`{arena}: closed by {#workspace.Arena[arena]:GetChildren() - 1} walls and curtains, the sides at ends {ends[1]} and {ends[2]}`
	)
	hook:Invoke("restart")
	inLobby(20)
end
local after = record(a)
check(after.draws == kept.draws and after.xp == kept.xp and after.rating == kept.rating and after.losses == kept.losses, "a match that is called off changes no record")

-- 8. The match is won at WinRounds: both are back in the lobby, and their records say who won.
before = { a = record(a), b = record(b) }
lobby:Invoke("duel", { a }, { b }, "market")
fight(1)
hook:Invoke("score", Config.WinRounds - 1, 1)
hook:Invoke("hurt", b, 1000, a)
check(reach("done", 2), "the round that takes A to the rounds to win ends the match")
check(state:GetAttribute("Winner") == "A" and state:GetAttribute("ScoreA") == Config.WinRounds, `A wins it {state:GetAttribute("ScoreA")} : {state:GetAttribute("ScoreB")}`)
check(inLobby(Config.MatchAfter + 15), "both are back in the lobby, with bodies")
check(a:GetAttribute("Team") == nil and a:GetAttribute("Match") == nil and #workspace.Arena:GetChildren() == 0, "on no side, and the arena is open")
local nowA, nowB = record(a), record(b)
check(nowA.wins == before.a.wins + 1 and nowB.losses == before.b.losses + 1, "the record: a win for A, a loss for B")
check(nowA.rating > before.a.rating and nowB.rating < before.b.rating, `the rating: A {before.a.rating} to {nowA.rating}, B {before.b.rating} to {nowB.rating}`)
check(nowA.streak == before.a.streak + 1 and nowB.streak == 0, `A has won {nowA.streak} in a row, B none`)
check(nowA.kills == before.a.kills + 1 and nowB.deaths == before.b.deaths + 1 and nowA.xp > before.a.xp, "the kill, the death and the experience are counted")
check(a:GetAttribute("Streak") == nowA.streak and a:GetAttribute("Rating") == nowA.rating, "and everyone can read it of A")

-- 9. Giving a match up loses it.
before = { a = record(a), b = record(b) }
lobby:Invoke("duel", { a }, { b }, "market")
fight(1)
lobby:Invoke("leave", b)
task.wait(0.5)
check(lobby:Invoke("state").players[b.Name] == "lobby", "B gives the match up and is in the lobby at once")
check(reach("done", 3), "the match is over")
check(state:GetAttribute("Winner") == "A" and state:GetAttribute("Reason") == "left", "it is A's: the opponent left")
check(inLobby(Config.MatchAfter + 15), "A is back in the lobby too")
check(record(b).losses == before.b.losses + 1 and record(a).wins == before.a.wins + 1, "it is a loss for B and a win for A")

return table.concat(lines, "\n")
