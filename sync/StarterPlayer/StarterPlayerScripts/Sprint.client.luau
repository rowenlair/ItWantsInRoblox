--!strict
-- Sprinting: hold Shift on PC, tap the on-screen "Sprint" button on touch devices (toggle).
-- Lives in StarterPlayerScripts, so it runs once per player and survives respawns.

local CONFIG = {
	WALK_SPEED = 16,
	SPRINT_SPEED = 24,
	SPRINT_KEYS = { Enum.KeyCode.LeftShift, Enum.KeyCode.RightShift },
	BUTTON_TITLE = "Sprint",
	-- nil keeps ContextActionService's default slot next to the jump button (it never overlaps it).
	-- Set a UDim2 (relative to the jump-button area) to move it, e.g. UDim2.new(0, -10, 0, 10).
	BUTTON_POSITION = nil :: UDim2?,
	BUTTON_OFF_COLOR = Color3.fromRGB(255, 255, 255),
	BUTTON_ON_COLOR = Color3.fromRGB(110, 255, 140),
	-- Above Roblox's Shift Lock binding, so Shift sprints instead of toggling Shift Lock
	ACTION_PRIORITY = Enum.ContextActionPriority.High.Value,
}

local Players = game:GetService("Players")
local ContextActionService = game:GetService("ContextActionService")
local UserInputService = game:GetService("UserInputService")

local ACTION = "Sprint"
local player = Players.LocalPlayer

local heldKeys: { [Enum.KeyCode]: boolean } = {}
local touchToggle = false

local function isSprinting(): boolean
	return touchToggle or next(heldKeys) ~= nil
end

local function apply()
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if hum and hum.Health > 0 then
		hum.WalkSpeed = if isSprinting() then CONFIG.SPRINT_SPEED else CONFIG.WALK_SPEED
	end
	local button = ContextActionService:GetButton(ACTION)
	if button then
		button.ImageColor3 = if touchToggle then CONFIG.BUTTON_ON_COLOR else CONFIG.BUTTON_OFF_COLOR
	end
end

local function reset()
	table.clear(heldKeys)
	touchToggle = false
	apply()
end

local function onSprintAction(_: string, state: Enum.UserInputState, input: InputObject): Enum.ContextActionResult
	if input.UserInputType == Enum.UserInputType.Touch then
		-- Touch button: tap on / tap off
		if state == Enum.UserInputState.Begin then
			touchToggle = not touchToggle
			apply()
		end
		return Enum.ContextActionResult.Sink
	end

	-- Keyboard: sprint while held
	if state == Enum.UserInputState.Begin then
		heldKeys[input.KeyCode] = true
	elseif state == Enum.UserInputState.End then
		heldKeys[input.KeyCode] = nil
	elseif state == Enum.UserInputState.Cancel then
		table.clear(heldKeys)
	end
	apply()
	return Enum.ContextActionResult.Sink
end

ContextActionService:BindActionAtPriority(
	ACTION,
	onSprintAction,
	true, -- create a touch button on touch devices
	CONFIG.ACTION_PRIORITY,
	table.unpack(CONFIG.SPRINT_KEYS)
)
ContextActionService:SetTitle(ACTION, CONFIG.BUTTON_TITLE)
if CONFIG.BUTTON_POSITION then
	ContextActionService:SetPosition(ACTION, CONFIG.BUTTON_POSITION)
end

-- Releasing Shift while the window is unfocused never sends End; don't get stuck sprinting
UserInputService.WindowFocusReleased:Connect(function()
	table.clear(heldKeys)
	apply()
end)

local function onCharacterAdded(char: Model)
	local hum = char:WaitForChild("Humanoid") :: Humanoid
	reset() -- every new life starts walking
	hum.Died:Connect(reset)
end

if player.Character then
	task.spawn(onCharacterAdded, player.Character)
end
player.CharacterAdded:Connect(onCharacterAdded)
