--!strict
-- Monster pathfinding chase AI (server). Tune via attributes on the Monster model.
local Players = game:GetService("Players")
local PathfindingService = game:GetService("PathfindingService")

local monster = script.Parent :: Model
local humanoid = monster:WaitForChild("Humanoid") :: Humanoid
local root = monster:WaitForChild("HumanoidRootPart") :: BasePart

local function attr(name: string, default: number): number
	return (monster:GetAttribute(name) :: number?) or default
end

local REPATH_INTERVAL = 0.4 -- seconds between path recomputes while chasing
local LOS_DIRECT_RANGE = 14 -- with clear line of sight inside this range, skip pathfinding

-- Server owns the NPC's physics so movement is smooth and not client-controlled
for _, p in monster:GetDescendants() do
	if p:IsA("BasePart") and p:CanSetNetworkOwnership() then
		p:SetNetworkOwner(nil)
	end
end

-- Factor the humanoid's height scale into sizing and all distance-based ranges
local humanoidDesc = humanoid:WaitForChild("HumanoidDescription") :: HumanoidDescription
local scale = humanoidDesc.HeightScale


local path: Path? = nil

local function rebuildPath()
	local extents = monster:GetExtentsSize()
	path = PathfindingService:CreatePath({
		AgentRadius = math.max(extents.X, extents.Z) / 2 + 0.5,
		AgentHeight = extents.Y + 0.5,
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
local lastAttack = 0

-- Only hunt players whose device has fully loaded the game (Player.Presence)
local function isValidTarget(player: Player): (boolean, Model?, Humanoid?, BasePart?)
	if player.Presence ~= Enum.PlayerPresence.Connected then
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
	local best, bestHum, bestRoot, bestDist = nil, nil, nil, attr("DetectionRange", 120) * scale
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

local function tryAttack(targetHum: Humanoid, targetRoot: BasePart)
	local now = os.clock()
	if now - lastAttack < attr("AttackCooldown", 1) then
		return
	end
	local extents = monster:GetExtentsSize()
	if (targetRoot.Position - root.Position).Magnitude <= attr("AttackRange", 1) * extents.Z then
		lastAttack = now
		targetHum:TakeDamage(attr("Damage", 25))
	end
end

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

	local waypoints = path:GetWaypoints()
	local blocked = false
	local conn = p.Blocked:Connect(function()
		blocked = true
	end)

	-- waypoint 1 is our current position
	for i = 2, #waypoints do
		if blocked or os.clock() > deadline or humanoid.Health <= 0 then
			break
		end
		local wp = waypoints[i]
		if wp.Action == Enum.PathWaypointAction.Jump then
			humanoid.Jump = true
		end
		humanoid:MoveTo(wp.Position)
		-- wait until we reach it, the deadline passes, or we're stuck
		local started = os.clock()
		while (root.Position - wp.Position) * Vector3.new(1, 0, 1) ~= Vector3.zero
			and ((root.Position - wp.Position) * Vector3.new(1, 0, 1)).Magnitude > 2 do
			if blocked or os.clock() > deadline or humanoid.Health <= 0 then
				break
			end
			if os.clock() - started > 1.5 then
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
	humanoid.WalkSpeed = attr("WanderSpeed", 8)
	local angle = math.random() * math.pi * 2
	local dist = math.random(10, 30)
	local goal = homePosition + Vector3.new(math.cos(angle) * dist, 0, math.sin(angle) * dist)
	followPath(goal, os.clock() + 6)
	-- pause, but keep watching for players
	for _ = 1, 20 do
		if findTarget() then
			return
		end
		task.wait(0.1)
	end
end

local function chase(targetChar: Model, targetHum: Humanoid, targetRoot: BasePart)
	humanoid.WalkSpeed = attr("ChaseSpeed", 18)
	local dist = (targetRoot.Position - root.Position).Magnitude
	if dist <= LOS_DIRECT_RANGE * scale and hasLineOfSight(targetChar, targetRoot) then
		humanoid:MoveTo(targetRoot.Position)
		task.wait(0.1)
	else
		if not followPath(targetRoot.Position, os.clock() + REPATH_INTERVAL) then
			-- no path (target on unreachable ledge, etc.): step straight at them
			humanoid:MoveTo(targetRoot.Position)
			task.wait(0.25)
		end
	end
	tryAttack(targetHum, targetRoot)
end

while humanoid.Health > 0 do
	local targetChar, targetHum, targetRoot = findTarget()
	if targetChar and targetHum and targetRoot then
		chase(targetChar, targetHum, targetRoot)
	else
		wander()
	end
end
