--!strict
-- A player's record. Server only: it is read when they join, changed by every match they play, and saved.
--
-- What is kept (ProfileConfig says what each is worth):
--   wins, losses, draws, kills, deaths   in matches against people
--   streak, best     matches against people won in a row now, and the most ever
--   rating           moved by every match against people; where a rank comes from (Profile/Progress)
--   xp               experience, from every match; where a level comes from
--   botWins, botLosses   matches against a bot
-- A record that could not be read is never written: the player has a fresh one for the visit, and is told
-- (`saved` false). A match that was called off changes nothing. Someone who leaves a match against people
-- before it is over has lost it, there and then.
--
-- Everyone can read of a player: the attributes "Level", "Rank", "Rating", "Streak" and "Wins", and the
-- leaderstats Roblox lists. A player is sent their own whole record with the Profile remote. The top
-- players are ReplicatedStorage.DesertFps.Top's attribute "List": JSON, [{ name, rating }], best first.

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("DesertFps")
local Config = require(Shared.Profile.ProfileConfig)
local LobbyConfig = require(Shared.Lobby.LobbyConfig)
local Progress = require(Shared.Profile.Progress)
local DesertFps = script.Parent.Parent
local Bot = require(DesertFps.Bot.Bot)
local Lobby = require(DesertFps.Lobby.Lobby)
local Rounds = require(DesertFps.Rounds.Rounds)

local Profile = {}

type Record = { [string]: number }
type Entry = { record: Record, loaded: boolean, dirty: boolean }

local KEPT = { "wins", "losses", "draws", "kills", "deaths", "streak", "best", "rating", "xp", "botWins", "botLosses" }
local LISTED = { "Wins", "Streak", "Rating" }

local entries: { [Player]: Entry } = {}
-- The rating of someone who went from a match before it was over, for working out what the others won.
local leftWith: { [any]: { [any]: number } } = setmetatable({}, { __mode = "k" }) :: any
local store: DataStore? = nil
local board: OrderedDataStore? = nil
local remote: RemoteEvent
local top: Configuration
local names: { [number]: string } = {}

local function fresh(): Record
	local record: Record = {}
	for _, name in KEPT do
		record[name] = 0
	end
	record.rating = Config.Rating
	return record
end

local function key(player: Player): string
	return "u_" .. player.UserId
end

-- Tries something that reaches a data store a few times. Returns whether it worked, and what it gave.
local function attempt<T>(what: () -> T): (boolean, T?)
	for try = 1, Config.Tries do
		local ok, got = pcall(what)
		if ok then
			return true, got
		elseif try < Config.Tries then
			task.wait(Config.TryGap)
		else
			warn(`Profile: a data store did not answer ({got})`)
		end
	end
	if RunService:IsStudio() then
		-- A Studio that may not reach the stores is not asked again: nothing is saved in this test.
		store, board = nil, nil
	end
	return false, nil
end

-- Shows a player's record to everyone and sends it to them.
local function publish(player: Player)
	local entry = entries[player]
	if not entry then
		return
	end
	local record = entry.record
	local level = Progress.level(record.xp)
	player:SetAttribute("Level", level)
	player:SetAttribute("Rank", Progress.rank(record.rating))
	player:SetAttribute("Rating", record.rating)
	player:SetAttribute("Streak", record.streak)
	player:SetAttribute("Wins", record.wins)
	local stats = player:FindFirstChild("leaderstats")
	if stats then
		for _, name in LISTED do
			local value = stats:FindFirstChild(name)
			if value and value:IsA("IntValue") then
				value.Value = record[string.lower(name)]
			end
		end
	end
	local told: { [string]: any } = table.clone(record)
	told.saved = entry.loaded
	remote:FireClient(player, told)
end

local function save(player: Player)
	local entry = entries[player]
	local records = store
	if not (entry and entry.loaded and entry.dirty and records) then
		return
	end
	entry.dirty = false
	local record = table.clone(entry.record)
	local ok = attempt(function()
		records:SetAsync(key(player), record, { player.UserId })
		return true
	end)
	if not ok then
		entry.dirty = true
		return
	end
	local ratings = board
	if ratings and record.wins + record.losses + record.draws > 0 then
		attempt(function()
			ratings:SetAsync(tostring(player.UserId), math.max(0, math.round(record.rating)))
			return true
		end)
	end
end

local readTop: () -> ()

