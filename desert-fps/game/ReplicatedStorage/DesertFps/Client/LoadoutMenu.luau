--!strict
-- The loadout, and in a match the shop: what is on the weapon in hand and what else could be, and what there
-- is to buy. A row for each socket of the weapon that something fits, with a choice for each thing that fits
-- and one for nothing. In a match there are rows above those for a weapon, armor and utility, every choice
-- reads its price until it is bought, and the credits and a READY button stand in the panel's corners.
-- It only shows and asks: a choice calls `pick` or `buy`, and the weapons and the server decide what comes of it.
-- While it shows the mouse is free, and a click beside the panel closes it.

local UserInputService = game:GetService("UserInputService")

local AttachmentConfig = require(script.Parent.Parent.Weapons.AttachmentConfig)
local Attachments = require(script.Parent.Parent.Weapons.Attachments)
local WeaponConfig = require(script.Parent.Parent.Weapons.WeaponConfig)
local CombatConfig = require(script.Parent.Parent.Combat.CombatConfig)
local UtilityConfig = require(script.Parent.Parent.Utility.UtilityConfig)
local ShopConfig = require(script.Parent.Parent.Shop.ShopConfig)
local Config = require(script.Parent.HudConfig)
local Hud = require(script.Parent.Hud)

local LoadoutMenu = {}
LoadoutMenu.__index = LoadoutMenu

local Menu = Config.Menu
local Words = ShopConfig.Words

-- What the menu needs to know of the player's account to be a shop (nil: practice, everything is free).
export type Shop = {
	credits: number,
	ready: boolean,
	owned: { [string]: boolean }, -- attachments bought for the weapon in hand
	carried: { [string]: boolean }, -- weapons the player has
	armor: number,
	utility: { [string]: number }, -- charges left
}

-- How a choice stands: "on" is had or fitted, "off" can be chosen, "dim" cannot (no credits for it).
type Standing = "on" | "off" | "dim"

local function padding(target: Instance, x: number, y: number)
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft, pad.PaddingRight = UDim.new(0, x), UDim.new(0, x)
	pad.PaddingTop, pad.PaddingBottom = UDim.new(0, y), UDim.new(0, y)
	pad.Parent = target
end

local function list(target: Instance, direction: Enum.FillDirection, gap: number): UIListLayout
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = direction
	layout.Padding = UDim.new(0, gap)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = target
	return layout
end

-- 2900 as "2,900".
local function money(amount: number): string
	local text = tostring(math.floor(amount))
	local grouped = string.gsub(string.reverse(text), "(%d%d%d)", "%1,")
	return (string.gsub(string.reverse(grouped), "^,", ""))
end
LoadoutMenu.money = money

local function keyName(key: Enum.KeyCode): string
	local name = UserInputService:GetStringForKeyCode(key)
	return if name == "" then key.Name else name
end

