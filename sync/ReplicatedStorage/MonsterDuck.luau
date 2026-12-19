--!strict
-- The monster's duck pose, layered on top of whatever animation is playing.
-- Runs on the server (so its collision really fits under the door frame) and on every client
-- (joint poses don't replicate). Driven by the "Ducking" attribute DoorService sets.

local RunService = game:GetService("RunService")

local POSE = {
	ATTRIBUTE = "Ducking",
	STUN_ATTRIBUTE = "Stunned", -- the kneel animation handles the legs while stunned
	BLEND_TIME = 0.25, -- seconds to go fully down or back up
	WAIST = -65, -- degrees; negative bends forward
	NECK = 45, -- looks back up so it still stares ahead
	SHOULDER = 35, -- arms hang forward
	-- Bent legs, matched to the hip drop in MonsterAnimate so the feet stay on the floor
	HIP = 56,
	KNEE = -103,
	ANKLE = 47,
}

local MonsterDuck = {}

function MonsterDuck.start(monster: Model)
	local animator = (monster:WaitForChild("Humanoid") :: Humanoid):WaitForChild("Animator") :: Animator
	local joints: { { joint: AnimationConstraint, degrees: number, leg: boolean } } = {}
	local function add(partName: string, jointName: string, degrees: number, leg: boolean)
		local joint = monster:WaitForChild(partName):WaitForChild(jointName) :: AnimationConstraint
		table.insert(joints, { joint = joint, degrees = degrees, leg = leg })
	end
	add("UpperTorso", "Waist", POSE.WAIST, false)
	add("Head", "Neck", POSE.NECK, false)
	for _, side in { "Left", "Right" } do
		add(side .. "UpperArm", side .. "Shoulder", POSE.SHOULDER, false)
		add(side .. "UpperLeg", side .. "Hip", POSE.HIP, true)
		add(side .. "LowerLeg", side .. "Knee", POSE.KNEE, true)
		add(side .. "Foot", side .. "Ankle", POSE.ANKLE, true)
	end

	local amount, legAmount = 0, 0
	local connection: RBXScriptConnection
	connection = RunService.PreSimulation:Connect(function(dt)
		if not monster.Parent then
			connection:Disconnect()
			return
		end
		local ducking = monster:GetAttribute(POSE.ATTRIBUTE) == true
		local stunned = monster:GetAttribute(POSE.STUN_ATTRIBUTE) == true
		local step = dt / POSE.BLEND_TIME
		amount = math.clamp(amount + (if ducking then step else -step), 0, 1)
		legAmount = math.clamp(legAmount + (if ducking and not stunned then step else -step), 0, 1)
		-- Throttled frames keep the old Transform; adding to it again would stack up
		if amount == 0 or animator.EvaluationThrottled then
			return
		end
		for _, entry in joints do
			local blend = if entry.leg then legAmount else amount
			blend = blend * blend * (3 - 2 * blend)
			entry.joint.Transform = CFrame.Angles(math.rad(entry.degrees) * blend, 0, 0) * entry.joint.Transform
		end
	end)
end

return MonsterDuck
