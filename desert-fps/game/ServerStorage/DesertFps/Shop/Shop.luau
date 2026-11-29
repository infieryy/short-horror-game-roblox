--!strict
-- The shop. Server only: it keeps every duelist's credits and what they have bought, and decides every
-- purchase. Prices and pay are ShopConfig.
--
-- A duelist has an account for the length of a match (Rounds opens and closes them); the accounts of one
-- match are a group, which is open for buying or not. Their kit is what they
-- carry into the next round: the weapon of each slot, what is on each weapon and what was bought for it,
-- their armor and their utility. The weapons and the utility ask for it when a body is made
-- (WeaponService.Outfit, UtilityService.Supply). Whoever is alive when a round ends keeps their kit as it
-- is then, armor and unused utility included; whoever is dead is back to ShopConfig.Start.
-- A player with no account is in practice: the weapons give them everything, free.
--
-- A client asks with the Buy remote: ("weapon" | "armor" | "utility" | "attachment", name, slot) or ("ready").
-- Each player is told their own account with the Shop remote, and nobody else's: nil for none, or
--   { credits, open (whether buying is allowed now), ready, owned (slot -> attachments bought for its
--     weapon), paid (credits the last round brought, when it has just ended) }.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("DesertFps")
local Config = require(Shared.Shop.ShopConfig)
local CombatConfig = require(Shared.Combat.CombatConfig)
local UtilityConfig = require(Shared.Utility.UtilityConfig)
local Attachments = require(Shared.Weapons.Attachments)
local DesertFps = script.Parent.Parent
local Combat = require(DesertFps.Combat.Combat)
local UtilityService = require(DesertFps.Utility.UtilityService)
local WeaponService = require(DesertFps.Weapons.WeaponService)

local Shop = {}

type Kit = {
	weapons: { [string]: string }, -- slot -> weapon
	attachments: { [string]: Attachments.Chosen }, -- slot -> what is on its weapon; the weapons change these
	owned: { [string]: { [string]: boolean } }, -- slot -> attachments bought for its weapon
	armor: number,
	utility: { [string]: number }, -- charges
}
type Account = {
	credits: number,
	kit: Kit,
	lost: number, -- rounds lost in a row
	ready: boolean,
	askedAt: number,
	group: Group,
}
-- The accounts of one match.
type Group = { open: boolean }
export type Result = "won" | "lost" | "drawn"

local accounts: { [Player]: Account } = {}
-- By what Rounds calls the match.
local groups: { [any]: Group } = {}
local remotes: { [string]: RemoteEvent } = {}

local function startKit(): Kit
	local kit: Kit = { weapons = {}, attachments = {}, owned = {}, armor = 0, utility = {} }
	for slot, weapon in Config.Start :: { [string]: string } do
		kit.weapons[slot] = weapon
		kit.attachments[slot] = {}
		kit.owned[slot] = {}
	end
	return kit
end

local function tell(player: Player, paid: number?)
	local account = accounts[player]
	-- A bot (Bot/Bot) has an account like a player's, and no client to tell of it.
	if typeof(player) ~= "Instance" or player.Parent ~= Players then
		return
	end
	remotes.Shop:FireClient(player, if account
		then { credits = account.credits, open = account.group.open, ready = account.ready, owned = account.kit.owned, paid = paid }
		else nil)
end

local function pay(account: Account, amount: number)
	account.credits = math.clamp(account.credits + amount, 0, Config.Credits.Most)
end

local function living(player: Player): Model?
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	return if character and humanoid and humanoid.Health > 0 then character else nil
end

local function entry(list: { any }, name: string): any
	for _, each in list do
		if each.Name == name then
			return each
		end
	end
	return nil
end

-- Takes the price off the account if it can pay. Returns whether it could.
local function charge(account: Account, price: number): boolean
	if account.credits < price then
		return false
	end
	account.credits -= price
	return true
end

