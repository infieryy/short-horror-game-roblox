-- Test: the lobby (Lobby/Lobby). Run on the SERVER of a playtest with two players (multiplayer_playtest), with
-- DevConfig.TestHooks on: it drives the running game through ServerStorage.DesertFps.DevLobby and DevRound.
-- It takes about a minute and a half. Returns one line per check, each starting "ok" or "WRONG":
--   everyone starts in the lobby with a body and a name over it; nobody there can be hurt, a dummy can
--   a pad: one plate filled waits; both filled count down; stepping off stops it; left alone a match starts
--     with each on the side of their plate
--   the line: asking joins it, leaving leaves it, two in it are matched
--   two matches go on at once in arenas that share no ground; a third pair waits for an arena and gets
--     the first that is free; a shot from outside a match takes nothing from someone in it
--   watching: no body, the match's id to read; back in the lobby when asked, or when the match is over
--   a bot's pad starts a match against a bot of the skill asked for; giving it up ends it
--   two on a side: they stand on different cells, cannot hurt each other, and the round is lost only when
--     both are down
-- It leaves both players in the lobby.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Config = require(ReplicatedStorage.DesertFps.Lobby.LobbyConfig)
local PlanData = require(ServerStorage.DesertFps.Plan.PlanData)
local lobby = ServerStorage.DesertFps.DevLobby :: BindableFunction
local round = ServerStorage.DesertFps.DevRound :: BindableFunction
local shop = ServerStorage.DesertFps.DevShop :: BindableFunction

local lines = {}
local function check(right: boolean, what: string)
	table.insert(lines, (if right then "ok     " else "WRONG  ") .. what)
end

local function healthOf(player: Player): number
	local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	return if humanoid then humanoid.Health else 0
end

-- Waits until `done` says so. False if it does not within `most` seconds.
local function wait(most: number, done: () -> boolean): boolean
	local ends = os.clock() + most
	while os.clock() < ends do
		if done() then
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

local function where(player: Player): any
	return lobby:Invoke("state").players[player.Name]
end

-- Calls every match off; true once both players are in the lobby with living bodies and none is left.
local function home(): boolean
	for _, m in lobby:Invoke("state").matches do
		lobby:Invoke("calloff", m.id)
	end
	return wait(30, function()
		local told = lobby:Invoke("state")
		return #told.matches == 0 and told.players[a.Name] == "lobby" and told.players[b.Name] == "lobby" and healthOf(a) > 0 and healthOf(b) > 0
	end)
end

local function pad(mode: string): any
	for _, each in lobby:Invoke("pads") do
		if each.mode == mode then
			return each
		end
	end
	return nil
end

local function onto(player: Player, plate: CFrame)
	lobby:Invoke("place", player, plate * CFrame.new(0, 3.2, 0))
end

local function matchOf(player: Player): any
	local id = player:GetAttribute("Match")
	for _, m in lobby:Invoke("state").matches do
		if m.id == id then
			return m
		end
	end
	return nil
end

local function overlap(one: string, two: string): boolean
	local x, y = PlanData.towns.town.arenas[one].rect, PlanData.towns.town.arenas[two].rect
	return x[1] <= y[3] and y[1] <= x[3] and x[2] <= y[4] and y[2] <= x[4]
end

-- 1. The lobby.
check(home(), "both players are in the lobby, with bodies")
local place = workspace.Lobby
local origin: CFrame = Config.Place.Origin
local function inCamp(player: Player): boolean
	local at = origin:PointToObjectSpace((player.Character :: Model):GetPivot().Position)
	return at.X > 0 and at.X < Config.Place.Columns * 8 and at.Z > 0 and at.Z < Config.Place.Rows * 8
