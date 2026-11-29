--!strict
-- The player's side of a match: the score, the clock and the banners, and the view of someone who watches
-- one. The server runs every match and says where each has got to in attributes on
-- ReplicatedStorage.DesertFps.Matches.<id> (ServerStorage Rounds/Rounds lists them); this shows the one the
-- player is in (their attributes "Match" and "Team") or watches ("Watch"). In neither, the player is in the
-- lobby, and the line at the top is the lobby's (Client/LobbyClient).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("DesertFps")
local Config = require(Shared:WaitForChild("Rounds"):WaitForChild("RoundConfig"))
local HudConfig = require(script.Parent.HudConfig)

local RoundClient = {}

local Words = Config.Words
local player = Players.LocalPlayer
local matches: Instance
local state: Instance? = nil
local heard: RBXScriptConnection? = nil
local hud: any
local phase = "lobby"
local fightSince = 0 -- when the fight began, by this client's clock
local readyLine: (() -> string?)? = nil
local lobbyLine: (() -> string)? = nil
local clockShown = ""

-- Whether weapons are on safe: during the countdown nobody shoots or throws.
function RoundClient.safe(): boolean
	return phase == "ready" and player:GetAttribute("Team") ~= nil
end

-- Where the player's match has got to: "lobby" in none, or its phase.
function RoundClient.phase(): string
	return phase
end

-- The match the player is in or watches, as the server tells it, if there is one.
function RoundClient.match(): Instance?
	return state
end

local function read(name: string): any
	return if state then state:GetAttribute(name) else nil
end

-- Seconds until the phase ends; nil if it has no end.
local function left(): number?
	local ends = (read("Until") :: number?) or 0
	return if ends > 0 then math.max(0, ends - workspace:GetServerTimeNow()) else nil
end

local function minutes(seconds: number): string
	local whole = math.ceil(seconds)
	return `{whole // 60}:{string.format("%02d", whole % 60)}`
end

-- Everything but the clock: drawn again whenever the server says something new.
local function show()
	if not state then
		phase = "lobby"
		hud:setDuel(nil, nil, if lobbyLine then lobbyLine() else "")
		hud:setBanner(nil)
		return
	end
	phase = read("Phase")
	local mine = player:GetAttribute("Team") :: string?
	local scores = { A = read("ScoreA") :: number, B = read("ScoreB") :: number }
	local winner, reason = read("Winner") :: string, read("Reason") :: string
	local firstTo = string.format(Words.FirstTo, Config.WinRounds)

	-- Someone who watches reads the sides as they are, with their names; a duelist reads their own first.
	local own, theirs = scores.A, scores.B
	if mine == "B" then
		own, theirs = theirs, own
	end
	local round = string.format(Words.Round, read("Round"))
	if mine then
		hud:setDuel(own, theirs, `{round}   {firstTo}   {read("Arena")}`)
	else
		hud:setDuel(own, theirs, `{read("NameA")}   {round}   {read("NameB")}`)
	end

	if phase == "ready" then
		hud:setBanner(round, if mine then (readyLine and readyLine()) or firstTo else read("Arena"), HudConfig.Ink)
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

-- Finds the match the player is in or watches now, and listens to it.
local function follow()
	local id = player:GetAttribute("Match") or player:GetAttribute("Watch")
	local found = if id then matches:FindFirstChild(tostring(id)) else nil
	if found ~= state then
		if heard then
			heard:Disconnect()
			heard = nil
		end
		state = found
		if found then
			heard = found.AttributeChanged:Connect(show)
		end
	end
	show()
end

