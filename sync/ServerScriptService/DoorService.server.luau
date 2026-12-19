--!strict
-- Doors (server): tap the prompt to swing a door open (away from whoever opened it) or shut.
-- Works for every anchored part tagged "Door" shaped like the house door: knob near local -X,
-- hinge along the local +X edge. Duplicated doors work automatically.
-- DoorClient draws the swing; the server only decides it and sets the final position.
-- Also tells the monster when it is going through a doorway ("Ducking" attribute).
-- Parts tagged "MonsterPassage" (the painting) are openings the monster walks and ducks straight
-- through. Optional number attribute PassageDepth: extra studs to stay ducked on each side.

local CONFIG = {
	DOOR_TAG = "Door",
	PASSAGE_TAG = "MonsterPassage",
	OPEN_ANGLE = 95, -- degrees
	SWING_TIME = 0.3, -- seconds
	PROMPT_DISTANCE = 16, -- studs away the button can be tapped from
	DISTANCE_SLACK = 6, -- extra studs allowed by the server check (lag)
	KNOB_OFFSET = Vector3.new(-2.4, -0.6, 0), -- where the button sits, in shut-door space

	MONSTER_NAME = "Monster",
	MONSTER_OPENS_DOORS = true, -- false: closed doors stop the monster
	MONSTER_OPEN_DISTANCE = 7, -- studs from the door when it throws it open
	STUN_ATTRIBUTE = "Stunned",

	-- Ducking: starts this far before the door, ends this far after it
	DUCK_ATTRIBUTE = "Ducking",
	DUCK_APPROACH = 7,
	DUCK_LEAVE = 2.5,
	DUCK_LINGER = 0.35, -- seconds it stays down after that (it pauses briefly when re-pathing)
	DOORWAY_HALF_WIDTH = 4, -- sideways distance from the doorway centre that counts as in it
	SIDE_APPROACH = 9, -- how far to the side it can be and still be seen heading in

	-- Doors never physically touch the monster; it is stopped by MONSTER_OPENS_DOORS = false only
	DOOR_GROUP = "Door",
	MONSTER_GROUP = "Monster",
	PASSAGE_GROUP = "MonsterPassage", -- solid to players as before, never to the monster
}

local CollectionService = game:GetService("CollectionService")
local PhysicsService = game:GetService("PhysicsService")
local RunService = game:GetService("RunService")

type Door = {
	part: BasePart,
	closed: CFrame, -- position when shut; also the doorway's position
	prompt: ProximityPrompt,
	angle: number, -- current/target angle in degrees, 0 = shut
	swinging: boolean,
}

local doors: { [BasePart]: Door } = {}

PhysicsService:RegisterCollisionGroup(CONFIG.DOOR_GROUP)
PhysicsService:RegisterCollisionGroup(CONFIG.MONSTER_GROUP)
PhysicsService:RegisterCollisionGroup(CONFIG.PASSAGE_GROUP)
PhysicsService:CollisionGroupSetCollidable(CONFIG.PASSAGE_GROUP, CONFIG.MONSTER_GROUP, false)
PhysicsService:CollisionGroupSetCollidable(CONFIG.DOOR_GROUP, CONFIG.MONSTER_GROUP, not CONFIG.MONSTER_OPENS_DOORS)

local function doorCFrame(door: Door, angle: number): CFrame
	local hinge = CFrame.new(door.part.Size.X / 2, 0, 0)
	return door.closed * hinge * CFrame.Angles(0, math.rad(angle), 0) * hinge:Inverse()
end

local function characterInside(part: BasePart): boolean
	for _, other in workspace:GetPartsInPart(part) do
		local model = other:FindFirstAncestorOfClass("Model")
		if model and model:FindFirstChildOfClass("Humanoid") then
			return true
		end
	end
	return false
end

