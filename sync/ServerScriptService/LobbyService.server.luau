--!strict
-- Lobby and parties (server). Public servers are the lobby; each party is teleported to its own
-- reserved server of this same place, which skips the lobby and spawns everyone at the house.
--
-- Pads: the first player to step on hosts. They pick Public / Friends only and 1-4 players, then
-- create the party. Standing on the pad is being in the party; walking off leaves it.
-- Everything the client draws is replicated through attributes on the pads and players.

local CONFIG = {
	PARTY_WAIT = 30, -- seconds a new party waits for players before it starts anyway
	FULL_COUNTDOWN = 5, -- seconds until it starts once it is full (or the host presses Start)
	REOPEN_WAIT = 20, -- seconds to wait again if someone leaves a full party
	DEFAULT_SIZE = 4,
	MAX_SIZE = 4,
	DEFAULT_PRIVACY = "Public", -- or "Friends"
	TICK = 0.2,
	PAD_HEIGHT = 12, -- studs above the pad that still count as on it
	FRIEND_CACHE_TIME = 60,

	TELEPORT_ATTEMPTS = 3,
	TELEPORT_TIMEOUT = 45, -- seconds before players who never left get their controls back
	-- In a Studio playtest, start the match in the same server instead of teleporting
	STUDIO_LOCAL_START = true,

	REMOTE_NAME = "LobbyRemote",
}

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local StarterPack = game:GetService("StarterPack")
local TeleportService = game:GetService("TeleportService")
local HttpService = game:GetService("HttpService")
local RunService = game:GetService("RunService")

local lobby = workspace:WaitForChild("Lobby")
local lobbySpawn = lobby:WaitForChild("LobbySpawn") :: SpawnLocation
local houseSpawn = workspace:WaitForChild("HouseSpawn") :: SpawnLocation
local remote = ReplicatedStorage:WaitForChild(CONFIG.REMOTE_NAME) :: RemoteEvent

