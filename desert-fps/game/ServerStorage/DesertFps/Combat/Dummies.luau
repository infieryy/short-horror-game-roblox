--!strict
-- Target dummies to shoot at while there is nobody to fight (DevConfig.Dummies): Rounds stands them for
-- practice and sends them away for a match.
-- A dummy is a plain character that the server owns. It can be hurt like a player, and stands up again a
-- moment after it dies. One that paces walks from side to side, to test shots at a moving target.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CombatConfig = require(ReplicatedStorage:WaitForChild("DesertFps").Combat.CombatConfig)
local Combat = require(script.Parent.Combat)
local TownBuilder = require(script.Parent.Parent.Town.TownBuilder)

local Dummies = {}

-- A dummy stands in the middle of a plan cell of the town (Row, Column), or at a place of its own (At: where
-- its feet are, and which way it looks).
export type Spot = { Row: number?, Column: number?, At: CFrame?, Armor: string, Pace: number? }

local FOLDER = "Dummies"
-- A dummy is one flat colour, so nobody takes it for a player.
local COLOR = Color3.fromRGB(170, 160, 190)
-- Seconds a dead dummy lies before it is cleared away.
local LIE = 2

local folder: Folder? = nil
-- Moves on each time the dummies are stood or sent away: one that was to stand up again then does not.
local turn = 0

local function pace(humanoid: Humanoid, middle: Vector3, reach: number, along: Vector3)
	local side = 1
	while humanoid.Health > 0 and humanoid.Parent do
		humanoid:MoveTo(middle + along * (side * reach / 2))
		humanoid.MoveToFinished:Wait()
		side = -side
	end
end

local function stand(spot: Spot, into: Instance, mine: number)
	if mine ~= turn then
		return
	end
	local looks = Instance.new("HumanoidDescription")
	for _, part in { "Head", "Torso", "LeftArm", "RightArm", "LeftLeg", "RightLeg" } do
		(looks :: any)[part .. "Color"] = COLOR
	end
	local model = Players:CreateHumanoidModelFromDescription(looks, Enum.HumanoidRigType.R15)
	if mine ~= turn then
		model:Destroy() -- sent away while it was being made
		return
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid") :: Humanoid
	model.Name = "Dummy"
	humanoid.DisplayName = if spot.Armor == "none" then "Dummy (no armor)" else `Dummy ({spot.Armor} armor)`
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOn

	-- Middle of the plan cell, standing on the street; or where it is told.
	local feet = spot.At or TownBuilder.cellCorner(spot.Row or 0, spot.Column or 0) * CFrame.new(4, 0, 4)
	local at = feet * CFrame.new(0, humanoid.HipHeight + 1.5, 0)
	model:PivotTo(at)
	model.Parent = into
	local root = model:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		root:SetNetworkOwner(nil)
	end
	Combat.enlist(model, spot.Armor)

	humanoid.Died:Once(function()
		task.delay(LIE, model.Destroy, model)
		task.delay(CombatConfig.RespawnSeconds, stand, spot, into, mine)
	end)
	if spot.Pace then
		task.spawn(pace, humanoid, at.Position, spot.Pace, at.RightVector)
	end
end

-- Sends every dummy away.
function Dummies.stop()
	turn += 1
	if folder then
		folder:ClearAllChildren()
	end
end

-- Stands a dummy at each of `spots`, in place of any that stand now.
function Dummies.start(spots: { Spot })
	Dummies.stop()
	local into = folder
	if not into then
		into = Instance.new("Folder")
		into.Name = FOLDER
		into.Parent = workspace
		folder = into
	end
	for _, spot in spots do
		task.spawn(stand, spot, into :: Folder, turn)
	end
end

return Dummies
