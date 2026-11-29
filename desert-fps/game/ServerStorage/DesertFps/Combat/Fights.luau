--!strict
-- Who is fighting whom. Server only.
-- Several matches go on at once in different parts of the town (Rounds/Rounds), beside the lobby
-- (Lobby/Lobby), and what one player does must not reach into a match that is not theirs: a stray shot, a
-- flash seen from the next arena, a dart. Rounds enters every duelist here with their match and their side;
-- combat, the weapons and the utility ask what one fighter is to another.

local Players = game:GetService("Players")

local Fights = {}

-- What the one who did something is to the body it reached:
--   "self"    their own body, in a match
--   "foe"     the other side of their match
--   "friend"  their own side
--   "open"    a body that is nobody's (a target dummy), or something nobody did (a test)
--   "apart"   anything else: another match, the lobby
export type Relation = "self" | "foe" | "friend" | "open" | "apart"

type Place = { fight: any, side: string }

-- Players and bots (Bot/Bot), by themselves.
local places: { [any]: Place } = {}
-- Players who watch a match they are not in.
local watching: { [Player]: any } = {}

function Fights.enter(who: any, fight: any, side: string)
	places[who] = { fight = fight, side = side }
end

function Fights.leave(who: any)
	places[who] = nil
end

-- The match someone is in and their side of it; nil for anyone who is in none.
function Fights.of(who: any?): (any?, string?)
	local place = who and places[who]
	if place then
		return place.fight, place.side
	end
	return nil, nil
end

-- Whose body it is: a player, or a bot that is in a match.
function Fights.owner(character: Instance): any?
	local player = Players:GetPlayerFromCharacter(character)
	if player then
		return player
	end
	for who in places do
		if who.Character == character then
			return who
		end
	end
	return nil
end

function Fights.relation(by: any?, victim: Instance): Relation
	local theirs = Fights.owner(victim)
	if theirs == nil or by == nil then
		return "open"
	end
	local mine, their = places[by], places[theirs]
	if not (mine and their) or mine.fight ~= their.fight then
		return "apart"
	elseif by == theirs then
		return "self"
	end
	return if mine.side == their.side then "friend" else "foe"
end

-- Whether what `by` did can hurt that body.
function Fights.hurts(by: any?, victim: Instance): boolean
	local relation = Fights.relation(by, victim)
	return relation == "foe" or relation == "self" or relation == "open"
end

-- A player watches that match from outside it (nil: none).
function Fights.watch(player: Player, fight: any?)
	watching[player] = fight
end

-- The players who should be told what happens in a match: those in it and those who watch it. For nil,
-- everyone who is in no match and watches none.
function Fights.audience(fight: any?): { Player }
	local found = {}
	for _, player in Players:GetPlayers() do
		local place = places[player]
		local theirs = if place then place.fight else watching[player]
		if theirs == fight then
			table.insert(found, player)
		end
	end
	return found
end

Players.PlayerRemoving:Connect(function(player)
	places[player] = nil
	watching[player] = nil
end)

return Fights
