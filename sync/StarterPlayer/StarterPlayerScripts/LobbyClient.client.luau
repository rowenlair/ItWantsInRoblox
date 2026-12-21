--!strict
-- Lobby (client): the sign and outline colour on every party pad, the host's party menu, and the
-- fade to black when a match starts. LobbyService (server) owns every decision; this draws the
-- attributes it sets and sends it button presses.

local CONFIG = {
	REMOTE_NAME = "LobbyRemote",
	MAX_SIZE = 4,
	MESSAGE_TIME = 4, -- seconds a message such as "The host left" stays up

	OPEN_COLOR = Color3.fromRGB(215, 205, 185),
	SETUP_COLOR = Color3.fromRGB(235, 160, 50),
	PUBLIC_COLOR = Color3.fromRGB(80, 190, 105),
	FRIENDS_COLOR = Color3.fromRGB(85, 135, 240),
	STARTING_COLOR = Color3.fromRGB(200, 35, 35),

	PANEL_COLOR = Color3.fromRGB(16, 13, 14),
	BUTTON_COLOR = Color3.fromRGB(42, 36, 37),
	SELECTED_COLOR = Color3.fromRGB(150, 28, 28),
	TEXT_COLOR = Color3.fromRGB(222, 214, 200),
	MUTED_COLOR = Color3.fromRGB(150, 143, 133),
	FONT = Enum.Font.SpecialElite,
}

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local TeleportService = game:GetService("TeleportService")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")

if not game:IsLoaded() then
	game.Loaded:Wait()
end
if workspace:GetAttribute("GameMode") == "Match" then
	return
end

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local remote = ReplicatedStorage:WaitForChild(CONFIG.REMOTE_NAME) :: RemoteEvent
local padFolder = workspace:WaitForChild("Lobby"):WaitForChild("PartyPads")