local function load(player: Player)
	local entry: Entry = { record = fresh(), loaded = false, dirty = false }
	local records = store
	if records then
		local ok, got = attempt(function()
			return records:GetAsync(key(player))
		end)
		if ok then
			entry.loaded = true
			if typeof(got) == "table" then
				for _, name in KEPT do
					local value = (got :: any)[name]
					if typeof(value) == "number" and value == value then
						entry.record[name] = value
					end
				end
			end
		end
	end
	if player.Parent ~= Players then
		return
	end
	entries[player] = entry

	local stats = Instance.new("Folder")
	stats.Name = "leaderstats"
	for _, name in LISTED do
		local value = Instance.new("IntValue")
		value.Name = name
		value.Parent = stats
	end
	stats.Parent = player
	publish(player)
	if top:GetAttribute("List") == "[]" then
		task.spawn(readTop) -- nobody was listed yet: with no store to read, those here are
	end
end

-- A side's rating: the mean of its players'. A bot has none.
local function sideRating(m: any, side: string): number
	local total, count = 0, 0
	for _, who in m.started do
		if m.sides[who] == side and not Bot.is(who) then
			local entry = entries[who]
			local gone = leftWith[m] and leftWith[m][who]
			total += gone or (if entry then entry.record.rating else Config.Rating)
			count += 1
		end
	end
	return if count > 0 then total / count else Config.Rating
end

local function withBot(m: any): boolean
	for _, who in m.started do
		if Bot.is(who) then
			return true
		end
	end
	return false
end

-- Writes one player's part of a match into their record. `score`: 1 won, 0 lost, 0.5 neither. `ended`: the
-- match was played out. `mine` and `theirs` are the ratings of the two sides. Returns what it did, for
-- their summary.
local function count(player: Player, m: any, score: number, ended: boolean, mine: number, theirs: number): { [string]: any }
	local entry = entries[player]
	if not entry then
		return {}
	end
	local record = entry.record
	local bots = withBot(m)
	local worth = if bots then Config.Xp.Bot else 1
	local levelBefore = Progress.level(record.xp)
	local ratingBefore = record.rating

	local xp = (m.wonRounds[player] or 0) * Config.Xp.Round + (m.kills[player] or 0) * Config.Xp.Kill
	if ended then
		xp += if score == 1 then Config.Xp.Win elseif score == 0 then Config.Xp.Loss else Config.Xp.Draw
	end
	xp = math.round(xp * worth)
	record.xp += xp

	if bots then
		if score == 1 then
			record.botWins += 1
		elseif score == 0 then
			record.botLosses += 1
		end
	else
		record.kills += m.kills[player] or 0
		record.deaths += m.deaths[player] or 0
		record.rating += Progress.moved(mine, theirs, score)
		if score == 1 then
			record.wins += 1
			record.streak += 1
			record.best = math.max(record.best, record.streak)
		elseif score == 0 then
			record.losses += 1
			record.streak = 0
		else
			record.draws += 1
		end
	end
	entry.dirty = true
	publish(player)
	return {
		ranked = not bots,
		rating = if bots then nil else { ratingBefore, record.rating },
		xp = xp,
		level = { levelBefore, (Progress.level(record.xp)) },
		streak = record.streak,
	}
end

-- A match is over (Lobby.Summarise): everyone still in it has it written into their record.
local function record(result: Rounds.Result): { [Player]: { [string]: any } }
	local m = result.match
	local told: { [Player]: { [string]: any } } = {}
	if result.reason == "called" then
		return told
	end
	-- Ratings move by what they were when the match ended, whoever is counted first.
	local changes: { [Player]: number } = {}
	for _, who in m.started do
		if not Bot.is(who) and not m.quit[who] and entries[who] then
			changes[who] = if result.winner == nil then 0.5 elseif result.winner == m.sides[who] then 1 else 0
		end
	end
	local sides = { A = sideRating(m, "A"), B = sideRating(m, "B") }
	for who, score in changes do
		local side = m.sides[who]
		told[who] = count(who, m, score, true, sides[side], sides[if side == "A" then "B" else "A"])
	end
	return told
end

-- Someone went from a match that is not over (Rounds.Left): against people, they have lost it.
local function quit(who: any, m: any)
	if Bot.is(who) or not entries[who] then
		return
	end
	local side = m.sides[who]
	local mine, theirs = sideRating(m, side), sideRating(m, if side == "A" then "B" else "A")
	leftWith[m] = leftWith[m] or {}
	leftWith[m][who] = entries[who].record.rating
	if not withBot(m) then
		count(who, m, 0, false, mine, theirs)
	end
