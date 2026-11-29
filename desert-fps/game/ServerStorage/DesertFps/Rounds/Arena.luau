--!strict
-- The part of town a round is fought in. Server only.
-- An arena is a band of the town plan (plan/town.py ARENAS, carried in PlanData): a rectangle of cells, the
-- cells each side spawns on, and the street cells just outside it where a way out is closed. Closing one
-- stands an unseen wall along every side that does not lie on the town wall, and a see-through curtain
-- where a street crosses that line (RoundConfig.Barrier).
-- Arenas that do not overlap can be closed at the same time, each for a match of its own.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("DesertFps").Rounds.RoundConfig)
local DesertFps = script.Parent.Parent
local PlanData = require(DesertFps.Plan.PlanData)
local TownBuilder = require(DesertFps.Town.TownBuilder)

local Arena = {}

export type Site = {
	key: string,
	title: string,
	-- Its cells in the plan: { row0, column0, row1, column1 }, both ends in.
	rect: { number },
	-- Where each side stands, on the street, looking into the arena: one for each spawn cell of the plan.
	spots: { A: { CFrame }, B: { CFrame } },
	-- Where someone with no body watches from, and a part in the middle to load the town round.
	view: CFrame,
	focus: BasePart,
	-- Whether a place is inside it (on the ground or above it).
	holds: (at: Vector3) -> boolean,
	-- Its walls and curtains.
	folder: Folder,
}

type Plan = { name: string, rect: { number }, spawn_a: { { number } }, spawn_b: { { number } }, barriers: { { number } } }

local folder: Folder? = nil
local closed: { [string]: Site } = {}

local function plan(key: string): Plan
	local found = PlanData.towns.town.arenas[key]
	assert(found, `the town plan has no arena "{key}"`)
	return found
end

-- The middle of a plan cell, at street level.
local function cellMiddle(row: number, column: number): Vector3
	local cell = PlanData.cell_studs
	return (TownBuilder.cellCorner(row, column) * CFrame.new(cell / 2, 0, cell / 2)).Position
end

local function wall(name: string, size: Vector3, at: CFrame, parent: Instance): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Anchored = true
	part.Size = size
	part.CFrame = at
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Transparency = 1
	part.Parent = parent
	return part
end

-- The sides of a rectangle of cells that do not lie on the town wall, each as the row or the column of
-- cells just outside it.
local function openSides(rect: { number }, size: number): { { row: number?, column: number? } }
	local sides = {}
	if rect[1] > 0 then
		table.insert(sides, { row = rect[1] - 1 })
	end
	if rect[3] < size - 1 then
		table.insert(sides, { row = rect[3] + 1 })
	end
	if rect[2] > 0 then
		table.insert(sides, { column = rect[2] - 1 })
	end
	if rect[4] < size - 1 then
		table.insert(sides, { column = rect[4] + 1 })
	end
	return sides
end

-- The names of every arena the plan has.
function Arena.keys(): { string }
	local keys = {}
	for key in PlanData.towns.town.arenas do
		table.insert(keys, key)
	end
	table.sort(keys)
	return keys
end

-- What an arena is called.
function Arena.title(key: string): string
	return plan(key).name
end

-- Whether two arenas share any ground.
function Arena.overlap(a: string, b: string): boolean
	local one, two = plan(a).rect, plan(b).rect
	return one[1] <= two[3] and two[1] <= one[3] and one[2] <= two[4] and two[2] <= one[4]
end

-- Whether a place is inside the arena of that name.
function Arena.inside(key: string): (at: Vector3) -> boolean
	local rect = plan(key).rect
	local lo = TownBuilder.cellCorner(rect[1], rect[2]).Position
	local hi = TownBuilder.cellCorner(rect[3] + 1, rect[4] + 1).Position
	return function(at: Vector3): boolean
		return at.X >= lo.X and at.X <= hi.X and at.Z >= lo.Z and at.Z <= hi.Z
	end
end

-- Opens an arena again.
function Arena.open(site: Site)
	if closed[site.key] == site then
		closed[site.key] = nil
		site.folder:Destroy()
	end
end