-- One purchase. Returns whether it was made.
local function buy(player: Player, kind: string, name: string, slot: string?): boolean
	local account = accounts[player]
	local character = living(player)
	if not (account and character and account.group.open) then
		return false
	end
	local kit = account.kit
	if kind == "weapon" then
		local what = entry(Config.Weapons, name)
		if not what or kit.weapons[what.Slot] == name or not charge(account, what.Price) then
			return false
		end
		kit.weapons[what.Slot] = name
		kit.attachments[what.Slot] = {}
		kit.owned[what.Slot] = {}
		WeaponService.give(player, what.Slot, name, kit.attachments[what.Slot])
	elseif kind == "armor" then
		local what = entry(Config.Armor, name)
		local amount = (CombatConfig.Armor :: any)[name]
		local has = (character:GetAttribute("Armor") :: number?) or 0
		if not (what and amount) or has >= amount or not charge(account, what.Price) then
			return false
		end
		character:SetAttribute("Armor", amount)
		kit.armor = amount
	elseif kind == "utility" then
		local what = entry(Config.Utility, name)
		local theirs = (UtilityConfig.Utilities :: any)[name]
		if not (what and theirs) or UtilityService.count(player, name) >= theirs.Charges or not charge(account, what.Price) then
			return false
		end
		UtilityService.add(player, name)
		kit.utility[name] = UtilityService.count(player, name)
	elseif kind == "attachment" then
		local price = (Config.Attachments :: any)[name]
		local weapon = slot and kit.weapons[slot]
		local socket = weapon and Attachments.fits(weapon, name)
		if not (price and slot and socket) or kit.owned[slot][name] or not charge(account, price) then
			return false
		end
		kit.owned[slot][name] = true
		WeaponService.fit(player, slot, socket, name)
	else
		return false
	end
	return true
end

local function onBuy(player: Player, kind: unknown, name: unknown, slot: unknown)
	local account = accounts[player]
	local now = os.clock()
	if not account or now - account.askedAt < Config.AskInterval or typeof(kind) ~= "string" then
		return
	end
	account.askedAt = now
	if kind == "ready" then
		account.ready = account.group.open
	elseif typeof(name) == "string" and (slot == nil or typeof(slot) == "string") then
		buy(player, kind, name, slot :: string?)
	end
	tell(player) -- whatever came of it: the client shows what the server has
end

-- For a bot, which buys without a client: one purchase, as the Buy remote asks for one. Returns whether it
-- was made.
Shop.buy = buy

-- A bot is done buying.
function Shop.done(who: any)
	local account = accounts[who]
	if account then
		account.ready = account.group.open
	end
end

-- Someone's credits and kit, to read. Nil if they have no account.
function Shop.account(who: any): { credits: number, kit: Kit }?
	return accounts[who]
end

-- Whether someone can buy now.
function Shop.isOpen(who: any): boolean
	local account = accounts[who]
	return account ~= nil and account.group.open
end

-- Opens an account for each of a match's players: the starting credits and kit. `match` is whatever the
-- caller knows the match by.
function Shop.begin(match: any, players: { Player })
	local group: Group = { open = false }
	groups[match] = group
	for _, player in players do
		accounts[player] = { credits = Config.Credits.Start, kit = startKit(), lost = 0, ready = false, askedAt = 0, group = group }
		tell(player)
	end
end

-- Closes one account: they are out of their match.
function Shop.close(who: any)
	if accounts[who] then
		accounts[who] = nil
		tell(who)
	end
end

-- Closes every account of a match.
function Shop.finish(match: any)
	local group = groups[match]
	groups[match] = nil
	for player, account in accounts do
		if account.group == group then
			accounts[player] = nil
			tell(player)
		end
	end
end

-- Opens a match's shop for buying, or closes it. Opening it, nobody is ready yet.
function Shop.setOpen(match: any, on: boolean)
	local group = groups[match]
	if not group then
		return
	end
	group.open = on
	for player, account in accounts do
		if account.group == group then
			account.ready = false
			tell(player)
		end
	end
end