end

-- Reads the top players and shows them. With no store to read, the best of those here.
function readTop()
	local rows: { { name: string, rating: number } } = {}
	local ratings = board
	if ratings then
		local ok, pages = attempt(function()
			return ratings:GetSortedAsync(false, Config.Top)
		end)
		if ok and pages then
			for _, each in (pages :: DataStorePages):GetCurrentPage() do
				local id = tonumber(each.key)
				if id then
					if not names[id] then
						local found, name = pcall(Players.GetNameFromUserIdAsync, Players, id)
						names[id] = if found then name else `Player {id}`
					end
					table.insert(rows, { name = names[id], rating = each.value })
				end
			end
		end
	end
	if #rows == 0 then
		for player, entry in entries do
			table.insert(rows, { name = player.DisplayName, rating = entry.record.rating })
		end
		table.sort(rows, function(a, b)
			return a.rating > b.rating
		end)
		while #rows > Config.Top do
			table.remove(rows)
		end
	end
	top:SetAttribute("List", HttpService:JSONEncode(rows))
	-- The board in the lobby (Lobby/LobbyBuilder) reads the same.
	local place = workspace:FindFirstChild(LobbyConfig.Place.Folder)
	local written = place and place:FindFirstChild("Top", true)
	if written then
		for index = 1, Config.Top do
			local label = written:FindFirstChild(`Row{index}`)
			local row = rows[index]
			if label and label:IsA("TextLabel") then
				label.Text = if row then `{index}   {row.name}   {row.rating}   {string.upper(Progress.rank(row.rating))}` else ""
			end
		end
	end
end

-- For test scripts (DevConfig.TestHooks): ServerStorage.DesertFps.DevProfile:Invoke(what, ...)
--   "state", player          their record, and whether it was read from the store
--   "set", player, values    writes those numbers into their record
--   "save", player           saves it now; returns whether there is a store to save to
--   "top"                    reads the top players again; returns the list as it is shown
function Profile.testHook()
	local hook = Instance.new("BindableFunction")
	hook.Name = "DevProfile"
	hook.OnInvoke = function(what: string, player: Player?, values: any): any
		local entry = player and entries[player]
		if what == "state" and entry then
			return { record = table.clone(entry.record), loaded = entry.loaded, store = store ~= nil }
		elseif what == "set" and entry and player then
			for name, value in values do
				entry.record[name] = value
			end
			entry.dirty = true
			publish(player)
		elseif what == "save" and player then
			save(player)
			return store ~= nil
		elseif what == "top" then
			readTop()
			return top:GetAttribute("List")
		end
		return nil
	end
	hook.Parent = DesertFps
end

function Profile.start()
	remote = Instance.new("RemoteEvent")
	remote.Name = "Profile"
	remote.Parent = Shared:WaitForChild("Remotes")
	top = Instance.new("Configuration")
	top.Name = "Top"
	top:SetAttribute("List", "[]")
	top.Parent = Shared

	-- A place that is not published, or a Studio that may not reach the stores, has none: nothing is saved.
	local suffix = if RunService:IsStudio() then Config.StudioSuffix else ""
	local hasStore, records = pcall(DataStoreService.GetDataStore, DataStoreService, Config.Store .. suffix)
	local hasBoard, ratings = pcall(DataStoreService.GetOrderedDataStore, DataStoreService, Config.Board .. suffix)
	if hasStore and hasBoard then
		store, board = records, ratings
	else
		warn("Profile: no data store, nothing will be saved")
	end

	Lobby.Summarise = record
	table.insert(Rounds.Left, quit)

	Players.PlayerAdded:Connect(load)
	for _, player in Players:GetPlayers() do
		task.spawn(load, player)
	end
	Players.PlayerRemoving:Connect(function(player)
		Rounds.leave(player) -- a match they are leaving is lost before the record is saved
		save(player)
		entries[player] = nil
	end)
	game:BindToClose(function()
		for player in entries do
			task.spawn(save, player)
		end
		task.wait(if RunService:IsStudio() then 0 else 3)
	end)
	task.spawn(function()
		while true do
			task.wait(Config.Autosave)
			for player in entries do
				task.spawn(save, player)
			end
		end
	end)
	task.spawn(function()
		while true do
			readTop()
			task.wait(Config.TopEvery)
		end
	end)
end

return Profile