local function swing(door: Door, angle: number)
	if door.swinging or door.angle == angle then
		return
	end
	door.swinging = true
	door.angle = angle
	local part = door.part
	part.CanCollide = false
	door.prompt.Enabled = false
	part:SetAttribute("DoorAngle", angle) -- DoorClient animates to this

	task.delay(CONFIG.SWING_TIME, function()
		part.CFrame = doorCFrame(door, angle)
		door.prompt.ActionText = if angle == 0 then "Open" else "Close"
		door.prompt.Enabled = true
		door.swinging = false
		-- Solid again only once nobody is standing in it
		while part.Parent and not door.swinging and characterInside(part) do
			task.wait(0.1)
		end
		if not door.swinging then
			part.CanCollide = true
		end
	end)
end

-- Opens away from `from`, whichever side of the door that is
local function openAwayFrom(door: Door, from: Vector3)
	local side = door.closed:PointToObjectSpace(from).Z
	-- A positive angle moves the knob edge toward local +Z
	swing(door, if side > 0 then -CONFIG.OPEN_ANGLE else CONFIG.OPEN_ANGLE)
end

local function registerDoor(inst: Instance)
	if not inst:IsA("BasePart") or doors[inst] or not inst:IsDescendantOf(workspace) then
		return
	end
	local part = inst :: BasePart
	part.Anchored = true
	part.CollisionGroup = CONFIG.DOOR_GROUP

	local attachment = Instance.new("Attachment")
	attachment.Name = "DoorPromptAttachment"

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "DoorPrompt"
	prompt.ObjectText = "Door"
	prompt.ActionText = "Open"
	prompt.HoldDuration = 0 -- tap, not hold
	prompt.MaxActivationDistance = CONFIG.PROMPT_DISTANCE
	prompt.RequiresLineOfSight = false
	prompt.Parent = attachment
	-- Stays in the doorway instead of swinging with the door, so closing reaches as far as opening
	attachment.Parent = workspace.Terrain
	attachment.WorldPosition = part.CFrame * CONFIG.KNOB_OFFSET

	-- Let pathfinding plan routes through closed doors, since the monster opens them
	local modifier = Instance.new("PathfindingModifier")
	modifier.Label = "Door"
	modifier.PassThrough = CONFIG.MONSTER_OPENS_DOORS
	modifier.Parent = part

	local door: Door = { part = part, closed = part.CFrame, prompt = prompt, angle = 0, swinging = false }
	doors[part] = door
	part:SetAttribute("ClosedCFrame", part.CFrame)
	part:SetAttribute("SwingTime", CONFIG.SWING_TIME)
	part:SetAttribute("DoorAngle", 0)

	prompt.Triggered:Connect(function(player)
		local char = player.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		local root = char and char:FindFirstChild("HumanoidRootPart")
		if not hum or hum.Health <= 0 or not root or not root:IsA("BasePart") then
			return
		end
		if (root.Position - attachment.WorldPosition).Magnitude > CONFIG.PROMPT_DISTANCE + CONFIG.DISTANCE_SLACK then
			return
		end
		if door.angle == 0 then
			openAwayFrom(door, root.Position)
		else
			swing(door, 0)
		end
	end)
	part.Destroying:Connect(function()
		doors[part] = nil
		attachment:Destroy()
	end)
end

for _, inst in CollectionService:GetTagged(CONFIG.DOOR_TAG) do
	registerDoor(inst)
end
CollectionService:GetInstanceAddedSignal(CONFIG.DOOR_TAG):Connect(registerDoor)

-- Passages: the tagged part faces along its local Z; its model's other parts (the frame) let the
-- monster through too
local passages: { [BasePart]: { closed: CFrame, halfWidth: number, depth: number } } = {}

local function registerPassage(inst: Instance)
	if not inst:IsA("BasePart") or passages[inst] or not inst:IsDescendantOf(workspace) then
		return
	end
	local part = inst :: BasePart
	local model = part:FindFirstAncestorOfClass("Model")
	local parts: { Instance } = if model and model ~= workspace then model:GetDescendants() else { part }
	for _, d in parts do
		if d:IsA("BasePart") then
			d.CollisionGroup = CONFIG.PASSAGE_GROUP
			local modifier = Instance.new("PathfindingModifier")
			modifier.Label = "MonsterPassage"
			modifier.PassThrough = true
			modifier.Parent = d
		end
	end
	passages[part] = {
		closed = part.CFrame,
		halfWidth = part.Size.X / 2,
		depth = (part:GetAttribute("PassageDepth") :: number?) or 0,
	}
	part.Destroying:Connect(function()
		passages[part] = nil
	end)
