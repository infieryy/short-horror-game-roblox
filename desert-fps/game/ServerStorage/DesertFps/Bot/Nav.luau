--!strict
-- What the bot knows of the town: the plan's grid of cells (plan/town.py, carried in PlanData), as ground it
-- can walk. Server only.
-- A cell is 8 studs square. The bot walks from the middle of one to the middle of the next: between street
-- cells freely, between the rooms of a building freely, and between a street and a room only through a
-- door (the plan's "d"). It does not climb stairs or ladders, and it does not leave the arena a round is
-- fought in. Cells are numbered from 0, row then column, as in the plan.
-- It also knows which cells can be seen from which: looked at once for each arena, at head height, with the
-- town whole (Nav.survey). A way can then be found that keeps out of sight of a place.

local DesertFps = script.Parent.Parent
local PlanData = require(DesertFps.Plan.PlanData)
local TownBuilder = require(DesertFps.Town.TownBuilder)

local Nav = {}
Nav.__index = Nav

export type Cell = { row: number, column: number }

-- The plan's characters (plan/zones.py LEGEND, plan/town.py). Stairs are left out: nothing sends the bot up.
local WALK = ".idWL=vkuAB"
local ROOM = "idWpqQu"
local DOOR = "d"
local SLOW = "vu" -- shallow water
local SLOWED = 1.6

local CELL = PlanData.cell_studs
local GRID = PlanData.towns.town.grid
local SIZE = #GRID

local function charAt(row: number, column: number): string
	local line = GRID[row + 1]
	if not line or column < 0 or column >= SIZE then
		return "2"
	end
	return if type(line) == "string" then string.sub(line, column + 1, column + 1) else line[column + 1]
end

local function has(set: string, ch: string): boolean
	return string.find(set, ch, 1, true) ~= nil
end

-- What has been looked at, by arena: for each cell, the cells it can be seen from.
local surveys: { [string]: { [number]: { [number]: boolean } } } = {}
local surveying: { [string]: boolean } = {}
-- From how high the looking is done, how far it reaches, and how many looks are taken between two frames.
local EYE = Vector3.new(0, 4.5, 0)
local FAR = 260
local BATCH = 1200
-- A step into a cell to keep out of is this many times as long.
local SHY = 3.5

-- The ground of one arena: `rect` is its { row0, column0, row1, column1 } in the plan, both ends in.
function Nav.new(rect: { number })
	local self = setmetatable({}, Nav)
	self.rect = rect
	self.key = table.concat(rect, ",")
	return self
end

-- Looks from every cell of the arena at every other, once, a little each frame (a few seconds in all).
-- `params` leaves out what is not the town: bodies, and what is thrown. Until it is done, Nav.seenFrom
-- answers nothing.
function Nav.survey(self: any, params: RaycastParams)
	local key = self.key
	if surveys[key] or surveying[key] then
		return
	end
	surveying[key] = true
	task.spawn(function()
		local rect = self.rect
		local cells: { number } = {}
		local eyes: { Vector3 } = {}
		local seen: { [number]: { [number]: boolean } } = {}
		for row = rect[1], rect[3] do
			for column = rect[2], rect[4] do
				if self:walkable(row, column) then
					local cell = self:index(row, column)
					table.insert(cells, cell)
					table.insert(eyes, self:middle(row, column) + EYE)
					seen[cell] = {}
				end
			end
		end
		local looks = 0
		for a = 1, #cells do
			for b = a + 1, #cells do
				local to = eyes[b] - eyes[a]
				if to.Magnitude <= FAR and not workspace:Raycast(eyes[a], to, params) then
					seen[cells[a]][cells[b]] = true
					seen[cells[b]][cells[a]] = true
				end
				looks += 1
				if looks % BATCH == 0 then
					task.wait()
				end
			end
		end
		surveys[key] = seen
		surveying[key] = nil
	end)
end

-- The cells that can be seen from a cell (the cell itself is not among them). Nil until the arena has been
-- looked at.
function Nav.seenFrom(self: any, index: number): { [number]: boolean }?
	local seen = surveys[self.key]
	return if seen then seen[index] else nil
end

function Nav.index(_: any, row: number, column: number): number
	return row * SIZE + column
end

function Nav.cellOf(_: any, index: number): Cell
	return { row = index // SIZE, column = index % SIZE }
end

-- The middle of a cell, on the street.
function Nav.middle(_: any, row: number, column: number): Vector3
	return (TownBuilder.cellCorner(row, column) * CFrame.new(CELL / 2, 0, CELL / 2)).Position
end

function Nav.place(self: any, index: number): Vector3
	return self:middle(index // SIZE, index % SIZE)
end

-- The cell a point in the world is over.
function Nav.at(self: any, point: Vector3): number
	local corner = TownBuilder.cellCorner(0, 0).Position
	local row = math.clamp(math.floor((point.Z - corner.Z) / CELL), 0, SIZE - 1)
	local column = math.clamp(math.floor((point.X - corner.X) / CELL), 0, SIZE - 1)
	return self:index(row, column)
end

function Nav.walkable(self: any, row: number, column: number): boolean
	local rect = self.rect
	if row < rect[1] or row > rect[3] or column < rect[2] or column > rect[4] then
		return false
	end
	return has(WALK, charAt(row, column))
end

-- Whether the bot can step straight from one cell to the one beside it (not slantwise).
local function open(self: any, row: number, column: number, toRow: number, toColumn: number): boolean
	if not self:walkable(toRow, toColumn) then
		return false
	end
	local from, to = charAt(row, column), charAt(toRow, toColumn)
	local fromRoom, toRoom = has(ROOM, from), has(ROOM, to)
	if fromRoom == toRoom then
		return true
	end
	-- A room has walls: in and out is through a door.
	return if fromRoom then from == DOOR else to == DOOR
end

-- The cells the bot can step to from a cell, each with how many studs the step is.
function Nav.steps(self: any, index: number): { { to: number, cost: number } }
	local row, column = index // SIZE, index % SIZE
	local found = {}
	for dr = -1, 1 do
		for dc = -1, 1 do
			if dr == 0 and dc == 0 then
				continue
			end
			local toRow, toColumn = row + dr, column + dc
			local can
			if dr == 0 or dc == 0 then
				can = open(self, row, column, toRow, toColumn)
			else
				-- Slantwise only across open ground: both ways round the corner must be open, and no wall in it.
				can = open(self, row, column, toRow, column)
					and open(self, row, column, row, toColumn)
					and open(self, toRow, column, toRow, toColumn)
					and open(self, row, toColumn, toRow, toColumn)
					and has(ROOM, charAt(row, column)) == has(ROOM, charAt(toRow, toColumn))
			end
			if can then
				local cost = if dr ~= 0 and dc ~= 0 then CELL * 1.4142 else CELL
				-- Wading is slow, in or out: the same both ways, so a way back is as long as the way there.
				if has(SLOW, charAt(toRow, toColumn)) or has(SLOW, charAt(row, column)) then
					cost *= SLOWED
				end
				table.insert(found, { to = self:index(toRow, toColumn), cost = cost })
			end
		end
	end
	return found
end

-- The walkable cell nearest a point: the one it is over, or the nearest round it.
function Nav.nearest(self: any, point: Vector3): number?
	local index = self:at(point)
	local row, column = index // SIZE, index % SIZE
	if self:walkable(row, column) then
		return index
	end
	local best: number?, bestFar = nil, math.huge
	for dr = -3, 3 do
		for dc = -3, 3 do
			if self:walkable(row + dr, column + dc) then
				local far = (self:middle(row + dr, column + dc) - point).Magnitude
				if far < bestFar then
					best, bestFar = self:index(row + dr, column + dc), far
				end
			end
		end
	end
	return best
end

-- How many studs of walking every cell is from `from` (a cell): the cells it cannot reach are not in it.
-- `most`: no further than that many studs. `shy`: cells to keep out of if there is another way; a step
-- that touches one counts for more.
function Nav.field(self: any, from: number, most: number?, shy: { [number]: boolean }?): { [number]: number }
	local far: { [number]: number } = { [from] = 0 }
	-- A heap of { cell, studs }, nearest first.
	local heap: { { number } } = { { from, 0 } }
	local function push(item: { number })
		table.insert(heap, item)
		local at = #heap
		while at > 1 and heap[at // 2][2] > heap[at][2] do
			heap[at // 2], heap[at] = heap[at], heap[at // 2]
			at //= 2
		end
	end
	local function pop(): { number }
		local top = heap[1]
		local last = table.remove(heap) :: { number }
		if #heap > 0 then
			heap[1] = last
			local at = 1
			while true do
				local least = at
				for _, child in { at * 2, at * 2 + 1 } do
					if child <= #heap and heap[child][2] < heap[least][2] then
						least = child
					end
				end
				if least == at then
					break
				end
				heap[at], heap[least] = heap[least], heap[at]
				at = least
			end
		end
		return top
	end
	while #heap > 0 do
		local item = pop()
		local cell, studs = item[1], item[2]
		if studs > far[cell] or (most and studs > most) then
			continue
		end
		for _, step in self:steps(cell) do
			local cost = step.cost
			if shy then
				cost *= ((if shy[cell] then SHY else 1) + (if shy[step.to] then SHY else 1)) / 2
			end
			local reach = studs + cost
			if not far[step.to] or reach < far[step.to] then
				far[step.to] = reach
				push({ step.to, reach })
			end
		end
	end
	return far
end

-- The way from one cell to another, as the cells to walk through after the first. Nil if there is none.
-- `shy`: cells to keep out of if there is another way.
function Nav.path(self: any, from: number, to: number, shy: { [number]: boolean }?): { number }?
	local far = self:field(to, nil, shy)
	if not far[from] then
		return nil
	end
	local way = {}
	local at = from
	while at ~= to do
		-- The next cell is the one from which the rest of the way is shortest.
		local best: number?, bestFar = nil, far[at]
		for _, step in self:steps(at) do
			local onward = far[step.to]
			if onward and onward < bestFar then
				best, bestFar = step.to, onward
			end
		end
		if not best then
			return nil
		end
		table.insert(way, best)
		at = best
	end
	return way
end

-- Whether a cell has something beside it that is not ground: a wall, a stall, a pillar. Somewhere to stand by.
function Nav.sheltered(self: any, index: number): boolean
	local row, column = index // SIZE, index % SIZE
	for _, side in { { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 } } do
		if not has(WALK, charAt(row + side[1], column + side[2])) then
			return true
		end
	end
	return false
end

return Nav
