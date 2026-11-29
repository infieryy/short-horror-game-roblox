--!strict
-- The player's side of the lobby: the line at the top that says where they stand (in line, matched, about
-- to start), the keys along the bottom, their level and rank in the corner, the menu, and what a match did
-- to their record when it is over. The server decides all of it (ServerStorage Lobby/Lobby, Profile/Profile);
-- this shows it and asks, with the Duel remote.
-- The menu has four pages: PLAY (a line to join for each kind of match, how good the bot is, and in a match
-- a way to give it up), WATCH (the matches going on), PROFILE (the player's record) and TOP PLAYERS.

local ContextActionService = game:GetService("ContextActionService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("DesertFps")
local Config = require(Shared:WaitForChild("Lobby"):WaitForChild("LobbyConfig"))
local ProfileConfig = require(Shared:WaitForChild("Profile"):WaitForChild("ProfileConfig"))
local Progress = require(Shared.Profile:WaitForChild("Progress"))
local HudConfig = require(script.Parent.HudConfig)
local Hud = require(script.Parent.Hud)

local LobbyClient = {}

local Words = Config.Words
local Menu = HudConfig.Menu
local player = Players.LocalPlayer

-- The player's record as the server last told it (Profile/Profile), or nil before it has.
local record: { [string]: any }? = nil
local shown = false
local page = "Play"
local root: Frame
local body: Frame
local tabs: { [string]: TextButton } = {}
local card: TextLabel
local hint: TextLabel
local summary: Frame
local summaryUntil = 0
local refresh: () -> () = function() end
local hasBody: boolean? = nil
local lineShown = ""

local function remote(name: string): RemoteEvent
	return Shared:WaitForChild("Remotes"):WaitForChild(name) :: RemoteEvent
end

local function ask(what: string, value: any?)
	remote("Duel"):FireServer(what, value)
end

local function keyName(key: Enum.KeyCode): string
	local name = UserInputService:GetStringForKeyCode(key)
	return if name == "" then key.Name else name
end

local function padding(target: Instance, x: number, y: number)
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft, pad.PaddingRight = UDim.new(0, x), UDim.new(0, x)
	pad.PaddingTop, pad.PaddingBottom = UDim.new(0, y), UDim.new(0, y)
	pad.Parent = target
end

local function list(target: Instance, direction: Enum.FillDirection, gap: number): UIListLayout
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = direction
	layout.Padding = UDim.new(0, gap)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.Parent = target
	return layout
end

local function round(target: Instance)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, Menu.Corner)
	corner.Parent = target
end

-- A row of the menu: things side by side.
local function row(parent: Instance, order: number): Frame
	local frame = Instance.new("Frame")
	frame.BackgroundTransparency = 1
	frame.Size = UDim2.fromScale(1, 0)
	frame.AutomaticSize = Enum.AutomaticSize.Y
	frame.LayoutOrder = order
	list(frame, Enum.FillDirection.Horizontal, Menu.ChoiceGap)
	frame.Parent = parent
	return frame
end

local function text(parent: Instance, words: string, size: number, order: number, width: number?): TextLabel
	local label = Hud.label(parent, size, if size >= HudConfig.Medium then HudConfig.Font else HudConfig.CaptionFont, Enum.TextXAlignment.Left)
	label.Text = words
	label.LayoutOrder = order
	if width then
		label.AutomaticSize = Enum.AutomaticSize.Y
		label.Size = UDim2.fromOffset(width, 0)
	end
	return label
end

-- Something to click. `on`: it is the one chosen.
local function button(parent: Instance, words: string, order: number, on: boolean, act: () -> ()): TextButton
	local made = Instance.new("TextButton")
	made.AutoButtonColor = false
	made.AutomaticSize = Enum.AutomaticSize.XY
	made.LayoutOrder = order
	made.Font = HudConfig.Font
	made.TextSize = HudConfig.Small
	made.Text = words
	made.BackgroundColor3 = if on then HudConfig.Accent else HudConfig.Ink
	made.BackgroundTransparency = if on then 0 else Menu.Choice
	made.TextColor3 = if on then HudConfig.Shade else HudConfig.Ink
	made.BorderSizePixel = 0
	padding(made, Menu.ChoicePadding.X, Menu.ChoicePadding.Y)
	round(made)
	if not on then
		made.MouseEnter:Connect(function()
			made.BackgroundTransparency = Menu.ChoiceUnder
		end)
		made.MouseLeave:Connect(function()
			made.BackgroundTransparency = Menu.Choice
		end)
	end
	made.Activated:Connect(act)
	made.Parent = parent
	return made
end

-- ---------------------------------------------------------------- the menu's pages
local pages: { [string]: (into: Frame) -> () } = {}

function pages.Play(into: Frame)
	local words = Words.Menu
	if player:GetAttribute("Match") ~= nil then
		button(row(into, 1), words.Forfeit, 1, false, function()
			ask("leave")
			LobbyClient.show(false)
		end)
		return
	end
	local queued = player:GetAttribute("Queue") :: string?
	for order, mode in Config.Order do
		local settings = (Config.Modes :: any)[mode]
		local line = row(into, order)
		text(line, settings.Title, HudConfig.Medium, 1, 260)
		if settings.Bot then
			local skill = (player:GetAttribute("BotSkill") :: string?) or Config.BotSkill
			for index, name in Config.BotSkills do
				button(line, string.upper(name), 1 + index, name == skill, function()
					ask("skill", name)
				end)
			end
			button(line, settings.Title, 9, false, function()
				ask("queue", mode)
				LobbyClient.show(false)
			end)
		elseif queued == mode then
			button(line, words.Cancel, 2, true, function()
				ask("leave")
			end)
		else
			button(line, words.Find, 2, false, function()
				ask("queue", mode)
			end)
		end
	end
end

function pages.Watch(into: Frame)
	local words = Words.Menu
	local matches = Shared:FindFirstChild("Matches")
	local any = false
	for order, match in (if matches then matches:GetChildren() else {}) do
		any = true
		local line = string.format(
			words.Versus,
			match:GetAttribute("NameA") or "",
			match:GetAttribute("ScoreA") or 0,
			match:GetAttribute("ScoreB") or 0,
			match:GetAttribute("NameB") or ""
		)
		button(row(into, order), `{line}     {match:GetAttribute("Arena") or ""}`, 1, false, function()
			ask("watch", tonumber(match.Name))
			LobbyClient.show(false)
		end)
	end
	if not any then
		text(into, words.NoMatches, HudConfig.Small, 1)
	end
end

function pages.Profile(into: Frame)
	local words = ProfileConfig.Words
	local mine = record
	if not mine then
		return
	end
	local level, inLevel, need = Progress.level(mine.xp or 0)
	text(into, `{string.format(words.Level, level)}     {inLevel} / {need}`, HudConfig.Medium, 1)
	local rating = text(into, `{string.upper(Progress.rank(mine.rating))}     {string.format(words.Rating, mine.rating)}`, HudConfig.Medium, 2)
	rating.TextColor3 = HudConfig.Accent
	for order, stat in words.Stats do
		local line = row(into, 2 + order)
		local caption = text(line, stat[2], HudConfig.Small, 1, 260)
		caption.TextTransparency = HudConfig.Dim
		text(line, tostring(mine[stat[1]] or 0), HudConfig.Small, 2)
	end
	if mine.saved == false then
		text(into, words.Unsaved, HudConfig.Small, 99).TextColor3 = HudConfig.Harm
	end
end

function pages.Top(into: Frame)
	local top = Shared:FindFirstChild("Top")
	local encoded = top and top:GetAttribute("List")
	local ok, rows = pcall(function()
		return HttpService:JSONDecode(encoded :: string)
	end)
	if not ok or typeof(rows) ~= "table" then
		return
	end
	for order, each in rows do
		local line = row(into, order)
		text(line, tostring(order), HudConfig.Small, 1, 50).TextTransparency = HudConfig.Dim
		text(line, tostring(each.name), HudConfig.Small, 2, 320)
		text(line, tostring(each.rating), HudConfig.Small, 3, 110).TextColor3 = HudConfig.Accent
		text(line, string.upper(Progress.rank(each.rating)), HudConfig.Small, 4).TextTransparency = HudConfig.Dim
	end
end

local ORDER = { "Play", "Watch", "Profile", "Top" }

local function draw()
	for name, tab in tabs do
		local on = name == page
		tab.BackgroundColor3 = if on then HudConfig.Accent else HudConfig.Ink
		tab.BackgroundTransparency = if on then 0 else Menu.Choice
		tab.TextColor3 = if on then HudConfig.Shade else HudConfig.Ink
	end
	for _, child in body:GetChildren() do
		if not child:IsA("UIListLayout") then
			child:Destroy()
		end
	end
	pages[page](body)
end

-- Whether the menu is up: the mouse is free and the weapon does nothing meanwhile.
function LobbyClient.shown(): boolean
	return shown
end

function LobbyClient.show(on: boolean)
	shown = on
	root.Visible = on
	if on then
		draw()
	end
end

-- ---------------------------------------------------------------- the lines
-- The line at the top while the player is in no match.
function LobbyClient.line(): string
	local starts = player:GetAttribute("Starts") :: number?
	local queued = player:GetAttribute("Queue") :: string?
	if player:GetAttribute("Town") then
		return Words.Town
	elseif starts then
		return string.format(Words.Starts, math.max(1, math.ceil(starts - workspace:GetServerTimeNow())))
	elseif queued == "arena" then
		return Words.NoArena
	elseif queued and (Config.Modes :: any)[queued] then
		return string.format(Words.Queued, (Config.Modes :: any)[queued].Title)
	end
	return Words.Lobby
end

local function bottom(): string
	if player:GetAttribute("Watch") ~= nil then
		return string.format(Words.Watching, keyName(Config.Keys.Next), keyName(Config.Keys.Back))
	elseif player:GetAttribute("Match") ~= nil or player:GetAttribute("Town") then
		return ""
	end
	return string.format(Words.Hint, keyName(Config.Keys.Menu))
end

local function writeCard()
	local level, rank, streak = player:GetAttribute("Level"), player:GetAttribute("Rank"), player:GetAttribute("Streak")
	local parts = {}
	if level then
		table.insert(parts, string.format(ProfileConfig.Words.Level, level))
	end
	if rank then
		table.insert(parts, string.upper(tostring(rank)))
	end
	if typeof(streak) == "number" and streak >= 2 then
		table.insert(parts, string.format(ProfileConfig.Words.Streak, streak))
	end
	card.Text = table.concat(parts, "   ")
	card.Visible = player:GetAttribute("Match") == nil
end

-- What a match did to the player's record, shown for a while when they are back in the lobby.
local function showSummary(told: { [string]: any })
	local words = ProfileConfig.Words.Summary
	for _, child in summary:GetChildren() do
		if child:IsA("TextLabel") then
			child:Destroy()
		end
	end
	local title = if told.won == true then words.Won elseif told.won == false then words.Lost else words.Drawn
	local scores = told.scores or { 0, 0 }
	local head = text(summary, `{title}   {scores[1]} : {scores[2]}`, HudConfig.Medium, 1)
	head.TextColor3 = if told.won == true then HudConfig.Accent elseif told.won == false then HudConfig.Harm else HudConfig.Ink
	local order = 1
	local function add(words_: string, colour: Color3?)
		order += 1
		local line = text(summary, words_, HudConfig.Small, order)
		line.TextColor3 = colour or HudConfig.Ink
	end
	if told.rating then
		local moved = told.rating[2] - told.rating[1]
		add(string.format(words.Rating, told.rating[2], if moved >= 0 then `+{moved}` else tostring(moved)), HudConfig.Accent)
	elseif told.ranked == false then
		add(words.Unranked)
	end
	if told.xp then
		add(string.format(words.Xp, told.xp))
	end
	if told.level and told.level[2] > told.level[1] then
		add(string.format(words.LevelUp, told.level[2]), HudConfig.Accent)
	end
	if typeof(told.streak) == "number" and told.streak >= 2 then
		add(string.format(words.Streak, told.streak), HudConfig.Accent)
	end
	summary.Visible = true
	summaryUntil = os.clock() + Config.Summary.Time
end

-- `hud` is the display (its `gui` is scaled to the screen). `changed` is called when the line at the top
-- should be read again.
function LobbyClient.start(hud: any, changed: () -> ())
	refresh = changed
	local gui: ScreenGui = hud.gui

	-- The player's level and rank, under the line at the top; the keys, along the bottom.
	card = Hud.label(gui, HudConfig.Small, HudConfig.Font, Enum.TextXAlignment.Center)
	card.Name = "ProfileCard"
	card.AnchorPoint = Vector2.new(0.5, 0)
	card.Position = UDim2.new(0.5, 0, 0, HudConfig.Duel.Top + Config.Card)
	card.TextColor3 = HudConfig.Accent
	hint = Hud.label(gui, HudConfig.Small, HudConfig.CaptionFont, Enum.TextXAlignment.Center)
	hint.Name = "LobbyHint"
	hint.AnchorPoint = Vector2.new(0.5, 1)
	hint.Position = UDim2.new(0.5, 0, 1, -HudConfig.Edge / 2)

	summary = Instance.new("Frame")
	summary.Name = "Summary"
	summary.AnchorPoint = Vector2.new(0.5, 0)
	summary.Position = UDim2.new(0.5, 0, 0, HudConfig.Duel.Top + Config.Summary.Below)
	summary.AutomaticSize = Enum.AutomaticSize.XY
	summary.BackgroundColor3 = HudConfig.Shade
	summary.BackgroundTransparency = Menu.Panel
	summary.BorderSizePixel = 0
	summary.Visible = false
	padding(summary, Menu.Padding, Menu.Gap)
	local stack = list(summary, Enum.FillDirection.Vertical, 8)
	stack.HorizontalAlignment = Enum.HorizontalAlignment.Center
	round(summary)
	summary.Parent = gui

	root = Instance.new("Frame")
	root.Name = "LobbyMenu"
	root.BackgroundTransparency = 1
	root.Size = UDim2.fromScale(1, 1)
	root.ZIndex = 10
	root.Visible = false
	-- Everything behind is dimmed. A button that is Modal frees the mouse while it shows.
	local behind = Instance.new("TextButton")
	behind.Text = ""
	behind.AutoButtonColor = false
	behind.Modal = true
	behind.AnchorPoint = Vector2.new(0.5, 0.5)
	behind.Position = UDim2.fromScale(0.5, 0.5)
	behind.Size = UDim2.fromScale(1 / HudConfig.SmallestScale, 1 / HudConfig.SmallestScale)
	behind.BackgroundColor3 = HudConfig.Shade
	behind.BackgroundTransparency = Menu.Behind
	behind.BorderSizePixel = 0
	behind.Activated:Connect(function()
		LobbyClient.show(false)
	end)
	behind.Parent = root
	local panel = Instance.new("Frame")
	panel.Active = true
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromOffset(Menu.Width, 0)
	panel.AutomaticSize = Enum.AutomaticSize.Y
	panel.BackgroundColor3 = HudConfig.Shade
	panel.BackgroundTransparency = Menu.Panel
	panel.BorderSizePixel = 0
	padding(panel, Menu.Padding, Menu.Padding)
	list(panel, Enum.FillDirection.Vertical, Menu.Gap).VerticalAlignment = Enum.VerticalAlignment.Top
	round(panel)
	panel.Parent = root
	local top = row(panel, 1)
	for order, name in ORDER do
		tabs[name] = button(top, (Words.Menu :: any)[name], order, false, function()
			page = name
			draw()
		end)
	end
	body = Instance.new("Frame")
	body.Name = "Page"
	body.BackgroundTransparency = 1
	body.Size = UDim2.fromScale(1, 0)
	body.AutomaticSize = Enum.AutomaticSize.Y
	body.LayoutOrder = 2
	list(body, Enum.FillDirection.Vertical, Menu.ChoiceGap + 4).VerticalAlignment = Enum.VerticalAlignment.Top
	body.Parent = panel
	local foot = text(panel, string.format(Words.Menu.Close, keyName(Config.Keys.Menu)), HudConfig.Small, 3)
	foot.TextTransparency = HudConfig.Dim
	root.Parent = gui

	-- What the server says of the player: the menu and the lines are read again.
	local function reread()
		writeCard()
		hint.Text = bottom()
		refresh()
		if shown then
			draw()
		end
	end
	player.AttributeChanged:Connect(reread)
	task.spawn(function()
		remote("Profile").OnClientEvent:Connect(function(told)
			record = told
			reread()
		end)
	end)
	task.spawn(function()
		remote("Summary").OnClientEvent:Connect(showSummary)
	end)
	local matches = Shared:WaitForChild("Matches")
	matches.ChildAdded:Connect(reread)
	matches.ChildRemoved:Connect(reread)
	reread()

	ContextActionService:BindAction("LobbyMenu", function(_, state)
		if state == Enum.UserInputState.Begin then
			LobbyClient.show(not shown)
		end
		return Enum.ContextActionResult.Pass
	end, false, Config.Keys.Menu)
	-- Watching a match: on to the next one, back to the one before, or back to the lobby.
	ContextActionService:BindAction("LobbyWatch", function(_, state, input)
		if state == Enum.UserInputState.Begin and player:GetAttribute("Watch") ~= nil then
			if input.KeyCode == Config.Keys.Back then
				ask("leave")
			else
				ask("watch", if input.KeyCode == Config.Keys.Next then "next" else "previous")
			end
		end
		return Enum.ContextActionResult.Pass
	end, false, Config.Keys.Next, Config.Keys.Previous, Config.Keys.Back)

	RunService.Heartbeat:Connect(function()
		if summary.Visible and os.clock() > summaryUntil then
			summary.Visible = false
		end
		local has = player.Character ~= nil
		if has ~= hasBody then
			hasBody = has
			hud:setBody(has)
		end
		-- The count before a pad's match starts moves on by itself.
		local line = LobbyClient.line()
		if line ~= lineShown then
			lineShown = line
			refresh()
		end
	end)
end

return LobbyClient