------------------------------------------------------------------------
-- UI helpers
------------------------------------------------------------------------
local function corner(parent: Instance, radius: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
end

local function text(parent: Instance, value: string, size: number, color: Color3): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Font = CONFIG.FONT
	l.Text = value
	l.TextSize = size
	l.TextColor3 = color
	l.TextWrapped = true
	l.Parent = parent
	return l
end

local function button(parent: Instance, value: string, color: Color3): TextButton
	local b = Instance.new("TextButton")
	b.BackgroundColor3 = color
	b.BorderSizePixel = 0
	b.Font = CONFIG.FONT
	b.Text = value
	b.TextSize = 20
	b.TextColor3 = CONFIG.TEXT_COLOR
	b.Parent = parent
	corner(b, 6)
	return b
end

local function row(parent: Instance, order: number, height: number): Frame
	local f = Instance.new("Frame")
	f.BackgroundTransparency = 1
	f.Size = UDim2.new(1, 0, 0, height)
	f.LayoutOrder = order
	f.Parent = parent
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.Padding = UDim.new(0, 8)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = f
	return f
end

------------------------------------------------------------------------
-- Party menu
------------------------------------------------------------------------
local gui = Instance.new("ScreenGui")
gui.Name = "LobbyGui"
gui.ResetOnSpawn = false
gui.DisplayOrder = 20

local panel = Instance.new("Frame")
panel.Name = "PartyMenu"
panel.AnchorPoint = Vector2.new(1, 0.5)
panel.Position = UDim2.new(1, -20, 0.45, 0)
panel.Size = UDim2.fromOffset(330, 0)
panel.AutomaticSize = Enum.AutomaticSize.Y
panel.BackgroundColor3 = CONFIG.PANEL_COLOR
panel.BackgroundTransparency = 0.08
panel.BorderSizePixel = 0
panel.Visible = false
panel.Parent = gui
corner(panel, 10)
local stroke = Instance.new("UIStroke")
stroke.Color = CONFIG.SELECTED_COLOR
stroke.Thickness = 2
stroke.Parent = panel
local padding = Instance.new("UIPadding")
padding.PaddingTop, padding.PaddingBottom = UDim.new(0, 16), UDim.new(0, 16)
padding.PaddingLeft, padding.PaddingRight = UDim.new(0, 16), UDim.new(0, 16)
padding.Parent = panel
local list = Instance.new("UIListLayout")
list.Padding = UDim.new(0, 9)
list.SortOrder = Enum.SortOrder.LayoutOrder
list.Parent = panel

-- Shrink on small screens
local scale = Instance.new("UIScale")
scale.Parent = panel

local function heading(value: string, order: number, height: number, size: number, color: Color3): TextLabel
	local l = text(panel, value, size, color)
	l.Size = UDim2.new(1, 0, 0, height)
	l.LayoutOrder = order
	l.TextXAlignment = Enum.TextXAlignment.Left
	return l
end

local title = heading("Your party", 1, 30, 26, CONFIG.TEXT_COLOR)

local privacyHeading = heading("Who can join", 2, 18, 16, CONFIG.MUTED_COLOR)
local privacyRow = row(panel, 3, 44)
privacyRow.Name = "Privacy"
local privacyButtons: { [string]: TextButton } = {}
for i, option in { { "Public", "Public" }, { "Friends", "Friends only" } } do
	local b = button(privacyRow, option[2], CONFIG.BUTTON_COLOR)
	b.Size = UDim2.new(0.5, -4, 1, 0)
	b.LayoutOrder = i
	b.Name = option[1]
	b.Activated:Connect(function()
		remote:FireServer("Privacy", option[1])
	end)
	privacyButtons[option[1]] = b
end

local sizeHeading = heading("Players", 4, 18, 16, CONFIG.MUTED_COLOR)
local sizeRow = row(panel, 5, 52)
sizeRow.Name = "Sizes"
local sizeButtons: { TextButton } = {}
for size = 1, CONFIG.MAX_SIZE do
	local b = button(sizeRow, tostring(size), CONFIG.BUTTON_COLOR)
	b.Size = UDim2.new(1 / CONFIG.MAX_SIZE, -6, 1, 0)
	b.TextSize = 26
	b.LayoutOrder = size
	b.Name = "Size" .. size
	b.Activated:Connect(function()
		remote:FireServer("Size", size)
	end)
	sizeButtons[size] = b
end

local status = heading("", 6, 44, 18, CONFIG.MUTED_COLOR)
local members = heading("", 7, 92, 20, CONFIG.TEXT_COLOR)
members.TextYAlignment = Enum.TextYAlignment.Top

local primary = button(panel, "Create party", CONFIG.SELECTED_COLOR)
primary.Size = UDim2.new(1, 0, 0, 48)
primary.LayoutOrder = 8
primary.Name = "Primary"
local primaryAction = "Create"
primary.Activated:Connect(function()
	remote:FireServer(primaryAction)
end)

local leave = button(panel, "Leave pad", CONFIG.BUTTON_COLOR)
leave.Size = UDim2.new(1, 0, 0, 38)
leave.LayoutOrder = 9
leave.Name = "Leave"
leave.TextSize = 18
leave.Activated:Connect(function()
	remote:FireServer("Leave")
end)

-- One line at the top for "party is full", "friends only" and so on
local notice = text(gui, "", 22, CONFIG.TEXT_COLOR)
notice.AnchorPoint = Vector2.new(0.5, 0)
notice.Position = UDim2.fromScale(0.5, 0.1)
notice.Size = UDim2.new(0.8, 0, 0, 60)
notice.TextStrokeTransparency = 0.3

-- Fade to black while the match starts
local fadeGui = Instance.new("ScreenGui")
fadeGui.Name = "EnteringMatch"
fadeGui.ResetOnSpawn = false
fadeGui.DisplayOrder = 500
fadeGui.ScreenInsets = Enum.ScreenInsets.None
fadeGui.Enabled = false
local fade = Instance.new("CanvasGroup")
fade.Size = UDim2.fromScale(1, 1)
fade.BackgroundColor3 = Color3.new(0, 0, 0)
fade.BorderSizePixel = 0
fade.Active = true
fade.GroupTransparency = 1
fade.Parent = fadeGui
local fadeText = text(fade, "Entering the house...", 36, Color3.fromRGB(190, 28, 28))
fadeText.Size = UDim2.fromScale(1, 1)

-- Roblox shows this copy during the teleport itself
local teleportGui = fadeGui:Clone()
teleportGui.Enabled = true;
(teleportGui:FindFirstChildOfClass("CanvasGroup") :: CanvasGroup).GroupTransparency = 0
TeleportService:SetTeleportGui(teleportGui)

gui.Parent = playerGui
fadeGui.Parent = playerGui

local function onLaunching()
	local launching = player:GetAttribute("Launching") == true
	if launching then
		fadeGui.Enabled = true
	end
	local tween = TweenService:Create(fade, TweenInfo.new(0.8), { GroupTransparency = if launching then 0 else 1 })
	tween.Completed:Connect(function(state)
		if state == Enum.PlaybackState.Completed and not launching then
			fadeGui.Enabled = false
		end
	end)
	tween:Play()
end
player:GetAttributeChangedSignal("Launching"):Connect(onLaunching)

local message, messageUntil = "", 0
remote.OnClientEvent:Connect(function(kind: string, value: string)
	if kind == "Message" then
		message, messageUntil = value, os.clock() + CONFIG.MESSAGE_TIME
	end
end)

------------------------------------------------------------------------
-- Pad signs
------------------------------------------------------------------------
type Sign = { model: Model, board: BillboardGui, top: TextLabel, bottom: TextLabel, color: Color3? }
local signs: { [Instance]: Sign } = {}

local function addSign(model: Instance)
	if not model:IsA("Model") or signs[model] then
		return
	end
	local base = model:WaitForChild("Base", 30)
	local point = base and base:WaitForChild("SignPoint", 30)
	if not point or not point:IsA("Attachment") then
		return
	end
	local board = Instance.new("BillboardGui")
	board.Name = "PadSign_" .. tostring(model:GetAttribute("PadNumber"))
	board.Adornee = point
	board.Size = UDim2.fromScale(12, 3.6) -- studs
	board.LightInfluence = 0
	board.MaxDistance = 120
	board.ResetOnSpawn = false
	local top = text(board, "", 10, CONFIG.TEXT_COLOR)
	top.Size = UDim2.fromScale(1, 0.55)
	top.TextScaled = true
	local bottom = text(board, "", 10, CONFIG.MUTED_COLOR)
	bottom.Position = UDim2.fromScale(0, 0.58)
	bottom.Size = UDim2.fromScale(1, 0.4)
	bottom.TextScaled = true
	board.Parent = playerGui
	signs[model] = { model = model, board = board, top = top, bottom = bottom, color = nil }
end
for _, model in padFolder:GetChildren() do
	task.spawn(addSign, model)
end
padFolder.ChildAdded:Connect(addSign)

local function secondsLeft(model: Model): number
	local endsAt = (model:GetAttribute("EndsAt") :: number?) or 0
	return math.max(0, math.ceil(endsAt - workspace:GetServerTimeNow()))
end

local function updateSign(sign: Sign)
	local model = sign.model
	-- The menu already covers the pad you are standing on
	local mine = player:GetAttribute("LobbyPad") == model:GetAttribute("PadNumber")
	sign.board.Enabled = not mine and player:GetAttribute("InLobby") ~= false
	local state = model:GetAttribute("State")
	local friends = model:GetAttribute("Privacy") == "Friends"
	local color, top, bottom
	if state == "Setup" then
		color = CONFIG.SETUP_COLOR
		top = `{model:GetAttribute("HostName")}'s party`
		bottom = "Setting up..."
	elseif state == "Waiting" then
		color = if friends then CONFIG.FRIENDS_COLOR else CONFIG.PUBLIC_COLOR
		top = `{model:GetAttribute("HostName")}'s party  {model:GetAttribute("Count")}/{model:GetAttribute("Max")}`
		bottom = `{if friends then "Friends only" else "Public"} - starts in {secondsLeft(model)}s`
	elseif state == "Starting" then
		color = CONFIG.STARTING_COLOR
		top = "Entering..."
		bottom = ""
	else
		color = CONFIG.OPEN_COLOR
		top = "Start a party"
		bottom = "Step in"
	end
	sign.top.Text = top
	sign.bottom.Text = bottom
	if sign.color ~= color then
		sign.color = color
		local info = TweenInfo.new(0.4)
		for _, d in model:GetDescendants() do
			if d:IsA("BasePart") and d.Name == "Outline" or d:IsA("Light") then
				TweenService:Create(d, info, { Color = color }):Play()
			end
		end
	end
end

------------------------------------------------------------------------
-- Refresh
------------------------------------------------------------------------
local function padNumbered(number: number): Model?
	for _, sign in signs do
		if sign.model:GetAttribute("PadNumber") == number then
			return sign.model
		end
	end
	return nil
end

local function updateMenu()
	local role = player:GetAttribute("LobbyRole")
	local number = (player:GetAttribute("LobbyPad") :: number?) or 0
	local pad = if number > 0 then padNumbered(number) else nil
	local show = pad ~= nil and (role == "Host" or role == "Member") and not player:GetAttribute("Launching")

	if pad and show then
		local host = role == "Host"
		local setup = pad:GetAttribute("State") == "Setup"
		title.Text = if host then "Your party" else `{pad:GetAttribute("HostName")}'s party`
		privacyHeading.Visible, privacyRow.Visible = setup, setup
		sizeHeading.Visible, sizeRow.Visible = setup, setup
		status.Visible, members.Visible = not setup, not setup
		for option, b in privacyButtons do
			b.BackgroundColor3 = if pad:GetAttribute("Privacy") == option
				then CONFIG.SELECTED_COLOR
				else CONFIG.BUTTON_COLOR
		end
		for size, b in sizeButtons do
			b.BackgroundColor3 = if pad:GetAttribute("Max") == size then CONFIG.SELECTED_COLOR else CONFIG.BUTTON_COLOR
		end
		local privacy = if pad:GetAttribute("Privacy") == "Friends" then "Friends only" else "Public"
		status.Text = `{privacy}  {pad:GetAttribute("Count")}/{pad:GetAttribute("Max")}\nStarts in {secondsLeft(pad)}s`
		members.Text = tostring(pad:GetAttribute("Members") or "")
		primary.Visible = host
		primaryAction = if setup then "Create" else "Start"
		primary.Text = if setup then "Create party" else "Start now"
	end

	if show ~= panel.Visible then
		panel.Visible = show
		-- Let gamepad players use the menu straight away
		if show and UserInputService.PreferredInput == Enum.PreferredInput.Gamepad then
			GuiService.SelectedObject = if role == "Host" then primary else leave
		elseif not show and GuiService.SelectedObject and GuiService.SelectedObject:IsDescendantOf(panel) then
			GuiService.SelectedObject = nil
		end
	end

	local padNotice = tostring(player:GetAttribute("LobbyNotice") or "")
	notice.Text = if os.clock() < messageUntil then message else padNotice
end

while true do
	gui.Enabled = player:GetAttribute("InLobby") ~= false
	local camera = workspace.CurrentCamera
	if camera then
		scale.Scale = math.clamp(camera.ViewportSize.Y / 620, 0.6, 1)
	end
	for _, sign in signs do
		updateSign(sign)
	end
	updateMenu()
	task.wait(0.1)
end
