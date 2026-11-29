--!strict
-- The bot: a duelist the server plays, for someone who wants a duel and has nobody to fight. Server only.
--
-- To the rest of the game it is a player in all but being one: Rounds, the shop, the weapons and the utility
-- are handed a Bot where they would be handed a Player, and it answers to what they use of one (Name,
-- DisplayName, Character, Parent, LoadCharacter, SetAttribute). So it lives by the same rules: it buys from
-- the same shop with what the rounds pay it, its shots are the weapons' own shots with their recoil and
-- spread, checked as a player's are, and it throws the same utility.
--
-- What it knows:
--   the map    the plan's grid (Bot/Nav): where it can walk, where the enemy starts, where there is shelter
--   the enemy  only what it sees (in front of it, with nothing between), hears (running feet near by, shots
--              anywhere, placed roughly), is shown by its own dart, or learns by being hit. From that it keeps
--              one belief: where the enemy is, how old that is and how sure
-- What it does with it:
--   buys       the rifle when it can, armor, then utility; it saves for the rifle when saving gets it one
--   hunts      walks to where it believes the enemy is, by a way that keeps out of sight of that place for
--              as long as there is one, quietly once it is near, looking at where they would come from; throws a dart when it has lost them, a flash before it goes in, a frag at
--              where it knows them to be behind cover; shoots through a wall at someone its dart shows
--   fights     stands still to shoot, in bursts, pulling down against the climb; steps aside between
--              bursts; changes to the pistol on an empty rifle; breaks off to cover when badly hurt
--   holds      when it is ahead and time is short, it waits by shelter: time up is won on health
--   avoids     gets clear of a frag that lands near it, looks away from a flash, shoots a dart that sees it
-- BotConfig has every number, and how good it is at all of this.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("DesertFps")
local Ballistics = require(Shared.Weapons.Ballistics)
local Penetration = require(Shared.Weapons.Penetration)
local Flight = require(Shared.Utility.Flight)
local UtilityConfig = require(Shared.Utility.UtilityConfig)
local ShopConfig = require(Shared.Shop.ShopConfig)
local SoundConfig = require(Shared.Sound.SoundConfig)
local AnimationPlayer = require(Shared.Client.AnimationPlayer)
local DesertFps = script.Parent.Parent
local Config = require(script.Parent.BotConfig)
local Nav = require(script.Parent.Nav)
local DestructionConfig = require(DesertFps.Destruction.DestructionConfig)
local Combat = require(DesertFps.Combat.Combat)
local Shop = require(DesertFps.Shop.Shop)
local UtilityService = require(DesertFps.Utility.UtilityService)
local WeaponService = require(DesertFps.Weapons.WeaponService)

local Bot = {}
Bot.__index = Bot

-- What a round is to a bot: the arena's cells, who it fights, and where they start.
-- `state` is where the match says how far it has got (Rounds/Rounds lists its attributes).
-- `enemies` is everyone on the other side; the bot fights the nearest of them who is alive (`enemy`).
export type Round = { rect: { number }, enemy: any, enemies: { any }?, enemyHome: Vector3, state: Instance }
-- Where it believes the enemy is, and since when. `known`: it saw, heard or was told; otherwise it is a guess
-- (where they start, somewhere to look). `keep`: a guess is kept until then even when it is old, so that
-- the bot gets there to check it.
type Belief = { at: Vector3, when: number, known: boolean, keep: number? }

local Utilities = UtilityConfig.Utilities :: { [string]: any }
local EYE = Vector3.new(0, 4.5, 0) -- from the street to about where a head is
local LIMBS = { "Head", "UpperTorso", "LowerTorso" }

local bots: { any } = {}
local folder: Folder? = nil
local started = false

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function unit(v: Vector3, otherwise: Vector3): Vector3
	return if v.Magnitude > 1e-4 then v.Unit else otherwise
end

function Bot.is(what: any): boolean
	return type(what) == "table" and getmetatable(what) == Bot
end

-- The body of a fighter (a player or a bot) if it is alive: the model, its humanoid, root and head.
local function bodyOf(fighter: any): (Model?, Humanoid?, BasePart?, BasePart?)
	local character = fighter and fighter.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local head = character and character:FindFirstChild("Head")
	if character and humanoid and humanoid.Health > 0 and root and root:IsA("BasePart") and head and head:IsA("BasePart") then
		return character, humanoid, root, head
	end
	return nil, nil, nil, nil
end

-- What the bot's eyes and its throws pass through: bodies and what is thrown. `seeing`, bodies other than
-- its own are left in (for a shot that is to find one).
local function castParams(self: any, seeing: boolean?): RaycastParams
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local out: { Instance } = if seeing then { self.Character } else Combat.all()
	local thrown = workspace:FindFirstChild("Utilities")
	if thrown then
		table.insert(out, thrown)
	end
	params.FilterDescendantsInstances = out
	return params
end

local function clear(from: Vector3, to: Vector3, params: RaycastParams): boolean
	return workspace:Raycast(from, to - from, params) == nil
end

