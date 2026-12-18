--!strict
-- Keys: pick up into the Backpack, drop (with a glowing aura) where the holder dies or leaves.
-- Works with keys tagged "Key" that carry a KeyId attribute and a ProximityPrompt.

local CONFIG = {
	KEY_TAG = "Key",
	KEY_ID_ATTRIBUTE = "KeyId",
	KEYS = {
		Red = { name = "Red Key", color = Color3.fromRGB(255, 40, 40) },
		Blue = { name = "Blue Key", color = Color3.fromRGB(40, 120, 255) },
		Yellow = { name = "Yellow Key", color = Color3.fromRGB(255, 220, 40) },
	} :: { [string]: { name: string, color: Color3 } },
	MONSTER_NAME = "Monster", -- ignored by the drop raycasts

	-- Pickup (server-side check; the prompt's own MaxActivationDistance is 8)
	PICKUP_MAX_DISTANCE = 8,
	PICKUP_DISTANCE_SLACK = 4, -- allowance for latency
	TOOL_GRIP = CFrame.new(),

	-- Drop placement
	GROUND_TRACK_INTERVAL = 0.2, -- how often to record each player's last grounded position
	BELOW_MAP_Y = -20, -- a death below this height uses the last grounded position
	DROP_RAY_START_UP = 0.5, -- raycasts start this far above the death position
	DROP_RAY_LENGTH = 60,
	DROP_HOVER = 0.25, -- gap between the key's bottom and the floor
	DROP_SPREAD_RADIUS = 1.5, -- several keys dropped at once fan out this far
	DROP_SPREAD_MAX_STEP = 1.5, -- a spread spot is rejected if its floor differs more than this

	-- Aura on dropped keys
	HIGHLIGHT_FILL_TRANSPARENCY = 0.5,
	HIGHLIGHT_OUTLINE_TRANSPARENCY = 0,
	LIGHT_RANGE = 12,
	LIGHT_BRIGHTNESS = 2,
	PARTICLE_TEXTURE = "rbxasset://textures/particles/sparkles_main.dds",
	PARTICLE_RATE = 6,
	PARTICLE_LIFETIME = NumberRange.new(0.8, 1.4),
	PARTICLE_SIZE = 0.35,
	PARTICLE_SPEED = NumberRange.new(0.2, 0.6),
}

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")

type KeyState = {
	id: string,
	template: Instance, -- pristine copy of the original key (BasePart or Model)
	originPivot: CFrame,
	originParent: Instance,
	worldKey: Instance?, -- the copy lying in the world, if any
	tool: Tool?, -- the Tool a player holds, if any
	busy: boolean,
}

local keys: { [string]: KeyState } = {}
local lastPosition: { [Player]: Vector3 } = {}
local lastGrounded: { [Player]: Vector3 } = {}

------------------------------------------------------------------------
-- Helpers
------------------------------------------------------------------------
local function mainPart(inst: Instance): BasePart?
	if inst:IsA("BasePart") then
		return inst
	elseif inst:IsA("Model") then
		return inst.PrimaryPart or inst:FindFirstChildWhichIsA("BasePart", true)
	end
	return nil
end

local function allParts(inst: Instance): { BasePart }
	local parts = {}
	if inst:IsA("BasePart") then
		table.insert(parts, inst)
	end
	for _, d in inst:GetDescendants() do
		if d:IsA("BasePart") then
			table.insert(parts, d)
		end
	end
	return parts
end

local function getPivot(inst: Instance): CFrame
	return (inst :: any):GetPivot()
end

-- Height from the pivot down to the bottom of the key, for the key's original orientation
local function pivotHeightAboveBottom(state: KeyState): number
	local cf: CFrame, size: Vector3
	if state.template:IsA("Model") then
		cf, size = (state.template :: Model):GetBoundingBox()
	else
		local p = state.template :: BasePart
		cf, size = p.CFrame, p.Size
	end
	local halfY = 0.5
		* (math.abs(cf.RightVector.Y) * size.X + math.abs(cf.UpVector.Y) * size.Y + math.abs(cf.LookVector.Y) * size.Z)
	local bottomY = cf.Position.Y - halfY
	return getPivot(state.template).Position.Y - bottomY
end

local function characterHumanoid(player: Player): (Model?, Humanoid?, BasePart?)
	local char = player.Character
	if not char then
		return nil
	end
	return char, char:FindFirstChildOfClass("Humanoid"), char:FindFirstChild("HumanoidRootPart") :: BasePart?
end

------------------------------------------------------------------------
-- Aura
------------------------------------------------------------------------
local function addAura(key: Instance, color: Color3)
	local part = mainPart(key)
	if not part then
		return
	end

	local highlight = Instance.new("Highlight")
	highlight.Name = "KeyAuraHighlight"
	highlight.Adornee = key
	highlight.FillColor = color
	highlight.OutlineColor = color
	highlight.FillTransparency = CONFIG.HIGHLIGHT_FILL_TRANSPARENCY
	highlight.OutlineTransparency = CONFIG.HIGHLIGHT_OUTLINE_TRANSPARENCY
	highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	highlight.Parent = key

	local light = Instance.new("PointLight")
	light.Name = "KeyAuraLight"
	light.Color = color
	light.Range = CONFIG.LIGHT_RANGE
	light.Brightness = CONFIG.LIGHT_BRIGHTNESS
	light.Shadows = false
	light.Parent = part

	local sparkles = Instance.new("ParticleEmitter")
	sparkles.Name = "KeyAuraSparkles"
	sparkles.Texture = CONFIG.PARTICLE_TEXTURE
	sparkles.Color = ColorSequence.new(color)
	sparkles.LightEmission = 1
	sparkles.LightInfluence = 0
	sparkles.Rate = CONFIG.PARTICLE_RATE
	sparkles.Lifetime = CONFIG.PARTICLE_LIFETIME
	sparkles.Speed = CONFIG.PARTICLE_SPEED
	sparkles.SpreadAngle = Vector2.new(180, 180)
	sparkles.RotSpeed = NumberRange.new(-90, 90)
	sparkles.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.3, CONFIG.PARTICLE_SIZE),
		NumberSequenceKeypoint.new(1, 0),
	})
	sparkles.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.2),
		NumberSequenceKeypoint.new(1, 1),
	})
	sparkles.Parent = part