end

for _, inst in CollectionService:GetTagged(CONFIG.PASSAGE_TAG) do
	registerPassage(inst)
end
CollectionService:GetInstanceAddedSignal(CONFIG.PASSAGE_TAG):Connect(registerPassage)

------------------------------------------------------------------------
-- Monster: throw doors open, duck through doorways
------------------------------------------------------------------------
local monster = workspace:WaitForChild(CONFIG.MONSTER_NAME) :: Model
local monsterRoot = monster:WaitForChild("HumanoidRootPart") :: BasePart
local monsterHumanoid = monster:WaitForChild("Humanoid") :: Humanoid

for _, d in monster:GetDescendants() do
	if d:IsA("BasePart") then
		d.CollisionGroup = CONFIG.MONSTER_GROUP
	end
end
monster:SetAttribute(CONFIG.DUCK_ATTRIBUTE, false)
local lastDuckReason = -math.huge

-- Is the monster heading through this opening, and is it close enough that it must be ducked?
local function checkOpening(closed: CFrame, halfWidth: number, depth: number): (boolean, boolean, number)
	local pos = closed:PointToObjectSpace(monsterRoot.Position)
	local distance = math.abs(pos.Z)
	local sideReach = halfWidth + CONFIG.SIDE_APPROACH - CONFIG.DOORWAY_HALF_WIDTH
	if distance > CONFIG.DUCK_APPROACH + depth or math.abs(pos.X) > sideReach or math.abs(pos.Y) > 12 then
		return false, false, distance
	end
	-- Strolling past along the wall doesn't count. Either its next walk target is in or beyond the
	-- opening, or its current course crosses it.
	local function crosses(step: Vector3): boolean
		if step.Z * pos.Z >= 0 then
			return false
		end
		return math.abs(pos.X + step.X * distance / math.abs(step.Z)) < halfWidth
	end
	local target = closed:PointToObjectSpace(monsterHumanoid.WalkToPoint)
	local velocity = closed:VectorToObjectSpace(monsterRoot.AssemblyLinearVelocity)
	local approaching = (target.Z * pos.Z < 0 and crosses(target - pos))
		or (math.abs(target.X) < halfWidth and math.abs(target.Z) < CONFIG.DUCK_LEAVE)
		or (math.abs(velocity.Z) > 2 and crosses(velocity))
	local inside = distance < CONFIG.DUCK_LEAVE + depth and math.abs(pos.X) < halfWidth
	return approaching, inside or approaching, distance
end

RunService.Heartbeat:Connect(function()
	if monsterHumanoid.Health <= 0 then
		return
	end
	local stunned = monster:GetAttribute(CONFIG.STUN_ATTRIBUTE) == true
	for _, door in doors do
		local approaching, mustDuck, distance = checkOpening(door.closed, CONFIG.DOORWAY_HALF_WIDTH, 0)
		if mustDuck then
			lastDuckReason = os.clock()
		end
		if
			CONFIG.MONSTER_OPENS_DOORS
			and approaching
			and not stunned
			and door.angle == 0
			and distance < CONFIG.MONSTER_OPEN_DISTANCE
		then
			openAwayFrom(door, monsterRoot.Position)
		end
	end
	for _, passage in passages do
		local _, mustDuck = checkOpening(passage.closed, passage.halfWidth, passage.depth)
		if mustDuck then
			lastDuckReason = os.clock()
		end
	end
	local ducking = os.clock() - lastDuckReason < CONFIG.DUCK_LINGER
	if monster:GetAttribute(CONFIG.DUCK_ATTRIBUTE) ~= ducking then
		monster:SetAttribute(CONFIG.DUCK_ATTRIBUTE, ducking)
	end
end)