-- `skill` is a key of BotConfig.Skills; left out, it is BotConfig.Skill.
function Bot.new(name: string?, skill: string?)
	local self = setmetatable({}, Bot)
	self.Name = name or Config.Name
	self.DisplayName = self.Name
	self.Parent = Players -- it is "in the game" for as long as it exists
	self.Character = nil :: Model?
	self.attributes = {}
	self.skill = (Config.Skills :: any)[skill or Config.Skill] or (Config.Skills :: any)[Config.Skill]
	self.random = Random.new()
	self.round = nil :: Round?
	self.nav = nil :: any
	self.mind = {} :: any
	-- What it has done since it was made, for tests: shots fired, times stuck, and each utility thrown.
	self.did = { shots = 0, stuck = 0 } :: { [string]: number }
	table.insert(bots, self)
	return self
end

function Bot.SetAttribute(self: any, name: string, value: any)
	self.attributes[name] = value
end

function Bot.GetAttribute(self: any, name: string): any
	return self.attributes[name]
end

-- Told before each round what it is.
function Bot.brief(self: any, round: Round)
	self.round = round
	self.nav = Nav.new(round.rect)
	-- The arena is looked over once (the town is whole now), for what can be seen from where.
	self.nav:survey(castParams(self))
end

function Bot.Destroy(self: any)
	local at = table.find(bots, self)
	if at then
		table.remove(bots, at)
	end
	self.Parent = nil
	WeaponService.forget(self)
	UtilityService.forget(self)
	if self.Character then
		self.Character:Destroy()
		self.Character = nil
	end
end

-- ---------------------------------------------------------------- what it learns

-- The bot has it from a sound that the enemy is about there.
local function hear(self: any, at: Vector3)
	local mind = self.mind
	local _, _, root = bodyOf(self)
	if not root or mind.visible then
		return
	end
	local off = (at - root.Position).Magnitude * self.skill.Hearing
	local wrong = Vector3.new(self.random:NextNumber(-off, off), 0, self.random:NextNumber(-off, off))
	mind.belief = { at = at + wrong, when = os.clock(), known = true }
end

-- ---------------------------------------------------------------- buying

local function priceOf(kind: string, name: string): number?
	if kind == "attachment" then
		return (ShopConfig.Attachments :: any)[name]
	end
	local list = if kind == "weapon" then ShopConfig.Weapons elseif kind == "armor" then ShopConfig.Armor else ShopConfig.Utility
	for _, each in list :: { any } do
		if each.Name == name then
			return each.Price
		end
	end
	return nil
end

local function buy(self: any)
	local account = Shop.account(self)
	if not (account and Shop.isOpen(self)) then
		return
	end
	-- Without a rifle and short of one: what would buy it next round, even after a loss, is kept, unless
	-- that is out of reach whatever is kept.
	local rifle = priceOf("weapon", "rifle") or 0
	local keep = 0
	if not account.kit.weapons.primary and account.credits < rifle and account.credits + ShopConfig.Credits.Loss >= rifle then
		keep = rifle - ShopConfig.Credits.Loss
	end
	for _, want in Config.Wants do
		local price = priceOf(want[1], want[2])
		local now = Shop.account(self)
		if price and now and now.credits - price >= keep then
			Shop.buy(self, want[1], want[2], if want[1] == "attachment" then "primary" else nil)
		end
	end
	Shop.done(self)
end

-- ---------------------------------------------------------------- throwing

local function sampled(eye: Vector3, target: Vector3, yaws: { number }, pitches: { number }): { Vector3 }
	local toward = unit(flat(target - eye), Vector3.zAxis)
	local found = {}
	for _, yaw in yaws do
		local turned = CFrame.Angles(0, math.rad(yaw), 0) * toward
		for _, pitch in pitches do
			local lift = math.rad(pitch)
			table.insert(found, (turned * math.cos(lift) + Vector3.yAxis * math.sin(lift)).Unit)
		end
	end
	return found
end

-- The throw that lands a frag nearest `target`, if one lands near enough and not on the bot itself.
local function solveFrag(self: any, eye: Vector3, target: Vector3, params: RaycastParams): Vector3?
	local what = Utilities.frag
	local best: Vector3?, bestMiss = nil, Config.FragMiss
	for _, way in sampled(eye, target, { 0, 7, -7, 14, -14 }, { 6, 14, 22, 30, 40, 50 }) do
		local _, ends = Flight.throw(eye, way * what.Speed, what, params)
		local miss = (ends - target).Magnitude
		if miss < bestMiss and (ends - eye).Magnitude > what.Radius * 0.8 then
			best, bestMiss = way, miss
		end
	end
	return best
end

-- The throw that pops a flash where it can be seen from `target`, best of all where the bot cannot see it.
local function solveFlash(self: any, eye: Vector3, target: Vector3, params: RaycastParams): (Vector3?, Vector3?)
	local what = Utilities.flash
	local best: Vector3?, bestAt: Vector3?, bestScore = nil, nil, math.huge
	for _, way in sampled(eye, target, { 0, 10, -10, 22, -22, 36, -36 }, { 4, 12, 22, 34 }) do
		local _, ends = Flight.throw(eye, way * what.Speed, what, params)
		local far = (ends - target).Magnitude
		if far <= 60 and clear(ends, target, params) then
			local score = far + (if clear(eye, ends, params) then 40 else 0)
			if score < bestScore then
				best, bestAt, bestScore = way, ends, score
			end
		end
	end
	return best, bestAt
