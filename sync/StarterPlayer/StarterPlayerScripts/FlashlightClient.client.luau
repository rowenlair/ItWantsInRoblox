--!strict
-- Flashlight (client): aims every flashlight beam (yours at your camera, others' from their
-- replicated aim), shows the battery bar, and binds Ultra Bright Mode (Q / mobile button).

local CONFIG = {
	ULTRA_KEYS = { Enum.KeyCode.Q, Enum.KeyCode.ButtonY },
	EQUIP_KEYS = { Enum.KeyCode.F }, -- pulls out the flashlight (press again to put it away)
	EQUIP_KEY_TOGGLES = true, -- false = F only ever equips it, never puts it away
	ULTRA_BUTTON_TITLE = "Ultra",
	AIM_SEND_INTERVAL = 0.1, -- seconds between aim updates sent to the server
	AIM_SEND_MIN_CHANGE = 0.995, -- resend when the aim's dot with the last sent drops below this
	OTHER_AIM_SMOOTHING = 12, -- how quickly other players' beams follow their aim

	-- Battery bar
	BAR_SIZE = UDim2.fromOffset(180, 14),
	BAR_POSITION = UDim2.new(0.5, 0, 1, -24), -- bottom center, above the hotbar edge
	BAR_FULL_COLOR = Color3.fromRGB(255, 230, 120),
	BAR_LOW_COLOR = Color3.fromRGB(255, 70, 50),
	BAR_LOW_FRACTION = 0.2,
	ULTRA_SCREEN_FLASH = 0.5, -- how white your screen flashes on Ultra (0 = off, 1 = full)

	-- Names shared with FlashlightService
	TOOL_ATTRIBUTE = "IsFlashlight",
	CHARGE_ATTRIBUTE = "FlashlightCharge",
	MAX_CHARGE_ATTRIBUTE = "FlashlightMaxCharge",
	AIM_ATTRIBUTE = "FlashlightAim",
	BEAM_NAME = "FlashlightBeam",
	REMOTE_NAME = "FlashlightRemote",
}

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ContextActionService = game:GetService("ContextActionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local player = Players.LocalPlayer
local remote = ReplicatedStorage:WaitForChild(CONFIG.REMOTE_NAME) :: RemoteEvent
local ULTRA_ACTION = "FlashlightUltra"

------------------------------------------------------------------------
-- Battery UI
------------------------------------------------------------------------
local gui = Instance.new("ScreenGui")
gui.Name = "FlashlightHud"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.Enabled = false

local frame = Instance.new("Frame")
frame.AnchorPoint = Vector2.new(0.5, 1)
frame.Position = CONFIG.BAR_POSITION
frame.Size = CONFIG.BAR_SIZE
frame.BackgroundColor3 = Color3.fromRGB(20, 20, 20)
frame.BackgroundTransparency = 0.3
frame.BorderSizePixel = 0
frame.Parent = gui
Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 4)

local fill = Instance.new("Frame")
fill.Size = UDim2.fromScale(1, 1)
fill.BackgroundColor3 = CONFIG.BAR_FULL_COLOR
fill.BorderSizePixel = 0
fill.Parent = frame
Instance.new("UICorner", fill).CornerRadius = UDim.new(0, 4)

local label = Instance.new("TextLabel")
label.BackgroundTransparency = 1
label.Size = UDim2.new(1, 0, 0, 18)
label.Position = UDim2.fromOffset(0, -20)
label.Font = Enum.Font.GothamBold
label.TextSize = 14
label.TextColor3 = Color3.new(1, 1, 1)
label.TextStrokeTransparency = 0.5
label.Text = "Flashlight"
label.Parent = frame

local flash = Instance.new("Frame")
flash.Size = UDim2.fromScale(1, 1)
flash.BackgroundColor3 = Color3.new(1, 1, 1)
flash.BackgroundTransparency = 1
flash.BorderSizePixel = 0
flash.ZIndex = 10
flash.Parent = gui

gui.Parent = player:WaitForChild("PlayerGui")

local function updateBar()
	local max = (player:GetAttribute(CONFIG.MAX_CHARGE_ATTRIBUTE) :: number?) or 1
	local charge = (player:GetAttribute(CONFIG.CHARGE_ATTRIBUTE) :: number?) or 0
	local fraction = math.clamp(charge / max, 0, 1)
	fill.Size = UDim2.fromScale(fraction, 1)
	fill.BackgroundColor3 = if fraction <= CONFIG.BAR_LOW_FRACTION then CONFIG.BAR_LOW_COLOR else CONFIG.BAR_FULL_COLOR
	label.Text = if charge <= 0
		then "Flashlight dead - recharge at a station"
		else string.format("Flashlight %d%%", math.ceil(fraction * 100))
end
player:GetAttributeChangedSignal(CONFIG.CHARGE_ATTRIBUTE):Connect(updateBar)
player:GetAttributeChangedSignal(CONFIG.MAX_CHARGE_ATTRIBUTE):Connect(updateBar)
updateBar()

