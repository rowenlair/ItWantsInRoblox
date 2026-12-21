--!strict
-- Monster pathfinding chase AI + contact-only hit detection (server).

local CONFIG = {
	-- Movement (player walks at 16 and sprints at 24, so ChaseSpeed must sit between them)
	CHASE_SPEED = 18,
	WANDER_SPEED = 8,
	DETECTION_RANGE = 120, -- multiplied by the monster's HeightScale
	LOS_DIRECT_RANGE = 14, -- with clear line of sight inside this range (x HeightScale), skip pathfinding
	REPATH_INTERVAL = 0.4, -- seconds between path recomputes while chasing
	WANDER_MIN_DISTANCE = 10,
	WANDER_MAX_DISTANCE = 30,
	STUCK_JUMP_TIME = 1.5, -- seconds on one waypoint before jumping to get unstuck

	-- Hits (only through the Hitbox part touching a player's root/torso)
	DAMAGE = 25,
	HIT_COOLDOWN = 1.5, -- per player
	SPAWN_PROTECTION = 3, -- seconds after a character spawns
	HIT_CONFIRM_DISTANCE = 4, -- max horizontal distance between the two HumanoidRootParts
	HIT_POLL_INTERVAL = 0.1, -- backup overlap check, catches contact Touched misses
	HITBOX_NAME = "Hitbox",
	HITTABLE_PARTS = { HumanoidRootPart = true, UpperTorso = true, LowerTorso = true, Torso = true },

	-- Players with this attribute (set by ClosetService) are hidden: not chased, not hit
	HIDING_ATTRIBUTE = "Hiding",
	-- Set on the monster by FlashlightService's Ultra Bright Mode: kneel, no moving, no hits
	STUN_ATTRIBUTE = "Stunned",
	-- Set on the monster by DoorService while it goes through a doorway
	DUCK_ATTRIBUTE = "Ducking",
	DUCK_SPEED_MULTIPLIER = 0.65, -- how much ducking slows it down (1 = not at all)

	-- Set on each player while the monster has a clear view of them (SeenVignette shows it)
	SEEN_ATTRIBUTE = "SeenByMonster",
	SEEN_CHECK_INTERVAL = 0.15,
	SEEN_LINGER = 0.5, -- seconds it stays set after losing sight, so it doesn't flicker

	-- Pathfinding size. It ducks under door frames, so it fits gaps lower than it stands.
	PATH_AGENT_RADIUS = 2,
	PATH_AGENT_HEIGHT = 8, -- the opening behind the painting is the lowest (9 is too tall for it)

	-- Never stay knocked over (doors, furniture, physics). The HumanoidRootPart's KeepUpright
	-- AlignOrientation does most of this; the watchdog below is the backup.
	UPRIGHT_CHECK_INTERVAL = 0.25,
	MAX_TILT = 35, -- degrees from vertical before the watchdog stands it back up
	DOWNED_GRACE = 0.75, -- seconds it may stay tilted/down before being forced upright
}

local Players = game:GetService("Players")
local PathfindingService = game:GetService("PathfindingService")

local monster = script.Parent :: Model
local humanoid = monster:WaitForChild("Humanoid") :: Humanoid
local root = monster:WaitForChild("HumanoidRootPart") :: BasePart
local hitbox = monster:WaitForChild(CONFIG.HITBOX_NAME) :: BasePart

local function isStunned(): boolean
	return monster:GetAttribute(CONFIG.STUN_ATTRIBUTE) == true
end

-- Walk speed, slowed while ducking through a doorway
local baseSpeed = CONFIG.WANDER_SPEED
local function setSpeed(speed: number)
	baseSpeed = speed
	local ducking = monster:GetAttribute(CONFIG.DUCK_ATTRIBUTE) == true
	humanoid.WalkSpeed = speed * (if ducking then CONFIG.DUCK_SPEED_MULTIPLIER else 1)
end
monster:GetAttributeChangedSignal(CONFIG.DUCK_ATTRIBUTE):Connect(function()
	setSpeed(baseSpeed)
end)

-- Server owns the NPC's physics so movement is smooth and not client-controlled
for _, p in monster:GetDescendants() do
	if p:IsA("BasePart") and p:CanSetNetworkOwnership() then
		p:SetNetworkOwner(nil)
	end
end

-- The monster can't trip, ragdoll or fall over, and can't sit: brushing a closet's hidden Seat
-- used to sit it down inside the closet, where it stayed stuck
for _, state in {
	Enum.HumanoidStateType.FallingDown,
	Enum.HumanoidStateType.Ragdoll,
	Enum.HumanoidStateType.Physics,
	Enum.HumanoidStateType.Seated,
} do
	humanoid:SetStateEnabled(state, false)
end

local DOWNED_STATES = {
	[Enum.HumanoidStateType.FallingDown] = true,
	[Enum.HumanoidStateType.Ragdoll] = true,
	[Enum.HumanoidStateType.Physics] = true,
	[Enum.HumanoidStateType.PlatformStanding] = true,
}

-- Watchdog: if it still ends up tipped over or downed, stand it back up where it is
task.spawn(function()
	local downedSince: number? = nil
	while humanoid.Health > 0 do
		task.wait(CONFIG.UPRIGHT_CHECK_INTERVAL)
		local tilt = math.deg(math.acos(math.clamp(root.CFrame.UpVector.Y, -1, 1)))
		local downed = tilt > CONFIG.MAX_TILT or DOWNED_STATES[humanoid:GetState()] or humanoid.PlatformStand
		if not downed then
			downedSince = nil
		elseif not downedSince then
			downedSince = os.clock()
		elseif os.clock() - downedSince >= CONFIG.DOWNED_GRACE then
			downedSince = nil
			humanoid.PlatformStand = false
			humanoid.Sit = false
			local look = root.CFrame.LookVector * Vector3.new(1, 0, 1)
			if look.Magnitude < 0.01 then
				look = Vector3.new(0, 0, -1)
			end
			local pos = root.Position + Vector3.new(0, 1, 0)
			monster:PivotTo(CFrame.lookAt(pos, pos + look.Unit))
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
			humanoid:ChangeState(Enum.HumanoidStateType.GettingUp)
		end
	end
end)

-- Factor the humanoid's height scale into sizing and all distance-based ranges
local humanoidDesc = humanoid:WaitForChild("HumanoidDescription") :: HumanoidDescription
local scale = humanoidDesc.HeightScale


local path: Path? = nil

local function rebuildPath()
	path = PathfindingService:CreatePath({
		AgentRadius = CONFIG.PATH_AGENT_RADIUS,
		AgentHeight = CONFIG.PATH_AGENT_HEIGHT,
		AgentCanJump = true,
		AgentCanClimb = false,
		WaypointSpacing = 4,
		Costs = { Water = 20 },
	})
end
rebuildPath()

-- If the monster is resized at runtime, refresh the scale and the path agent size
--humanoid:GetPropertyChangedSignal("ScaleHeight"):Connect(function()
--	scale = humanoid.ScaleHeight
--	rebuildPath()
--end)

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude

local homePosition = root.Position

------------------------------------------------------------------------
-- Contact-only hits
------------------------------------------------------------------------
local spawnTime: { [Player]: number } = {}
local lastHit: { [Player]: number } = {}

local function trackPlayer(player: Player)
	if player.Character then
		spawnTime[player] = os.clock()
	end
	player.CharacterAdded:Connect(function()
		spawnTime[player] = os.clock()
	end)
end
for _, player in Players:GetPlayers() do
	trackPlayer(player)
end
Players.PlayerAdded:Connect(trackPlayer)
Players.PlayerRemoving:Connect(function(player)
	spawnTime[player] = nil
	lastHit[player] = nil
end)

local function tryHit(part: BasePart)
	if humanoid.Health <= 0 or isStunned() or not CONFIG.HITTABLE_PARTS[part.Name] then
		return
	end
	local char = part.Parent
	if not char or not char:IsA("Model") then
		return
	end
	local player = Players:GetPlayerFromCharacter(char)
	if not player or player:GetAttribute(CONFIG.HIDING_ATTRIBUTE) then
		return
	end
	local targetHum = char:FindFirstChildOfClass("Humanoid")
	local targetRoot = char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not targetHum or not targetRoot or targetHum.Health <= 0 then
		return
	end

	local now = os.clock()
	if now - (spawnTime[player] or 0) < CONFIG.SPAWN_PROTECTION then
		return
	end
	if now - (lastHit[player] or -math.huge) < CONFIG.HIT_COOLDOWN then
		return
	end
	-- Filter false Touched events: the root parts must really be close (horizontally,
	-- since a scaled-up monster's root sits far above a player's)
	local offset = targetRoot.Position - root.Position
	if Vector2.new(offset.X, offset.Z).Magnitude > CONFIG.HIT_CONFIRM_DISTANCE then
		return
	end

	lastHit[player] = now
	targetHum:TakeDamage(CONFIG.DAMAGE)
end

hitbox.Touched:Connect(tryHit)

-- Touched can miss contact that started while both parts were still; poll overlaps as a backup
local overlapParams = OverlapParams.new()
overlapParams.FilterType = Enum.RaycastFilterType.Include
task.spawn(function()
	while humanoid.Health > 0 do
		local chars = {}
		for _, player in Players:GetPlayers() do
			if player.Character then
				table.insert(chars, player.Character)
			end
		end
		if #chars > 0 then
			overlapParams.FilterDescendantsInstances = chars
			for _, part in workspace:GetPartsInPart(hitbox, overlapParams) do
				tryHit(part)
			end
		end
		task.wait(CONFIG.HIT_POLL_INTERVAL)
	end
end)

------------------------------------------------------------------------
-- Chase AI
------------------------------------------------------------------------

-- Only hunt players whose device has fully loaded the game (Player.Presence)
local function isValidTarget(player: Player): (boolean, Model?, Humanoid?, BasePart?)
	if player.Presence ~= Enum.PlayerPresence.Connected or player:GetAttribute(CONFIG.HIDING_ATTRIBUTE) then
		return false
	end
	local char = player.Character
	if not char then
		return false
	end
	local hum = char:FindFirstChildOfClass("Humanoid")
	local hrp = char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hum or not hrp or hum.Health <= 0 then
		return false
	end
	return true, char, hum, hrp
end

local function findTarget(): (Model?, Humanoid?, BasePart?)
	local best, bestHum, bestRoot, bestDist = nil, nil, nil, CONFIG.DETECTION_RANGE * scale
	for _, player in Players:GetPlayers() do
		local ok, char, hum, hrp = isValidTarget(player)
		if ok and hrp then
			local d = (hrp.Position - root.Position).Magnitude
			if d < bestDist then
				best, bestHum, bestRoot, bestDist = char, hum, hrp, d
			end
		end
	end
	return best, bestHum, bestRoot
end

local function hasLineOfSight(targetChar: Model, targetRoot: BasePart): boolean
	rayParams.FilterDescendantsInstances = { monster, targetChar }
	local dir = targetRoot.Position - root.Position
	return workspace:Raycast(root.Position, dir, rayParams) == nil
end

-- Tell each player whether the monster can see them: in range, not hiding, and nothing solid
-- between its head and their head or body
task.spawn(function()
	local eye = monster:WaitForChild("Head") :: BasePart
	local sightParams = RaycastParams.new()
	sightParams.FilterType = Enum.RaycastFilterType.Exclude
	local lastSeen: { [Player]: number } = {}

	local function canSee(player: Player): boolean
		local ok, char, _, hrp = isValidTarget(player)
		if not ok or not char or not hrp or isStunned() then
			return false
		end
		if (hrp.Position - eye.Position).Magnitude > CONFIG.DETECTION_RANGE * scale then
			return false
		end
		for _, part in { char:FindFirstChild("Head"), hrp } do
			if part:IsA("BasePart") and not workspace:Raycast(eye.Position, part.Position - eye.Position, sightParams) then
				return true
			end
		end
		return false
	end

	while humanoid.Health > 0 do
		local ignore: { Instance } = { monster }
		for _, player in Players:GetPlayers() do
			if player.Character then
				table.insert(ignore, player.Character)
			end
		end
		sightParams.FilterDescendantsInstances = ignore
		local now = os.clock()
		for _, player in Players:GetPlayers() do
			if canSee(player) then
				lastSeen[player] = now
			end
			local hidden = isStunned() or not isValidTarget(player)
			local seen = not hidden and now - (lastSeen[player] or -math.huge) < CONFIG.SEEN_LINGER
			if player:GetAttribute(CONFIG.SEEN_ATTRIBUTE) ~= seen then
				player:SetAttribute(CONFIG.SEEN_ATTRIBUTE, seen)
			end
		end
		for player in lastSeen do
			if not player.Parent then
				lastSeen[player] = nil
			end
		end
		task.wait(CONFIG.SEEN_CHECK_INTERVAL)
	end
	for _, player in Players:GetPlayers() do
		player:SetAttribute(CONFIG.SEEN_ATTRIBUTE, false)
	end
end)

-- Walk one leg of the path; returns early when it is time to repath
local function followPath(goal: Vector3, deadline: number): boolean
	local p = path
	if not p then
		return false
	end
	local ok = pcall(function()
		p:ComputeAsync(root.Position, goal)
	end)
	if not ok or p.Status ~= Enum.PathStatus.Success then
		return false
	end

	local waypoints = p:GetWaypoints()
	local blocked = false
	local conn = p.Blocked:Connect(function()
		blocked = true
	end)

	-- waypoint 1 is our current position
	for i = 2, #waypoints do
		if blocked or os.clock() > deadline or humanoid.Health <= 0 or isStunned() then
			break
		end
		local wp = waypoints[i]
		if wp.Action == Enum.PathWaypointAction.Jump then
			humanoid.Jump = true
		end
		humanoid:MoveTo(wp.Position)
		-- wait until we reach it, the deadline passes, or we're stuck
		local started = os.clock()
		while ((root.Position - wp.Position) * Vector3.new(1, 0, 1)).Magnitude > 2 do
			if blocked or os.clock() > deadline or humanoid.Health <= 0 or isStunned() then
				break
			end
			if os.clock() - started > CONFIG.STUCK_JUMP_TIME then
				humanoid.Jump = true -- likely snagged on something
				started = os.clock()
			end
			task.wait()
		end
	end
	conn:Disconnect()
	return true
end

local function wander()
	setSpeed(CONFIG.WANDER_SPEED)
	local angle = math.random() * math.pi * 2
	local dist = math.random(CONFIG.WANDER_MIN_DISTANCE, CONFIG.WANDER_MAX_DISTANCE)
	local goal = homePosition + Vector3.new(math.cos(angle) * dist, 0, math.sin(angle) * dist)
	followPath(goal, os.clock() + 6)
	-- pause, but keep watching for players
	for _ = 1, 20 do
		if findTarget() or isStunned() then
			return
		end
		task.wait(0.1)
	end
end

local function chase(targetChar: Model, targetRoot: BasePart)
	setSpeed(CONFIG.CHASE_SPEED)
	local dist = (targetRoot.Position - root.Position).Magnitude
	if dist <= CONFIG.LOS_DIRECT_RANGE * scale and hasLineOfSight(targetChar, targetRoot) then
		humanoid:MoveTo(targetRoot.Position)
		task.wait(0.1)
	else
		if not followPath(targetRoot.Position, os.clock() + CONFIG.REPATH_INTERVAL) then
			-- no path (target on unreachable ledge, etc.): step straight at them
			humanoid:MoveTo(targetRoot.Position)
			task.wait(0.25)
		end
	end
end

while humanoid.Health > 0 do
	if isStunned() then
		-- Kneeling (MonsterAnimate plays it): stand still until the stun wears off
		humanoid:MoveTo(root.Position)
		setSpeed(0)
		task.wait(0.1)
		continue
	end
	local targetChar, _, targetRoot = findTarget()
	if targetChar and targetRoot then
		chase(targetChar, targetRoot)
	else
		wander()
	end
end