end

------------------------------------------------------------------------
-- World keys and pickup
------------------------------------------------------------------------
local onPickup: (KeyState, Instance, Player) -> ()

local function registerWorldKey(state: KeyState, key: Instance)
	state.worldKey = key
	local prompt = key:FindFirstChildWhichIsA("ProximityPrompt", true)
	if prompt then
		prompt.Triggered:Connect(function(player)
			onPickup(state, key, player)
		end)
	else
		warn(`[KeyService] {key:GetFullName()} has no ProximityPrompt; it can't be picked up`)
	end
end

-- Puts this key back into the world. dropped = true anchors it, turns off collision and adds the aura.
local function spawnWorldKey(state: KeyState, pivot: CFrame, dropped: boolean)
	if state.worldKey or state.tool then
		return -- only one of each key may exist
	end
	local key = state.template:Clone()
	if dropped then
		for _, part in allParts(key) do
			part.Anchored = true
			part.CanCollide = false
			part.AssemblyLinearVelocity = Vector3.zero
		end
		addAura(key, CONFIG.KEYS[state.id].color)
	end
	;(key :: any):PivotTo(pivot)
	key.Parent = state.originParent
	registerWorldKey(state, key)
end

local function returnToOrigin(state: KeyState)
	spawnWorldKey(state, state.originPivot, false)
end