------------------------------------------------------------------------
-- Ultra Bright Mode input (only bound while the flashlight is in your hand)
------------------------------------------------------------------------
local function onUltra(_: string, state: Enum.UserInputState): Enum.ContextActionResult
	if state == Enum.UserInputState.Begin then
		local charge = (player:GetAttribute(CONFIG.CHARGE_ATTRIBUTE) :: number?) or 0
		if charge > 0 then
			remote:FireServer("Ultra", workspace.CurrentCamera.CFrame.LookVector)
			if CONFIG.ULTRA_SCREEN_FLASH > 0 then
				flash.BackgroundTransparency = 1 - CONFIG.ULTRA_SCREEN_FLASH
				TweenService:Create(flash, TweenInfo.new(0.4), { BackgroundTransparency = 1 }):Play()
			end
		end
	end
	return Enum.ContextActionResult.Sink
end

local equipped = false
local function setEquipped(value: boolean)
	if value == equipped then
		return
	end
	equipped = value
	gui.Enabled = value
	if value then
		ContextActionService:BindActionAtPriority(
			ULTRA_ACTION,
			onUltra,
			true, -- on-screen button on touch devices
			Enum.ContextActionPriority.High.Value,
			table.unpack(CONFIG.ULTRA_KEYS)
		)
		ContextActionService:SetTitle(ULTRA_ACTION, CONFIG.ULTRA_BUTTON_TITLE)
	else
		ContextActionService:UnbindAction(ULTRA_ACTION)
	end
end

local function holdingFlashlight(char: Model?): boolean
	if not char then
		return false
	end
	for _, child in char:GetChildren() do
		if child:IsA("Tool") and child:GetAttribute(CONFIG.TOOL_ATTRIBUTE) then
			return true
		end
	end
	return false
end

------------------------------------------------------------------------
-- F: equip the flashlight from anywhere in the backpack
------------------------------------------------------------------------
local EQUIP_ACTION = "FlashlightEquip"
local function onEquipKey(_: string, state: Enum.UserInputState): Enum.ContextActionResult
	if state ~= Enum.UserInputState.Begin then
		return Enum.ContextActionResult.Pass
	end
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not char or not hum or hum.Health <= 0 then
		return Enum.ContextActionResult.Pass
	end
	if holdingFlashlight(char) then
		if CONFIG.EQUIP_KEY_TOGGLES then
			hum:UnequipTools()
		end
		return Enum.ContextActionResult.Sink
	end
	local backpack = player:FindFirstChildOfClass("Backpack")
	if backpack then
		for _, tool in backpack:GetChildren() do
			if tool:IsA("Tool") and tool:GetAttribute(CONFIG.TOOL_ATTRIBUTE) then
				hum:EquipTool(tool)
				break
			end
		end
	end
	return Enum.ContextActionResult.Sink
end
ContextActionService:BindAction(EQUIP_ACTION, onEquipKey, false, table.unpack(CONFIG.EQUIP_KEYS))

local function onCharacterAdded(char: Model)
	setEquipped(holdingFlashlight(char))
	char.ChildAdded:Connect(function()
		setEquipped(holdingFlashlight(char))
	end)
	char.ChildRemoved:Connect(function()
		setEquipped(holdingFlashlight(char))
	end)
	local hum = char:WaitForChild("Humanoid") :: Humanoid
	hum.Died:Connect(function()
		setEquipped(false)
	end)
end
if player.Character then
	task.spawn(onCharacterAdded, player.Character)
end
player.CharacterAdded:Connect(onCharacterAdded)

------------------------------------------------------------------------
-- Aiming beams. Beams hang off the HumanoidRootPart (which never bobs), and only their
-- direction changes: yours follows your camera, others' follow their replicated aim.
------------------------------------------------------------------------
local lastSentAim = Vector3.zero
local lastSendTime = 0
local smoothedAim: { [Model]: Vector3 } = {}

local function pointBeam(attachment: Attachment, direction: Vector3)
	local origin = attachment.WorldPosition
	attachment.WorldCFrame = CFrame.lookAt(origin, origin + direction)
end

RunService.RenderStepped:Connect(function(dt)
	local alpha = 1 - math.exp(-CONFIG.OTHER_AIM_SMOOTHING * dt)
	for _, other in Players:GetPlayers() do
		local char = other.Character
		local hrp = char and char:FindFirstChild("HumanoidRootPart")
		local beam = hrp and hrp:FindFirstChild(CONFIG.BEAM_NAME)
		if char and beam and beam:IsA("Attachment") then
			if other == player then
				local look = workspace.CurrentCamera.CFrame.LookVector
				pointBeam(beam, look)
				local now = os.clock()
				if now - lastSendTime >= CONFIG.AIM_SEND_INTERVAL and look:Dot(lastSentAim) < CONFIG.AIM_SEND_MIN_CHANGE then
					lastSendTime = now
					lastSentAim = look
					remote:FireServer("Aim", look)
				end
			else
				local target = (char:GetAttribute(CONFIG.AIM_ATTRIBUTE) :: Vector3?) or (hrp :: BasePart).CFrame.LookVector
				local current = smoothedAim[char] or target
				current = current:Lerp(target, alpha)
				if current.Magnitude > 0.01 then
					current = current.Unit
					smoothedAim[char] = current
					pointBeam(beam, current)
				end
			end
		end
	end
	for char in smoothedAim do
		if not char.Parent then
			smoothedAim[char] = nil
		end
	end
end)