------------------------------------------------------------------------
-- Match server: no lobby, spawn at the house
------------------------------------------------------------------------
-- (Studio's Team Test always reports a private server, so never treat Studio as a match)
local isMatchServer = not RunService:IsStudio() and game.PrivateServerId ~= "" and game.PrivateServerOwnerId == 0
if isMatchServer then
	workspace:SetAttribute("GameMode", "Match")
	houseSpawn.Enabled = true
	lobbySpawn.Enabled = false
	lobby:Destroy()
	return
end
workspace:SetAttribute("GameMode", "Lobby")

-- No flashlights in the lobby
local flashlight = StarterPack:FindFirstChild("Flashlight")
if flashlight then
	flashlight.Parent = ServerStorage
end

------------------------------------------------------------------------
-- Pads
------------------------------------------------------------------------
type Pad = {
	model: Model,
	base: BasePart,
	number: number,
	state: string, -- Open, Setup, Waiting, Starting
	host: Player?,
	members: { Player },
	privacy: string,
	size: number,
	endsAt: number,
	wasFull: boolean,
}
local pads: { Pad } = {}
for _, model in lobby:WaitForChild("PartyPads"):GetChildren() do
	if model:IsA("Model") and model.PrimaryPart then
		table.insert(pads, {
			model = model,
			base = model.PrimaryPart,
			number = model:GetAttribute("PadNumber") :: number,
			state = "Open",
			host = nil,
			members = {},
			privacy = CONFIG.DEFAULT_PRIVACY,
			size = CONFIG.DEFAULT_SIZE,
			endsAt = 0,
			wasFull = false,
		})
	end
end

local function publish(pad: Pad)
	local names = {}
	for _, member in pad.members do
		table.insert(names, member.DisplayName)
	end
	local model = pad.model
	model:SetAttribute("State", pad.state)
	model:SetAttribute("HostName", if pad.host then pad.host.DisplayName else "")
	model:SetAttribute("HostId", if pad.host then pad.host.UserId else 0)
	model:SetAttribute("Members", table.concat(names, "\n"))
	model:SetAttribute("Count", #pad.members)
	model:SetAttribute("Max", pad.size)
	model:SetAttribute("Privacy", pad.privacy)
	model:SetAttribute("EndsAt", pad.endsAt)
end

local function reset(pad: Pad)
	pad.state = "Open"
	pad.host = nil
	pad.members = {}
	pad.privacy = CONFIG.DEFAULT_PRIVACY
	pad.size = CONFIG.DEFAULT_SIZE
	pad.endsAt = 0
	pad.wasFull = false
end

local function rootOf(player: Player): BasePart?
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if hum and hum.Health > 0 and root and root:IsA("BasePart") then
		return root
	end
	return nil
end

local function isOn(pad: Pad, player: Player): boolean
	-- Presence: only players whose device has finished loading can hold a pad
	if
		not player.Parent
		or not player:GetAttribute("InLobby")
		or player:GetAttribute("Launching")
		or player.Presence ~= Enum.PlayerPresence.Connected
	then
		return false
	end
	local root = rootOf(player)
	if not root then
		return false
	end
	local pos = pad.base.CFrame:PointToObjectSpace(root.Position)
	local half = pad.base.Size / 2
	return math.abs(pos.X) <= half.X and math.abs(pos.Z) <= half.Z and pos.Y > 0 and pos.Y < CONFIG.PAD_HEIGHT
end

------------------------------------------------------------------------
-- Friends only
------------------------------------------------------------------------
type FriendCheck = { friends: boolean?, at: number }
local friendChecks: { [string]: FriendCheck } = {}

-- nil while the answer is still loading
local function areFriends(host: Player, player: Player): boolean?
	-- Roblox Party members came here together, so let them in too
	if host.PartyId ~= "" and host.PartyId == player.PartyId then
		return true
	end
	local key = `{host.UserId}:{player.UserId}`
	local check = friendChecks[key]
	if check and os.clock() - check.at < CONFIG.FRIEND_CACHE_TIME then
		return check.friends
	end
	local new: FriendCheck = { friends = nil, at = os.clock() }
	friendChecks[key] = new
	task.spawn(function()
		local ok, result = pcall(function()
			return player:IsFriendsWithAsync(host.UserId)
		end)
		if ok then
			new.friends = result
		else
			new.friends = false
			new.at = os.clock() - CONFIG.FRIEND_CACHE_TIME + 5 -- try again in 5 seconds
		end
	end)
	return nil
end

------------------------------------------------------------------------
-- Starting a match
------------------------------------------------------------------------
local function release(player: Player, message: string?)
	if player.Parent then
		player:SetAttribute("Launching", nil)
		if message then
			remote:FireClient(player, "Message", message)
		end
	end
end

local function startLocally(players: { Player })
	for _, player in players do
		if player.Parent then
			player:SetAttribute("InLobby", false)
			task.spawn(function()
				player:LoadCharacterAsync()
				task.wait(1)
				release(player)
			end)
		end
	end
end

local initFailures: { [Player]: number } = {}

local function teleportParty(players: { Player })
	local options = Instance.new("TeleportOptions")
	options.ReservedServerId = HttpService:GenerateGUID(false)
	options:SetTeleportData({ Match = true })

	for attempt = 1, CONFIG.TELEPORT_ATTEMPTS do
		local present = {}
		for _, player in players do
			if player.Parent then
				table.insert(present, player)
			end
		end
		if #present == 0 then
			return
		end
		local ok, err = pcall(function()
			TeleportService:TeleportAsync(game.PlaceId, present, options)
		end)
		if ok then
			-- Anyone still here much later never left
			task.delay(CONFIG.TELEPORT_TIMEOUT, function()
				for _, player in present do
					if player.Parent and player:GetAttribute("Launching") then
						release(player, "Couldn't reach the house. Please try again.")
					end
				end
			end)
			return
		end
		warn(`[LobbyService] Teleport attempt {attempt} failed: {err}`)
		task.wait(attempt)
	end
	for _, player in players do
		release(player, "Couldn't start the match. Please try again.")
	end
end

TeleportService.TeleportInitFailed:Connect(function(player, result, err, placeId, options)
	warn(`[LobbyService] Teleport failed for {player.Name}: {result.Name} {err}`)
	initFailures[player] = (initFailures[player] or 0) + 1
	local retry = result == Enum.TeleportResult.Flooded or result == Enum.TeleportResult.Failure
	if not retry or initFailures[player] >= CONFIG.TELEPORT_ATTEMPTS then
		initFailures[player] = nil
		release(player, "Couldn't reach the house. Please try again.")
		return
	end
	task.wait(if result == Enum.TeleportResult.Flooded then 15 else 2)
	-- Same options, so they still land in their party's server
	if player.Parent and player:GetAttribute("Launching") then
		pcall(function()
			TeleportService:TeleportAsync(placeId, { player }, options)
		end)
	end
end)

local function launch(pad: Pad)
	local party = table.clone(pad.members)
	pad.state = "Starting"
	publish(pad)
	for _, player in party do
		initFailures[player] = nil
		player:SetAttribute("Launching", true)
	end
	task.spawn(function()
		task.wait(1) -- let the screen fade out first
		if RunService:IsStudio() and CONFIG.STUDIO_LOCAL_START then
			startLocally(party)
		else
			teleportParty(party)
		end
		reset(pad)
	end)
end

------------------------------------------------------------------------
-- Pad updates
------------------------------------------------------------------------
type Role = { pad: number, role: string, notice: string }

local function updatePad(pad: Pad, roles: { [Player]: Role })
	if pad.state == "Starting" then
		return
	end
	local now = workspace:GetServerTimeNow()

	local on: { [Player]: boolean } = {}
	local occupants: { Player } = {}
	for _, player in Players:GetPlayers() do
		if isOn(pad, player) then
			on[player] = true
			table.insert(occupants, player)
		end
	end

	-- The host leaving closes the party; whoever is still on the pad can host a new one
	if pad.host and not on[pad.host] then
		for _, member in pad.members do
			if member ~= pad.host and member.Parent then
				remote:FireClient(member, "Message", "The host left, so the party closed.")
			end
		end
		reset(pad)
	end
	if not pad.host and #occupants > 0 then
		pad.host = occupants[1]
		pad.members = { occupants[1] }
		pad.state = "Setup"
	end
	local host = pad.host

	if host and pad.state == "Waiting" then
		for i = #pad.members, 1, -1 do
			if not on[pad.members[i]] then
				table.remove(pad.members, i)
			end
		end
		for _, player in occupants do
			if #pad.members < pad.size and not table.find(pad.members, player) then
				if pad.privacy == "Public" or areFriends(host, player) then
					table.insert(pad.members, player)
				end
			end
		end
		local full = #pad.members >= pad.size
		if full and not pad.wasFull then
			pad.endsAt = math.min(pad.endsAt, now + CONFIG.FULL_COUNTDOWN)
		elseif pad.wasFull and not full then
			pad.endsAt = now + CONFIG.REOPEN_WAIT
		end
		pad.wasFull = full
	end

	for _, player in occupants do
		local role, notice = "", ""
		if player == host then
			role = "Host"
		elseif table.find(pad.members, player) then
			role = "Member"
		elseif host then
			if pad.state == "Setup" then
				notice = `{host.DisplayName} is setting up this party...`
			elseif #pad.members >= pad.size then
				notice = "This party is full."
			elseif areFriends(host, player) == nil then
				notice = "Checking..."
			else
				notice = `Friends only. You need to be friends with {host.DisplayName} to join.`
			end
		end
		roles[player] = { pad = pad.number, role = role, notice = notice }
	end

	if pad.state == "Waiting" and now >= pad.endsAt then
		launch(pad)
	else
		publish(pad)
	end
end

local function padHostedBy(player: Player): Pad?
	for _, pad in pads do
		if pad.host == player then
			return pad
		end
	end
	return nil
end

-- Client requests. Only the host can change a party, and only with valid values.
remote.OnServerEvent:Connect(function(player, action: unknown, value: unknown)
	if action == "Leave" then
		local root = rootOf(player)
		local char = player.Character
		for _, pad in pads do
			if root and char and pad.state ~= "Starting" and isOn(pad, player) then
				-- Step off toward the carpet in the middle of the hall
				local side = math.sign(lobbySpawn.Position.Z - pad.base.Position.Z)
				local offset = Vector3.new(0, 0, side * (pad.base.Size.Z / 2 + 4))
				local spot = Vector3.new(pad.base.Position.X, root.Position.Y, pad.base.Position.Z) + offset
				char:PivotTo(CFrame.lookAt(spot, spot + offset) * root.CFrame:ToObjectSpace(char:GetPivot()))
			end
		end
		return
	end

	local pad = padHostedBy(player)
	if not pad then
		return
	end
	if pad.state == "Setup" then
		if action == "Privacy" and (value == "Public" or value == "Friends") then
			pad.privacy = value :: string
		elseif action == "Size" and type(value) == "number" and value % 1 == 0 and value >= 1 and value <= CONFIG.MAX_SIZE then
			pad.size = value
		elseif action == "Create" then
			pad.state = "Waiting"
			pad.endsAt = workspace:GetServerTimeNow() + CONFIG.PARTY_WAIT
		end
	elseif pad.state == "Waiting" and action == "Start" then
		pad.endsAt = math.min(pad.endsAt, workspace:GetServerTimeNow() + CONFIG.FULL_COUNTDOWN)
	end
	publish(pad)
end)

------------------------------------------------------------------------
-- Players
------------------------------------------------------------------------
local function onCharacterAdded(player: Player, char: Model)
	if player:GetAttribute("InLobby") then
		return
	end
	-- Studio only: this player's match is running in the lobby server
	local root = char:WaitForChild("HumanoidRootPart") :: BasePart
	task.wait()
	if flashlight then
		flashlight:Clone().Parent = player:WaitForChild("Backpack")
	end
	char:PivotTo(houseSpawn.CFrame * CFrame.new(math.random(-4, 4), 4, math.random(-4, 4)))
	root.AssemblyLinearVelocity = Vector3.zero
end

local function onPlayerAdded(player: Player)
	player:SetAttribute("InLobby", true)
	player.CharacterAdded:Connect(function(char)
		onCharacterAdded(player, char)
	end)
end
Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in Players:GetPlayers() do
	onPlayerAdded(player)
end
Players.PlayerRemoving:Connect(function(player)
	initFailures[player] = nil
	local id = tostring(player.UserId)
	for key in friendChecks do
		local ids = string.split(key, ":")
		if ids[1] == id or ids[2] == id then
			friendChecks[key] = nil
		end
	end
end)

while true do
	local roles: { [Player]: Role } = {}
	for _, pad in pads do
		updatePad(pad, roles)
	end
	for _, player in Players:GetPlayers() do
		local role = roles[player]
		player:SetAttribute("LobbyPad", if role then role.pad else 0)
		player:SetAttribute("LobbyRole", if role then role.role else "")
		player:SetAttribute("LobbyNotice", if role then role.notice else "")
	end
	task.wait(CONFIG.TICK)
end
