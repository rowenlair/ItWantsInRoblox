--!strict
-- Closet hiding (client): first-person view from inside the closet. Looking left cracks the
-- RIGHT door open, looking right cracks the LEFT door, so you peek out through the gap.
-- Openness follows the camera's turn continuously. Also draws other players' peeking doors.

local CONFIG = {
	DOOR_WIDENESS = 40, -- degrees a door swings open at full peek; raise to open wider
	PEEK_START_ANGLE = 3, -- small dead zone looking straight ahead, so both doors stay shut
	PEEK_FULL_ANGLE = 45, -- at this look angle the door is open the full DOOR_WIDENESS
	CAMERA_FORWARD = 0.7, -- studs the eye sits in front of Main.HideAttachment, toward the doors
	CAMERA_PEEK_LEAN = 0.3, -- extra studs the eye leans toward the doors at full peek
	CAMERA_PEEK_SIDE = 0.5, -- studs the eye slides sideways behind the opening door at full peek
	MAX_YAW = 70, -- how far you can turn your head left/right inside the closet
	MAX_PITCH = 35, -- how far you can look up/down
	MOUSE_SENSITIVITY = 0.25, -- degrees per pixel
	TOUCH_SENSITIVITY = 0.3, -- degrees per pixel dragged
	GAMEPAD_LOOK_SPEED = 120, -- degrees per second at full right stick
	CAMERA_OFFSET = Vector3.new(0, 0.6, 0), -- eye height relative to Main.HideAttachment
	FIELD_OF_VIEW = 70,
	DOOR_SMOOTHING = 12, -- higher = doors follow your look faster
	PEEK_SEND_INTERVAL = 0.1, -- seconds between peek updates sent to the server
	PEEK_SOUND_THRESHOLD = 0.08, -- door openness that plays the Peek creak
	EXIT_KEYS = { Enum.KeyCode.E, Enum.KeyCode.ButtonB },
	EXIT_BUTTON_TITLE = "Exit",

	CLOSET_TAG = "Closet",
	REMOTE_NAME = "ClosetRemote",
	HIDING_ATTRIBUTE = "Hiding",
	OCCUPANT_ATTRIBUTE = "OccupantUserId",
	DOOR_ATTRIBUTE_PREFIX = "Open_",
}

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local player = Players.LocalPlayer
local remote = ReplicatedStorage:WaitForChild(CONFIG.REMOTE_NAME) :: RemoteEvent
local EXIT_ACTION = "ClosetExit"

type Door = {
	motor: Motor6D,
	baseC0: CFrame,
	openSign: number, -- rotation direction that swings the door outward
	isLeft: boolean, -- from the hider's point of view
	current: number, -- rendered openness 0..1
}
type Closet = { model: Model, main: BasePart, hide: Attachment, doors: { Door } }

local closets: { [Model]: Closet } = {}

------------------------------------------------------------------------
-- Closet setup
------------------------------------------------------------------------
local function doorCenterFor(main: BasePart, motor: Motor6D, c0: CFrame): Vector3
	return (main.CFrame * c0 * motor.C1:Inverse()).Position
end

local function registerCloset(model: Instance)
	if not model:IsA("Model") or closets[model] then
		return
	end
	local main = model:WaitForChild("Main", 10) :: BasePart?
	local hide = main and main:WaitForChild("HideAttachment", 10) :: Attachment?
	if not main or not hide then
		return
	end
	local forward = hide.WorldCFrame.LookVector
	local right = hide.WorldCFrame.RightVector

	local doors = {}
	for _, motor in main:GetChildren() do
		if motor:IsA("Motor6D") and motor.Part1 then
			local baseC0 = motor.C0
			local test = math.rad(20)
			local plus = doorCenterFor(main, motor, baseC0 * CFrame.Angles(0, test, 0))
			local minus = doorCenterFor(main, motor, baseC0 * CFrame.Angles(0, -test, 0))
			local openSign = if (plus - main.Position):Dot(forward) > (minus - main.Position):Dot(forward)
				then 1
				else -1
			local isLeft = (motor.Part1.Position - hide.WorldPosition):Dot(right) < 0
			table.insert(doors, { motor = motor, baseC0 = baseC0, openSign = openSign, isLeft = isLeft, current = 0 })
		end
	end
	closets[model] = { model = model, main = main, hide = hide, doors = doors }
