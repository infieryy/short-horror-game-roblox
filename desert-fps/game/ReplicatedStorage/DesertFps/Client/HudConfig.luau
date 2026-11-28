--!strict
-- How the screen reads: colours, type, the crosshair. Sizes are pixels on a screen 1080 high; the whole
-- display is scaled to the screen it is on, no smaller than SmallestScale.
return {
	ReferenceHeight = 1080,
	SmallestScale = 0.6,

	Ink = Color3.fromRGB(255, 246, 232), -- text and marks
	Shade = Color3.fromRGB(46, 30, 40), -- the line round them, so they read over bright plaster
	Accent = Color3.fromRGB(72, 196, 186), -- armor, and the weapon in hand: the town's turquoise
	Harm = Color3.fromRGB(232, 84, 76), -- being hit
	-- How see-through what is not the main thing is (captions, the weapons not in hand).
	Dim = 0.45,

	Font = Enum.Font.GothamBold,
	CaptionFont = Enum.Font.GothamMedium,
	Big = 56, -- health, rounds in the magazine
	Medium = 30, -- armor, rounds in reserve
	Small = 18, -- captions, weapon list, kill feed
	-- Pixels from the screen edge to the corner blocks.
	Edge = 56,

	-- Four lines round the middle of the screen. It does not move: where it points is where a first shot goes.
	Crosshair = { Gap = 5, Length = 9, Thickness = 2, Dot = false },
	-- Looking through an optic, the crosshair gives way to the optic's own mark: a red cross with a thin dark
	-- line round it, so it shows on bright plaster and on red cloth alike. Arm is how far each arm reaches
	-- from the middle and Thickness how wide it is; Outline is the dark line's width, OutlineTransparency
	-- how see-through it is.
	SightCross = {
		Arm = 10,
		Thickness = 2,
		Color = Color3.fromRGB(255, 40, 32),
		Outline = 1,
		OutlineColor = Color3.new(0, 0, 0),
		OutlineTransparency = 0.35,
	},
	-- A scope's view: the screen is black but for a round window, and the weapon is not drawn. Window is how
	-- wide the clear part is, as a share of the screen's height. Over Fuzz more (a share of the height too)
	-- the black comes in, in Steps rings. From is how far the weapon is raised (0 to 1) when the view starts
	-- to come in; it is all there at 1.
	Scope = { Window = 0.74, Fuzz = 0.1, Steps = 16, From = 0.8, Color = Color3.new(0, 0, 0) },
	-- Being hit tints the screen for this long, this strongly (0 is solid colour, 1 is nothing).
	HurtTime = 0.45,
	HurtTint = 0.72,
	-- Kills listed top right: how many, and how long each stays.
	FeedLines = 5,
	FeedTime = 6,
	-- The duel, top middle: the player's rounds, the clock, the other side's rounds, and a line under them.
	-- Top is pixels from the top edge, Gap between a score and the clock, Clock the width kept for the clock
	-- (so the scores do not shift as it counts).
	Duel = { Top = 34, Gap = 30, Clock = 120 },
	-- A round's banner ("ROUND 3", "ROUND WON"): its type size, and how far above the middle of the screen
	-- its foot is. A smaller line can stand under it.
	Banner = { Size = 84, Above = 110 },
	-- A word under the crosshair when something happens to the player ("SPOTTED") or for them ("2 REVEALED"):
	-- how far under, and how long it stays.
	Notice = { Below = 78, Time = 1.4 },

	-- The loadout (Client/LoadoutMenu). The panel: its width, the space inside it and between its rows, how
	-- round its corners are, how see-through it is (Panel) and how much of the scene behind it shows (Behind).
	-- Caption is the width kept for a socket's name. A choice: the space inside it and between two, and how
	-- see-through one that is not on the weapon is, left alone (Choice) and under the mouse (ChoiceUnder).
	Menu = {
		Width = 820,
		Padding = 32,
		Gap = 20,
		Corner = 6,
		Panel = 0.1,
		Behind = 0.55,
		Caption = 170,
		ChoicePadding = Vector2.new(16, 10),
		ChoiceGap = 8,
		Choice = 0.9,
		ChoiceUnder = 0.75,
		Hint = "B closes. Changing the weapon in hand draws it again.",
	},
}
