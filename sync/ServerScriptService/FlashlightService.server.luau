--!strict
-- Flashlight (server): battery, recharge stations, the beam, and Ultra Bright Mode.
-- Everyone spawns with StarterPack.Flashlight. The light is on whenever the flashlight is
-- in your hand and has charge. Recharge instantly at any model tagged "RechargeStation".

local CONFIG = {
	-- Beam
	FLASHLIGHT_BRIGHTNESS = 10, -- SpotLight brightness ("flashlight power")
	FLASHLIGHT_RANGE = 60, -- studs
	FLASHLIGHT_ANGLE = 55, -- cone width in degrees
	FLASHLIGHT_COLOR = Color3.fromRGB(255, 244, 214),
	FLASHLIGHT_SHADOWS = true,
	-- Where the beam starts, relative to the HumanoidRootPart (right, up, back). The beam is
	-- attached to the root part, not the hand, so walking never bobs it.
	BEAM_OFFSET = Vector3.new(0.9, 0.6, -0.8),

	-- Battery
	BATTERY_SECONDS = 120, -- how long a full charge lasts while the light is on
	DRAIN_TICK = 0.1, -- seconds between battery updates
	KEEP_CHARGE_ON_RESPAWN = true, -- false = full battery every time you respawn
	AUTO_EQUIP_ON_SPAWN = true, -- put the flashlight in your hand when you spawn

	-- Ultra Bright Mode (Q / mobile button)
	ULTRA_BRIGHTNESS = 40, -- flash brightness
	ULTRA_FLASH_RANGE = 80, -- light range during the flash
	ULTRA_FLASH_TIME = 0.35, -- seconds the flash lasts
	ULTRA_STUN_RANGE = 45, -- max studs to the monster for the stun to land
	-- Too close and the stun fails (the flash still fires and drains the battery). Measured
	-- along the ground between you and the monster.
	ULTRA_MIN_STUN_DISTANCE = 12,
	ULTRA_STUN_CONE = 30, -- max degrees between where you aim and the monster
	ULTRA_MIN_CHARGE = 1, -- seconds of battery needed to use it (it then drains to 0)
	MONSTER_KNEEL_TIME = 5, -- seconds the monster kneels, stunned

	-- Names shared with other scripts
	TOOL_ATTRIBUTE = "IsFlashlight",
	CHARGE_ATTRIBUTE = "FlashlightCharge", -- on the Player, seconds left
	MAX_CHARGE_ATTRIBUTE = "FlashlightMaxCharge", -- on the Player
	AIM_ATTRIBUTE = "FlashlightAim", -- on the character, world aim direction
	BEAM_NAME = "FlashlightBeam",
	STATION_TAG = "RechargeStation",
	REMOTE_NAME = "FlashlightRemote",
	MONSTER_NAME = "Monster",
	STUN_ATTRIBUTE = "Stunned", -- on the monster while kneeling
	AIM_MIN_INTERVAL = 0.05,
}

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local remote = ReplicatedStorage:WaitForChild(CONFIG.REMOTE_NAME) :: RemoteEvent

type Beam = { attachment: Attachment, light: SpotLight }
local beams: { [Player]: Beam } = {}
local aimDirection: { [Player]: Vector3 } = {}
local lastAim: { [Player]: number } = {}
local flashing: { [Player]: boolean } = {}
local stunToken = 0

------------------------------------------------------------------------
-- Helpers
------------------------------------------------------------------------
local function equippedFlashlight(player: Player): Tool?
	local char = player.Character
	if not char then
		return nil
	end
	for _, child in char:GetChildren() do
		if child:IsA("Tool") and child:GetAttribute(CONFIG.TOOL_ATTRIBUTE) then
			return child
		end
	end
	return nil
end

local function charge(player: Player): number
	return (player:GetAttribute(CONFIG.CHARGE_ATTRIBUTE) :: number?) or 0
end

local function setCharge(player: Player, value: number)
	player:SetAttribute(CONFIG.CHARGE_ATTRIBUTE, math.clamp(value, 0, CONFIG.BATTERY_SECONDS))
end

