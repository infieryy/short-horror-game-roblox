--!strict
-- Server side of the utility: who has how many charges, where a thrown dart goes and what it sees, where a
-- grenade bounces, whom a frag hurts and what it breaks, whom a flash blinds.
-- A client says "I throw this, from here, that way". The server checks the claim (alive, a charge left, the
-- throw starts at the thrower's head) and decides the rest itself: the flight, where the dart sticks, each
-- pulse and who it shows. Only the thrower is told who was seen.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Shared = ReplicatedStorage:WaitForChild("DesertFps")
local Config = require(Shared.Utility.UtilityConfig)
local Flight = require(Shared.Utility.Flight)
local WeaponConfig = require(Shared.Weapons.WeaponConfig)
local DesertFps = (ServerStorage :: any).DesertFps
local Breakable = require(DesertFps.Destruction.Breakable)
local Structure = require(DesertFps.Destruction.Structure)
local Combat = require(DesertFps.Combat.Combat)
local Fights = require(DesertFps.Combat.Fights)
local KitModels = require(DesertFps.Assets.KitModels)
local WeaponService = require(DesertFps.Weapons.WeaponService)

local UtilityService = {}

-- Asked when a player's body is made: how many charges of that utility they have. Nil, or answering nil: a
-- full set, and a used charge comes back after a while (practice). A number: that many, and none come back
-- (the shop: they were bought).
UtilityService.Supply = nil :: ((player: Player, name: string) -> number?)?
-- Called when a grenade is thrown, with who threw it, its name, the legs of its flight (Utility/Flight) and
-- where it will go off. (The bot, which has to see one coming.)
UtilityService.Thrown = {} :: { (by: any, name: string, legs: { Flight.Leg }, ends: Vector3) -> () }
-- Called with each pulse of a dart: whose it is, whom it saw, and where its eye is.
UtilityService.Seen = {} :: { (owner: any, seen: { Model }, eye: Vector3) -> () }
-- Called when a flash blinds someone: who, and for how many seconds.
UtilityService.Blinded = {} :: { (victim: Model, seconds: number) -> () }

-- The flight is worked out in steps this long.
local STEP = 1 / 60
-- A piece is modelled pointing along +X; this turns a frame that looks along a direction into the piece's.
local AIM = CFrame.Angles(0, math.pi / 2, 0)
-- Where a dart looks for someone: any of these in the clear and they are seen.
local SEEN_AT = { "Head", "UpperTorso", "HumanoidRootPart" }

-- Charges left, how many more are on their way back, and whether they were bought (none come back).
type Carried = { left: number, coming: number, bought: boolean }
type Device = { owner: Player, model: Model, stuckTo: BasePart, eye: Vector3, out: boolean }

local carried: { [Player]: { [string]: Carried } } = {}
local lastAsk: { [Player]: number } = {}
local devices: { [BasePart]: Device } = {}
local remotes: { [string]: RemoteEvent } = {}
local models: Folder -- what clients show in flight: one model for each utility's piece
local placed: Folder -- the darts that are stuck in the town
-- Moves on, for each thrower, every time what they threw is cleared away: a grenade of theirs thrown before
-- then never goes off.
local eras: { [any]: number } = {}

local function isFinite(v: Vector3): boolean
	return v.X == v.X and v.Y == v.Y and v.Z == v.Z and v.Magnitude < 1e6
end

local function tell(player: Player, name: string)
	local mine = carried[player] and carried[player][name]
	-- A bot (Bot/Bot) carries utility like a player, and has no client to tell.
	if mine and typeof(player) == "Instance" then
		remotes.UtilityState:FireClient(player, name, mine.left)
	end
end

-- What a dart flies through and sees past: bodies, and other darts.
local function world(): RaycastParams
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local ignore: { Instance } = Combat.all()
	table.insert(ignore, placed)
	params.FilterDescendantsInstances = ignore
	return params
end

-- Where something thrown from `origin` at `velocity` first meets the world: after how long, what it met and
-- where, and which way it was going. Nil if it meets nothing in time.
local function flight(origin: Vector3, velocity: Vector3, gravity: number, most: number): (number?, RaycastResult?, Vector3?)
	local params = world()
	local position, elapsed = origin, 0
	while elapsed < most do
		local after = velocity - Vector3.new(0, gravity * STEP, 0)
		local move = (velocity + after) / 2 * STEP
		local hit = workspace:Raycast(position, move, params)
		if hit then
			return elapsed + STEP * hit.Distance / move.Magnitude, hit, velocity.Unit
		end
		position, velocity, elapsed = position + move, after, elapsed + STEP
	end
	return nil, nil, nil
end

local burst: (owner: any, name: string, at: Vector3) -> ()

local function remove(device: Device)
	if device.out then
		return
	end
	device.out = true
	for part, other in devices do
		if other == device then
			devices[part] = nil
		end
	end
	device.model:Destroy()
end

-- One pulse: everyone else the dart has a clear line to, within its reach.
local function pulse(device: Device, what: any)
	local params = world()
	local seen: { Model } = {}
	local theirs = device.owner.Character
	for _, character in Combat.all() do
		local relation = Fights.relation(device.owner, character)
		if character == theirs or not character:IsA("Model") or relation == "friend" or relation == "apart" then
			continue
		end
		for _, name in SEEN_AT do
			local part = character:FindFirstChild(name)
			if part and part:IsA("BasePart") then
				local to = part.Position - device.eye
				if to.Magnitude <= what.Radius and not workspace:Raycast(device.eye, to, params) then
					table.insert(seen, character)
					break
				end
			end
		end
	end
	remotes.UtilityPulse:FireAllClients(device.eye)
	for _, heard in UtilityService.Seen do
		task.spawn(heard, device.owner, seen, device.eye)
	end
	if device.owner.Parent and typeof(device.owner) == "Instance" then
		remotes.Reveal:FireClient(device.owner, seen, what.Reveal)
	end
	for _, character in seen do
		local spotted = Players:GetPlayerFromCharacter(character)
		if spotted then
			remotes.Spotted:FireClient(spotted)
		end
	end
end

-- Stands the dart where it landed: its tip in the surface, leaning the way it came in.
local function stick(owner: Player, name: string, hit: RaycastResult, heading: Vector3)
	local what = (Config.Utilities :: any)[name]
	local source = models:FindFirstChild(what.Model) :: Instance
	local into = (heading - hit.Normal * 0.6).Unit
	local frame = CFrame.lookAlong(hit.Position, into) * AIM
	local model = Instance.new("Model")
	model.Name = name
	local device: Device = {
		owner = owner,
		model = model,
		stuckTo = hit.Instance,
		eye = frame * ((source:GetAttribute("Socket_eye") :: Vector3) * what.Size) + hit.Normal * 0.05,
		out = false,
	}
	for _, template in source:GetChildren() do
		if template:IsA("BasePart") then
			local part = template:Clone()
			part.Size *= what.Size
			part.CFrame = frame * CFrame.new((template:GetAttribute("Offset") :: Vector3) * what.Size)
			part.CanQuery = true -- so that it can be shot down
			part.CastShadow = true
			part.Parent = model
			devices[part] = device
			model.PrimaryPart = model.PrimaryPart or part
		end
	end
	-- Its light shows where it is, to friend and enemy alike.
	local lamp = Instance.new("Attachment")
	lamp.Parent = model.PrimaryPart
	lamp.WorldPosition = device.eye
	local light = Instance.new("PointLight")
	light.Color = Config.Look.Light
	light.Range = Config.Look.LightRange
	light.Brightness = 2
	light.Shadows = false
	light.Parent = lamp
	model.Parent = placed

	task.delay(what.Arm, function()
		for _ = 1, what.Pulses do
			-- A dart whose wall has come down goes with it.
			if device.out or not device.stuckTo:IsDescendantOf(workspace) then
				break
			end
			pulse(device, what)
			task.wait(what.Every)
		end
		task.wait(what.Linger)
		remove(device)
	end)
end

-- A frag goes off at `at`: it hurts whoever it has a clear line to, and takes apart the town round it.
local function blast(owner: any, what: any, at: Vector3)
	local from = at + Vector3.new(0, 1, 0) -- off the ground it lies on
	local params = world()
	for _, character in Combat.all() do
		local nearest: number? = nil
		for _, name in SEEN_AT do
			local part = character:FindFirstChild(name)
			if part and part:IsA("BasePart") then
				local to = part.Position - from
				if to.Magnitude <= what.Radius and not workspace:Raycast(from, to, params) then
					nearest = math.min(nearest or math.huge, to.Magnitude)
				end
			end
		end
		if nearest and character:IsA("Model") then
			local amount = what.Damage + (what.Edge - what.Damage) * nearest / what.Radius
			Combat.damage(character, amount, { attacker = owner, weapon = what.Title, zone = "body", from = from })
		end
	end
	local done: { [Model]: boolean } = {}
	for _, part in workspace:GetPartBoundsInRadius(from, what.Break) do
		local device = devices[part]
		local piece = Breakable.modelOf(part)
		if device then
			remove(device)
		elseif piece then
			if not done[piece] then
				done[piece] = true
				Breakable.blast(piece, from, what.Break)
			end
		else
			Structure.knock(part)
		end
	end
end

local function flat(v: Vector3): Vector3
	local level = Vector3.new(v.X, 0, v.Z)
	return if level.Magnitude > 1e-3 then level.Unit else Vector3.zAxis
end

-- A flash pops at `at`: whoever has a clear line to it is blinded, longer the nearer and the more they look
-- at it: the thrower and their own side too, but nobody outside their match. A body carries "BlindUntil"
-- (server time) for as long as it is.
local function blind(owner: any, what: any, at: Vector3)
	local params = world()
	local now = workspace:GetServerTimeNow()
	for _, character in Combat.all() do
		local head = character:FindFirstChild("Head")
		if not (head and head:IsA("BasePart") and character:IsA("Model")) or Fights.relation(owner, character) == "apart" then
			continue
		end
		local to = at - head.Position
		if to.Magnitude > what.Radius or workspace:Raycast(head.Position, to, params) then
			continue
		end
		local facing = flat(head.CFrame.LookVector):Dot(flat(to))
		local looked = if facing >= what.Front then 1 else math.max(what.Away, (facing + 1) / (what.Front + 1))
		local near = 1 - (1 - what.Far) * to.Magnitude / what.Radius
		local seconds = what.Blind * looked * near
		if seconds < what.Least then
			continue
		end
		character:SetAttribute("BlindUntil", math.max((character:GetAttribute("BlindUntil") :: number?) or 0, now + seconds))
		local victim = Players:GetPlayerFromCharacter(character)
		if victim then
			remotes.Blinded:FireClient(victim, seconds, what.Fade)
		end
		for _, heard in UtilityService.Blinded do
			task.spawn(heard, character, seconds)
		end
	end
end

-- A grenade's fuse has run out, at `at`.
function burst(owner: any, name: string, at: Vector3)
	local what = (Config.Utilities :: any)[name]
	remotes.UtilityBurst:FireAllClients(name, at)
	if what.Kind == "frag" then
		blast(owner, what, at)
	elseif what.Kind == "flash" then
		blind(owner, what, at)
	end
end

local function onUse(player: Player, name: unknown, origin: unknown, direction: unknown)
	if typeof(name) ~= "string" or typeof(origin) ~= "Vector3" or typeof(direction) ~= "Vector3" then
		return
	end
	if not isFinite(origin) or not isFinite(direction) or math.abs(direction.Magnitude - 1) > 0.01 then
		return
	end
	local what = (Config.Utilities :: any)[name]
	local mine = carried[player] and carried[player][name]
	local now = os.clock()
	if not (what and mine) or now - (lastAsk[player] or 0) < WeaponConfig.AskInterval then
		return
	end
	lastAsk[player] = now

	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local head = character and character:FindFirstChild("Head")
	if not (character and humanoid and humanoid.Health > 0 and head and head:IsA("BasePart")) then
		return
	end
	if mine.left < 1 then
		tell(player, name) -- the client thinks it has one left
		return
	end
	-- As for a shot: it starts at the thrower's head, and not on the far side of something from it.
	if (origin - head.Position).Magnitude > WeaponConfig.MaxOriginOffset then
		return
	end
	if workspace:Raycast(head.Position, origin - head.Position, world()) then
		return
	end
	-- Hands that throw do not shoot: the weapon is drawn again.
	if not WeaponService.lower(player, 0) then
		return
	end

	mine.left -= 1
	tell(player, name)
	if not mine.bought then
		mine.coming += 1
		task.delay(what.Recharge, function()
			if carried[player] and carried[player][name] == mine and mine.coming > 0 then
				mine.coming -= 1
				mine.left = math.min(what.Charges, mine.left + 1)
				tell(player, name)
			end
		end)
	end

	local velocity = direction.Unit * what.Speed
	if what.Kind ~= "dart" then
		-- A grenade: everyone is told the whole flight, and at its end what it does.
		local legs, ends = Flight.throw(origin, velocity, what, world())
		remotes.UtilityThrown:FireAllClients(name, origin, velocity, what.Fuse, legs)
		for _, heard in UtilityService.Thrown do
			task.spawn(heard, player, name, legs, ends)
		end
		local thrown = eras[player] or 0
		task.delay(what.Fuse, function()
			if (eras[player] or 0) == thrown then
				burst(player, name, ends)
			end
		end)
		return
	end
	local after, hit, heading = flight(origin, velocity, what.Gravity, what.FlightMost)
	-- Everyone sees it fly. Each client draws the flight itself from where it starts and how fast.
	remotes.UtilityThrown:FireAllClients(name, origin, velocity, after or what.FlightMost)
	if after and hit and heading then
		task.delay(after, function()
			if hit.Instance:IsDescendantOf(workspace) then
				stick(player, name, hit, heading)
			end
		end)
	end
end

-- Takes away every dart that is stuck in the town and every grenade in the air that one of `owners` threw.
function UtilityService.clear(owners: { any })
	local out: { [Device]: true } = {}
	for _, owner in owners do
		eras[owner] = (eras[owner] or 0) + 1
	end
	for _, device in devices do
		if table.find(owners, device.owner) then
			out[device] = true
		end
	end
	for device in out do
		remove(device)
	end
end

-- How many charges of that utility the player has left.
function UtilityService.count(player: Player, name: string): number
	local mine = carried[player] and carried[player][name]
	return if mine then mine.left else 0
end

-- One more charge of that utility for the player (bought), up to what it holds.
function UtilityService.add(player: Player, name: string)
	local mine = carried[player] and carried[player][name]
	if mine then
		mine.left = math.min((Config.Utilities :: any)[name].Charges, mine.left + 1)
		tell(player, name)
	end
end

-- At every spawn: a full set of charges, or what the player is supplied with (UtilityService.Supply).
local function stock(player: Player)
	local mine = {}
	for _, name in Config.Loadout do
		local supplied = if UtilityService.Supply then UtilityService.Supply(player, name) else nil
		mine[name] = { left = supplied or (Config.Utilities :: any)[name].Charges, coming = 0, bought = supplied ~= nil }
	end
	carried[player] = mine
	for _, name in Config.Loadout do
		tell(player, name)
	end
end

-- For test scripts (DevConfig.TestHooks): ServerStorage.DesertFps.DevUtility:Invoke(what, ...)
--   "throw", player, name, origin, direction   as if that player threw it (every check a throw goes through)
--   "burst", player, name, at                  that grenade of theirs goes off there, now
--   "flight", name, origin, direction          the legs a throw would fly, and where it would go off
-- For a bot: throws as a player's client asks to, checked the same way; and its charges when its body is made.
UtilityService.use = onUse
UtilityService.stock = stock

-- Whoever it was carries nothing any more (a bot that is gone).
function UtilityService.forget(who: any)
	carried[who] = nil
	lastAsk[who] = nil
end

function UtilityService.testHook()
	local hook = Instance.new("BindableFunction")
	hook.Name = "DevUtility"
	hook.OnInvoke = function(what: string, first: any, second: any, third: any, fourth: any): any
		if what == "throw" then
			onUse(first, second, third, fourth)
		elseif what == "burst" then
			burst(first, second, third)
		elseif what == "flight" then
			local thrown = (Config.Utilities :: any)[first]
			local legs, ends = Flight.throw(second, third.Unit * thrown.Speed, thrown, world())
			return { legs = legs, ends = ends }
		end
		return nil
	end
	hook.Parent = DesertFps
end

function UtilityService.start()
	models = Instance.new("Folder")
	models.Name = "UtilityModels"
	for _, what in Config.Utilities :: { [string]: any } do
		if not models:FindFirstChild(what.Model) then
			KitModels.view(what.Model, models)
		end
	end
	models.Parent = Shared

	placed = Instance.new("Folder")
	placed.Name = "Utilities"
	placed.Parent = workspace

	-- From a client: UseUtility. To clients: UtilityState (their charges), UtilityThrown and UtilityPulse
	-- (for everyone to see), Reveal (who the thrower's dart saw), Spotted (to whoever was seen).
	local folder = Shared:WaitForChild("Remotes")
	-- UtilityBurst (a grenade went off, for everyone to see), Blinded (to whoever a flash caught).
	for _, name in { "UseUtility", "UtilityState", "UtilityThrown", "UtilityPulse", "Reveal", "Spotted", "UtilityBurst", "Blinded" } do
		local remote = Instance.new("RemoteEvent")
		remote.Name = name
		remote.Parent = folder
		remotes[name] = remote
	end
	remotes.UseUtility.OnServerEvent:Connect(onUse)

	-- A shot or a slash that lands on a dart knocks it out.
	table.insert(WeaponService.Struck, function(part: BasePart): boolean
		local device = devices[part]
		if device then
			remove(device)
		end
		return device ~= nil
	end)

	local function onPlayer(player: Player)
		player.CharacterAdded:Connect(function()
			stock(player)
		end)
		if player.Character then
			stock(player)
		end
	end
	Players.PlayerAdded:Connect(onPlayer)
	for _, player in Players:GetPlayers() do
		onPlayer(player)
	end
	Players.PlayerRemoving:Connect(function(player)
		carried[player] = nil
		lastAsk[player] = nil
	end)
end

return UtilityService
