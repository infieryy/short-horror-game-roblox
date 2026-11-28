--!strict
-- The player's side of the duel: the score, the clock and the banners, and the view from the bench. The
-- server runs the duel and says where it has got to in attributes on ReplicatedStorage.DesertFps.Round
-- (ServerStorage Rounds/Rounds lists them); this shows it. The player's own side is their attribute "Team".

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("DesertFps")
local Config = require(Shared:WaitForChild("Rounds"):WaitForChild("RoundConfig"))
local HudConfig = require(script.Parent.HudConfig)

local RoundClient = {}

local Words = Config.Words
local player = Players.LocalPlayer
local state: Instance
local hud: any
local phase = "practice"
local fightSince = 0 -- when the fight began, by this client's clock
local readyLine: (() -> string?)? = nil
local clockShown = ""

-- Whether weapons are on safe: during the countdown nobody shoots or throws.
function RoundClient.safe(): boolean
	return phase == "ready"
end

local function read(name: string): any
	return state:GetAttribute(name)
end

-- Seconds until the phase ends; nil if it has no end.
local function left(): number?
	local ends = read("Until") :: number
	return if ends > 0 then math.max(0, ends - workspace:GetServerTimeNow()) else nil
end

local function minutes(seconds: number): string
	local whole = math.ceil(seconds)
	return `{whole // 60}:{string.format("%02d", whole % 60)}`
end

-- Everything but the clock: drawn again whenever the server says something new.
local function show()
	phase = read("Phase")
	local mine = player:GetAttribute("Team") :: string?
	local scores = { A = read("ScoreA") :: number, B = read("ScoreB") :: number }
	local winner, reason = read("Winner") :: string, read("Reason") :: string
	local firstTo = string.format(Words.FirstTo, Config.WinRounds)

	local key = UserInputService:GetStringForKeyCode(Config.BotKey)
	key = if key == "" then Config.BotKey.Name else key
	if phase == "practice" then
		hud:setDuel(nil, nil, `{Words.Practice}   {Words.NoOpponent}   {string.format(Words.DuelBot, key)}`)
		hud:setBanner(nil)
		return
	end
	if read("Bot") and mine then
		firstTo ..= "   " .. string.format(Words.LeaveBot, key)
	end
	-- From the bench the sides are A and B; a duelist reads their own rounds first.
	local own, theirs = scores.A, scores.B
	if mine == "B" then
		own, theirs = theirs, own
	end
	local round = string.format(Words.Round, read("Round"))
	hud:setDuel(own, theirs, if mine then `{round}   {firstTo}` else `{Words.Bench}   {round}`)

	if phase == "ready" then
		hud:setBanner(round, (readyLine and readyLine()) or string.format(Words.FirstTo, Config.WinRounds), HudConfig.Ink)
	elseif phase == "fight" then
		fightSince = os.clock()
		hud:setBanner(Words.Fight, nil, HudConfig.Ink)
	elseif phase == "over" or phase == "done" then
		local done = phase == "done"
		local title, colour = if done then Words.MatchOver else Words.Over, HudConfig.Ink
		if winner == "" then
			title = Words.Draw
		elseif mine then
			local won = winner == mine
			title = if done then (if won then Words.Victory else Words.Defeat) else (if won then Words.Won else Words.Lost)
			colour = if won then HudConfig.Accent else HudConfig.Harm
		end
		local why = (Words.Reasons :: any)[reason] or ""
		if mine and winner ~= "" and winner ~= mine then
			why = (Words.ReasonsLost :: any)[reason] or why
		end
		-- A match reads its score, unless it ended because someone left.
		if done and reason ~= "left" then
			why = `{own} : {theirs}`
		end
		hud:setBanner(title, if why ~= "" then why else nil, colour)
	end
end

-- The view of someone with no body while a duel is on: down on the arena. Their own body takes it back.
local function watch(camera: Camera)
	local benched = phase ~= "practice" and player:GetAttribute("Team") == nil and player.Character == nil
	if benched then
		camera.CameraType = Enum.CameraType.Scriptable
		camera.CFrame = read("View")
	elseif camera.CameraType == Enum.CameraType.Scriptable then
		camera.CameraType = Enum.CameraType.Custom
	end
end

-- Draws it again: what the line under a round's banner says has changed.
function RoundClient.refresh()
	if hud then
		show()
	end
end

-- `display` is the Hud that shows it. `line`, if given, says what stands under the banner while a round
-- is getting ready (the shop's keys); nil from it leaves the usual line.
function RoundClient.start(display: any, camera: Camera, line: (() -> string?)?)
	hud = display
	readyLine = line
	state = Shared:WaitForChild("Round")
	state.AttributeChanged:Connect(show)
	player:GetAttributeChangedSignal("Team"):Connect(show)
	show()

	-- In practice the key asks for a duel against a bot; in one, it leaves it.
	ContextActionService:BindAction("DuelBot", function(_, input)
		if input == Enum.UserInputState.Begin then
			local remote = Shared:WaitForChild("Remotes"):FindFirstChild("Duel")
			if remote and remote:IsA("RemoteEvent") then
				if phase == "practice" then
					remote:FireServer("bot", true)
				elseif read("Bot") then
					remote:FireServer("bot", false)
				end
			end
		end
		return Enum.ContextActionResult.Pass
	end, false, Config.BotKey)

	RunService.Heartbeat:Connect(function()
		local seconds = left()
		local text = if seconds and (phase == "ready" or phase == "fight") then minutes(seconds) else ""
		if text ~= clockShown then
			clockShown = text
			hud:setClock(text)
		end
		if phase == "fight" and os.clock() - fightSince > Config.FightShown then
			hud:setBanner(nil)
		end
		watch(camera)
	end)
end

return RoundClient
