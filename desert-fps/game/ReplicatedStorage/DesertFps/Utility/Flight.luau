--!strict
-- How a thrown grenade flies: an arc that bounces off what it meets until its fuse runs out. The server works
-- the flight out once, as legs (UtilityService), and tells everyone; each client draws the grenade along them
-- (Client/UtilityClient). The bot works one out before it throws, to see where a throw would end (Bot/).

local Flight = {}

-- From `t` seconds after the throw the grenade is at `from`, moving at `velocity`, until the next leg begins.
-- `rest`: it lies still from then on.
export type Leg = { t: number, from: Vector3, velocity: Vector3, rest: boolean? }

-- The flight is worked out in steps this long.
local STEP = 1 / 60
-- Studs a grenade is set back from what it bounced off, so the next step does not start inside it.
local CLEAR = 0.15
-- Slower than this (studs a second) after a bounce off something it can lie on, it stays there.
local SETTLE = 6

-- The flight of a grenade thrown from `origin` at `velocity`: `what` gives its Gravity, how much of its speed
-- a bounce leaves (Bounce) and how long its fuse is (Fuse). Returns its legs and where it is when the fuse
-- runs out.
function Flight.throw(origin: Vector3, velocity: Vector3, what: any, params: RaycastParams): ({ Leg }, Vector3)
	local legs: { Leg } = { { t = 0, from = origin, velocity = velocity } }
	local position, elapsed = origin, 0
	while elapsed < what.Fuse do
		local after = velocity - Vector3.new(0, what.Gravity * STEP, 0)
		local move = (velocity + after) / 2 * STEP
		local hit = workspace:Raycast(position, move, params)
		if hit then
			local normal = hit.Normal
			local into = after:Dot(normal)
			local bounced = (after - 2 * into * normal) * what.Bounce
			local landed = elapsed + STEP * hit.Distance / math.max(move.Magnitude, 1e-6)
			position = hit.Position + normal * CLEAR
			if normal.Y > 0.6 and bounced.Magnitude < SETTLE then
				table.insert(legs, { t = landed, from = position, velocity = Vector3.zero, rest = true })
				return legs, position
			end
			velocity = bounced
			table.insert(legs, { t = landed, from = position, velocity = velocity })
			elapsed = landed
		else
			position, velocity, elapsed = position + move, after, elapsed + STEP
		end
	end
	return legs, Flight.at(legs, what.Gravity, what.Fuse)
end

-- Where a grenade on those legs is `t` seconds after the throw.
function Flight.at(legs: { Leg }, gravity: number, t: number): Vector3
	local leg = legs[1]
	for index = 2, #legs do
		if legs[index].t > t then
			break
		end
		leg = legs[index]
	end
	if leg.rest then
		return leg.from
	end
	local since = t - leg.t
	return leg.from + leg.velocity * since - Vector3.new(0, gravity * since * since / 2, 0)
end

return Flight
