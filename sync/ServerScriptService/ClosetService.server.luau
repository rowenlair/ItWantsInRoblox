--!strict
-- Closet hiding (server): enter with the HidePrompt, sit on the closet's Seat, leave with
-- the Exit button / E / jump. Peek amounts from the hider are replicated as door attributes.
-- Works for every Model tagged "Closet" that has Main (with EnterAttachment, ExitAttachment,
-- Door1/Door2 Motor6Ds and sounds) and a Seat.

local CONFIG = {
	CLOSET_TAG = "Closet",
	PROMPT_NAME = "HidePrompt",
	REMOTE_NAME = "ClosetRemote",
	HIDING_ATTRIBUTE = "Hiding", -- set on the Player while hidden; the monster ignores them
	OCCUPANT_ATTRIBUTE = "OccupantUserId", -- set on the closet while someone is inside
	DOOR_ATTRIBUTE_PREFIX = "Open_", -- closet attribute per door motor, 0..1 peek amount
	MAX_ENTER_DISTANCE = 10, -- server-side check from the prompt
	REENTER_COOLDOWN = 0.75, -- seconds before the closet can be entered again
	EXIT_TELEPORT_DELAY = 0.15, -- wait after unseating before moving the player out
	PEEK_MIN_INTERVAL = 0.05, -- ignore peek updates faster than this per player
}

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local remote = ReplicatedStorage:WaitForChild(CONFIG.REMOTE_NAME) :: RemoteEvent

type ClosetState = {
	model: Model,
	main: BasePart,
	seat: Seat,
	prompt: ProximityPrompt,
	doorMotors: { Motor6D },
	occupant: Player?,
	lastExit: number,
}

local closets: { [Model]: ClosetState } = {}
local playerCloset: { [Player]: ClosetState } = {}
local lastPeek: { [Player]: number } = {}

local function playSound(state: ClosetState, name: string)
	local sound = state.main:FindFirstChild(name)
	if sound and sound:IsA("Sound") then
		sound:Play()
	end
end

local function setDoorsClosed(state: ClosetState)
	for _, motor in state.doorMotors do
		state.model:SetAttribute(CONFIG.DOOR_ATTRIBUTE_PREFIX .. motor.Name, 0)
	end
end

local function exitCloset(player: Player, teleportOut: boolean)
	local state = playerCloset[player]
	if not state then
		return
	end
	playerCloset[player] = nil
	state.occupant = nil
	state.lastExit = os.clock()
	state.model:SetAttribute(CONFIG.OCCUPANT_ATTRIBUTE, nil)
	player:SetAttribute(CONFIG.HIDING_ATTRIBUTE, nil)
	setDoorsClosed(state)

	-- Unseat (destroying the weld is reliable even though the client owns the character)
	local weld = state.seat:FindFirstChild("SeatWeld")
	if weld then
		weld:Destroy()
	end

	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if teleportOut and char and hum and hum.Health > 0 then
		hum.Sit = false
		playSound(state, "SoundExit")
		local exitAtt = state.main:FindFirstChild("ExitAttachment") :: Attachment?
		local pos = if exitAtt then exitAtt.WorldPosition else state.main.Position
		-- face away from the closet
		local outward = (pos - state.main.Position) * Vector3.new(1, 0, 1)
		if outward.Magnitude < 0.01 then
			outward = state.main.CFrame.LookVector
		end
		-- Teleport once the seat weld removal has reached the client, or the client's
		-- physics (which owns the character) overrides the move
		task.delay(CONFIG.EXIT_TELEPORT_DELAY, function()
			if player.Character == char and hum.Health > 0 and not playerCloset[player] then
				char:PivotTo(CFrame.lookAt(pos, pos + outward.Unit))
			end
		end)
	end

	task.delay(CONFIG.REENTER_COOLDOWN, function()
		if not state.occupant then
			state.prompt.Enabled = true
		end
	end)
end