local function applyBeamDefaults(light: SpotLight)
	light.Brightness = CONFIG.FLASHLIGHT_BRIGHTNESS
	light.Range = CONFIG.FLASHLIGHT_RANGE
	light.Angle = CONFIG.FLASHLIGHT_ANGLE
	light.Color = CONFIG.FLASHLIGHT_COLOR
	light.Shadows = CONFIG.FLASHLIGHT_SHADOWS
	light.Face = Enum.NormalId.Front
end

-- Turns the beam and the lens glow on or off to match battery and equip state
local function refreshLight(player: Player)
	local beam = beams[player]
	local tool = equippedFlashlight(player)
	local on = tool ~= nil and charge(player) > 0
	if beam and not flashing[player] then
		beam.light.Enabled = on
	end
	for _, t in { tool, player:FindFirstChildOfClass("Backpack") and player.Backpack:FindFirstChild("Flashlight") } do
		if t then
			local glow = t:FindFirstChild("LensGlow", true)
			if glow and glow:IsA("Light") then
				glow.Enabled = on and t == tool
			end
		end
	end
end

------------------------------------------------------------------------
-- Characters
------------------------------------------------------------------------
local function onCharacterAdded(player: Player, char: Model)
	local hrp = char:WaitForChild("HumanoidRootPart") :: BasePart
	local hum = char:WaitForChild("Humanoid") :: Humanoid

	local attachment = Instance.new("Attachment")
	attachment.Name = CONFIG.BEAM_NAME
	attachment.Position = CONFIG.BEAM_OFFSET
	local light = Instance.new("SpotLight")
	applyBeamDefaults(light)
	light.Enabled = false
	light.Parent = attachment
	attachment.Parent = hrp
	beams[player] = { attachment = attachment, light = light }

	if not CONFIG.KEEP_CHARGE_ON_RESPAWN then
		setCharge(player, CONFIG.BATTERY_SECONDS)
	end

	char.ChildAdded:Connect(function()
		refreshLight(player)
	end)
	char.ChildRemoved:Connect(function()
		refreshLight(player)
	end)

	if CONFIG.AUTO_EQUIP_ON_SPAWN then
		task.spawn(function()
			local backpack = player:WaitForChild("Backpack")
			local tool = backpack:WaitForChild("Flashlight", 10)
			if tool and tool:IsA("Tool") and hum.Health > 0 and char.Parent then
				hum:EquipTool(tool)
			end
		end)
	end
end

local function onPlayerAdded(player: Player)
	player:SetAttribute(CONFIG.MAX_CHARGE_ATTRIBUTE, CONFIG.BATTERY_SECONDS)
	setCharge(player, CONFIG.BATTERY_SECONDS)
	if player.Character then
		task.spawn(onCharacterAdded, player, player.Character)
	end
	player.CharacterAdded:Connect(function(char)
		onCharacterAdded(player, char)
	end)
	player.CharacterRemoving:Connect(function()
		beams[player] = nil
		flashing[player] = nil
	end)
end

Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in Players:GetPlayers() do
	onPlayerAdded(player)
end
Players.PlayerRemoving:Connect(function(player)
	beams[player] = nil
	aimDirection[player] = nil
	lastAim[player] = nil
	flashing[player] = nil
end)

------------------------------------------------------------------------
-- Battery drain
------------------------------------------------------------------------
task.spawn(function()
	while true do
		local dt = task.wait(CONFIG.DRAIN_TICK)
		for _, player in Players:GetPlayers() do
			if equippedFlashlight(player) and charge(player) > 0 then
				setCharge(player, charge(player) - dt)
			end
			refreshLight(player)
		end
	end
end)

------------------------------------------------------------------------
-- Recharge stations (instant)
------------------------------------------------------------------------
local function registerStation(station: Instance)
	for _, prompt in station:GetDescendants() do
		if prompt:IsA("ProximityPrompt") then
			prompt.Triggered:Connect(function(player)
				setCharge(player, CONFIG.BATTERY_SECONDS)
				refreshLight(player)
			end)
		end
	end
end
for _, station in CollectionService:GetTagged(CONFIG.STATION_TAG) do
	registerStation(station)
end
CollectionService:GetInstanceAddedSignal(CONFIG.STATION_TAG):Connect(registerStation)

