-- Test: the duel (Rounds/Rounds). Run on the SERVER of a playtest with two players (multiplayer_playtest), with
-- DevConfig.TestHooks on: it drives the running game through ServerStorage.DesertFps.DevRound and DevDamage.
-- A match has usually begun by the time a test can be started, so it calls that one off and watches the next
-- from its first moment. It takes about two minutes. Returns one line per check, each starting "ok" or "WRONG":
--   a match starts by itself: the dummies go, the arena closes, both stand at their own ends, held still
--   the countdown ends: both are let go, and the clock runs
--   a wall broken in a round stays broken until the round is over and stands again for the next
--   killing one side gives the round to the other; the next round has the sides at the other ends, whole
--   time up gives the round to whoever has more health; level, to nobody
--   each arena of the plan closes and stands both sides inside it
--   the side that reaches RoundConfig.WinRounds wins the match, and a new match starts from nothing
-- It leaves a match running in the Market Square.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Config = require(ReplicatedStorage.DesertFps.Rounds.RoundConfig)
local PlanData = require(ServerStorage.DesertFps.Plan.PlanData)
local TownBuilder = require(ServerStorage.DesertFps.Town.TownBuilder)
local hook = ServerStorage.DesertFps.DevRound :: BindableFunction
local shop = ServerStorage.DesertFps.DevShop :: BindableFunction
local damage = ServerStorage.DesertFps.DevDamage :: BindableFunction
local state = ReplicatedStorage.DesertFps.Round

local lines = {}
local function check(right: boolean, what: string)
	table.insert(lines, (if right then "ok     " else "WRONG  ") .. what)
end

local function phase(): string
	return state:GetAttribute("Phase")
end

-- Waits until the duel is in that phase (of that round, if given). False if it is not within `most` seconds.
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

-- The players of each side, by the attribute clients read.
local function sides(): (Player?, Player?)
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

if #Players:GetPlayers() < 2 * Config.TeamSize then
	return "WRONG  needs two players: run it in a multiplayer playtest"
end

-- 1. A match starts by itself.
if phase() == "ready" then
	shop:Invoke("ready")
end
check(reach("fight", 60), "with two players a match was started without being asked")
hook:Invoke("restart")
check(reach("ready", 30, 1), "called off, the next match starts: round 1 is at its countdown")
local a, b = sides()
if not (a and b) then
	return table.concat(lines, "\n") .. "\nWRONG  no player is on side A or B"
end
local told = hook:Invoke("state")
check(told.arena == "market" and state:GetAttribute("Arena") == "Market Square", `it is fought in the Market Square ({told.arena})`)
check(#workspace.Dummies:GetChildren() == 0, "the practice dummies are gone")
local walls, curtains = 0, 0
for _, part in workspace.Arena:GetChildren() do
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
hook:Invoke("hurt", b, 1000)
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

-- 6. Every arena of the plan: one round in each.
local tour = { "teahouse", "dyeworks", "cistern", "courtyard" }
hook:Invoke("arenas", tour, 1)
local seen: { [string]: boolean } = {}
for index = 1, #tour do
	local round = 3 + index
	reach("ready", Config.After + 20, round)
	local arena = hook:Invoke("state").arena
	seen[arena] = true
	a, b = sides()
	local ends = { endOf(a :: Player, arena), endOf(b :: Player, arena) }
	check(
		ends[1] ~= nil and ends[2] ~= nil and ends[1] ~= ends[2] and inside(a :: Player, arena) and inside(b :: Player, arena),
		`{arena}: closed by {#workspace.Arena:GetChildren() - 1} walls and curtains, the sides at ends {ends[1]} and {ends[2]}`
	)
	fight(round)
	hook:Invoke("clock", 0.3)
	reach("over", 3, round)
end
local unseen = {}
for _, name in tour do
	if not seen[name] then
		table.insert(unseen, name)
	end
end
check(#unseen == 0, `a round was stood in each of the four other arenas ({#unseen} missed)`)
hook:Invoke("arenas", { "market" }, 2)

-- 7. The match is won at WinRounds, and a new one starts from nothing.
fight(8)
hook:Invoke("score", Config.WinRounds - 1, 1)
hook:Invoke("hurt", b, 1000)
check(reach("done", 2), "the round that takes A to the rounds to win ends the match")
check(state:GetAttribute("Winner") == "A" and state:GetAttribute("ScoreA") == Config.WinRounds, `A wins it {state:GetAttribute("ScoreA")} : {state:GetAttribute("ScoreB")}`)
check(reach("ready", Config.MatchAfter + 20, 1), "a new match comes to the countdown of its round 1")
check(state:GetAttribute("ScoreA") == 0 and state:GetAttribute("ScoreB") == 0, "from 0 : 0")
a, b = sides()
check(a ~= nil and b ~= nil and healthOf(a :: Player) == 100 and healthOf(b :: Player) == 100, "with both sides whole")
check(hook:Invoke("state").arena == "market", "in the Market Square")

return table.concat(lines, "\n")