local function makeTool(state: KeyState): Tool
	local def = CONFIG.KEYS[state.id]
	local tool = Instance.new("Tool")
	tool.Name = def.name
	tool.ToolTip = def.name
	tool.CanBeDropped = false
	tool.RequiresHandle = true
	tool.ManualActivationOnly = true
	tool.Grip = CONFIG.TOOL_GRIP
	tool:SetAttribute(CONFIG.KEY_ID_ATTRIBUTE, state.id)

	local copy = state.template:Clone()
	CollectionService:RemoveTag(copy, CONFIG.KEY_TAG)
	for _, d in copy:GetDescendants() do
		if d:IsA("ProximityPrompt") then
			d:Destroy()
		end
	end

	local handle: BasePart
	if copy:IsA("Model") then
		-- Main part becomes the Handle; every other part is welded to it
		handle = mainPart(copy) :: BasePart
		for _, part in allParts(copy) do
			if part ~= handle then
				local weld = Instance.new("WeldConstraint")
				weld.Part0 = handle
				weld.Part1 = part
				weld.Parent = part
				part.Parent = tool
			end
		end
		for _, child in copy:GetChildren() do
			if child ~= handle and not child:IsA("BasePart") then
				child.Parent = handle
			end
		end
	else
		handle = copy :: BasePart
	end
	handle.Name = "Handle"
	handle.Parent = tool
	copy.Parent = nil

	for _, part in allParts(tool) do
		part.Anchored = false
		part.CanCollide = false
		part.CanTouch = false
		part.CanQuery = false
		part.Massless = true
	end
	return tool
end

local function watchTool(state: KeyState, tool: Tool)
	-- Safety net: if the Tool disappears without going through dropKeys, put the key back
	tool.AncestryChanged:Connect(function()
		if tool:IsDescendantOf(game) then
			return
		end
		task.defer(function()
			if state.tool == tool and not tool:IsDescendantOf(game) then
				state.tool = nil
				returnToOrigin(state)
			end
		end)
	end)
end

onPickup = function(state: KeyState, key: Instance, player: Player)
	if state.busy or state.worldKey ~= key or state.tool then
		return -- double-trigger or already taken
	end
	local _, hum, hrp = characterHumanoid(player)
	local backpack = player:FindFirstChildOfClass("Backpack")
	local part = mainPart(key)
	if not hum or hum.Health <= 0 or not hrp or not backpack or not part then
		return
	end
	if (part.Position - hrp.Position).Magnitude > CONFIG.PICKUP_MAX_DISTANCE + CONFIG.PICKUP_DISTANCE_SLACK then
		return
	end

	state.busy = true
	state.worldKey = nil
	key:Destroy()

	local tool = makeTool(state)
	state.tool = tool
	watchTool(state, tool)
	tool.Parent = backpack
	state.busy = false
end

------------------------------------------------------------------------
-- Dropping
------------------------------------------------------------------------
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.RespectCanCollide = true

local function refreshRayIgnore()
	local ignore: { Instance } = {}
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(ignore, player.Character)
		end
	end
	local monster = workspace:FindFirstChild(CONFIG.MONSTER_NAME)
	if monster then
		table.insert(ignore, monster)
	end
	for _, key in CollectionService:GetTagged(CONFIG.KEY_TAG) do
		table.insert(ignore, key)
	end
	rayParams.FilterDescendantsInstances = ignore
end

local function floorBelow(position: Vector3): RaycastResult?
	return workspace:Raycast(
		position + Vector3.new(0, CONFIG.DROP_RAY_START_UP, 0),
		Vector3.new(0, -CONFIG.DROP_RAY_LENGTH, 0),
		rayParams
	)
end

-- A floor point near `center`, spread out for key `index` of `count`, never through a wall or off an edge
local function spreadFloorPoint(center: Vector3, index: number, count: number): Vector3
	if count <= 1 then
		return center
	end
	local angle = (index - 1) / count * math.pi * 2
	for _, radius in { CONFIG.DROP_SPREAD_RADIUS, CONFIG.DROP_SPREAD_RADIUS / 2 } do
		local offset = Vector3.new(math.cos(angle), 0, math.sin(angle)) * radius
		local lifted = center + Vector3.new(0, 1, 0)
		if not workspace:Raycast(lifted, offset, rayParams) then -- no wall in between
			local hit = floorBelow(lifted + offset)
			if hit and math.abs(hit.Position.Y - center.Y) <= CONFIG.DROP_SPREAD_MAX_STEP then
				return hit.Position
			end
		end
	end
	return center
end

local function heldKeyTools(player: Player): { Tool }
	local tools = {}
	local containers: { Instance? } = { player:FindFirstChildOfClass("Backpack"), player.Character }
	for _, container in containers do
		if container then
			for _, child in container:GetChildren() do
				local id = child:GetAttribute(CONFIG.KEY_ID_ATTRIBUTE)
				if child:IsA("Tool") and id and keys[id] and keys[id].tool == child then
					table.insert(tools, child)
				end
			end
		end
	end
	return tools
