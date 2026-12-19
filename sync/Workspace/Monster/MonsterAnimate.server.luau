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

------------------------------------------------------------------------
-- Kneel while stunned by Ultra Bright Mode (FlashlightService sets the attribute)
------------------------------------------------------------------------
local KNEEL = {
	ANIMATION_ID = "rbxassetid://104269150455670", -- generated kneel: drops down, then holds
	STUN_ATTRIBUTE = "Stunned",
	FADE_IN = 0.15,
	STAND_UP_FADE = 0.5, -- blend back to standing when the stun ends
	HOLD_BEFORE_END = 0.1, -- freeze this many seconds before the clip ends so the kneel holds
	-- The clip is sized for a normal avatar; this scaled-up monster needs its hips lowered
	-- further so its knees actually reach the floor. Raise if it floats, lower if it sinks.
	HIP_DROP = 2.3,
	KNEEL_DOWN_TIME = 1.5, -- seconds the clip takes to reach the kneel (hips lower over this)
}

local TweenService = game:GetService("TweenService")
local standingHipHeight = humanoid.HipHeight
local hipTween: Tween? = nil
local function tweenHip(target: number, duration: number)
	if hipTween then
		hipTween:Cancel()
	end
	hipTween = TweenService:Create(humanoid, TweenInfo.new(duration, Enum.EasingStyle.Sine), { HipHeight = target })
	;(hipTween :: Tween):Play()
end

------------------------------------------------------------------------
-- Duck through doorways (DoorService sets the attribute, MonsterDuck bends the joints)
------------------------------------------------------------------------
local DUCK = {
	ATTRIBUTE = "Ducking",
	HIP_DROP = 3.5, -- low enough for the lowest opening (behind the painting, 9.7 studs)
	TIME = 0.25,
}

-- Kneeling and ducking both lower the hips; use whichever is lower
local function updateHip(duration: number)
	local drop = 0
	if monster:GetAttribute(KNEEL.STUN_ATTRIBUTE) then
		drop = KNEEL.HIP_DROP
	end
	if monster:GetAttribute(DUCK.ATTRIBUTE) then
		drop = math.max(drop, DUCK.HIP_DROP)
	end
	tweenHip(standingHipHeight - drop, duration)
end

monster:GetAttributeChangedSignal(DUCK.ATTRIBUTE):Connect(function()
	updateHip(DUCK.TIME)
end)
require(game:GetService("ReplicatedStorage"):WaitForChild("MonsterDuck")).start(monster)

local kneelAnim = Instance.new("Animation")
kneelAnim.AnimationId = KNEEL.ANIMATION_ID
local kneelTrack = animator:LoadAnimation(kneelAnim)
kneelTrack.Priority = Enum.AnimationPriority.Action
kneelTrack.Looped = false

local kneelToken = 0
monster:GetAttributeChangedSignal(KNEEL.STUN_ATTRIBUTE):Connect(function()
	kneelToken += 1
	local token = kneelToken
	if monster:GetAttribute(KNEEL.STUN_ATTRIBUTE) then
		kneelTrack:Play(KNEEL.FADE_IN)
		kneelTrack:AdjustSpeed(1)
		updateHip(KNEEL.KNEEL_DOWN_TIME)
		-- Hold the kneeling pose for however long the stun lasts
		task.spawn(function()
			while kneelTrack.Length == 0 and kneelToken == token do
				task.wait()
			end
			task.wait(math.max(0, kneelTrack.Length - KNEEL.HOLD_BEFORE_END))
			if kneelToken == token and kneelTrack.IsPlaying then
				kneelTrack:AdjustSpeed(0)
			end
		end)
	else
		kneelTrack:Stop(KNEEL.STAND_UP_FADE)
		updateHip(KNEEL.STAND_UP_FADE)
	end
end)
