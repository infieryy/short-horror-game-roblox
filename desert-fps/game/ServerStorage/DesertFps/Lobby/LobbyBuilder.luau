--!strict
-- Builds the lobby: the camp outside the town gate. Studio, in edit mode.
--   Workspace.Lobby.Lobby     the camp's kit pieces (assets/buildings/lobby.py), none of which break
--   Workspace.Lobby.Spawns    where a body stands when it comes to the lobby
--   Workspace.Lobby.Spawn     the SpawnLocation a new body is made on, before it is put on one of those
--   Workspace.Lobby.Pads      a model for each pad: its plates "A" and "B", and a sign with its name and state
--   Workspace.Lobby.Range     where the target dummies stand (attributes Armor, Pace)
--   Workspace.Lobby.Board     the list of top players (Profile/Profile writes its rows)
--   Workspace.Lobby.Edge      unseen walls round the camp: nobody walks off into the desert
-- Lobby/Lobby reads all of it when the game starts.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local DesertFps = script.Parent.Parent
local Shared = ReplicatedStorage:WaitForChild("DesertFps")
local Config = require(Shared.Lobby.LobbyConfig)
local HudConfig = require(Shared.Client.HudConfig)
local ProfileConfig = require(Shared.Profile.ProfileConfig)
local BuildingBuilder = require(DesertFps.Buildings.BuildingBuilder)
local BuildingConfig = require(DesertFps.Buildings.BuildingConfig)
local BuildingData = require(DesertFps.Buildings.BuildingData)

local LobbyBuilder = {}

type Mark = { kind: string, pos: { number }, turn: number?, mode: string?, side: string?, size: { number }?, armor: string?, pace: number? }

-- A plate's colour by its side, and how see-through it is.
local PLATE = { A = Color3.fromRGB(72, 196, 186), B = Color3.fromRGB(232, 132, 76) }
local PLATE_THICK = 0.25
local EDGE = { Thickness = 2, Height = 60 }

local function folder(name: string, parent: Instance): Folder
	local made = Instance.new("Folder")
	made.Name = name
	made.Parent = parent
	return made
end

local function part(name: string, size: Vector3, at: CFrame, parent: Instance): Part
	local made = Instance.new("Part")
	made.Name = name
	made.Anchored = true
	made.Size = size
	made.CFrame = at
	made.CanCollide = false
	made.CanQuery = false
	made.CanTouch = false
	made.CastShadow = false
	made.Transparency = 1
	made.TopSurface = Enum.SurfaceType.Smooth
	made.BottomSurface = Enum.SurfaceType.Smooth
	made.Parent = parent
	return made
end

local function words(parent: Instance, name: string, size: number, colour: Color3): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.Font = HudConfig.Font
	label.TextSize = size
	label.TextColor3 = colour
	label.TextStrokeColor3 = HudConfig.Shade
	label.TextStrokeTransparency = 0.15
	label.Text = ""
	label.Parent = parent
	return label
end