local function enterCloset(state: ClosetState, player: Player, alreadySeated: boolean)
	if state.occupant or playerCloset[player] then
		return
	end
	if os.clock() - state.lastExit < CONFIG.REENTER_COOLDOWN and not alreadySeated then
		return
	end
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not char or not hum or not hrp or hum.Health <= 0 or hum.Sit and not alreadySeated then
		return
	end
	if not alreadySeated then
		local promptPos = (state.prompt.Parent :: Attachment).WorldPosition
		if (hrp.Position - promptPos).Magnitude > CONFIG.MAX_ENTER_DISTANCE then
			return
		end
	end

	state.occupant = player
	playerCloset[player] = state
	state.prompt.Enabled = false
	state.model:SetAttribute(CONFIG.OCCUPANT_ATTRIBUTE, player.UserId)
	player:SetAttribute(CONFIG.HIDING_ATTRIBUTE, true)
	setDoorsClosed(state)

	if not alreadySeated then
		-- move onto the seat first so the seat weld can't drag them through the walls
		char:PivotTo(state.seat.CFrame + Vector3.new(0, 2, 0))
		state.seat:Sit(hum)
	end
	playSound(state, "SoundEnter")
end

local function registerCloset(model: Instance)
	if not model:IsA("Model") or closets[model] or not model:IsDescendantOf(workspace) then
		return
	end
	local main = model:FindFirstChild("Main") :: BasePart?
	local seat = model:FindFirstChildWhichIsA("Seat", true)
	local prompt = model:FindFirstChild(CONFIG.PROMPT_NAME, true) :: ProximityPrompt?
	if not main or not seat or not prompt then
		warn(`[ClosetService] {model:GetFullName()} needs Main, a Seat and a {CONFIG.PROMPT_NAME}`)
		return
	end
	local motors = {}
	for _, child in main:GetChildren() do
		if child:IsA("Motor6D") then
			table.insert(motors, child)
		end
	end

	local state: ClosetState = {
		model = model,
		main = main,
		seat = seat,
		prompt = prompt,
		doorMotors = motors,
		occupant = nil,
		lastExit = 0,
	}
	closets[model] = state
	setDoorsClosed(state)

	prompt.Triggered:Connect(function(player)
		enterCloset(state, player, false)
	end)

	seat:GetPropertyChangedSignal("Occupant"):Connect(function()
		local hum = seat.Occupant
		if hum then
			-- Someone ended up seated without the prompt: treat it as hiding properly
			local player = Players:GetPlayerFromCharacter(hum.Parent)
			if player and state.occupant ~= player then
				if state.occupant then
					local weld = seat:FindFirstChild("SeatWeld")
					if weld then
						weld:Destroy()
					end
				else
					enterCloset(state, player, true)
				end
			end
		elseif state.occupant then
			-- Jumped off the seat
			exitCloset(state.occupant, true)
		end
	end)
end

for _, model in CollectionService:GetTagged(CONFIG.CLOSET_TAG) do
	registerCloset(model)
end
CollectionService:GetInstanceAddedSignal(CONFIG.CLOSET_TAG):Connect(registerCloset)

remote.OnServerEvent:Connect(function(player, action: any, closetModel: any, amounts: any)
	local state = playerCloset[player]
	if not state then
		return
	end
	if action == "Exit" then
		exitCloset(player, true)
	elseif action == "Peek" then
		if closetModel ~= state.model or type(amounts) ~= "table" then
			return
		end
		local now = os.clock()
		if now - (lastPeek[player] or 0) < CONFIG.PEEK_MIN_INTERVAL then
			return
		end
		lastPeek[player] = now
		for _, motor in state.doorMotors do
			local value = amounts[motor.Name]
			if type(value) == "number" and value == value then -- not NaN
				state.model:SetAttribute(CONFIG.DOOR_ATTRIBUTE_PREFIX .. motor.Name, math.clamp(value, 0, 1))
			end
		end
	end
end)

local function onCharacterAdded(player: Player, char: Model)
	local hum = char:WaitForChild("Humanoid") :: Humanoid
	hum.Died:Connect(function()
		exitCloset(player, false)
	end)
end

local function onPlayerAdded(player: Player)
	if player.Character then
		task.spawn(onCharacterAdded, player, player.Character)
	end
	player.CharacterAdded:Connect(function(char)
		onCharacterAdded(player, char)
	end)
	player.CharacterRemoving:Connect(function()
		exitCloset(player, false)
	end)
end

Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in Players:GetPlayers() do
	onPlayerAdded(player)
end
Players.PlayerRemoving:Connect(function(player)
	exitCloset(player, false)
	lastPeek[player] = nil
end)
