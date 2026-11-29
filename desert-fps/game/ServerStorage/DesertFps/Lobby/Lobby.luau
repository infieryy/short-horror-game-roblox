--!strict
-- The lobby. Server only: it decides who is where, and who fights whom.
--
-- Everyone who is not in a match is in the lobby (Workspace.Lobby, built by Lobby/LobbyBuilder): they have a
-- body there, every weapon to try on the range's dummies, and can hurt nobody. A match is asked for by
--   a pad      a pair of plates on the ground. A match starts LobbyConfig.PadSeconds after each plate holds
--              as many as the pad's mode has on a side; who stands on which plate is on which side. A bot's
--              pad has one plate
--   the line   LobbyConfig.Modes, by name, from the menu: the first to ask are matched with each other
-- A match is played by Rounds/Rounds in an arena of the town that no match going on overlaps; with none free
-- the sides wait in the lobby. When it is over its players stand in the lobby again.
-- Someone in the lobby can watch a match: they have no body and look down on its arena.
--
-- A client asks with the Duel remote:
--   ("queue", mode)   joins the line for that mode (a mode with a bot starts at once)
--   ("leave")         leaves the line, stops watching, or gives up the match they are in (it is lost)
--   ("watch", what)   watches a match: its id, or "next" / "previous" for the one after or before
--   ("skill", name)   how good the bots they duel are (LobbyConfig.BotSkills)
-- and reads its own attributes: "Queue" (the mode they are in line for, "arena" once matched and waiting for
-- one, nil otherwise), "Starts" (server time their pad's match begins), "Watch" (the id of the match they
-- watch), "BotSkill", "Town" (a test: they practise in the town). After a match each player is sent Summary:
--   { mode, won (true, false, or nil for nobody), scores = { theirs, the others' }, reason, ... } with
-- whatever Lobby.Summarise adds (Profile/Profile: what it did to their record).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("DesertFps")
local Config = require(Shared.Lobby.LobbyConfig)
local CombatConfig = require(Shared.Combat.CombatConfig)
local HudConfig = require(Shared.Client.HudConfig)
local RoundConfig = require(Shared.Rounds.RoundConfig)
local DesertFps = script.Parent.Parent
local Arena = require(DesertFps.Rounds.Arena)
local Bodies = require(DesertFps.Rounds.Bodies)
local Bot = require(DesertFps.Bot.Bot)
local BotConfig = require(DesertFps.Bot.BotConfig)
local Dummies = require(DesertFps.Combat.Dummies)
local Fights = require(DesertFps.Combat.Fights)
local Rounds = require(DesertFps.Rounds.Rounds)
local Structure = require(DesertFps.Destruction.Structure)

local Lobby = {}

-- What practising in the town is like (DevConfig): a test.
export type Dev = { SpawnPath: { string }?, Dummies: { Dummies.Spot }?, RebuildSeconds: number?, TestHooks: boolean? }

-- Called when a match is over, before its players are back in the lobby: what it adds to each player's
-- summary, by player.
Lobby.Summarise = nil :: ((result: Rounds.Result) -> { [Player]: { [string]: any } })?
-- Called for every body that is stood in the lobby, to hang a name over its head.
Lobby.Plate = nil :: ((player: Player, character: Model) -> ())?

type Pad = {
	mode: string,
	plates: { [string]: BasePart }, -- "A" and, unless it is a bot's, "B"
	on: { [string]: { Player } },
	since: number?, -- when it was last found full
	status: TextLabel?,
}
-- Two sides that have been matched and wait for an arena.
type Waiting = { a: { Player }, b: { Player }, mode: string }

local dev: Dev = {}
local folder: Instance
local spawns: { CFrame } = {}
-- What a new body is made on: in the lobby, and in the town (a test).
local lobbySpawn: SpawnLocation? = nil
local townSpawn: SpawnLocation? = nil
local rangeSpots: { Dummies.Spot } = {}
local pads: { Pad } = {}
-- Where each player is: "lobby", "watch", "town" (a test), or the match they are in.
local where: { [Player]: any } = {}
local lines: { [string]: { Player } } = {}
local waiting: { Waiting } = {}
local watched: { [Player]: Rounds.Match } = {}
local askedAt: { [Player]: number } = {}
local random = Random.new()
local remotes: { [string]: RemoteEvent } = {}
local town = false -- a test: everyone practises in the town, and no match starts
local botsOnly = false -- a test: bots fight each other, match after match
local botsArena: string? = nil

local function inLobby(player: Player): boolean
	return where[player] == "lobby"
end

-- Stands a player in the lobby with a new body.
local function toLobby(player: Player)
	if player.Parent ~= Players then
		return
	end
	where[player] = if town then "town" else "lobby"
	watched[player] = nil
	Fights.watch(player, nil)
	player:SetAttribute("Watch", nil)
	player:SetAttribute("Town", if town then true else nil)
	player.RespawnLocation = if town then townSpawn else lobbySpawn
	if town then
		-- A test: alone in the town, where Roblox puts them (the practice spawn), and their own enemy.
		Fights.enter(player, "town", tostring(player.UserId))
		Bodies.stand(player)
		return
	end
	Fights.leave(player)
	local at = if #spawns > 0 then spawns[random:NextInteger(1, #spawns)] else nil
	local character = Bodies.stand(player, at)
	if character and where[player] == "lobby" and Lobby.Plate then
		Lobby.Plate(player, character)
	end
end

-- Takes a player out of every line and off the list of those waiting for an arena.
local function unqueue(player: Player)
	for _, line in lines do
		local at = table.find(line, player)
		if at then
			table.remove(line, at)
		end
	end
	for index = #waiting, 1, -1 do
		local each = waiting[index]
		if table.find(each.a, player) or table.find(each.b, player) then
			table.remove(waiting, index)
			for _, other in each.a do
				other:SetAttribute("Queue", nil)
			end
			for _, other in each.b do
				other:SetAttribute("Queue", nil)
			end
		end
	end
	player:SetAttribute("Queue", nil)
end

local function isWaiting(player: Player): boolean
	for _, each in waiting do
		if table.find(each.a, player) or table.find(each.b, player) then
			return true
		end
	end
	return false
end

-- An arena no match going on overlaps, or nil. While more players are about than this match takes, one
-- that leaves another arena free for them is preferred.
local function pickArena(taking: number): string?
	local busy = {}
	for _, m in Rounds.matches() do
		table.insert(busy, m.arena)
	end
	local function free(key: string, also: string?): boolean
		for _, other in busy do
			if Arena.overlap(key, other) then
				return false
			end
		end
		return not (also and Arena.overlap(key, also))
	end
	local open, roomy = {}, {}
	for _, key in RoundConfig.Arenas do
		if free(key) then
			table.insert(open, key)
			for _, other in RoundConfig.Arenas do
				if other ~= key and free(other, key) then
					table.insert(roomy, key)
					break
				end
			end
		end
	end
	local idle = 0
	for _, player in Players:GetPlayers() do
		if where[player] == "lobby" or where[player] == "watch" then
			idle += 1
		end
	end
	local from = if idle - taking >= 2 and #roomy > 0 then roomy else open
	return if #from > 0 then from[random:NextInteger(1, #from)] else nil
end

-- Sends everyone who watched a match that is over on to another, or back to the lobby.
local function unwatch(m: Rounds.Match)
	for player, theirs in watched do
		if theirs == m then
			local others = Rounds.matches()
			local nextOne = others[1]
			if nextOne and nextOne.site then
				watched[player] = nextOne
				Fights.watch(player, nextOne)
				player:SetAttribute("Watch", nextOne.id)
				Bodies.take(player, nextOne.site.focus)
			else
				task.spawn(toLobby, player)
			end
		end
	end
end

-- Plays a match in a thread of its own, and puts its players back in the lobby after it.
local function play(a: { any }, b: { any }, mode: string, arena: string)
	for _, side in { a, b } do
		for _, player in side do
			if not Bot.is(player) then
				unqueue(player)
				player:SetAttribute("Starts", nil)
			end
		end
	end
	local spec: Rounds.Spec = { a = a, b = b, arena = arena, mode = mode }
	task.spawn(function()
		local result = Rounds.play(spec)
		local m = result.match
		local extra = if Lobby.Summarise then Lobby.Summarise(result) else {}
		unwatch(m)
		for _, who in m.started do
			if Bot.is(who) then
				who:Destroy()
			elseif who.Parent == Players then
				local side = m.sides[who]
				local mine, theirs = result.scores[1], result.scores[2]
				if side == "B" then
					mine, theirs = theirs, mine
				end
				local summary: { [string]: any } = extra[who] or {}
				summary.mode = mode
				summary.won = if result.winner == nil then nil else result.winner == side
				summary.scores = { mine, theirs }
				summary.reason = result.reason
				-- Someone who gave the match up is in the lobby already, and knows how it went.
				if where[who] == m then
					remotes.Summary:FireClient(who, summary)
					task.spawn(toLobby, who)
				end
			end
		end
	end)
	-- Rounds.play has entered everyone in the match before it first waited: `where` names it from now.
	for _, side in { a, b } do
		for _, player in side do
			local m = Rounds.of(player)
			if m and not Bot.is(player) then
				where[player] = m
			end
		end
	end
end

-- Starts a match between two sides of players, or lists them as waiting for an arena.
local function start(a: { Player }, b: { Player }, mode: string)
	local settings = (Config.Modes :: any)[mode]
	local arena = pickArena(#a + #b)
	if not arena then
		for _, side in { a, b } do
			for _, player in side do
				unqueue(player)
			end
		end
		for _, side in { a, b } do
			for _, player in side do
				player:SetAttribute("Queue", "arena")
				player:SetAttribute("Starts", nil)
			end
		end
		table.insert(waiting, { a = a, b = b, mode = mode })
		return
	end
	local second: { any } = b
	if settings.Bot then
		second = {}
		for index = 1, settings.Size do
			local skill = a[1]:GetAttribute("BotSkill") :: string?
			local name = if settings.Size > 1 then `{BotConfig.Name} {index}` else BotConfig.Name
			table.insert(second, Bot.new(name, skill or Config.BotSkill))
		end
	end
	play(a, second, mode, arena)
end

-- Whether a player's body stands on a plate.
local function onPlate(player: Player, plate: BasePart): boolean
	local character = Bodies.living(player)
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not (root and root:IsA("BasePart")) then
		return false
	end
	local at = plate.CFrame:PointToObjectSpace(root.Position)
	return math.abs(at.X) <= plate.Size.X / 2 and math.abs(at.Z) <= plate.Size.Z / 2 and at.Y >= 0 and at.Y <= Config.PadHeight
end

local function lookAtPads()
	local words = Config.Words
	for _, pad in pads do
		local settings = (Config.Modes :: any)[pad.mode]
		local size: number = settings.Size
		local standing, wanted = 0, 0
		for key, plate in pad.plates do
			local list = pad.on[key]
			for index = #list, 1, -1 do
				local player = list[index]
				if not (inLobby(player) and not isWaiting(player) and onPlate(player, plate)) then
					table.remove(list, index)
					player:SetAttribute("Starts", nil)
				end
			end
			for _, player in Players:GetPlayers() do
				if #list < size and inLobby(player) and not isWaiting(player) and not table.find(list, player) and onPlate(player, plate) then
					table.insert(list, player)
				end
			end
			standing += #list
			wanted += size
		end
		local text = if settings.Bot then words.PadBot else words.PadFree
		if standing == wanted then
			local since = pad.since or os.clock()
			pad.since = since
			local left = Config.PadSeconds - (os.clock() - since)
			local starts = workspace:GetServerTimeNow() + left
			for _, list in pad.on do
				for _, player in list do
					if player:GetAttribute("Starts") == nil then
						player:SetAttribute("Starts", starts)
					end
				end
			end
			text = string.format(words.PadStarts, math.max(1, math.ceil(left)))
			if left <= 0 then
				local a, b = table.clone(pad.on.A), if pad.on.B then table.clone(pad.on.B) else {}
				for _, list in pad.on do
					table.clear(list)
				end
				pad.since = nil
				start(a, b, pad.mode)
				text = if isWaiting(a[1]) then words.PadNoArena else text
			end
		else
			if pad.since then
				for _, list in pad.on do
					for _, player in list do
						player:SetAttribute("Starts", nil)
					end
				end
			end
			pad.since = nil
			if standing > 0 then
				text = string.format(words.PadWaiting, standing, wanted)
			end
		end
		if pad.status and pad.status.Text ~= text then
			pad.status.Text = text
		end
	end
end

local function lookAtLines()
	for _, mode in Config.Order do
		local settings = (Config.Modes :: any)[mode]
		local line = lines[mode]
		for index = #line, 1, -1 do
			if not inLobby(line[index]) and where[line[index]] ~= "watch" then
				table.remove(line, index)
			end
		end
		local need = if settings.Bot then settings.Size else settings.Size * 2
		while #line >= need do
			local a, b = {}, {}
			for index = 1, need do
				local player = table.remove(line, 1) :: Player
				table.insert(if settings.Bot or index % 2 == 1 then a else b, player)
			end
			for _, side in { a, b } do
				for _, player in side do
					if where[player] == "watch" then
						-- Matched while watching: back into a body first; the match gives them a new one.
						where[player] = "lobby"
						watched[player] = nil
						Fights.watch(player, nil)
						player:SetAttribute("Watch", nil)
					end
				end
			end
			start(a, b, mode)
		end
	end
	-- Those who wait for an arena, the longest first.
	local first = waiting[1]
	if first then
		local arena = pickArena(#first.a + #first.b)
		if arena then
			table.remove(waiting, 1)
			start(first.a, first.b, first.mode)
		end
	end
end

-- A test: bots fight each other, match after match, for as long as it is asked for.
local function botsLoop()
	while botsOnly do
		local arena = botsArena or pickArena(2)
		if arena then
			local a, b = Bot.new(BotConfig.Name .. " A"), Bot.new(BotConfig.Name .. " B")
			local result = Rounds.play({ a = { a }, b = { b }, arena = arena, mode = "bot" })
			unwatch(result.match)
			a:Destroy()
			b:Destroy()
		else
			task.wait(1)
		end
	end
end

local function watch(player: Player, what: unknown)
	if not (inLobby(player) or where[player] == "watch") then
		return
	end
	local all = Rounds.matches()
	local now = watched[player]
	local at = if now then table.find(all, now) else nil
	local target: Rounds.Match? = nil
	if typeof(what) == "number" then
		for _, m in all do
			if m.id == what then
				target = m
			end
		end
	elseif what == "next" or what == "previous" then
		if #all > 0 then
			local step = if what == "next" then 1 else -1
			target = all[((at or (if step == 1 then 0 else 1)) - 1 + step) % #all + 1]
		end
	end
	if not (target and target.site) or target == now then
		return
	end
	-- In line they stay in line; a pad they stood on lets them go by itself.
	where[player] = "watch"
	watched[player] = target
	player:SetAttribute("Starts", nil)
	Fights.watch(player, target)
	player:SetAttribute("Watch", target.id)
	Bodies.take(player, target.site.focus)
end

local function leave(player: Player)
	local at = where[player]
	if at == "watch" then
		unqueue(player)
		toLobby(player)
	elseif at == "lobby" then
		unqueue(player)
	elseif typeof(at) == "table" then
		-- Given up: the match goes on without them, and is lost if nobody is left on their side.
		Rounds.leave(player)
		toLobby(player)
	end
end

local function queue(player: Player, mode: unknown)
	if typeof(mode) ~= "string" or not lines[mode] or town then
		return
	end
	if not (inLobby(player) or where[player] == "watch") or isWaiting(player) then
		return
	end
	unqueue(player)
	table.insert(lines[mode], player)
	if not (Config.Modes :: any)[mode].Bot then
		player:SetAttribute("Queue", mode)
	end
end

local function setSkill(player: Player, name: unknown)
	if typeof(name) == "string" and table.find(Config.BotSkills, name) then
		player:SetAttribute("BotSkill", name)
	end
end

local function onAsk(player: Player, what: unknown, value: unknown)
	local now = os.clock()
	if now - (askedAt[player] or 0) < Config.AskInterval then
		return
	end
	askedAt[player] = now
	if what == "queue" then
		queue(player, value)
	elseif what == "leave" then
		leave(player)
	elseif what == "watch" then
		watch(player, value)
	elseif what == "skill" then
		setSkill(player, value)
	end
end

local function onPlayer(player: Player)
	player:SetAttribute("BotSkill", Config.BotSkill)
	player.CharacterAdded:Connect(function(character)
		local humanoid = character:WaitForChild("Humanoid", 15)
		if not (humanoid and humanoid:IsA("Humanoid")) then
			return
		end
		humanoid.Died:Once(function()
			-- In the lobby the dead come back by themselves. In a match the next round stands them up.
			task.wait(CombatConfig.RespawnSeconds)
			local at = where[player]
			if player.Character == character and (at == "lobby" or at == "town") then
				toLobby(player)
			end
		end)
	end)
	task.spawn(toLobby, player)
end

local function onLeft(player: Player)
	unqueue(player)
	for _, pad in pads do
		for _, list in pad.on do
			local at = table.find(list, player)
			if at then
				table.remove(list, at)
			end
		end
	end
	where[player] = nil
	watched[player] = nil
	askedAt[player] = nil
end

-- A test: everyone practises in the town, as the game was before it had a lobby: a body at the practice
-- spawn, the town's dummies, and what is broken stands up again by itself. No match starts meanwhile.
local function setTown(on: boolean)
	if town == on then
		return
	end
	town = on
	Structure.setRebuild(if on then dev.RebuildSeconds else nil)
	-- The town's dummies in place of the range's: a test finds the ones it shoots at by looking.
	Dummies.start(if on and dev.Dummies then dev.Dummies else rangeSpots)
	for _, player in Players:GetPlayers() do
		local at = where[player]
		if at == "lobby" or at == "town" then
			unqueue(player)
			task.spawn(toLobby, player)
		end
	end
end

-- Reads the place the builder made: where bodies stand, the pads, the range.
local function readPlace()
	local place = workspace:FindFirstChild(Config.Place.Folder)
	assert(place, `Workspace.{Config.Place.Folder} is not built (run build/13_build_lobby.luau)`)
	folder = place
	local spawn = place:FindFirstChild("Spawn")
	lobbySpawn = if spawn and spawn:IsA("SpawnLocation") then spawn else nil
	local node: Instance? = workspace
	for _, name in dev.SpawnPath or {} do
		node = node and node:FindFirstChild(name)
	end
	townSpawn = if node and node:IsA("SpawnLocation") then node else nil
	for _, spot in (place:FindFirstChild("Spawns") :: Instance):GetChildren() do
		if spot:IsA("BasePart") then
			table.insert(spawns, spot.CFrame)
		end
	end
	for _, spot in (place:FindFirstChild("Range") :: Instance):GetChildren() do
		if spot:IsA("BasePart") then
			table.insert(rangeSpots, {
				At = spot.CFrame,
				Armor = (spot:GetAttribute("Armor") :: string?) or "none",
				Pace = spot:GetAttribute("Pace") :: number?,
			})
		end
	end
	for _, model in (place:FindFirstChild("Pads") :: Instance):GetChildren() do
		local mode = model:GetAttribute("Mode") :: string?
		if not (mode and (Config.Modes :: any)[mode]) then
			continue
		end
		local pad: Pad = { mode = mode, plates = {}, on = {}, since = nil, status = nil }
		for _, key in { "A", "B" } do
			local plate = model:FindFirstChild(key)
			if plate and plate:IsA("BasePart") then
				pad.plates[key] = plate
				pad.on[key] = {}
			end
		end
		local status = model:FindFirstChild("Status", true)
		pad.status = if status and status:IsA("TextLabel") then status else nil
		if pad.plates.A then
			table.insert(pads, pad)
		end
	end
end

-- A name over a head: the name, and under it whatever attributes say of the player (Profile/Profile sets
-- "Level", "Rank" and "Streak").
local function plate(player: Player, character: Model)
	local head = character:WaitForChild("Head", 5)
	if not (head and head:IsA("BasePart")) then
		return
	end
	local how = Config.Plate
	local gui = Instance.new("BillboardGui")
	gui.Name = "Plate"
	gui.Size = UDim2.fromOffset(how.Width, how.Height)
	gui.StudsOffsetWorldSpace = Vector3.new(0, how.Above, 0)
	gui.MaxDistance = how.Distance
	gui.LightInfluence = 0
	gui.PlayerToHideFrom = player
	local function line(name: string, order: number, size: number, colour: Color3): TextLabel
		local label = Instance.new("TextLabel")
		label.Name = name
		label.BackgroundTransparency = 1
		label.Size = UDim2.new(1, 0, 0, size + 6)
		label.Position = UDim2.fromOffset(0, order)
		label.Font = HudConfig.Font
		label.TextSize = size
		label.TextColor3 = colour
		label.TextStrokeColor3 = HudConfig.Shade
		label.TextStrokeTransparency = 0.2
		label.Parent = gui
		return label
	end
	local name = line("Name", 0, 22, HudConfig.Ink)
	name.Text = player.DisplayName
	local under = line("Under", 28, 16, HudConfig.Accent)
	local function write()
		local level, rank, streak = player:GetAttribute("Level"), player:GetAttribute("Rank"), player:GetAttribute("Streak")
		local parts = {}
		if level then
			table.insert(parts, `LV {level}`)
		end
		if rank then
			table.insert(parts, string.upper(tostring(rank)))
		end
		if typeof(streak) == "number" and streak >= 2 then
			table.insert(parts, `{streak} IN A ROW`)
		end
		under.Text = table.concat(parts, "   ")
	end
	write()
	local changed = player.AttributeChanged:Connect(write)
	gui.Destroying:Once(function()
		changed:Disconnect()
	end)
	gui.Adornee = head
	gui.Parent = head
end

-- A hook for test scripts (DevConfig.TestHooks): ServerStorage.DesertFps.DevLobby:Invoke(what, ...)
--   "state"                       where every player is, the lines, who waits for an arena, the matches going on
--   "duel", { a }, { b }, arena, mode   starts a match between those players now (arena and mode can be left out);
--                                 a number for b is that many bots
--   "calloff", id                 calls that match off
--   "bots", on, arena             bots fight each other, match after match (in that arena, if one is given)
--   "botduel", arena, skill, name   one match between two bots of that skill, in that arena (all can be left out)
--   "town", on                    everyone practises in the town, as before there was a lobby
--   "queue", player, mode  /  "leave", player  /  "watch", player, what  /  "skill", player, name
--                                 as the Duel remote
--   "arenas", { names }           the arenas matches are played in from now on
--   "place", player, cframe       moves a player's body there (to step on a pad)
--   "pads"                        each pad: its mode, where its plates are, who stands on them
local function testHook()
	local hook = Instance.new("BindableFunction")
	hook.Name = "DevLobby"
	hook.OnInvoke = function(what: string, first: any, second: any, third: any, fourth: any): any
		if what == "state" then
			local players, inLine, held, going = {}, {}, {}, {}
			for _, player in Players:GetPlayers() do
				local at = where[player]
				players[player.Name] = if typeof(at) == "table" then at.id else at
			end
			for mode, line in lines do
				inLine[mode] = #line
			end
			for _, each in waiting do
				table.insert(held, each.mode)
			end
			for _, m in Rounds.matches() do
				table.insert(going, { id = m.id, arena = m.arena, mode = m.mode, phase = m.phase, state = m.state })
			end
			return { players = players, lines = inLine, waiting = held, matches = going, town = town }
		elseif what == "duel" then
			local mode = fourth or "duel"
			local b: { any } = if typeof(second) == "number" then {} else second
			if typeof(second) == "number" then
				for index = 1, second do
					table.insert(b, Bot.new(`{BotConfig.Name} {index}`, (first[1] :: Player):GetAttribute("BotSkill") :: string?))
				end
			end
			local arena = third or pickArena(#first + #b)
			if arena then
				play(first, b, mode, arena)
			end
			return arena
		elseif what == "calloff" then
			for _, m in Rounds.matches() do
				if m.id == first then
					Rounds.call(m)
				end
			end
		elseif what == "bots" then
			local was = botsOnly
			botsOnly = first == true
			botsArena = second
			if botsOnly and not was then
				task.spawn(botsLoop)
			elseif was and not botsOnly then
				for _, m in Rounds.matches() do
					if Bot.is(m.started[1]) then
						Rounds.call(m)
					end
				end
			end
		elseif what == "botduel" then
			local arena = first or pickArena(2)
			if arena then
				local name = third or BotConfig.Name
				play({ Bot.new(name .. " A", second) }, { Bot.new(name .. " B", second) }, "bot", arena)
			end
			return arena
		elseif what == "town" then
			setTown(first == true)
		elseif what == "queue" then
			queue(first, second)
		elseif what == "leave" then
			leave(first)
		elseif what == "watch" then
			watch(first, second)
		elseif what == "skill" then
			setSkill(first, second)
		elseif what == "arenas" then
			RoundConfig.Arenas = first
		elseif what == "place" then
			local character = (first :: Player).Character
			if character then
				character:PivotTo(second)
			end
		elseif what == "pads" then
			local all = {}
			for _, pad in pads do
				local plates, on = {}, {}
				for key, part in pad.plates do
					plates[key] = part.CFrame
					on[key] = #pad.on[key]
				end
				table.insert(all, { mode = pad.mode, plates = plates, on = on, status = if pad.status then pad.status.Text else nil })
			end
			return all
		end
		return nil
	end
	hook.Parent = DesertFps
end

function Lobby.start(how: Dev)
	dev = how
	readPlace()
	if not Lobby.Plate then
		Lobby.Plate = plate
	end
	for _, mode in Config.Order do
		lines[mode] = {}
	end
	Structure.setRebuild(nil)
	Dummies.start(rangeSpots)

	local folderOfRemotes = Shared:WaitForChild("Remotes")
	for _, name in { "Duel", "Summary" } do
		local remote = Instance.new("RemoteEvent")
		remote.Name = name
		remote.Parent = folderOfRemotes
		remotes[name] = remote
	end
	remotes.Duel.OnServerEvent:Connect(onAsk)

	Rounds.start(how.TestHooks)
	Players.PlayerAdded:Connect(onPlayer)
	for _, player in Players:GetPlayers() do
		onPlayer(player)
	end
	Players.PlayerRemoving:Connect(onLeft)
	if how.TestHooks then
		testHook()
	end
	task.spawn(function()
		while true do
			task.wait(Config.Tick)
			if not town then
				lookAtPads()
				lookAtLines()
			end
		end
	end)
end

return Lobby