end

-- The throw that sticks a dart where it has a clear line to `target`, within its reach.
local function solveDart(self: any, eye: Vector3, target: Vector3, params: RaycastParams): Vector3?
	local what = Utilities.recon
	local asThrown = { Gravity = what.Gravity, Bounce = 0, Fuse = what.FlightMost }
	for _, way in sampled(eye, target, { 0, 15, -15, 30, -30, 50, -50 }, { 12, 24, 36, 48 }) do
		local legs = Flight.throw(eye, way * what.Speed, asThrown, params)
		local stuck = legs[2]
		if stuck then
			local sees = stuck.from + Vector3.new(0, 0.3, 0)
			if (sees - target).Magnitude <= what.Radius and clear(sees, target, params) then
				return way
			end
		end
	end
	return nil
end

-- Throws what is worth throwing now, if anything. Returns whether it threw.
local function throwSomething(self: any, belief: Belief, eye: Vector3, params: RaycastParams): boolean
	local mind = self.mind
	local now = os.clock()
	local age = now - belief.when
	local target = belief.at + EYE
	local far = (target - eye).Magnitude
	local function throw(name: string, way: Vector3)
		UtilityService.use(self, name, eye, way)
		mind.utilityAt = now
		self.did[name] = (self.did[name] or 0) + 1
	end
	if UtilityService.count(self, "frag") > 0 and belief.known and age <= Config.Fresh and far >= Config.FragNear and far <= Config.FragFar then
		local way = solveFrag(self, eye, belief.at + Vector3.new(0, 1, 0), params)
		if way then
			throw("frag", way)
			return true
		end
	end
	if UtilityService.count(self, "flash") > 0 and belief.known and age <= Config.Fresh * 2 and far <= Config.FlashFar and far > 14 then
		local way, pops = solveFlash(self, eye, target, params)
		if way and pops then
			throw("flash", way)
			-- Its own flash: it looks away until the pop, then goes in.
			mind.lookAway = { at = pops, till = now + Utilities.flash.Fuse + 0.1 }
			mind.rushUntil = now + Utilities.flash.Fuse + 2.5
			return true
		end
	end
	if UtilityService.count(self, "recon") > 0 and (age >= Config.DartAfter or not belief.known) and far <= Config.DartReach then
		local way = solveDart(self, eye, target, params)
		if way then
			throw("recon", way)
			return true
		end
	end
	-- Nothing to throw from here: look again in a moment, not on every thought.
	mind.utilityAt = now - Config.Between + 1.5
	return false
end

-- ---------------------------------------------------------------- where to go

-- The nearest cell the bot can walk to (within `reach` studs of walking) that `good` says is good.
local function nearestCell(self: any, from: Vector3, reach: number, good: (Vector3, number) -> boolean): Vector3?
	local nav = self.nav
	local start = nav:nearest(from)
	if not start then
		return nil
	end
	local best: Vector3?, bestFar = nil, math.huge
	for cell, far in nav:field(start, reach) do
		if far < bestFar then
			local middle = nav:place(cell)
			if good(middle, cell) then
				best, bestFar = middle, far
			end
		end
	end
	return best
end