-- Whether every duelist of a match who is still in the game has said they are done buying.
function Shop.ready(match: any): boolean
	local group = groups[match]
	local any = false
	for player, account in accounts do
		if account.group == group and player.Parent == Players then
			any = true
			if not account.ready then
				return false
			end
		end
	end
	return any
end

-- A round is over. Everyone is paid for how it went for them, and their kit for the next round is settled:
-- as it is now for the living, the starting kit for the dead.
function Shop.settle(results: { [Player]: Result })
	local credits = Config.Credits
	for player, result in results do
		local account = accounts[player]
		if not account then
			continue
		end
		local amount = credits.Win
		if result == "won" then
			account.lost = 0
		elseif result == "lost" then
			amount = math.min(credits.Loss + credits.LossMore * account.lost, credits.LossMost)
			account.lost += 1
		else
			amount = credits.Loss
		end
		local before = account.credits
		pay(account, amount)

		local character = living(player)
		if character then
			account.kit.armor = (character:GetAttribute("Armor") :: number?) or 0
			for _, each in Config.Utility do
				account.kit.utility[each.Name] = UtilityService.count(player, each.Name)
			end
		else
			account.kit = startKit()
		end
		tell(player, account.credits - before)
	end
end

function Shop.start()
	-- From a client: Buy. To a client: Shop (their own account).
	local folder = Shared:WaitForChild("Remotes")
	for _, name in { "Buy", "Shop" } do
		local remote = Instance.new("RemoteEvent")
		remote.Name = name
		remote.Parent = folder
		remotes[name] = remote
	end
	remotes.Buy.OnServerEvent:Connect(onBuy)

	WeaponService.Outfit = function(player: Player): WeaponService.Outfit?
		local account = accounts[player]
		return if account
			then { weapons = account.kit.weapons, attachments = account.kit.attachments, armor = account.kit.armor }
			else nil
	end
	-- What is bought can be taken off and put back while the shop is open; nothing else goes on.
	WeaponService.MayAttach = function(player: Player, slot: string, _, name: string?): boolean
		local account = accounts[player]
		if not account then
			return true
		end
		return account.group.open and (name == nil or (account.kit.owned[slot] ~= nil and account.kit.owned[slot][name] == true))
	end
	UtilityService.Supply = function(player: Player, name: string): number?
		local account = accounts[player]
		return if account then account.kit.utility[name] or 0 else nil
	end

	table.insert(Combat.Died, function(victim, hit)
		local killer = hit.attacker
		local account = killer and accounts[killer]
		local dead = nil
		for each in accounts do
			if (each :: any).Character == victim then
				dead = each
			end
		end
		if killer and account and dead and dead ~= killer then
			pay(account, Config.Credits.Kill)
			tell(killer)
		end
	end)
	Players.PlayerRemoving:Connect(function(player)
		accounts[player] = nil
	end)
end

-- For test scripts (DevConfig.TestHooks): ServerStorage.DesertFps.DevShop:Invoke(what, ...)
--   "state", player               their credits, kit, whether they are ready, and whether the shop is open
--   "buy", player, kind, name, slot   as the Buy remote; returns whether it was bought
--   "ready"                       every duelist says they are done buying
--   "credits", player, amount     sets their credits
function Shop.testHook()
	local hook = Instance.new("BindableFunction")
	hook.Name = "DevShop"
	hook.OnInvoke = function(what: string, player: Player?, first: any, second: any, third: any): any
		local account = player and accounts[player]
		if what == "state" then
			return if account
				then { credits = account.credits, kit = account.kit, ready = account.ready, lost = account.lost, open = account.group.open }
				else { open = false }
		elseif what == "buy" and player then
			local bought = buy(player, first, second, third)
			tell(player)
			return bought
		elseif what == "ready" then
			for each, theirs in accounts do
				theirs.ready = theirs.group.open
				tell(each)
			end
		elseif what == "credits" and account and player then
			account.credits = first
			tell(player)
		end
		return nil
	end
	hook.Parent = DesertFps
end

return Shop