-- Builds (or rebuilds) the lobby. Returns how many kit pieces it took.
function LobbyBuilder.build(): number
	local place = Config.Place
	local old = workspace:FindFirstChild(place.Folder)
	if old then
		old:Destroy()
	end
	local data = BuildingData.lobby
	assert(data, "no lobby recipe: run `python -m buildings.lobby` in assets/, then build/pack.py")
	local origin: CFrame = place.Origin
	local root = folder(place.Folder, workspace)
	local _, counts = BuildingBuilder.build("lobby", origin, root, true)
	local pieces = 0
	for _, n in counts do
		pieces += n
	end

	local function where(mark: Mark): CFrame
		return origin * CFrame.new(mark.pos[1], mark.pos[3], -mark.pos[2]) * CFrame.Angles(0, math.rad(mark.turn or 0), 0)
	end
	local spawns, pads, range = folder("Spawns", root), folder("Pads", root), folder("Range", root)
	local padOf: { [string]: Model } = {}
	local function pad(mode: string): Model
		local model = padOf[mode]
		if not model then
			model = Instance.new("Model")
			model.Name = mode
			model:SetAttribute("Mode", mode)
			model.Parent = pads
			padOf[mode] = model
		end
		return model
	end
	local middle = Vector3.zero
	local count = 0
	for _, mark: Mark in data.marks do
		local at = where(mark)
		if mark.kind == "spawn" then
			part("Spot", Vector3.new(3, 0.2, 3), at, spawns)
			middle += at.Position
			count += 1
		elseif mark.kind == "pad" and mark.mode and mark.side and mark.size then
			local plate = part(mark.side, Vector3.new(mark.size[1], PLATE_THICK, mark.size[2]), at * CFrame.new(0, PLATE_THICK / 2, 0), pad(mark.mode))
			plate.Material = Enum.Material.Neon
			plate.Color = (PLATE :: any)[mark.side]
			plate.Transparency = 0.55
		elseif mark.kind == "sign" and mark.mode then
			local settings = (Config.Modes :: any)[mark.mode]
			local post = part("Sign", Vector3.one, at, pad(mark.mode))
			local gui = Instance.new("BillboardGui")
			gui.Name = "Sign"
			gui.Size = UDim2.fromScale(Config.Sign.X, Config.Sign.Y)
			gui.MaxDistance = 160
			gui.LightInfluence = 0
			gui.Adornee = post
			local title = words(gui, "Title", 10, HudConfig.Ink)
			title.Size = UDim2.fromScale(1, 0.6)
			title.TextScaled = true
			title.Text = settings.Title
			local status = words(gui, "Status", 10, HudConfig.Accent)
			status.Position = UDim2.fromScale(0, 0.62)
			status.Size = UDim2.fromScale(1, 0.34)
			status.TextScaled = true
			status.Text = if settings.Bot then Config.Words.PadBot else Config.Words.PadFree
			gui.Parent = post
		elseif mark.kind == "dummy" then
			local spot = part("Dummy", Vector3.new(2, 0.2, 2), at, range)
			spot:SetAttribute("Armor", mark.armor or "none")
			spot:SetAttribute("Pace", mark.pace)
		elseif mark.kind == "board" and mark.size then
			local board = part("Board", Vector3.new(mark.size[1], mark.size[2], 0.2), at, root)
			board.Transparency = 0
			board.Material = Enum.Material.SmoothPlastic
			board.Color = HudConfig.Shade
			board.CanCollide = true
			local gui = Instance.new("SurfaceGui")
			gui.Name = "Top"
			gui.Face = Enum.NormalId.Front
			gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
			gui.PixelsPerStud = 40
			gui.LightInfluence = 0
			local wide, high = mark.size[1] * 40, mark.size[2] * 40
			local title = words(gui, "Title", 34, HudConfig.Accent)
			title.Size = UDim2.fromOffset(wide, 44)
			title.Position = UDim2.fromOffset(0, 8)
			title.Text = Config.Words.Menu.Top
			local rows = ProfileConfig.Top
			local each = (high - 64) / rows
			for index = 1, rows do
				local row = words(gui, `Row{index}`, math.floor(each * 0.72), HudConfig.Ink)
				row.Size = UDim2.fromOffset(wide - 40, each)
				row.Position = UDim2.fromOffset(20, 56 + (index - 1) * each)
				row.TextXAlignment = Enum.TextXAlignment.Left
			end
			gui.Parent = board
		end
	end

	-- A new body is made on this, in the middle of the spots, and then put on one of them.
	local spawn = Instance.new("SpawnLocation")
	spawn.Name = "Spawn"
	spawn.Anchored = true
	spawn.Transparency = 1
	spawn.CanCollide = false
	spawn.CanQuery = false
	spawn.Neutral = true
	spawn.Duration = 0
	spawn.Size = Vector3.new(6, 0.2, 6)
	spawn.CFrame = CFrame.new(middle / math.max(count, 1)) * CFrame.new(0, 0.3, 0)
	spawn.Parent = root

	-- Unseen walls round the camp. Shots pass them; bodies do not.
	local cell = BuildingConfig.Cell
	local wide, deep = place.Columns * cell, place.Rows * cell
	local edge = folder("Edge", root)
	for _, side in { { 0, -1 }, { 0, 1 }, { -1, 0 }, { 1, 0 } } do
		local along = if side[1] == 0 then wide else deep
		local size = if side[1] == 0
			then Vector3.new(along + 2 * EDGE.Thickness, EDGE.Height, EDGE.Thickness)
			else Vector3.new(EDGE.Thickness, EDGE.Height, along + 2 * EDGE.Thickness)
		local at = origin
			* CFrame.new(wide / 2 + side[1] * (wide / 2 + EDGE.Thickness / 2), EDGE.Height / 2 - 2, deep / 2 + side[2] * (deep / 2 + EDGE.Thickness / 2))
		local wall = part("Edge", size, at, edge)
		wall.CanCollide = true
	end
	return pieces
end

return LobbyBuilder
