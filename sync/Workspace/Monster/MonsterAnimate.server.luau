-- Server-side animation for the Monster NPC (the default Animate LocalScript doesn't run on NPCs).
local monster = script.Parent
local humanoid = monster:WaitForChild("Humanoid") :: Humanoid
local animator = humanoid:FindFirstChildOfClass("Animator") or Instance.new("Animator", humanoid)

local IDS = {
	idle = "rbxassetid://507766388",
	walk = "rbxassetid://913402848",
	run = "rbxassetid://913376220",
	jump = "rbxassetid://507765000",
	fall = "rbxassetid://507767968",
}

local tracks = {}
for name, id in IDS do
	local anim = Instance.new("Animation")
	anim.AnimationId = id
	local track = animator:LoadAnimation(anim)
	track.Priority = Enum.AnimationPriority.Core
	tracks[name] = track
end
tracks.jump.Looped = false

local current: AnimationTrack? = nil
local function play(name: string, speed: number?)
	local t = tracks[name]
	if current ~= t then
		if current then current:Stop(0.2) end
		t:Play(0.2)
		current = t
	end
	t:AdjustSpeed(speed or 1)
end

humanoid.Running:Connect(function(speed)
	local state = humanoid:GetState()
	if state == Enum.HumanoidStateType.Jumping or state == Enum.HumanoidStateType.Freefall then return end
	if speed > 12 then
		play("run", speed / 16)
	elseif speed > 0.5 then
		play("walk", speed / 10)
	else
		play("idle")
	end
end)
humanoid.Jumping:Connect(function(active) if active then play("jump") end end)
humanoid.FreeFalling:Connect(function(active) if active then play("fall") end end)
humanoid.Died:Connect(function() if current then current:Stop() end end)

play("idle")
