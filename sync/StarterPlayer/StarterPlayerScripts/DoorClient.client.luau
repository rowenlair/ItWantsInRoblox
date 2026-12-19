--!strict
-- Draws door swings smoothly. DoorService (server) sets the DoorAngle attribute when a door
-- should move, and puts the door at the same final position when the swing ends.

local DOOR_TAG = "Door"
local EASING = Enum.EasingStyle.Quad

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local function watchDoor(inst: Instance)
	if not inst:IsA("BasePart") then
		return
	end
	local door = inst :: BasePart
	local angle = (door:GetAttribute("DoorAngle") :: number?) or 0
	local swing: RBXScriptConnection? = nil

	local changed = door:GetAttributeChangedSignal("DoorAngle"):Connect(function()
		local closed = door:GetAttribute("ClosedCFrame") :: CFrame?
		local target = door:GetAttribute("DoorAngle") :: number?
		if not closed or not target or target == angle then
			return
		end
		if swing then
			swing:Disconnect()
		end
		local from = angle
		angle = target
		local duration = (door:GetAttribute("SwingTime") :: number?) or 0.3
		local hinge = CFrame.new(door.Size.X / 2, 0, 0)
		local elapsed = 0
		local connection: RBXScriptConnection
		connection = RunService.PreRender:Connect(function(dt)
			elapsed += dt
			local t = math.min(elapsed / duration, 1)
			local current = from + (target - from) * TweenService:GetValue(t, EASING, Enum.EasingDirection.Out)
			door.CFrame = closed * hinge * CFrame.Angles(0, math.rad(current), 0) * hinge:Inverse()
			if t >= 1 then
				connection:Disconnect()
			end
		end)
		swing = connection
	end)
	door.Destroying:Once(function()
		changed:Disconnect()
		if swing then
			swing:Disconnect()
		end
	end)
end

for _, door in CollectionService:GetTagged(DOOR_TAG) do
	watchDoor(door)
end
CollectionService:GetInstanceAddedSignal(DOOR_TAG):Connect(watchDoor)
