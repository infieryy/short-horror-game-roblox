-- Test: the frag and the flash (Utility/UtilityService). Run on the SERVER of a playtest, alone in practice,
-- with DevConfig.TestHooks and DevConfig.Dummies on: it uses ServerStorage.DesertFps.DevUtility. It stands
-- pieces and makes grenades go off in the air far above the town and beside the practice dummies. Takes about
-- ten seconds. Returns one line per check, each starting "ok" or "WRONG":
--   a thrown grenade bounces off a wall and the ground, and goes off where its fuse leaves it
--   a frag hurts a body beside it more than one at the edge, and not one past its reach or behind a wall
--   it takes apart a wall beside it, and leaves one further off standing
--   a flash blinds a body that can see it, less one that has its back to it, and not one behind a wall
-- How either looks and sounds is not tested here.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Config = require(ReplicatedStorage.DesertFps.Utility.UtilityConfig)
local Breakable = require(ServerStorage.DesertFps.Destruction.Breakable)
local hook = ServerStorage.DesertFps.DevUtility :: BindableFunction
local Frag, Flash = Config.Utilities.frag, Config.Utilities.flash

local lines = {}
local function check(right: boolean, what: string)
	table.insert(lines, (if right then "ok     " else "WRONG  ") .. what)
end

local player = Players:GetPlayers()[1]
local HIGH = 700 -- studs above the town
local stage = Instance.new("Folder")
stage.Name = "GrenadeTest"
stage.Parent = workspace

-- A body standing in the air at `at`, looking along `look`, that can be hurt and blinded. Anchored.
local function body(at: Vector3, look: Vector3): Model
	local source = workspace.Dummies:FindFirstChildOfClass("Model") :: Model
	local model = source:Clone()
	local root = model:FindFirstChild("HumanoidRootPart") :: BasePart
	root.Anchored = true
	model:PivotTo(CFrame.lookAlong(at, look))
	model.Parent = stage
	-- The game's own Combat, so the grenade counts it as someone.
	require(ServerStorage.DesertFps.Combat.Combat).enlist(model, "none")
	return model
end

local function health(model: Model): number
	return (model:FindFirstChildOfClass("Humanoid") :: Humanoid).Health
end

local function blindFor(model: Model): number
	local ends = model:GetAttribute("BlindUntil") :: number?
	return if ends then ends - workspace:GetServerTimeNow() else 0
end

-- 1. The flight: a floor and a wall in the air, a throw at the wall.
local floor = Instance.new("Part")
floor.Anchored = true
floor.Size = Vector3.new(80, 1, 80)
floor.Position = Vector3.new(0, HIGH - 0.5, 0)
floor.Parent = stage
local wall = Instance.new("Part")
wall.Anchored = true
wall.Size = Vector3.new(40, 30, 1)
wall.Position = Vector3.new(0, HIGH + 15, -20.5)
wall.Parent = stage
local from = Vector3.new(0, HIGH + 5, 0)
local flown = hook:Invoke("flight", "frag", from, Vector3.new(0, 0.2, -1))
local legs, ends = flown.legs, flown.ends
check(#legs >= 3, `a frag thrown at a wall 20 studs off flies {#legs} legs: it bounces`)
check(math.abs(legs[2].from.Z - -20) < 0.5 and legs[2].velocity.Z > 0, "the first bounce is off the wall, and back from it")
check(ends.Z > -20 and ends.Z < 20 and ends.Y > HIGH - 0.1 and ends.Y < HIGH + 8, `it goes off this side of the wall, near the floor ({math.round(ends.Y - HIGH)} studs up)`)
local slower = legs[2].velocity.Magnitude / Frag.Speed
check(slower < 0.7, `a bounce leaves it slower ({math.round(slower * 100)}% of the throw)`)

-- 2. The frag: bodies beside it, at the edge, past its reach, and behind the wall.
local at = Vector3.new(0, HIGH + 0.2, 0)
local beside = body(at + Vector3.new(4, 3, 0), Vector3.xAxis)
local edge = body(at + Vector3.new(Frag.Radius - 3, 3, 0), Vector3.xAxis)
local far = body(at + Vector3.new(0, 3, Frag.Radius + 8), Vector3.zAxis)
local cover = Instance.new("Part") -- a wall inside its reach, and a body behind it
cover.Anchored = true
cover.Size = Vector3.new(12, 30, 1)
cover.Position = Vector3.new(0, HIGH + 15, -10)
cover.Parent = stage
local hidden = body(Vector3.new(0, HIGH + 3, -14), Vector3.zAxis)
local near = Breakable.place("wall_plain", CFrame.new(-6, HIGH, 0), stage)
local distant = Breakable.place("wall_plain", CFrame.new(-Frag.Break - 14, HIGH, 0), stage)
task.wait(0.2)
hook:Invoke("burst", player, "frag", at)
task.wait(0.3)
local hurtBeside, hurtEdge = 100 - health(beside), 100 - health(edge)
check(hurtBeside >= 100, `a body 5 studs from a frag takes {math.round(hurtBeside)}: it is dead`)
check(hurtEdge > 5 and hurtEdge < 60, `one {Frag.Radius - 3} studs off takes {math.round(hurtEdge)}`)
check(health(far) == 100, "one past its reach takes nothing")
check(health(hidden) == 100, "one behind a wall takes nothing")
check((near:GetAttribute("Health") or 0) <= 0, "a wall beside it comes apart")
check((distant:GetAttribute("Health") or 0) > 0, "a wall further off stands")

-- 3. The flash: one body looks at it, one has its back to it, one is behind the wall.
local pop = Vector3.new(30, HIGH + 6, 0)
local looking = body(pop + Vector3.new(0, -2, 20), -Vector3.zAxis)
local turned = body(pop + Vector3.new(6, -2, 20), Vector3.zAxis)
local covered = body(Vector3.new(30, HIGH + 4, -26), Vector3.zAxis)
local screen = Instance.new("Part") -- between the flash and the third body
screen.Anchored = true
screen.Size = Vector3.new(30, 30, 1)
screen.Position = Vector3.new(30, HIGH + 15, -20.5)
screen.Parent = stage
task.wait(0.2)
hook:Invoke("burst", player, "flash", pop)
task.wait(0.1)
local seen, away = blindFor(looking), blindFor(turned)
check(seen > Flash.Blind * 0.7 and seen <= Flash.Blind, `a body looking at a flash 20 studs off is blind for {math.round(seen * 10) / 10} s`)
check(away > 0 and away < seen * 0.5, `one with its back to it for {math.round(away * 10) / 10} s`)
check(blindFor(covered) <= 0, "one behind a wall is not blinded")

stage:Destroy()
return table.concat(lines, "\n")