-- The others on the player's side of their match who are alive, and a mark over each one's head: a side
-- knows its own through walls.
local marked: { [Model]: BillboardGui } = {}
local function mates(): { Humanoid }
	local id, side = player:GetAttribute("Match"), player:GetAttribute("Team")
	local alive: { Humanoid } = {}
	local still: { [Model]: boolean } = {}
	for _, other in Players:GetPlayers() do
		local character = other.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local head = character and character:FindFirstChild("Head")
		local mate = other ~= player and id ~= nil and other:GetAttribute("Match") == id and other:GetAttribute("Team") == side
		if mate and character and humanoid and humanoid.Health > 0 and head and head:IsA("BasePart") then
			table.insert(alive, humanoid)
			still[character] = true
			if not marked[character] then
				local gui = Instance.new("BillboardGui")
				gui.Name = "Mate"
				gui.AlwaysOnTop = true
				gui.Size = UDim2.fromOffset(200, 22)
				gui.StudsOffsetWorldSpace = Vector3.new(0, 2.2, 0)
				gui.Adornee = head
				local name = Instance.new("TextLabel")
				name.BackgroundTransparency = 1
				name.Size = UDim2.fromScale(1, 1)
				name.Font = HudConfig.Font
				name.TextSize = HudConfig.Small
				name.TextColor3 = HudConfig.Accent
				name.TextStrokeColor3 = HudConfig.Shade
				name.TextStrokeTransparency = 0.2
				name.Text = other.DisplayName
				name.Parent = gui
				gui.Parent = head
				marked[character] = gui
			end
		end
	end
	for character, gui in marked do
		if not still[character] then
			gui:Destroy()
			marked[character] = nil
		end
	end
	return alive
end

-- The view of someone who watches a match: down on its arena. Their own body takes it back. A duelist who
-- is down sees through the eyes of someone on their side who is not.
local function watch(camera: Camera)
	local view = read("View") :: CFrame?
	local inMatch = player:GetAttribute("Team") ~= nil
	local watching = state ~= nil and not inMatch and player.Character == nil
	if watching and view then
		camera.CameraType = Enum.CameraType.Scriptable
		camera.CFrame = view
	elseif camera.CameraType == Enum.CameraType.Scriptable then
		camera.CameraType = Enum.CameraType.Custom
	end
	local alive = mates()
	local own = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	local subject = camera.CameraSubject
	if inMatch and alive[1] and not (own and own.Health > 0) then
		if not (subject and subject:IsA("Humanoid") and table.find(alive, subject)) then
			camera.CameraSubject = alive[1]
		end
	elseif own and own.Health > 0 and subject ~= own and subject and subject:IsA("Humanoid") then
		camera.CameraSubject = own
	end
end

-- A body the server has stood somewhere says which way it was turned (its attribute "Facing", ServerStorage
-- Rounds/Bodies): the camera is turned that way, or the player would look wherever they last did.
local function face(character: Model, camera: Camera)
	local function turn()
		local facing = character:GetAttribute("Facing")
		if typeof(facing) ~= "Vector3" then
			return
		end
		-- More than once: the camera is still settling on the new body when this is first read.
		for _ = 1, Config.Facing.Turns do
			if player.Character ~= character then
				return
			end
			camera.CFrame = CFrame.lookAlong(camera.CFrame.Position, facing)
			task.wait(Config.Facing.TurnGap)
		end
	end
	character:GetAttributeChangedSignal("Facing"):Connect(turn)
	task.spawn(turn)
end

-- Draws it again: what one of the lines says has changed.
function RoundClient.refresh()
	if hud then
		show()
	end
end

-- `display` is the Hud that shows it. `lines` says what some of it reads: `ready`, under the banner while a
-- round is getting ready (the shop's keys; nil from it leaves the usual line); `lobby`, at the top while the
-- player is in no match.
function RoundClient.start(display: any, camera: Camera, lines: { ready: (() -> string?)?, lobby: (() -> string)? })
	hud = display
	readyLine, lobbyLine = lines.ready, lines.lobby
	matches = Shared:WaitForChild("Matches")
	matches.ChildAdded:Connect(follow)
	matches.ChildRemoved:Connect(function()
		-- The match is gone a moment before the player's attributes say so.
		task.defer(follow)
	end)
	for _, name in { "Match", "Watch", "Team" } do
		player:GetAttributeChangedSignal(name):Connect(follow)
	end
	follow()
	player.CharacterAdded:Connect(function(character)
		face(character, camera)
	end)
	if player.Character then
		face(player.Character, camera)
	end

	RunService.Heartbeat:Connect(function()
		if state and state.Parent == nil then
			follow()
		end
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
