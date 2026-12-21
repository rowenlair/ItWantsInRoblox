--!strict
-- Content warning shown while the game loads. Players arriving from the lobby with their party have
-- already seen it, so they get a short "entering" screen instead.

local CONFIG = {
	HEADING = "This game includes the following:",
	WARNINGS = {
		"Flashing lights",
		"Loud sounds",
		"Disturbing imagery",
		"Blood",
		"Psychological tension",
		"Skinwalkers",
		"Uncanny sights",
	},
	MATCH_TEXT = "Entering the house...",
	MIN_TIME = 7, -- seconds it always stays up, so there is time to read it
	MATCH_MIN_TIME = 1.5,
	FADE_TIME = 1,
}

local Players = game:GetService("Players")
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local TeleportService = game:GetService("TeleportService")
local TweenService = game:GetService("TweenService")

local player = Players.LocalPlayer
local started = os.clock()

local data = TeleportService:GetLocalPlayerTeleportData()
local enteringMatch = type(data) == "table" and data.Match == true

local gui = Instance.new("ScreenGui")
gui.Name = "ContentWarning"
gui.DisplayOrder = 1000
gui.ScreenInsets = Enum.ScreenInsets.None
gui.ResetOnSpawn = false

-- A CanvasGroup so the whole screen fades as one
local screen = Instance.new("CanvasGroup")
screen.Size = UDim2.fromScale(1, 1)
screen.BackgroundColor3 = Color3.new(0, 0, 0)
screen.BorderSizePixel = 0
screen.Active = true -- block clicks on anything underneath
screen.Parent = gui

local function label(text: string, y: number, height: number, maxSize: number, color: Color3, font: Enum.Font): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.AnchorPoint = Vector2.new(0.5, 0)
	l.Position = UDim2.fromScale(0.5, y)
	l.Size = UDim2.fromScale(0.9, height)
	l.Font = font
	l.Text = text
	l.TextColor3 = color
	l.TextScaled = true
	local limit = Instance.new("UITextSizeConstraint")
	limit.MaxTextSize = maxSize
	limit.Parent = l
	l.Parent = screen
	return l
end

local loading: TextLabel
if enteringMatch then
	loading = label(CONFIG.MATCH_TEXT, 0.45, 0.1, 40, Color3.fromRGB(190, 28, 28), Enum.Font.SpecialElite)
else
	label(CONFIG.HEADING, 0.14, 0.09, 40, Color3.fromRGB(200, 35, 35), Enum.Font.SpecialElite)
	for i, warning in CONFIG.WARNINGS do
		label(warning, 0.27 + (i - 1) * 0.068, 0.055, 28, Color3.fromRGB(215, 208, 195), Enum.Font.SpecialElite)
	end
	loading = label("Loading", 0.86, 0.05, 20, Color3.fromRGB(120, 115, 108), Enum.Font.SpecialElite)
end

gui.Parent = player:WaitForChild("PlayerGui")
ReplicatedFirst:RemoveDefaultLoadingScreen()

local minTime = if enteringMatch then CONFIG.MATCH_MIN_TIME else CONFIG.MIN_TIME
local dots = 0
while os.clock() - started < minTime or not game:IsLoaded() or not player.Character do
	if not enteringMatch then
		dots = dots % 3 + 1
		loading.Text = "Loading" .. string.rep(".", dots)
	end
	task.wait(0.4)
end

local fade = TweenService:Create(screen, TweenInfo.new(CONFIG.FADE_TIME), { GroupTransparency = 1 })
fade:Play()
fade.Completed:Wait()
gui:Destroy()
