--!strict
-- Shows the monster's duck pose on this client (see ReplicatedStorage.MonsterDuck).
-- The monster can stream out and back in, so start again for each copy that appears.

local MonsterDuck = require(game:GetService("ReplicatedStorage"):WaitForChild("MonsterDuck"))

local function onChild(child: Instance)
	if child.Name == "Monster" and child:IsA("Model") then
		MonsterDuck.start(child)
	end
end

workspace.ChildAdded:Connect(onChild)
for _, child in workspace:GetChildren() do
	task.spawn(onChild, child)
end