end

for _, model in CollectionService:GetTagged(CONFIG.CLOSET_TAG) do
	task.spawn(registerCloset, model)
end
CollectionService:GetInstanceAddedSignal(CONFIG.CLOSET_TAG):Connect(registerCloset)
CollectionService:GetInstanceRemovedSignal(CONFIG.CLOSET_TAG):Connect(function(model)
	closets[model :: Model] = nil
end)

------------------------------------------------------------------------
-- Hiding state
------------------------------------------------------------------------
local myCloset: Closet? = nil
local yaw, pitch = 0, 0
local gamepadLook = Vector2.zero
local localTargets: { [Door]: number } = {}
local lastSent: { [string]: number } = {}
local lastSendTime = 0

local function setCharacterHidden(hidden: boolean)
	local char = player.Character
	if not char then
		return
	end
	for _, d in char:GetDescendants() do
		if d:IsA("BasePart") or d:IsA("Decal") then
			d.LocalTransparencyModifier = if hidden then 1 else 0
		end
	end
end

local function onExitAction(_: string, state: Enum.UserInputState): Enum.ContextActionResult
	if state == Enum.UserInputState.Begin then
		remote:FireServer("Exit")
	end
	return Enum.ContextActionResult.Sink
end

local function findMyCloset(): Closet?
	for _, closet in closets do
		if closet.model:GetAttribute(CONFIG.OCCUPANT_ATTRIBUTE) == player.UserId then
			return closet
		end
	end
	return nil
end

local function startHiding()
	local closet = findMyCloset()
	if not closet or myCloset then
		return
	end
	myCloset = closet
	yaw, pitch = 0, 0
	table.clear(localTargets)
	table.clear(lastSent)

	local camera = workspace.CurrentCamera
	camera.CameraType = Enum.CameraType.Scriptable
	camera.FieldOfView = CONFIG.FIELD_OF_VIEW

	ContextActionService:BindActionAtPriority(
		EXIT_ACTION,
		onExitAction,
		true, -- on-screen button on touch devices
		Enum.ContextActionPriority.High.Value,
		table.unpack(CONFIG.EXIT_KEYS)
	)
	ContextActionService:SetTitle(EXIT_ACTION, CONFIG.EXIT_BUTTON_TITLE)
end

local function stopHiding()
	if not myCloset then
		return
	end
	myCloset = nil
	table.clear(localTargets)
	ContextActionService:UnbindAction(EXIT_ACTION)
	UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	setCharacterHidden(false)

	local camera = workspace.CurrentCamera
	local char = player.Character
	camera.CameraType = Enum.CameraType.Custom
	camera.CameraSubject = char and char:FindFirstChildOfClass("Humanoid")
end

local function refreshHiding()
	if player:GetAttribute(CONFIG.HIDING_ATTRIBUTE) then
		-- the closet's occupant attribute can arrive a moment after the player's
		for _ = 1, 30 do
			if findMyCloset() then
				break
			end
			task.wait(0.05)
		end
		startHiding()
	else
		stopHiding()
	end
end

player:GetAttributeChangedSignal(CONFIG.HIDING_ATTRIBUTE):Connect(refreshHiding)
player.CharacterAdded:Connect(stopHiding)
task.spawn(refreshHiding)

------------------------------------------------------------------------
-- Looking around inside the closet
------------------------------------------------------------------------
UserInputService.InputChanged:Connect(function(input, gameProcessed)
	if not myCloset then
		return
	end
	if input.UserInputType == Enum.UserInputType.MouseMovement then
		yaw -= input.Delta.X * CONFIG.MOUSE_SENSITIVITY
		pitch -= input.Delta.Y * CONFIG.MOUSE_SENSITIVITY
	elseif input.UserInputType == Enum.UserInputType.Touch and not gameProcessed then
		yaw -= input.Delta.X * CONFIG.TOUCH_SENSITIVITY
		pitch -= input.Delta.Y * CONFIG.TOUCH_SENSITIVITY
	elseif input.KeyCode == Enum.KeyCode.Thumbstick2 then
		gamepadLook = Vector2.new(input.Position.X, input.Position.Y)
	end
	yaw = math.clamp(yaw, -CONFIG.MAX_YAW, CONFIG.MAX_YAW)
	pitch = math.clamp(pitch, -CONFIG.MAX_PITCH, CONFIG.MAX_PITCH)
end)

