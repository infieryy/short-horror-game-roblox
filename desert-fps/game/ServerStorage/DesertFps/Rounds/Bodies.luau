--!strict
-- Bodies. Server only: Roblox gives nobody a body here (Players.CharacterAutoLoads is off), because where
-- and when someone stands is decided by the lobby (Lobby/Lobby) and by their match (Rounds/Rounds). Both
-- ask here. A bot (Bot/Bot) is given one the same way.

local Players = game:GetService("Players")

local Bodies = {}

-- Seconds a body may take to arrive before whoever asked goes on without it.
local ARRIVE = 15
-- Studs a body stands above the ground it is put on.
local HOVER = 0.1

local arriving: { [any]: true } = {} -- those whose new body is on its way

-- Someone's body and its humanoid, if they have one that is alive and in the world.
function Bodies.living(who: any): (Model?, Humanoid?)
	local character = who.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if character and humanoid and humanoid.Health > 0 and character:IsDescendantOf(workspace) then
		return character, humanoid
	end
	return nil, nil
end

-- Gives someone a new body. With `at` it stands there (a place on the ground, looking along it); without,
-- where Roblox puts it (their RespawnLocation). `hold`: it cannot move until Bodies.release. Returns the body,
-- or nil if they have left or it did not arrive.
function Bodies.stand(who: any, at: CFrame?, hold: boolean?): Model?
	-- One body at a time: a second call waits for the first body to arrive.
	while arriving[who] do
		task.wait()
	end
	if who.Parent ~= Players then
		return nil
	end
	arriving[who] = true
	who.ReplicationFocus = nil
	local loaded = pcall(who.LoadCharacter, who)
	arriving[who] = nil
	local character = who.Character
	if not (loaded and character) then
		return nil
	end
	if at then
		local humanoid = character:WaitForChild("Humanoid", ARRIVE)
		local root = character:WaitForChild("HumanoidRootPart", ARRIVE)
		if not (humanoid and humanoid:IsA("Humanoid") and root and root:IsA("BasePart")) then
			return nil
		end
		root.Anchored = hold == true
		character:PivotTo(at * CFrame.new(0, humanoid.HipHeight + root.Size.Y / 2 + HOVER, 0))
		-- A player looks where their camera does, not where their body was turned: their screen turns the
		-- camera this way when it reads this (Client/RoundClient).
		character:SetAttribute("Facing", at.LookVector)
	end
	return character
end

-- Lets a body that was held go.
function Bodies.release(character: Model)
	local root = character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		root.Anchored = false
	end
end

-- Takes someone's body away. `focus`: what the world is loaded round for them from now on (someone who
-- watches a match has no body and looks at that).
function Bodies.take(who: any, focus: BasePart?)
	local character = who.Character
	if character then
		character:Destroy()
		who.Character = nil
	end
	who.ReplicationFocus = focus
end

Players.PlayerRemoving:Connect(function(player)
	arriving[player] = nil
end)

return Bodies