-- `gui`: the display's own ScreenGui, so the menu is scaled with it. `pick(socket, name)`: the player chose
-- that attachment for that socket, or nothing for it (no name). `close()`: the player clicked beside the
-- panel. `buy(kind, name)`: the player wants to buy that ("weapon", "armor", "utility" or "attachment").
-- `ready()`: the player is done buying.
function LoadoutMenu.new(
	gui: ScreenGui,
	pick: (socket: string, name: string?) -> (),
	close: () -> (),
	buy: (kind: string, name: string) -> (),
	ready: () -> ()
)
	local self = setmetatable({}, LoadoutMenu)
	self.pick = pick
	self.buy = buy
	self.shown = false
	self.hint = Menu.Hint

	local root = Instance.new("Frame")
	root.Name = "Loadout"
	root.BackgroundTransparency = 1
	root.Size = UDim2.fromScale(1, 1)
	root.ZIndex = 10
	root.Visible = false

	-- Everything behind is dimmed. A button that is Modal frees the mouse while it shows.
	local behind = Instance.new("TextButton")
	behind.Text = ""
	behind.AutoButtonColor = false
	behind.Modal = true
	behind.AnchorPoint = Vector2.new(0.5, 0.5)
	behind.Position = UDim2.fromScale(0.5, 0.5)
	behind.Size = UDim2.fromScale(1 / Config.SmallestScale, 1 / Config.SmallestScale)
	behind.BackgroundColor3 = Config.Shade
	behind.BackgroundTransparency = Menu.Behind
	behind.BorderSizePixel = 0
	behind.Activated:Connect(close)
	behind.Parent = root

	local panel = Instance.new("Frame")
	panel.Active = true -- a click on the panel is not a click beside it
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromOffset(Menu.Width, 0)
	panel.AutomaticSize = Enum.AutomaticSize.Y
	panel.BackgroundColor3 = Config.Shade
	panel.BackgroundTransparency = Menu.Panel
	panel.BorderSizePixel = 0
	padding(panel, Menu.Padding, Menu.Padding)
	list(panel, Enum.FillDirection.Vertical, Menu.Gap)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, Menu.Corner)
	corner.Parent = panel
	panel.Parent = root

	local heading = Instance.new("Frame")
	heading.BackgroundTransparency = 1
	heading.Size = UDim2.fromScale(1, 0)
	heading.AutomaticSize = Enum.AutomaticSize.Y
	heading.LayoutOrder = 0
	local names = Instance.new("Frame")
	names.BackgroundTransparency = 1
	names.AutomaticSize = Enum.AutomaticSize.XY
	list(names, Enum.FillDirection.Vertical, 2)
	self.title = Hud.label(names, Config.Medium, Config.Font, Enum.TextXAlignment.Left)
	self.under = Hud.label(names, Config.Small, Config.CaptionFont, Enum.TextXAlignment.Left)
	self.under.TextTransparency = Config.Dim
	self.under.LayoutOrder = 1
	names.Parent = heading
	-- The credits, in the corner across from the title. Only in a match.
	self.credits = Hud.label(heading, Config.Medium, Config.Font, Enum.TextXAlignment.Right)
	self.credits.AnchorPoint = Vector2.new(1, 0)
	self.credits.Position = UDim2.fromScale(1, 0)
	self.credits.TextColor3 = Config.Accent
	heading.Parent = panel

	self.rows = Instance.new("Frame")
	self.rows.BackgroundTransparency = 1
	self.rows.Size = UDim2.fromScale(1, 0)
	self.rows.AutomaticSize = Enum.AutomaticSize.Y
	self.rows.LayoutOrder = 1
	list(self.rows, Enum.FillDirection.Vertical, Menu.Gap)
	self.rows.Parent = panel

	-- What the choice under the mouse does, or how to leave.
	self.about = Hud.label(panel, Config.Small, Config.CaptionFont, Enum.TextXAlignment.Left)
	self.about.TextTransparency = Config.Dim
	self.about.LayoutOrder = 2
	self.about.Text = self.hint
	-- Done buying, under everything. Only in a match.
	local done = Instance.new("TextButton")
	done.AutoButtonColor = false
	done.LayoutOrder = 3
	done.AutomaticSize = Enum.AutomaticSize.XY
	done.BorderSizePixel = 0
	done.Font = Config.Font
	done.TextSize = Config.Small
	done.Text = `{Words.Ready}   {keyName(ShopConfig.ReadyKey)}`
	padding(done, Menu.ChoicePadding.X, Menu.ChoicePadding.Y)
	local round = Instance.new("UICorner")
	round.CornerRadius = UDim.new(0, Menu.Corner)
	round.Parent = done
	done.Activated:Connect(ready)
	done.Parent = panel
	self.done = done

	root.Parent = gui
	self.root = root
	return self
end

-- A choice in a row: what it reads, what the line under the panel says of it, how it stands, and what a
-- click on it does (nothing, if nothing is given).
local function choice(self: any, parent: Instance, order: number, text: string, about: string, standing: Standing, act: (() -> ())?)
	local on = standing == "on"
	local button = Instance.new("TextButton")
	button.LayoutOrder = order
	button.AutoButtonColor = false
	button.AutomaticSize = Enum.AutomaticSize.XY
	button.BorderSizePixel = 0
	button.Font = Config.Font
	button.TextSize = Config.Small
	button.Text = text
	-- What is had or on the weapon is the town's turquoise; the rest wait, pale.
	button.BackgroundColor3 = if on then Config.Accent else Config.Ink
	button.BackgroundTransparency = if on then 0 else Menu.Choice
	button.TextColor3 = if on then Config.Shade else Config.Ink
	button.TextTransparency = if standing == "dim" then Config.Dim else 0
	padding(button, Menu.ChoicePadding.X, Menu.ChoicePadding.Y)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, Menu.Corner)
	corner.Parent = button
	button.MouseEnter:Connect(function()
		self.about.Text = about
		if standing == "off" then
			button.BackgroundTransparency = Menu.ChoiceUnder
		end
	end)
	button.MouseLeave:Connect(function()
		self.about.Text = self.hint
		if standing == "off" then
			button.BackgroundTransparency = Menu.Choice
		end
	end)
	if act then
		button.Activated:Connect(act)
	end
	button.Parent = parent
end

-- A row: a caption, and a frame for its choices.
local function row(self: any, order: number, caption: string): Frame
	local frame = Instance.new("Frame")
	frame.BackgroundTransparency = 1
	frame.Size = UDim2.fromScale(1, 0)
	frame.AutomaticSize = Enum.AutomaticSize.Y
	frame.LayoutOrder = order
	local name = Hud.label(frame, Config.Small, Config.CaptionFont, Enum.TextXAlignment.Left)
	name.AutomaticSize = Enum.AutomaticSize.None
	name.Size = UDim2.fromOffset(Menu.Caption, Config.Small + 2 * Menu.ChoicePadding.Y) -- as tall as a choice
	name.TextYAlignment = Enum.TextYAlignment.Center
	name.TextTransparency = Config.Dim
	name.Text = caption
	local choices = Instance.new("Frame")
	choices.BackgroundTransparency = 1
	choices.Position = UDim2.fromOffset(Menu.Caption, 0)
	choices.Size = UDim2.new(1, -Menu.Caption, 0, 0)
	choices.AutomaticSize = Enum.AutomaticSize.Y
	list(choices, Enum.FillDirection.Horizontal, Menu.ChoiceGap).Wraps = true
	choices.Parent = frame
	frame.Parent = self.rows
	return choices
