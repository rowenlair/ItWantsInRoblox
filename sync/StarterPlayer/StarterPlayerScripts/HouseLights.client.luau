--!strict
-- Brings the house lights to life (client only, looks). Works on every part tagged "HouseLight":
-- its Flicker attribute picks a style, and any light near the monster goes haywire as a warning.
-- Styles: "Steady", "Candle", "TV", "Uneasy" (slow swell and fade), "Fluorescent" (rare dips),
-- "Dying" (slow fades plus frequent dips). Dips fade in and out rather than snapping.

local CONFIG = {
	TAG = "HouseLight",
	STYLE_ATTRIBUTE = "Flicker",
	MONSTER_NAME = "Monster",
	MONSTER_RANGE = 32, -- studs from the monster at which lights start to fail (0 = off)
	UPDATE_INTERVAL = 1 / 20, -- seconds; keeps blinks gentle and cheap
	OFF_LEVEL = 0.15, -- brightness left during a dropout
	SMOOTHING = 9, -- how quickly brightness moves to its target; lower = softer

	-- Average seconds between dropouts, and how long each lasts
	FLUORESCENT_GAP = 9,
	DYING_GAP = 3,
	MONSTER_GAP = 0.8,
	DROPOUT_MIN = 0.2,
	DROPOUT_MAX = 0.5,
}

local CollectionService = game:GetService("CollectionService")

type HouseLight = {
	part: BasePart,
	lights: { [Light]: number }, -- light -> its normal brightness
	color: Color3,
	neon: boolean,
	seed: number,
	offUntil: number,
	level: number, -- brightness shown now, eased toward its target
}
local houseLights: { [Instance]: HouseLight } = {}

local function register(inst: Instance)
	if houseLights[inst] or not inst:IsA("BasePart") then
		return
	end
	local entry: HouseLight = {
		part = inst,
		lights = {},
		color = inst.Color,
		neon = inst.Material == Enum.Material.Neon,
		seed = math.random() * 1000,
		offUntil = 0,
		level = 1,
	}
	local function add(d: Instance)
		if d:IsA("Light") and not entry.lights[d] then
			entry.lights[d] = d.Brightness
		end
	end
	for _, d in inst:GetDescendants() do
		add(d)
	end
	inst.DescendantAdded:Connect(add) -- lights can stream in after their part
	houseLights[inst] = entry
end

CollectionService:GetInstanceAddedSignal(CONFIG.TAG):Connect(register)
CollectionService:GetInstanceRemovedSignal(CONFIG.TAG):Connect(function(inst)
	houseLights[inst] = nil
end)
for _, inst in CollectionService:GetTagged(CONFIG.TAG) do
	register(inst)
end

local function levelFor(entry: HouseLight, now: number, monsterPos: Vector3?): number
	local style = entry.part:GetAttribute(CONFIG.STYLE_ATTRIBUTE)
	local gap = math.huge
	if style == "Fluorescent" then
		gap = CONFIG.FLUORESCENT_GAP
	elseif style == "Dying" then
		gap = CONFIG.DYING_GAP
	end
	if monsterPos and (monsterPos - entry.part.Position).Magnitude < CONFIG.MONSTER_RANGE then
		gap = math.min(gap, CONFIG.MONSTER_GAP)
	end

	if now >= entry.offUntil and math.random() < CONFIG.UPDATE_INTERVAL / gap then
		entry.offUntil = now + CONFIG.DROPOUT_MIN + math.random() * (CONFIG.DROPOUT_MAX - CONFIG.DROPOUT_MIN)
	end
	if now < entry.offUntil then
		return CONFIG.OFF_LEVEL
	end
	if style == "Candle" then
		return 0.9 + 0.22 * math.noise(now * 2.5, entry.seed)
	elseif style == "TV" then
		return 0.8 + 0.5 * math.noise(now * 1.6, entry.seed)
	elseif style == "Uneasy" or style == "Dying" then
		return 0.85 + 0.35 * math.noise(now * 0.35, entry.seed)
	end
	return 1
end

local lastUpdate = os.clock()
while true do
	local now = os.clock()
	local alpha = 1 - math.exp(-CONFIG.SMOOTHING * (now - lastUpdate))
	lastUpdate = now
	local monster = workspace:FindFirstChild(CONFIG.MONSTER_NAME)
	local monsterPos = if monster and monster:IsA("Model") then monster:GetPivot().Position else nil
	for _, entry in houseLights do
		entry.level += (levelFor(entry, now, monsterPos) - entry.level) * alpha
		local level = entry.level
		for light, brightness in entry.lights do
			light.Brightness = brightness * level
		end
		if entry.neon then
			entry.part.Color = Color3.new():Lerp(entry.color, math.clamp(level, 0, 1))
		end
	end
	task.wait(CONFIG.UPDATE_INTERVAL)
end