-- Closes the arena of that name for a round; it stays closed until Arena.open. Call it with that part of
-- the town whole: which way a side faces at its spawn is found by looking.
function Arena.close(key: string): Site
	local already = closed[key]
	if already then
		return already
	end
	local all = folder
	if not all then
		all = Instance.new("Folder")
		all.Name = Config.Barrier.Folder
		all.Parent = workspace
		folder = all
	end
	assert(all)
	local into = Instance.new("Folder")
	into.Name = key
	into.Parent = all

	local arena = plan(key)
	local rect = arena.rect
	local cell = PlanData.cell_studs
	local size = #PlanData.towns.town.grid
	local how = Config.Barrier
	local turned = TownBuilder.cellCorner(0, 0).Rotation

	-- The corners of the rectangle, and its middle.
	local lo = TownBuilder.cellCorner(rect[1], rect[2]).Position
	local hi = TownBuilder.cellCorner(rect[3] + 1, rect[4] + 1).Position
	local middle = (lo + hi) / 2

	for _, side in openSides(rect, size) do
		-- The line between the arena and the cells outside it, and which way is out.
		local outside = side.row or side.column :: number
		local inward = if side.row then outside < rect[1] else outside < rect[2]
		local line = if inward then outside + 1 else outside
		local out = if inward then -1 else 1
		local span = if side.row then hi.X - lo.X else hi.Z - lo.Z
		local onLine = TownBuilder.cellCorner(if side.row then line else 0, if side.column then line else 0).Position
		local function across(from: number, to: number, height: number, thick: number, name: string): Part
			-- A slab from `from` to `to` studs along the side, standing on the street just outside the line.
			local long = to - from
			local at = if side.row
				then Vector3.new(lo.X + from + long / 2, lo.Y + height / 2, onLine.Z + out * thick / 2)
				else Vector3.new(onLine.X + out * thick / 2, lo.Y + height / 2, lo.Z + from + long / 2)
			local shape = if side.row then Vector3.new(long, height, thick) else Vector3.new(thick, height, long)
			return wall(name, shape, turned + at, into)
		end
		across(0, span, how.Height, how.Thickness, "Wall")

		-- A curtain over each run of street cells the plan closes on this side.
		local first = if side.row then rect[2] else rect[1]
		local last = if side.row then rect[4] else rect[3]
		local shut: { [number]: boolean } = {}
		for _, at in arena.barriers do
			if side.row and at[1] == outside then
				shut[at[2]] = true
			elseif side.column and at[2] == outside then
				shut[at[1]] = true
			end
		end
		local from: number? = nil
		for index = first, last + 1 do
			if shut[index] and not from then
				from = index
			elseif not shut[index] and from then
				local curtain = across((from - first) * cell, (index - first) * cell, how.Curtain.Height, how.Curtain.Thickness, "Curtain")
				curtain.CanCollide = false
				curtain.Material = Enum.Material.SmoothPlastic
				curtain.Color = how.Curtain.Color
				curtain.Transparency = how.Curtain.Transparency
				from = nil
			end
		end
	end

	-- How far along `way` a point stays inside the rectangle.
	local function within(from: Vector3, way: Vector3): number
		local far = math.huge
		for _, axis in { "X", "Z" } do
			local step = (way :: any)[axis]
			if step > 1e-6 then
				far = math.min(far, ((hi :: any)[axis] - (from :: any)[axis]) / step)
			elseif step < -1e-6 then
				far = math.min(far, ((lo :: any)[axis] - (from :: any)[axis]) / step)
			end
		end
		return far
	end
	-- A spot faces the way it can see furthest (RoundConfig.Facing); of ways as good, the one nearest the
	-- middle of the arena.
	local facing = Config.Facing
	local function spots(cells: { { number } }): { CFrame }
		local found = {}
		for _, at in cells do
			local stand = cellMiddle(at[1], at[2])
			local eye = stand + Vector3.new(0, facing.Eye, 0)
			local inward = Vector3.new(middle.X - stand.X, 0, middle.Z - stand.Z).Unit
			local best, bestSeen = inward, -1
			for index = 1, facing.Ways do
				local angle = index / facing.Ways * 2 * math.pi
				local way = Vector3.new(math.cos(angle), 0, math.sin(angle))
				local reach = math.min(facing.Far, within(stand, way))
				local hit = workspace:Raycast(eye, way * reach)
				local seen = (if hit then hit.Distance else reach) + way:Dot(inward) -- at most a stud for facing inward
				if seen > bestSeen then
					best, bestSeen = way, seen
				end
			end
			table.insert(found, CFrame.lookAlong(stand, best))
		end
		return found
	end
	-- The bench looks along the arena's shorter side, down on its middle.
	local wide, deep = hi.X - lo.X, hi.Z - lo.Z
	local back = math.min(wide, deep) * Config.Bench.Back
	local from = middle + Vector3.new(if deep < wide then 0 else back, Config.Bench.Height, if deep < wide then back else 0)
	local focus = wall("Focus", Vector3.one, CFrame.new(middle), into)
	focus.CanCollide = false

	local site: Site = {
		key = key,
		title = arena.name,
		rect = rect,
		spots = { A = spots(arena.spawn_a), B = spots(arena.spawn_b) },
		view = CFrame.lookAt(from, middle),
		focus = focus,
		holds = Arena.inside(key),
		folder = into,
	}
	closed[key] = site
	return site
end

return Arena