end
check(inCamp(a) and inCamp(b), "inside the camp")
check((a.Character :: Model):FindFirstChild("Plate", true) ~= nil, "with a name over the head")
check(#place.Range:GetChildren() == #workspace.Dummies:GetChildren() and #workspace.Dummies:GetChildren() > 0, `{#workspace.Dummies:GetChildren()} dummies stand on the range`)
check(round:Invoke("hurt", b, 50, a) == 0 and healthOf(b) == 100, "one player's shot takes nothing from another in the lobby")
check(round:Invoke("hurt", workspace.Dummies:GetChildren()[1], 20, a) > 0, "and takes health from a dummy")

-- 2. A pad.
local duel = pad("duel")
onto(a, duel.plates.A)
task.wait(1)
duel = pad("duel")
check(duel.on.A == 1 and duel.on.B == 0 and a:GetAttribute("Starts") == nil, `one plate filled waits: the sign reads "{duel.status}"`)
onto(b, duel.plates.B)
check(wait(2, function()
	return a:GetAttribute("Starts") ~= nil and b:GetAttribute("Starts") ~= nil
end), `both filled, it counts down: "{pad("duel").status}"`)
lobby:Invoke("place", b, duel.plates.B * CFrame.new(0, 3.2, 12))
check(wait(2, function()
	return a:GetAttribute("Starts") == nil
end) and #lobby:Invoke("state").matches == 0, "stepping off stops it")
onto(b, duel.plates.B)
check(wait(Config.PadSeconds + 4, function()
	return a:GetAttribute("Match") ~= nil
end), "left alone, a match starts")
check(a:GetAttribute("Team") == "A" and b:GetAttribute("Team") == "B", "each is on the side of their plate")
check(home(), "called off, both are back in the lobby")

-- 3. The line.
lobby:Invoke("queue", a, "duel")
check(a:GetAttribute("Queue") == "duel" and lobby:Invoke("state").lines.duel == 1, "asking joins the line")
lobby:Invoke("leave", a)
check(a:GetAttribute("Queue") == nil and lobby:Invoke("state").lines.duel == 0, "leaving leaves it")
lobby:Invoke("queue", a, "duel")
lobby:Invoke("queue", b, "duel")
check(wait(3, function()
	return a:GetAttribute("Match") ~= nil and a:GetAttribute("Match") == b:GetAttribute("Match")
end), "two in the line are matched")
check(a:GetAttribute("Queue") == nil, "and are in no line any more")
check(home(), "called off")

-- 4. Two at once, and waiting for an arena.
local first = lobby:Invoke("botduel", "teahouse", "easy", "North")
local second = lobby:Invoke("botduel", "cistern", "easy", "South")
task.wait(1)
local going = lobby:Invoke("state").matches
check(#going == 2 and not overlap(going[1].arena, going[2].arena), `two matches go on at once, in {first} and {second}`)
lobby:Invoke("queue", a, "duel")
lobby:Invoke("queue", b, "duel")
check(wait(3, function()
	return a:GetAttribute("Queue") == "arena" and b:GetAttribute("Queue") == "arena"
end) and #lobby:Invoke("state").waiting == 1, "a third pair is matched and waits: no arena is free")
local botBody = workspace.Bots:GetChildren()[1]
check(botBody ~= nil and round:Invoke("hurt", botBody, 50, a) == 0, "a shot from the lobby takes nothing from someone in a match")
lobby:Invoke("calloff", going[1].id)
check(wait(8, function()
	return a:GetAttribute("Match") ~= nil
end), "when a match ends they get its arena")
local mine = matchOf(a)
check(mine ~= nil and not overlap(mine.arena, going[2].arena), `theirs is in {mine and mine.arena}, which shares no ground with {going[2].arena}`)
check(home(), "called off, all of them")

-- 5. Watching.
lobby:Invoke("botduel", "market", "easy", "Show")
task.wait(1)
local show = lobby:Invoke("state").matches[1]
lobby:Invoke("watch", a, "next")
task.wait(0.5)
check(where(a) == "watch" and a:GetAttribute("Watch") == show.id and a.Character == nil, "watching: no body, and the match's id to read")
check(a.ReplicationFocus ~= nil, "the world is loaded round the arena for them")
lobby:Invoke("leave", a)
check(wait(10, function()
	return where(a) == "lobby" and healthOf(a) > 0
end), "asked, they are back in the lobby with a body")
lobby:Invoke("watch", b, show.id)
task.wait(0.5)
check(where(b) == "watch", "the other watches it by its id")
lobby:Invoke("calloff", show.id)
check(wait(15, function()
	return where(b) == "lobby" and healthOf(b) > 0
end), "when the match is over they are back in the lobby by themselves")
check(home(), "nothing is left going")

-- 6. A bot's pad.
lobby:Invoke("skill", a, "easy")
check(a:GetAttribute("BotSkill") == "easy", "the skill asked for is kept")
lobby:Invoke("skill", a, "godlike")
check(a:GetAttribute("BotSkill") == "easy", "one that does not exist is not")
onto(a, pad("bot").plates.A)
check(wait(Config.PadSeconds + 4, function()
	return a:GetAttribute("Match") ~= nil
end), "a bot's pad starts a match")
local against = matchOf(a)
check(against ~= nil and against.mode == "bot" and against.state:GetAttribute("Bot") == true and where(b) == "lobby", "against a bot, and the other player stays in the lobby")
lobby:Invoke("leave", a)
check(wait(Config.PadSeconds + 20, function()
	return where(a) == "lobby" and #lobby:Invoke("state").matches == 0 and #workspace.Bots:GetChildren() == 0
end), "given up, it ends and the bot is gone")

-- 7. Two on a side.
check(home(), "both in the lobby")
lobby:Invoke("duel", { a, b }, 2, "teahouse", "pairs")
check(wait(30, function()
	local told = round:Invoke("state")
	return told.phase == "ready" and healthOf(a) > 0 and healthOf(b) > 0
end), "two against two bots: the round is getting ready")
check(a:GetAttribute("Team") == "A" and b:GetAttribute("Team") == "A", "both players are on one side")
local apart = ((a.Character :: Model):GetPivot().Position - (b.Character :: Model):GetPivot().Position).Magnitude
check(apart > 4, `they stand on different cells, {math.round(apart)} studs apart`)
shop:Invoke("ready")
wait(10, function()
	return round:Invoke("state").phase == "fight"
end)
check(round:Invoke("hurt", b, 30, a) == 0 and healthOf(b) == 100, "a shot takes nothing from their own side")
check(round:Invoke("hurt", a, 10, a) > 0, "their own grenade would hurt them")
local enemy = workspace.Bots:GetChildren()[1]
check(enemy ~= nil and round:Invoke("hurt", enemy, 10, a) > 0, "and a shot hurts the other side")
round:Invoke("hurt", a, 1000)
task.wait(1)
check(round:Invoke("state").phase == "fight", "with one of the two down the round goes on")
round:Invoke("hurt", b, 1000)
check(wait(3, function()
	return round:Invoke("state").phase == "over"
end) and round:Invoke("state").state:GetAttribute("Winner") == "B", "with both down it is the other side's")
check(home(), "called off, both are back in the lobby")

return table.concat(lines, "\n")