local function peekAmount(lookAngle: number): number
	return math.clamp(
		(lookAngle - CONFIG.PEEK_START_ANGLE) / (CONFIG.PEEK_FULL_ANGLE - CONFIG.PEEK_START_ANGLE),
		0,
		1
	)
end

local function updateHiddenView(dt: number)
	local closet = myCloset :: Closet
	local camera = workspace.CurrentCamera

	if gamepadLook.Magnitude > 0.15 then
		yaw = math.clamp(yaw - gamepadLook.X * CONFIG.GAMEPAD_LOOK_SPEED * dt, -CONFIG.MAX_YAW, CONFIG.MAX_YAW)
		pitch = math.clamp(pitch + gamepadLook.Y * CONFIG.GAMEPAD_LOOK_SPEED * dt, -CONFIG.MAX_PITCH, CONFIG.MAX_PITCH)
	end

	UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
	camera.CameraType = Enum.CameraType.Scriptable
	setCharacterHidden(true)

	-- Positive yaw = looking left, negative = looking right. Each side's amount grows
	-- continuously with the turn, and is 0 for the other side, so sweeping from right to
	-- left closes one door as the other opens.
	local lookLeft, lookRight = peekAmount(yaw), peekAmount(-yaw)
	local peek = math.max(lookLeft, lookRight)

	-- Eye sits forward toward the doors, leans in as you peek, and slides sideways behind the
	-- opening door (right when looking left, left when looking right) to see out the gap
	local hideCF = closet.hide.WorldCFrame
	local forward = hideCF.LookVector
	local eye = hideCF.Position
		+ CONFIG.CAMERA_OFFSET
		+ forward * (CONFIG.CAMERA_FORWARD + CONFIG.CAMERA_PEEK_LEAN * peek)
		+ hideCF.RightVector * (CONFIG.CAMERA_PEEK_SIDE * (lookLeft - lookRight))
	local base = CFrame.lookAt(eye, eye + forward)
	camera.CFrame = base * CFrame.Angles(0, math.rad(yaw), 0) * CFrame.Angles(math.rad(pitch), 0, 0)

	local amounts = {}
	local changed = false
	for _, door in closet.doors do
		-- Looking left opens the right door; looking right opens the left door
		local target = if door.isLeft then lookRight else lookLeft
		local previous = localTargets[door] or 0
		if previous < CONFIG.PEEK_SOUND_THRESHOLD and target >= CONFIG.PEEK_SOUND_THRESHOLD then
			local creak = closet.main:FindFirstChild("Peek")
			if creak and creak:IsA("Sound") then
				creak:Play()
			end
		end
		localTargets[door] = target
		amounts[door.motor.Name] = target
		if math.abs(target - (lastSent[door.motor.Name] or 0)) > 0.02 then
			changed = true
		end
	end

	local now = os.clock()
	if changed and now - lastSendTime >= CONFIG.PEEK_SEND_INTERVAL then
		lastSendTime = now
		for name, value in amounts do
			lastSent[name] = value
		end
		remote:FireServer("Peek", closet.model, amounts)
	end
end

------------------------------------------------------------------------
-- Door rendering (own closet from local look, others from replicated attributes)
------------------------------------------------------------------------
RunService.RenderStepped:Connect(function(dt)
	if myCloset then
		updateHiddenView(dt)
	end

	local alpha = 1 - math.exp(-CONFIG.DOOR_SMOOTHING * dt)
	for _, closet in closets do
		local mine = closet == myCloset
		for _, door in closet.doors do
			local target = if mine
				then localTargets[door] or 0
				else (closet.model:GetAttribute(CONFIG.DOOR_ATTRIBUTE_PREFIX .. door.motor.Name) :: number?) or 0
			if math.abs(target - door.current) > 0.001 or door.current ~= 0 then
				door.current += (target - door.current) * alpha
				if door.current < 0.001 and target == 0 then
					door.current = 0
				end
				local angle = math.rad(door.current * CONFIG.DOOR_WIDENESS) * door.openSign
				door.motor.C0 = door.baseC0 * CFrame.Angles(0, angle, 0)
			end
		end
	end
end)