end

-- A thing to buy: bought it stands "on"; otherwise it reads its price, and can be bought if there are the
-- credits for it.
local function forSale(self: any, parent: Instance, order: number, title: string, about: string, price: number, had: boolean, shop: Shop, kind: string, name: string)
	if had then
		choice(self, parent, order, title, about, "on")
	elseif shop.credits >= price then
		choice(self, parent, order, `{title}   {money(price)}`, about, "off", function()
			self.buy(kind, name)
		end)
	else
		choice(self, parent, order, `{title}   {money(price)}`, about, "dim")
	end
end

-- Shows the loadout of a weapon. `weapon`: its numbers as it is fitted (Attachments.build). `shop`: the
-- player's account in a match; nil in practice, where there is nothing to buy and everything fits for free.
function LoadoutMenu.show(self: any, weapon: any, shop: Shop?)
	self.rows:ClearAllChildren()
	list(self.rows, Enum.FillDirection.Vertical, Menu.Gap)
	local title = string.upper(weapon.Title)
	self.title.Text = if shop then Words.Title else title
	self.under.Text = if shop then "" else "ATTACHMENTS"
	self.under.Visible = shop == nil
	self.credits.Text = if shop then `{Words.Credits}   {money(shop.credits)}` else ""
	self.hint = if shop then string.format(Words.Hint, "B") else Menu.Hint
	self.about.Text = self.hint
	self.done.Visible = shop ~= nil
	if shop then
		self.done.BackgroundColor3 = if shop.ready then Config.Accent else Config.Ink
		self.done.BackgroundTransparency = if shop.ready then 0 else Menu.Choice
		self.done.TextColor3 = if shop.ready then Config.Shade else Config.Ink
	end

	if shop then
		local weapons = row(self, -30, Words.Weapons)
		for index, each in ShopConfig.Weapons :: { any } do
			local theirs = (WeaponConfig.Weapons :: any)[each.Name]
			forSale(self, weapons, index, string.upper(theirs.Title), each.About, each.Price, shop.carried[each.Name] == true, shop, "weapon", each.Name)
		end
		local armor = row(self, -20, Words.Armor)
		for index, each in ShopConfig.Armor :: { any } do
			local amount = (CombatConfig.Armor :: any)[each.Name]
			forSale(self, armor, index, `{string.upper(each.Name)} {amount}`, each.About, each.Price, shop.armor >= amount, shop, "armor", each.Name)
		end
		local utility = row(self, -10, Words.Utility)
		for index, each in ShopConfig.Utility :: { any } do
			local theirs = (UtilityConfig.Utilities :: any)[each.Name]
			local left = shop.utility[each.Name] or 0
			forSale(self, utility, index, `{string.upper(theirs.Title)} {left}/{theirs.Charges}`, each.About, each.Price, left >= theirs.Charges, shop, "utility", each.Name)
		end
		-- What follows is for the weapon in hand.
		local heading = Hud.label(self.rows, Config.Small, Config.CaptionFont, Enum.TextXAlignment.Left)
		heading.LayoutOrder = -1
		heading.Text = `{title} ATTACHMENTS`
	end

	local rows = 0
	for order, socket in AttachmentConfig.Sockets do
		local names = {}
		for name in AttachmentConfig.Attachments :: { [string]: any } do
			if Attachments.fits(weapon.Name, name) == socket then
				table.insert(names, name)
			end
		end
		if #names == 0 then
			continue
		end
		table.sort(names)
		rows += 1

		local choices = row(self, order, string.upper(socket))
		local on = weapon.Attached[socket]
		choice(self, choices, 0, "NONE", "Nothing on this socket.", if on == nil then "on" else "off", function()
			self.pick(socket, nil)
		end)
		for index, name in names do
			local what = (AttachmentConfig.Attachments :: any)[name]
			local label = string.upper(what.Title)
			if on == name then
				choice(self, choices, index, label, what.About, "on")
			elseif not shop or shop.owned[name] then
				choice(self, choices, index, label, what.About, "off", function()
					self.pick(socket, name)
				end)
			else
				forSale(self, choices, index, label, what.About, (ShopConfig.Attachments :: any)[name], false, shop, "attachment", name)
			end
		end
	end
	if rows == 0 then
		local none = Hud.label(self.rows, Config.Small, Config.CaptionFont, Enum.TextXAlignment.Left)
		none.LayoutOrder = 99
		none.Text = `Nothing goes on the {string.lower(weapon.Title)}.`
	end

	self.root.Visible = true
	self.shown = true
end

function LoadoutMenu.hide(self: any)
	self.root.Visible = false
	self.shown = false
end

return LoadoutMenu