-- Where to look for an enemy it has lost: where they start, then round the arena.
local function nextSearch(self: any, from: Vector3): Belief
	local mind = self.mind
	local nav = self.nav
	mind.searched = (mind.searched or 0) + 1
	local at = self.round.enemyHome
	if mind.searched > 1 then
		-- A cell far from here: the furthest of a few picked by chance.
		local start = nav:nearest(from)
		local field = if start then nav:field(start) else {}
		local cells = {}
		for cell in field do
			table.insert(cells, cell)
		end
		local bestFar = -1
		for _ = 1, math.min(6, #cells) do
			local cell = cells[self.random:NextInteger(1, #cells)]
			if field[cell] > bestFar then
				at, bestFar = nav:place(cell), field[cell]
			end
		end
	end
	return { at = at, when = os.clock(), known = false, keep = os.clock() + Config.Search }
end

-- Where to look while walking to `toward`: at it if it is in the open from here, else at the furthest of
-- the next cells of the way there that is.
local function lookAhead(self: any, eye: Vector3, toward: Vector3, params: RaycastParams): Vector3
	local nav = self.nav
	local point = toward + EYE
	if clear(eye, point, params) then
		return point
	end
	local from, to = nav:nearest(eye), nav:nearest(toward)
	local way = if from and to then nav:path(from, to) else nil
	local best = point
	if way then
		for index = 1, math.min(7, #way) do
			local spot = nav:place(way[index]) + EYE
			if clear(eye, spot, params) then
				best = spot
			else
				break
			end
		end
		if best == point and way[1] then
			best = nav:place(way[1]) + EYE
		end
	end
	return best
end

-- ---------------------------------------------------------------- thinking

local function think(self: any)
	local mind = self.mind
	local now = os.clock()
	local character, humanoid, root, head = bodyOf(self)
	local round = self.round :: Round?
	local held = WeaponService.held(self)
	if not (character and humanoid and root and head and round and held) then
		return
	end
	local roundState = round.state
	if round.enemies and #round.enemies > 1 then
		local nearest, nearestFar = nil, math.huge
		for _, each in round.enemies do
			local _, theirHumanoid, theirRoot = bodyOf(each)
			if theirHumanoid and theirRoot then
				local far = (theirRoot.Position - root.Position).Magnitude
				if far < nearestFar then
					nearest, nearestFar = each, far
				end
			end
		end
		round.enemy = nearest or round.enemy
	end
	local phase = roundState:GetAttribute("Phase")
	local skill = self.skill
	local eye = head.Position
	mind.wantFire, mind.target, mind.walk = false, nil, false
	mind.shy = nil
	if phase == "fight" and not mind.fightBegan then
		-- The fight begins: what it knows of the enemy is where they start, as of now.
		mind.fightBegan = now
		mind.utilityAt = now - Config.Between + 3
		-- It does not take the same way every round: it starts for one of the places the two would meet if
		-- both set off at once (as far from each start as from the other), picked by chance.
		local nav = self.nav
		local here, there = nav:nearest(root.Position), nav:nearest(round.enemyHome)
		if here and there then
			local mine, theirs = nav:field(here), nav:field(there)
			local fronts = {}
			for cell, far in mine do
				if theirs[cell] and math.abs(far - theirs[cell]) <= Config.Front then
					table.insert(fronts, cell)
				end
			end
			if #fronts > 0 then
				local front = fronts[self.random:NextInteger(1, #fronts)]
				-- Kept until it gets there: by then it will have seen or heard something, or it goes on to
				-- where they started.
				mind.belief = { at = nav:place(front), when = now, known = false, keep = now + mine[front] / 9 + 2 }
			end
		end
	end

	-- The weapon in its hands, as everyone sees it held.
	if mind.holding ~= held.name and self.animator then
		mind.holding = held.name
		pcall(self.animator.switch, self.animator, held.weapon.Animations, "Hold")
	end

	if phase == "ready" then
		-- At its spawn: it buys, a moment after the shop opens, and looks the way it will go.
		if mind.boughtFor ~= roundState:GetAttribute("Round") then
			mind.boughtFor = roundState:GetAttribute("Round")
			task.delay(self.random:NextNumber(1, 2.2), buy, self)
		end
		mind.goal, mind.face = nil, nil
		return
	elseif phase ~= "fight" then
		mind.goal, mind.face = nil, nil
		return
	end

	local theirs, theirHumanoid, theirRoot = bodyOf(round.enemy)
	local blind = ((character:GetAttribute("BlindUntil") :: number?) or 0) > workspace:GetServerTimeNow()
	local params = castParams(self)

	-- What it sees: the enemy, if they are in front of it (or very near) with nothing between.
	local seen: BasePart? = nil
	if theirs and not blind then
		for _, name in LIMBS do
			local limb = theirs:FindFirstChild(name)
			if limb and limb:IsA("BasePart") then
				local to = limb.Position - eye
				local inView = to.Magnitude <= Config.Near or mind.aim:Dot(to.Unit) >= math.cos(math.rad(Config.Sight))
				if inView and not workspace:Raycast(eye, to, params) then
					seen = limb
					break
				end
			end
		end
	end
	mind.visible = seen ~= nil
	if seen and theirs and theirRoot then
		if not mind.seenSince then
			mind.seenSince = now
			mind.goesHead = self.random:NextNumber() < skill.Head
			mind.offAt = 0
		end
		mind.belief = { at = theirRoot.Position - Vector3.new(0, 3, 0), when = now, known = true }
		mind.lastSeen = now
		mind.searched = 0
	else
		mind.seenSince = nil
		-- What it hears: feet that run, near by.
		if theirRoot and theirHumanoid and theirHumanoid.FloorMaterial ~= Enum.Material.Air then
			local speed = flat(theirRoot.AssemblyLinearVelocity).Magnitude
			if speed > SoundConfig.Footsteps.From and (theirRoot.Position - root.Position).Magnitude <= Config.Steps then
				hear(self, theirRoot.Position - Vector3.new(0, 3, 0))
			end
		end
	end

	-- A frag about to go off near it: nothing matters more than being somewhere else.
	local danger = mind.danger
	if danger and now < danger.till then
		if now >= danger.from then
			local reach = Utilities.frag.Radius + 3
			danger.to = danger.to
				or nearestCell(self, root.Position, 60, function(middle: Vector3): boolean
					return (middle - danger.at).Magnitude > reach or not clear(danger.at + Vector3.yAxis, middle + EYE, params)
				end)
			mind.goal = danger.to
			mind.face = if danger.to then danger.to + EYE else nil
			return
		end
	else
		mind.danger = nil
	end

	local weapon = held.weapon
	local gun = weapon.Kind == "gun"

	if seen and theirs then
		-- A fight. Where it means to hit: the head or the chest, off by what its aim is off by, which is
		-- less once it has been on the target a while.
		local far = (seen.Position - eye).Magnitude
		if now - mind.offAt > 0.35 then
			mind.offAt = now
			local settled = if now - mind.seenSince >= skill.Settle then skill.Settled else 1
			local reach = far * math.tan(math.rad(skill.Error * settled))
			mind.off = self.random:NextUnitVector() * self.random:NextNumber(0, reach)
		end
		local at = theirs:FindFirstChild(if mind.goesHead then "Head" else "UpperTorso")
		mind.face = (if at and at:IsA("BasePart") then at.Position else seen.Position) + mind.off
		mind.target = theirs
		mind.wantFire = now - mind.seenSince >= skill.Reaction

		if gun and held.magazine < 1 then
			-- Nothing in it: the other gun if that is loaded, else a reload out of sight.
			local other = nil
			for slot, each in held.slots do
				if slot ~= held.slot and each.gun and each.magazine > 0 then
					other = slot
				end
			end
			if other then
				WeaponService.equip(self, other)
			elseif not held.reloading then
				WeaponService.reload(self)
				if self.animator then
					pcall(self.animator.play, self.animator, "Reload", nil, weapon.Quicken and weapon.Quicken.Reload)
				end
			end
		end

		local hurt = humanoid.Health < Config.Retreat or (gun and held.magazine < 1 and held.reloading)
		if hurt and far > Config.Rush then
			-- Badly hurt, or with nothing to shoot: out of their sight.
			if not mind.coverAt or now - mind.coverAt > 1 then
				mind.coverAt = now
				local from = seen.Position
				mind.cover = nearestCell(self, root.Position, 48, function(middle: Vector3): boolean
					return not clear(from, middle + EYE, params)
				end)
			end
			mind.goal = mind.cover
		elseif far <= Config.Rush then
			-- Close: it keeps moving round them.
			if not mind.strafeTo or now >= mind.strafeUntil then
				local side = head.CFrame.RightVector * (if self.random:NextNumber() < 0.5 then 1 else -1)
				mind.strafeTo, mind.strafeUntil = root.Position + side * Config.Strafe * 1.5, now + 0.6
			end
			mind.goal = mind.strafeTo
		elseif now < mind.pauseUntil and mind.strafeTo then
			mind.goal = mind.strafeTo -- a step aside between bursts
		else
			mind.goal = nil -- still, to shoot straight
		end
		return
	end

	-- Nobody in sight.
	if blind then
		mind.goal, mind.face = nil, nil -- it stands where it is until it can see
		return
	end
	if gun and not held.reloading and held.reserve > 0 and held.magazine < weapon.Magazine * Config.ReloadBelow and now - mind.lastSeen > 1.2 then
		WeaponService.reload(self)
		if self.animator then
			pcall(self.animator.play, self.animator, "Reload", nil, weapon.Quicken and weapon.Quicken.Reload)
		end
	end
	if held.slot ~= "primary" and held.slots.primary and held.slots.primary.magazine + held.slots.primary.reserve > 0 and now - mind.lastSeen > 2 then
		WeaponService.equip(self, "primary")
	end

	-- A dart that has seen it: it shoots the dart out if it can see it.
	local spotted = mind.spotted
	if spotted and now - spotted.when < 4 and gun and held.magazine > 0 and clear(eye, spotted.eye, params) then
		mind.face, mind.wantFire, mind.goal = spotted.eye, true, nil
		return
	end

	local belief: Belief = mind.belief or { at = round.enemyHome, when = mind.fightBegan or now, known = false, keep = now + Config.Search }
	-- Its own dart shows them through a wall: it shoots through the wall if the weapon goes through it.
	if now < mind.revealedUntil and theirs and gun and held.magazine > 0 then
		local torso = theirs:FindFirstChild("UpperTorso")
		if torso and torso:IsA("BasePart") then
			local path = Penetration.trace(eye, (torso.Position - eye).Unit, weapon.Range, weapon.Pierce or 0, castParams(self, true))
			if path.body and path.body.Instance:IsDescendantOf(theirs) then
				mind.face, mind.target, mind.wantFire, mind.goal = torso.Position, theirs, true, nil
				return
			end
		end
	end
	if now - mind.utilityAt >= Config.Between and held.ready and throwSomething(self, belief, eye, params) then
		return
	end

	-- It goes to where it believes they are; if it gets there and they are not, or the belief is old, it
	-- looks somewhere else.
	local far = flat(belief.at - root.Position).Magnitude
	local old = now - belief.when > Config.Trust and now > (belief.keep or 0)
	if old or (far < 10 and now - belief.when > 1) then
		belief = nextSearch(self, root.Position)
		mind.belief = belief
		far = flat(belief.at - root.Position).Magnitude
	end
	local rushing = now < mind.rushUntil
	-- Ahead on what it has left against what it has taken off them, with the clock running down: it waits.
	local left = (roundState:GetAttribute("Until") :: number) - workspace:GetServerTimeNow()
	local mine = humanoid.Health + ((character:GetAttribute("Armor") :: number?) or 0)
	local ahead = mind.dealt > 0 and mine > 125 - mind.dealt + 15
	if ahead and left < 50 and not rushing then
		mind.holdAt = mind.holdAt or nearestCell(self, root.Position, 30, function(_, cell: number): boolean
			return self.nav:sheltered(cell)
		end)
		mind.goal = mind.holdAt
	else
		mind.holdAt = nil
		mind.goal = belief.at
		mind.walk = not rushing and far < Config.Sneak and now - mind.lastSeen > Config.Quiet
		-- It comes at the place from out of its sight, unless it is going in behind a flash.
		local there = self.nav:nearest(belief.at)
		mind.shy = if there and not rushing then self.nav:seenFrom(there) else nil
		mind.shyOf = if mind.shy then there else nil
	end
	if not mind.lookAt or now - mind.lookAt > 0.4 then
		mind.lookAt = now
		mind.look = lookAhead(self, eye, belief.at, params)
	end
	mind.face = mind.look
end

-- ---------------------------------------------------------------- doing

local function shoot(self: any, now: number, humanoid: Humanoid, root: BasePart, eye: Vector3)
	local mind = self.mind
	local held = WeaponService.held(self)
	if not (held and held.ready and mind.face) then
		return
	end
	local weapon = held.weapon
	if weapon.Kind ~= "gun" or held.magazine < 1 or now < mind.pauseUntil then
		return
	end
	local interval = if weapon.Auto then weapon.FireInterval else weapon.FireInterval * 1.7
	if now - mind.lastShot < interval then
		return
	end
	local want = unit(mind.face - eye, mind.aim)
	local far = (mind.face - eye).Magnitude
	if math.deg(math.acos(math.clamp(mind.aim:Dot(want), -1, 1))) > Config.OnTarget then
		return
	end
	local speed = flat(root.AssemblyLinearVelocity).Magnitude
	if far > Config.Rush and speed > weapon.RunSpeed * 0.35 then
		return -- still moving: the shot would go anywhere
	end
	local recoil = weapon.Recoil
	if recoil and now - mind.lastShot > recoil.Reset then
		mind.spray = 0
	end
	if mind.burstLeft <= 0 then
		for _, burst in Config.Bursts do
			if far <= burst[1] then
				mind.burstLeft = self.random:NextInteger(burst[2], burst[3])
				break
			end
		end
	end
	local up, right = Ballistics.recoil(weapon, mind.spray, false)
	local stray = Ballistics.spread(weapon, {
		speed = speed / weapon.RunSpeed,
		airborne = humanoid.FloorMaterial == Enum.Material.Air,
		walking = mind.walk,
		aiming = false,
		spray = mind.spray,
	})
	-- It pulls down against the climb as far as it is able.
	local kept = 1 - self.skill.Control
	local way = Ballistics.direction(CFrame.lookAlong(eye, mind.aim), up * kept, right * kept, stray, self.random)
	WeaponService.fire(self, eye, way, mind.target)
	self.did.shots += 1
	if self.animator then
		pcall(self.animator.play, self.animator, "Fire")
	end
	mind.spray += 1
	mind.lastShot = now
	mind.burstLeft -= 1
	if mind.burstLeft <= 0 then
		mind.pauseUntil = now + (if recoil then recoil.Reset else 0.3) + Config.BurstPause
		local side = CFrame.lookAlong(Vector3.zero, flat(mind.aim)).RightVector * (if self.random:NextNumber() < 0.5 then 1 else -1)
		mind.strafeTo, mind.strafeUntil = root.Position + side * Config.Strafe, mind.pauseUntil
	end
	if mind.spotted and not mind.target then
		mind.spotted.shots = (mind.spotted.shots or 0) + 1
		if mind.spotted.shots >= 3 then
			mind.spotted = nil
		end
	end
end

local function act(self: any, dt: number)
	local mind = self.mind
	local now = os.clock()
	local _, humanoid, root, head = bodyOf(self)
	if not (humanoid and root and head and self.nav) then
		return
	end
	local nav = self.nav
	local eye = head.Position
	if not mind.aimed then
		-- It starts looking the way Rounds stood it.
		mind.aim, mind.aimed = root.CFrame.LookVector, true
	end

	if not root.Anchored then
		if not mind.owned then
			mind.owned = pcall(root.SetNetworkOwner, root, nil)
		end
		if mind.walking ~= mind.walk then
			mind.walking = mind.walk
			WeaponService.stance(self, mind.walk, false)
		end
		local goal: Vector3? = mind.goal
		if goal then
			local from, to = nav:nearest(root.Position), nav:nearest(goal)
			local shyOf = if mind.shy then mind.shyOf else nil
			if from and to and (to ~= mind.wayTo or shyOf ~= mind.wayShy or mind.repath) then
				mind.way, mind.wayTo, mind.wayAt, mind.repath = nav:path(from, to, mind.shy), to, 1, false
				mind.wayShy = shyOf
			end
			local way = mind.way
			local next: Vector3 = goal
			if way then
				while mind.wayAt <= #way and flat(nav:place(way[mind.wayAt]) - root.Position).Magnitude < Config.Reach do
					mind.wayAt += 1
				end
				if mind.wayAt <= #way then
					next = nav:place(way[mind.wayAt])
				end
			end
			humanoid:MoveTo(Vector3.new(next.X, root.Position.Y, next.Z))
			-- Stuck on something the plan does not show: a jump, and another way from where it is now.
			if not mind.stuckAt or flat(root.Position - mind.stuckFrom).Magnitude > Config.Stuck then
				mind.stuckAt, mind.stuckFrom = now, root.Position
			elseif now - mind.stuckAt > Config.StuckTime and flat(next - root.Position).Magnitude > Config.Reach then
				humanoid.Jump = true
				mind.stuckAt, mind.repath = now, true
				self.did.stuck += 1
			end
		else
			humanoid:MoveTo(root.Position)
			mind.stuckAt = nil
		end
	end

	-- Its aim turns toward where it means to look, no faster than it can; its body turns with it.
	local wanted = if mind.face then unit(mind.face - eye, mind.aim) else mind.aim
	local away = mind.lookAway
	if away and now < away.till then
		wanted = unit(eye - away.at, mind.aim)
	end
	local angle = math.acos(math.clamp(mind.aim:Dot(wanted), -1, 1))
	local step = math.rad(self.skill.Turn) * dt
	mind.aim = if angle <= step then wanted else unit(mind.aim:Lerp(wanted, step / angle), wanted)
	-- (Turned by a constraint: a body whose frame is set by hand every frame does not walk.)
	local level = flat(mind.aim)
	if level.Magnitude > 0.05 and self.turn then
		self.turn.CFrame = CFrame.lookAlong(Vector3.zero, level)
	end

	if mind.wantFire and not (away and now < away.till) then
		shoot(self, now, humanoid, root, eye)
	end
end

-- ---------------------------------------------------------------- its body

function Bot.LoadCharacter(self: any)
	if self.Character then
		self.Character:Destroy()
		self.Character = nil
	end
	local looks = Instance.new("HumanoidDescription")
	for _, part in { "Head", "LeftArm", "RightArm" } do
		(looks :: any)[part .. "Color"] = Config.Skin
	end
	for _, part in { "Torso", "LeftLeg", "RightLeg" } do
		(looks :: any)[part .. "Color"] = Config.Cloth
	end
	local model = Players:CreateHumanoidModelFromDescription(looks, Enum.HumanoidRigType.R15)
	if self.Parent ~= Players then
		model:Destroy() -- sent away while its body was being made
		return
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid") :: Humanoid
	local root = model:FindFirstChild("HumanoidRootPart") :: BasePart
	model.Name = self.Name
	humanoid.DisplayName = self.Name
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	humanoid.AutoRotate = false
	-- Held still for the countdown and then let go, a body takes itself for knocked over and lies three
	-- seconds getting up. It cannot be knocked over.
	humanoid:SetStateEnabled(Enum.HumanoidStateType.FallingDown, false)
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Ragdoll, false)
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			part.CollisionGroup = DestructionConfig.CharacterGroup
		end
	end
	if not folder then
		local made = Instance.new("Folder")
		made.Name = Config.Folder
		made.Parent = workspace
		folder = made
	end
	-- Out of everyone's way until Rounds stands it at its spawn.
	root.Anchored = true
	model:PivotTo(CFrame.new(0, -200, 0))
	model.Parent = folder
	self.Character = model

	-- What turns it to face where it aims.
	local pivot = Instance.new("Attachment")
	pivot.Parent = root
	local turn = Instance.new("AlignOrientation")
	turn.Mode = Enum.OrientationAlignmentMode.OneAttachment
	turn.Attachment0 = pivot
	turn.MaxTorque = 1e7
	turn.MaxAngularVelocity = 40
	turn.Responsiveness = 100
	turn.CFrame = root.CFrame.Rotation
	turn.Parent = root
	self.turn = turn

	local animator = humanoid:FindFirstChildOfClass("Animator") or Instance.new("Animator", humanoid)
	local sets = {}
	for _, each in (require(Shared.Weapons.WeaponConfig).Weapons :: { [string]: any }) do
		table.insert(sets, each.Animations)
	end
	local made, player = pcall(AnimationPlayer.new, animator, sets)
	self.animator = if made then player else nil

	local now = os.clock()
	self.mind = {
		aim = Vector3.zAxis,
		visible = false,
		lastSeen = 0,
		spray = 0,
		lastShot = 0,
		burstLeft = 0,
		pauseUntil = 0,
		strafeUntil = 0,
		off = Vector3.zero,
		offAt = 0,
		utilityAt = now,
		revealedUntil = 0,
		rushUntil = 0,
		dealt = 0,
		boughtFor = self.mind and self.mind.boughtFor,
	}
	WeaponService.arm(self, model)
	UtilityService.stock(self)

	-- It thinks a few times a second and acts every frame, for as long as this body lives.
	local thinkAt = 0
	local living: RBXScriptConnection
	living = RunService.Heartbeat:Connect(function(dt: number)
		if self.Character ~= model or humanoid.Health <= 0 or not model.Parent then
			living:Disconnect()
			return
		end
		local at = os.clock()
		if at >= thinkAt then
			thinkAt = at + Config.Think
			think(self)
		end
		act(self, dt)
	end)
end

-- ---------------------------------------------------------------- what the game tells every bot

local function each(visit: (bot: any, mind: any) -> ())
	for _, bot in bots do
		if bot.Character and bot.round then
			visit(bot, bot.mind)
		end
	end
end

-- For test scripts (DevConfig.TestHooks): ServerStorage.DesertFps.DevBot:Invoke("state") gives, for each
-- bot, where it is, what it has, and what it thinks.
function Bot.testHook()
	local hook = Instance.new("BindableFunction")
	hook.Name = "DevBot"
	hook.OnInvoke = function(): any
		local told = {}
		for _, bot in bots do
			local mind = bot.mind
			local character, humanoid, root = bodyOf(bot)
			local held = WeaponService.held(bot)
			local account = Shop.account(bot)
			table.insert(told, {
				name = bot.Name,
				alive = character ~= nil,
				at = root and root.Position,
				health = humanoid and humanoid.Health,
				armor = character and character:GetAttribute("Armor"),
				weapon = held and held.name,
				magazine = held and held.magazine,
				credits = account and account.credits,
				kit = account and account.kit.weapons,
				utility = { recon = UtilityService.count(bot, "recon"), flash = UtilityService.count(bot, "flash"), frag = UtilityService.count(bot, "frag") },
				visible = mind.visible,
				goal = mind.goal,
				walk = mind.walk,
				belief = mind.belief and mind.belief.at,
				beliefAge = mind.belief and os.clock() - mind.belief.when,
				dealt = mind.dealt,
				did = bot.did,
			})
		end
		return told
	end
	hook.Parent = DesertFps
end

-- Listens to the game for what a bot can learn from. Call once.
function Bot.start()
	if started then
		return
	end
	started = true
	-- A shot is heard anywhere, unless the weapon hides it: then only near by.
	table.insert(WeaponService.Fired, function(by: any, origin: Vector3, silent: boolean)
		each(function(bot)
			local _, _, root = bodyOf(bot)
			if bot.round.enemy == by and root and (not silent or (origin - root.Position).Magnitude < 60) then
				hear(bot, origin - Vector3.new(0, 4.5, 0))
			end
		end)
	end)
	table.insert(Combat.Hurt, function(victim: Model, amount: number, hit: any)
		each(function(bot, mind)
			if victim == bot.Character and hit.attacker ~= bot then
				-- Hit: it knows where from.
				if not mind.visible then
					mind.belief = { at = hit.from - Vector3.new(0, 4.5, 0), when = os.clock(), known = true }
				end
			elseif hit.attacker == bot and victim == bot.round.enemy.Character then
				mind.dealt += amount
			end
		end)
	end)
	table.insert(UtilityService.Thrown, function(by: any, name: string, _, ends: Vector3)
		local what = Utilities[name]
		each(function(bot, mind)
			local _, _, root = bodyOf(bot)
			if not root then
				return
			end
			local now = os.clock()
			local wait = if by == bot then 0 else bot.skill.Reaction
			if what.Kind == "frag" and (ends - root.Position).Magnitude < what.Radius + Config.Clear then
				mind.danger = { at = ends, from = now + wait, till = now + what.Fuse + 0.2 }
			elseif what.Kind == "flash" and by ~= bot and (ends - root.Position).Magnitude < what.Radius then
				task.delay(wait, function()
					mind.lookAway = { at = ends, till = now + what.Fuse + 0.15 }
				end)
			end
		end)
	end)
	table.insert(UtilityService.Seen, function(owner: any, seen: { Model }, eye: Vector3)
		each(function(bot, mind)
			local theirs = bot.round.enemy.Character
			if owner == bot and theirs and table.find(seen, theirs) then
				bot.did.revealed = (bot.did.revealed or 0) + 1
				local root = theirs:FindFirstChild("HumanoidRootPart")
				if root and root:IsA("BasePart") then
					mind.belief = { at = root.Position - Vector3.new(0, 3, 0), when = os.clock(), known = true }
					mind.revealedUntil = os.clock() + Utilities.recon.Reveal
				end
			elseif owner ~= bot and bot.Character and table.find(seen, bot.Character) then
				mind.spotted = { eye = eye, when = os.clock() }
			end
		end)
	end)
	table.insert(UtilityService.Blinded, function(victim: Model)
		each(function(bot, mind)
			-- The enemy cannot see: now is the time to go in.
			if victim == bot.round.enemy.Character then
				mind.rushUntil = os.clock() + 2.5
			end
		end)
	end)
end

return Bot