------------------------------------------------------------------------
-- Ultra Bright Mode
------------------------------------------------------------------------
local function stunMonster(monster: Model)
	stunToken += 1
	local token = stunToken
	monster:SetAttribute(CONFIG.STUN_ATTRIBUTE, true)
	task.delay(CONFIG.MONSTER_KNEEL_TIME, function()
		if stunToken == token then
			monster:SetAttribute(CONFIG.STUN_ATTRIBUTE, false)
		end
	end)
end

local function monsterInBeam(player: Player, origin: Vector3, aim: Vector3): boolean
	local monster = workspace:FindFirstChild(CONFIG.MONSTER_NAME)
	if not monster or not monster:IsA("Model") then
		return false
	end
	local hum = monster:FindFirstChildOfClass("Humanoid")
	if not hum or hum.Health <= 0 then
		return false
	end

	-- Up close the flash can't stop it
	local playerRoot = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	local monsterRoot = monster:FindFirstChild("HumanoidRootPart")
	if playerRoot and monsterRoot and playerRoot:IsA("BasePart") and monsterRoot:IsA("BasePart") then
		local offset = (monsterRoot.Position - playerRoot.Position) * Vector3.new(1, 0, 1)
		if offset.Magnitude < CONFIG.ULTRA_MIN_STUN_DISTANCE then
			return false
		end
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { monster, player.Character :: Instance }
	params.RespectCanCollide = true

	-- A tall monster: any of these points being lit and visible counts
	for _, partName in { "Head", "UpperTorso", "LowerTorso", "HumanoidRootPart" } do
		local part = monster:FindFirstChild(partName)
		if part and part:IsA("BasePart") then
			local toPart = part.Position - origin
			local distance = toPart.Magnitude
			if distance <= CONFIG.ULTRA_STUN_RANGE and distance > 0 then
				local angle = math.deg(math.acos(math.clamp(aim:Dot(toPart.Unit), -1, 1)))
				if angle <= CONFIG.ULTRA_STUN_CONE and not workspace:Raycast(origin, toPart, params) then
					return true
				end
			end
		end
	end
	return false
end

local function ultraBright(player: Player)
	local beam = beams[player]
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not beam or flashing[player] or not hum or hum.Health <= 0 then
		return
	end
	if not equippedFlashlight(player) or charge(player) < CONFIG.ULTRA_MIN_CHARGE then
		return
	end

	-- Drains the whole battery
	setCharge(player, 0)
	flashing[player] = true
	local light = beam.light
	light.Enabled = true
	light.Brightness = CONFIG.ULTRA_BRIGHTNESS
	light.Range = CONFIG.ULTRA_FLASH_RANGE

	local origin = beam.attachment.WorldPosition
	local aim = aimDirection[player] or (char :: Model):GetPivot().LookVector
	if monsterInBeam(player, origin, aim) then
		stunMonster(workspace:FindFirstChild(CONFIG.MONSTER_NAME) :: Model)
	end

	task.delay(CONFIG.ULTRA_FLASH_TIME, function()
		applyBeamDefaults(light)
		flashing[player] = nil
		refreshLight(player)
	end)
end

------------------------------------------------------------------------
-- Remote: aim updates and Ultra requests from clients
------------------------------------------------------------------------
remote.OnServerEvent:Connect(function(player, action: any, value: any)
	if action == "Aim" then
		if typeof(value) ~= "Vector3" or value.Magnitude < 0.5 or value.Magnitude > 1.5 then
			return
		end
		local now = os.clock()
		if now - (lastAim[player] or 0) < CONFIG.AIM_MIN_INTERVAL then
			return
		end
		lastAim[player] = now
		aimDirection[player] = value.Unit
		local char = player.Character
		if char then
			char:SetAttribute(CONFIG.AIM_ATTRIBUTE, value.Unit)
		end
	elseif action == "Ultra" then
		if typeof(value) == "Vector3" and value.Magnitude > 0.5 and value.Magnitude < 1.5 then
			aimDirection[player] = value.Unit -- freshest aim at the moment of the flash
		end
		ultraBright(player)
	end
end)
