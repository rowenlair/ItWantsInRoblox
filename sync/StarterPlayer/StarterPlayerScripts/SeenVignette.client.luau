--!strict
-- Dark red vignette while the monster can see you. ChaseAI (server) decides that and sets the
-- SeenByMonster attribute on the player; this only draws it. Stronger and faster-pulsing up close.

local CONFIG = {
	SEEN_ATTRIBUTE = "SeenByMonster",
	MONSTER_NAME = "Monster",
	COLOR = Color3.fromRGB(70, 0, 4),
	STRENGTH_FAR = 0.6, -- how solid the edges are at FAR_DISTANCE or beyond (0-1)
	STRENGTH_NEAR = 1, -- and at NEAR_DISTANCE or closer
	FAR_DISTANCE = 100, -- studs
	NEAR_DISTANCE = 15,
	FADE_IN = 0.25, -- seconds
	FADE_OUT = 1.2,
	PULSE_AMOUNT = 0.15, -- how much it throbs (0 = steady)
	PULSE_SPEED_FAR = 1, -- beats per second
	PULSE_SPEED_NEAR = 2.2,
}

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local player = Players.LocalPlayer

local gui = Instance.new("ScreenGui")
gui.Name = "SeenVignette"
gui.ResetOnSpawn = false
gui.ScreenInsets = Enum.ScreenInsets.None -- cover the whole screen, notches included
gui.DisplayOrder = -10 -- behind the flashlight bar and other HUD
gui.Enabled = false

local frame = Instance.new("Frame")
frame.Name = "Edges"
frame.Size = UDim2.fromScale(1, 1)
frame.BackgroundColor3 = CONFIG.COLOR
frame.BackgroundTransparency = 1
frame.BorderSizePixel = 0
frame.Active = false
frame.Parent = gui

-- Clear in the middle, solid at the edges
local gradient = Instance.new("UIGradient")
gradient.Type = Enum.GradientType.Elliptical
gradient.Scale = 1.3
gradient.Transparency = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 1),
	NumberSequenceKeypoint.new(0.4, 1),
	NumberSequenceKeypoint.new(0.7, 0.55),
	NumberSequenceKeypoint.new(1, 0),
})
gradient.Parent = frame
gui.Parent = player:WaitForChild("PlayerGui")

local level = 0 -- 0 hidden .. 1 fully shown
local closeness = 0 -- 0 far .. 1 near
local phase = 0

local function monsterCloseness(): number
	local monster = workspace:FindFirstChild(CONFIG.MONSTER_NAME)
	local char = player.Character
	if not monster or not monster:IsA("Model") or not char then
		return 0
	end
	local distance = (monster:GetPivot().Position - char:GetPivot().Position).Magnitude
	return 1 - math.clamp((distance - CONFIG.NEAR_DISTANCE) / (CONFIG.FAR_DISTANCE - CONFIG.NEAR_DISTANCE), 0, 1)
end

RunService.RenderStepped:Connect(function(dt)
	local seen = player:GetAttribute(CONFIG.SEEN_ATTRIBUTE) == true
	if seen then
		level = math.min(1, level + dt / CONFIG.FADE_IN)
		closeness = monsterCloseness()
	else
		level = math.max(0, level - dt / CONFIG.FADE_OUT)
	end
	gui.Enabled = level > 0
	if level == 0 then
		phase = 0
		return
	end
	phase += dt * math.lerp(CONFIG.PULSE_SPEED_FAR, CONFIG.PULSE_SPEED_NEAR, closeness)
	local pulse = 1 - CONFIG.PULSE_AMOUNT * (0.5 + 0.5 * math.cos(phase * 2 * math.pi))
	local strength = math.lerp(CONFIG.STRENGTH_FAR, CONFIG.STRENGTH_NEAR, closeness)
	frame.BackgroundTransparency = 1 - level * strength * pulse
end)
