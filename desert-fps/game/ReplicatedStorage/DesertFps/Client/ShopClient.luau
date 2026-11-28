--!strict
-- The player's side of the shop: what the server says their account is, and the asking. The server keeps the
-- credits and decides every purchase (ServerStorage Shop/Shop); the loadout menu shows it (Client/LoadoutMenu).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("DesertFps")

local ShopClient = {}

-- The player's account as the server last told it. `paid`: credits the round that just ended brought.
export type Account = {
	credits: number,
	open: boolean,
	ready: boolean,
	owned: { [string]: { [string]: boolean } },
	paid: number?,
}

local account: Account? = nil

local function remote(name: string): RemoteEvent
	return Shared:WaitForChild("Remotes"):WaitForChild(name) :: RemoteEvent
end

-- The player's account, or nil in practice, where there is no shop.
function ShopClient.account(): Account?
	return account
end

-- Asks to buy that: a "weapon", "armor", "utility", or an "attachment" for the weapon in `slot`.
function ShopClient.buy(kind: string, name: string, slot: string?)
	remote("Buy"):FireServer(kind, name, slot)
end

-- Says the player is done buying.
function ShopClient.ready()
	remote("Buy"):FireServer("ready")
end

-- `changed` is called whenever the server says something new about the account.
function ShopClient.start(changed: (account: Account?) -> ())
	remote("Shop").OnClientEvent:Connect(function(told: Account?)
		account = told
		changed(told)
	end)
end

return ShopClient