end

local function dropKeys(player: Player, deathPosition: Vector3?)
	local tools = heldKeyTools(player)
	if #tools == 0 then
		return
	end
	refreshRayIgnore()

	-- 1) straight down from where they died, 2) last grounded position, 3) original spawn
	local hit: RaycastResult? = nil
	if deathPosition and deathPosition.Y > CONFIG.BELOW_MAP_Y then
		hit = floorBelow(deathPosition)
	end
	if not hit and lastGrounded[player] then
		hit = floorBelow(lastGrounded[player])
	end

	for i, tool in tools do
		local state = keys[tool:GetAttribute(CONFIG.KEY_ID_ATTRIBUTE) :: string]
		state.tool = nil
		tool:Destroy()
		if hit then
			local floor = spreadFloorPoint(hit.Position, i, #tools)
			local rotation = state.originPivot.Rotation
			local y = floor.Y + CONFIG.DROP_HOVER + pivotHeightAboveBottom(state)
			spawnWorldKey(state, CFrame.new(floor.X, y, floor.Z) * rotation, true)
		else
			returnToOrigin(state)
		end
	end
end

------------------------------------------------------------------------
-- Player tracking
------------------------------------------------------------------------
local function onCharacterAdded(player: Player, char: Model)
	local hum = char:WaitForChild("Humanoid") :: Humanoid
	hum.Died:Connect(function()
		local hrp = char:FindFirstChild("HumanoidRootPart") :: BasePart?
		dropKeys(player, if hrp then hrp.Position else lastPosition[player])
	end)
end

local function onPlayerAdded(player: Player)
	if player.Character then
		task.spawn(onCharacterAdded, player, player.Character)
	end
	player.CharacterAdded:Connect(function(char)
		onCharacterAdded(player, char)
	end)
	-- Character removed without dying (e.g. reloaded by another script)
	player.CharacterRemoving:Connect(function(char)
		local hrp = char:FindFirstChild("HumanoidRootPart") :: BasePart?
		dropKeys(player, if hrp then hrp.Position else lastPosition[player])
	end)
end

Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in Players:GetPlayers() do
	onPlayerAdded(player)
end

Players.PlayerRemoving:Connect(function(player)
	local _, _, hrp = characterHumanoid(player)
	dropKeys(player, if hrp then hrp.Position else lastPosition[player])
	lastPosition[player] = nil
	lastGrounded[player] = nil
end)

task.spawn(function()
	while true do
		for _, player in Players:GetPlayers() do
			local _, hum, hrp = characterHumanoid(player)
			if hum and hrp and hum.Health > 0 then
				lastPosition[player] = hrp.Position
				if hum.FloorMaterial ~= Enum.Material.Air and hrp.Position.Y > CONFIG.BELOW_MAP_Y then
					lastGrounded[player] = hrp.Position
				end
			end
		end
		task.wait(CONFIG.GROUND_TRACK_INTERVAL)
	end
end)

------------------------------------------------------------------------
-- Startup: register the keys placed in the house
------------------------------------------------------------------------
for _, key in CollectionService:GetTagged(CONFIG.KEY_TAG) do
	if not key:IsDescendantOf(workspace) then
		continue
	end
	local id = key:GetAttribute(CONFIG.KEY_ID_ATTRIBUTE)
	if type(id) ~= "string" or not CONFIG.KEYS[id] then
		warn(`[KeyService] {key:GetFullName()} has an unknown {CONFIG.KEY_ID_ATTRIBUTE}: {id}`)
		continue
	end
	if keys[id] then
		warn(`[KeyService] Duplicate {id} key at {key:GetFullName()} removed; only one may exist`)
		key:Destroy()
		continue
	end
	local state: KeyState = {
		id = id,
		template = key:Clone(),
		originPivot = getPivot(key),
		originParent = key.Parent :: Instance,
		worldKey = nil,
		tool = nil,
		busy = false,
	}
	keys[id] = state
	registerWorldKey(state, key)
end
