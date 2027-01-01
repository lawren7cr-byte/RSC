repeat task.wait() until game:IsLoaded()

local genv = (getgenv and getgenv()) or _G
if genv.KiroAimStop then pcall(genv.KiroAimStop) end

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local LP = Players.LocalPlayer

local running = true
local WindowRef
local ALL = "ทั้งหมด"

local Cfg = {
	Lock = false,
	Types = { Animal = true }, -- ประเภทที่ล็อก
	Animals = { [ALL] = true },
	ESPAnimals = { [ALL] = true },
	Range = 600,
	Wall = true,       -- ข้ามตัวที่มีของบัง
	Lead = 0,          -- ดักเป้าเคลื่อนที่ (วินาที)
	Part = "HumanoidRootPart",
	Origin = "Head",   -- จุดที่ใช้คิดทิศกระสุน
	ESP = { Ghost = false, Animal = false, Boss = false, Player = false },
	Glow = false,
	ESPDist = 600,
	ESPLocs = {},      -- สถานที่ที่เปิด ESP
	LocDist = 5000,
}

local COLORS = {
	Ghost = Color3.fromRGB(170, 80, 255),
	Animal = Color3.fromRGB(120, 255, 140),
	Boss = Color3.fromRGB(255, 45, 45),
	Player = Color3.fromRGB(90, 200, 255),
	Loc = Color3.fromRGB(255, 215, 70),
}

-- ================= สถานที่ =================
-- key = ชื่อที่ใช้ค้นใน workspace (ไม่สนตัวเล็กใหญ่/เว้นวรรค/_ )
-- ถ้ารู้ path จริง ใส่ path = "Map.Uptree" ได้ จะแม่นกว่า
local LOCS = {
	{ label = "บ้าน Uptree", key = "uptree" },
	{ label = "Taksite (ที่เสกบอส)", key = "taksite" },
	{ label = "Newyear Area (บอสปีใหม่)", key = "newyear" },
}

-- ================= เป้าหมาย =================
local function rootOf(m, name)
	return (name and m:FindFirstChild(name)) or m:FindFirstChild("HumanoidRootPart")
		or m.PrimaryPart or m:FindFirstChildWhichIsA("BasePart")
end

local function alive(m)
	local h = m:FindFirstChildOfClass("Humanoid")
	return not h or h.Health > 0
end

local function gather(folder, out, kind, depth)
	for _, c in ipairs(folder:GetChildren()) do
		if c:IsA("Model") then
			if not Players:GetPlayerFromCharacter(c) and alive(c) and rootOf(c) then
				out[#out + 1] = { model = c, kind = kind }
			end
		elseif c:IsA("Folder") and depth < 2 then
			gather(c, out, (kind == "Ghost" and (c.Name == "Boss" or c.Name == "Pop")) and "Boss" or kind, depth + 1)
		end
	end
end

local function creatures()
	local list = {}
	local ghosts = workspace:FindFirstChild("Ghosts")
	if ghosts then gather(ghosts, list, "Ghost", 0) end
	for _, n in ipairs({ "Animals", "Beasts", "Bandits" }) do
		local f = workspace:FindFirstChild(n)
		if f then gather(f, list, "Animal", 0) end
	end
	return list
end

local function aimWanted(e)
	if not Cfg.Types[e.kind] then return false end
	return e.kind ~= "Animal" or Cfg.Animals[ALL] or Cfg.Animals[e.model.Name]
end

-- ================= AIM: เลือกตัวใกล้สุดไว้ล่วงหน้า แล้วแก้ทิศกระสุนตอนยิง =================
local State = { Dir = nil, Name = nil, Shots = 0, On = true }

local gunFire
pcall(function() gunFire = RS.Systems.Combat.Remotes.GunFire end)

local function originPos(char)
	if Cfg.Origin == "Camera" then return workspace.CurrentCamera.CFrame.Position end
	if Cfg.Origin == "Gun" then
		local tool = char:FindFirstChildOfClass("Tool")
		local h = tool and tool:FindFirstChild("Handle")
		if h then return h.Position end
	end
	local head = char:FindFirstChild("Head") or char:FindFirstChild("HumanoidRootPart")
	return head and head.Position
end

local params = RaycastParams.new()
params.FilterType = Enum.RaycastFilterType.Exclude

local function visible(from, part, model)
	params.FilterDescendantsInstances = { LP.Character, model }
	local dir = part.Position - from
	for _ = 1, 4 do
		local hit = workspace:Raycast(from, dir, params)
		if not hit then return true end
		if hit.Instance.CanCollide and hit.Instance.Transparency < 0.9 then return false end
		-- ชิ้นโปร่ง/เดินทะลุได้ ไม่นับว่าบัง
		local list = params.FilterDescendantsInstances
		list[#list + 1] = hit.Instance
		params.FilterDescendantsInstances = list
	end
	return false
end

local function updateAim()
	local char = LP.Character
	local from = char and originPos(char)
	if not from or not Cfg.Lock then
		State.Dir, State.Name = nil, nil
		return
	end
	local found = {}
	for _, e in ipairs(creatures()) do
		if aimWanted(e) then
			local part = rootOf(e.model, Cfg.Part)
			local d = part and (part.Position - from).Magnitude
			if d and d <= Cfg.Range then found[#found + 1] = { d = d, part = part, model = e.model } end
		end
	end
	table.sort(found, function(a, b) return a.d < b.d end)
	for _, t in ipairs(found) do
		if not Cfg.Wall or visible(from, t.part, t.model) then
			local dir = t.part.Position + t.part.AssemblyLinearVelocity * Cfg.Lead - from
			if dir.Magnitude > 0.1 then
				State.Dir, State.Name = dir.Unit, t.model.Name
				return
			end
		end
	end
	State.Dir, State.Name = nil, nil
end

task.spawn(function()
	local seen = 0
	while running do
		local ok, err = pcall(updateAim)
		if not ok then warn("[Kiro] Aim:", err) State.Dir = nil task.wait(2) end
		if State.Shots > seen then
			seen = State.Shots
			print("[Kiro] เบี่ยงกระสุนนัดที่ " .. seen .. " ->", State.Name)
		end
		task.wait(0.05)
	end
end)

-- hook ตัวเดียว: แก้เฉพาะ GunFire:FireServer(gun, direction, seed)
genv.KiroAim2 = State
if not genv.KiroAim2Hooked and gunFire and type(hookmetamethod) == "function" then
	local wrap = newcclosure or function(f) return f end
	local old
	old = hookmetamethod(game, "__namecall", wrap(function(self, ...)
		local S = genv.KiroAim2
		if S.On and S.Dir and self == S.Remote and getnamecallmethod() == "FireServer" and not checkcaller() then
			local a = table.pack(...)
			if typeof(a[2]) == "Vector3" then
				a[2] = S.Dir
				S.Shots = S.Shots + 1
				return old(self, table.unpack(a, 1, a.n))
			end
		end
		return old(self, ...)
	end))
	genv.KiroAim2Hooked = true
end
State.Remote = gunFire
if not gunFire then warn("[Kiro] ไม่พบ GunFire: aim ใช้ไม่ได้ในแมพนี้") end
if not genv.KiroAim2Hooked then warn("[Kiro] executor ไม่รองรับ hookmetamethod: aim ใช้ไม่ได้") end

-- ================= ESP =================
local guiParent
pcall(function() guiParent = (gethui and gethui()) or game:GetService("CoreGui") end)
guiParent = guiParent or LP:WaitForChild("PlayerGui")

local Records = {}

local function destroy(m)
	local r = Records[m]
	if not r then return end
	if r.hl then r.hl:Destroy() end
	r.bb:Destroy()
	Records[m] = nil
end

local function espTick()
	local hrp = LP.Character and LP.Character:FindFirstChild("HumanoidRootPart")
	if not hrp then return end
	local list = creatures()
	for _, p in ipairs(Players:GetPlayers()) do
		if p ~= LP and p.Character then list[#list + 1] = { model = p.Character, kind = "Player", label = p.DisplayName } end
	end
	local shown, glows = {}, 0
	for _, e in ipairs(list) do
		local root = Cfg.ESP[e.kind]
			and (e.kind ~= "Animal" or Cfg.ESPAnimals[ALL] or Cfg.ESPAnimals[e.model.Name])
			and rootOf(e.model)
		local d = root and (root.Position - hrp.Position).Magnitude
		if d and d <= Cfg.ESPDist and alive(e.model) then
			local m = e.model
			shown[m] = true
			local r = Records[m]
			if not r or not r.bb.Parent then
				destroy(m)
				local bb = Instance.new("BillboardGui")
				bb.AlwaysOnTop = true
				bb.Size = UDim2.fromOffset(200, 30)
				bb.StudsOffset = Vector3.new(0, 3.5, 0)
				bb.Adornee = root
				local tl = Instance.new("TextLabel")
				tl.Size = UDim2.fromScale(1, 1)
				tl.BackgroundTransparency = 1
				tl.Font = Enum.Font.GothamBold
				tl.TextSize = 13
				tl.TextStrokeTransparency = 0.35
				tl.Parent = bb
				bb.Parent = guiParent
				r = { bb = bb, tl = tl }
				Records[m] = r
			end
			r.bb.Adornee = root
			local hum = m:FindFirstChildOfClass("Humanoid")
			r.tl.Text = string.format("%s [%dm]%s", e.label or m.Name, d, hum and ("  HP " .. math.floor(hum.Health)) or "")
			r.tl.TextColor3 = COLORS[e.kind]
			local glow = Cfg.Glow and glows < 28
			if glow then
				glows = glows + 1
				if not r.hl or not r.hl.Parent then
					local hl = Instance.new("Highlight")
					hl.Adornee = m
					hl.FillColor = COLORS[e.kind]
					hl.FillTransparency = 0.55
					hl.Parent = guiParent
					r.hl = hl
				end
			elseif r.hl then
				r.hl:Destroy()
				r.hl = nil
			end
		end
	end
	for m in pairs(Records) do
		if not shown[m] then destroy(m) end
	end
end

task.spawn(function()
	while running do
		local ok, err = pcall(espTick)
		if not ok then warn("[Kiro] ESP:", err) end
		task.wait(0.25)
	end
end)

local LocRecords, LocCache, LocScan = {}, {}, {}

local function norm(n) return (n:lower():gsub("[%s_%-%.]", "")) end

local function anchorOf(inst)
	if inst:IsA("BasePart") then return inst end
	return inst:FindFirstChildWhichIsA("BasePart", true)
end

local function findLoc(def)
	local c = LocCache[def.label]
	if c and c.Parent and anchorOf(c) then return c end
	if os.clock() - (LocScan[def.label] or 0) < 5 then return nil end
	LocScan[def.label] = os.clock()
	local found
	if def.path then
		local cur = workspace
		for part in string.gmatch(def.path, "[^%.]+") do
			cur = cur and cur:FindFirstChild(part)
		end
		found = cur ~= workspace and cur or nil
	end
	if not found then
		local fallback
		for _, d in ipairs(workspace:GetDescendants()) do
			if norm(d.Name):find(def.key, 1, true) and not Players:GetPlayerFromCharacter(d) then
				if d:IsA("Model") or d:IsA("Folder") then found = d break end
				if d:IsA("BasePart") and not fallback then fallback = d end
			end
		end
		found = found or fallback
	end
	LocCache[def.label] = found
	return found
end

local function locTick()
	local hrp = LP.Character and LP.Character:FindFirstChild("HumanoidRootPart")
	for _, def in ipairs(LOCS) do
		local r = LocRecords[def.label]
		local inst = Cfg.ESPLocs[def.label] and findLoc(def)
		local part = inst and anchorOf(inst)
		local d = part and hrp and (part.Position - hrp.Position).Magnitude
		if part and d and d <= Cfg.LocDist then
			if not r or not r.bb.Parent then
				if r then r.bb:Destroy() end
				local bb = Instance.new("BillboardGui")
				bb.AlwaysOnTop = true
				bb.Size = UDim2.fromOffset(220, 30)
				bb.StudsOffset = Vector3.new(0, 6, 0)
				local tl = Instance.new("TextLabel")
				tl.Size = UDim2.fromScale(1, 1)
				tl.BackgroundTransparency = 1
				tl.Font = Enum.Font.GothamBold
				tl.TextSize = 14
				tl.TextStrokeTransparency = 0.3
				tl.TextColor3 = COLORS.Loc
				tl.Parent = bb
				bb.Parent = guiParent
				r = { bb = bb, tl = tl }
				LocRecords[def.label] = r
			end
			r.bb.Adornee = part
			r.tl.Text = string.format("%s [%dm]", def.label, d)
		elseif r then
			r.bb:Destroy()
			LocRecords[def.label] = nil
		end
	end
end

task.spawn(function()
	while running do
		local ok, err = pcall(locTick)
		if not ok then warn("[Kiro] LocESP:", err) end
		task.wait(0.25)
	end
end)

local function Stop()
	running, State.On, State.Dir = false, false, nil
	for m in pairs(Records) do destroy(m) end
	for _, r in pairs(LocRecords) do pcall(function() r.bb:Destroy() end) end
	if WindowRef then pcall(function() WindowRef:Destroy() end) end
	genv.KiroAimStop = nil
end
genv.KiroAimStop = Stop

-- ================= UI =================
local WindUI = loadstring(game:HttpGet("https://github.com/Footagesus/WindUI/releases/latest/download/main.lua"))()
local Window = WindUI:CreateWindow({ Title = "Kiro Hub | Aim & ESP", Author = "Kiro" })
WindowRef = Window
local AimTab = Window:Tab({ Title = "ล็อกเป้า" })
local ESPTab = Window:Tab({ Title = "ESP" })

local function Toggle(tab, title, default, cb)
	tab:Toggle({ Title = title, Value = default, Default = default, Callback = cb })
end
local function Slider(tab, title, min, max, default, cb)
	tab:Slider({ Title = title, Value = { Min = min, Max = max, Default = default }, Min = min, Max = max, Default = default, Callback = cb })
end

local names, seen = {}, {}
local function addName(n) if not seen[n] then seen[n] = true names[#names + 1] = n end end
for _, n in ipairs({ ALL, "Boar", "Deer", "Rabbit", "Peacock", "Songbird", "Eagle", "Owl", "Rooster" }) do addName(n) end
for _, e in ipairs(creatures()) do if e.kind == "Animal" then addName(e.model.Name) end end

local function parseSel(v)
	local set = {}
	if type(v) == "string" then return { [v] = true } end
	for k, x in pairs(v or {}) do
		if type(x) == "string" then set[x] = true
		elseif x == true and type(k) == "string" then set[k] = true
		elseif type(x) == "table" and x.Title then set[x.Title] = true end
	end
	return set
end

local function Multi(tab, title, values, defaults, apply)
	local ok = pcall(function()
		tab:Dropdown({ Title = title, Values = values, Value = defaults, Multi = true, AllowNone = true,
			Callback = function(v) apply(parseSel(v)) end })
	end)
	if not ok then
		local cur = {}
		for _, n in ipairs(defaults) do cur[n] = true end
		for _, n in ipairs(values) do
			Toggle(tab, title .. ": " .. n, cur[n] == true, function(v) cur[n] = v or nil apply(cur) end)
		end
	end
end

Toggle(AimTab, "ล็อกเป้า (ยิงแล้วเข้าตัวใกล้สุด)", false, function(v) Cfg.Lock = v end)
local KINDS = { ["สัตว์"] = "Animal", ["ผี"] = "Ghost", ["บอส"] = "Boss" }
Multi(AimTab, "ล็อกเป้าประเภท", { "สัตว์", "ผี", "บอส" }, { "สัตว์" }, function(set)
	local types = {}
	for label, kind in pairs(KINDS) do types[kind] = set[label] or nil end
	Cfg.Types = types
end)
Multi(AimTab, "สัตว์ที่จะล็อก", names, { ALL }, function(set) Cfg.Animals = set end)

Slider(AimTab, "ระยะล็อกเป้า (studs)", 50, 2000, Cfg.Range, function(v) Cfg.Range = v end)
Toggle(AimTab, "ข้ามตัวที่มีของบัง", true, function(v) Cfg.Wall = v end)
Toggle(AimTab, "เล็งหัว (ปิด = ลำตัว)", false, function(v) Cfg.Part = v and "Head" or "HumanoidRootPart" end)
Slider(AimTab, "ดักเป้าวิ่ง (x0.01 วินาที)", 0, 50, 0, function(v) Cfg.Lead = v * 0.01 end)
AimTab:Dropdown({ Title = "ไกลแล้วเบี่ยง ลองเปลี่ยนจุดยิง", Values = { "Head", "Gun", "Camera" }, Value = "Head",
	Callback = function(v) if type(v) == "table" then v = v[1] end Cfg.Origin = v end })

Toggle(ESPTab, "ESP ผี", false, function(v) Cfg.ESP.Ghost = v end)
Toggle(ESPTab, "ESP บอส", false, function(v) Cfg.ESP.Boss = v end)
Toggle(ESPTab, "ESP สัตว์", false, function(v) Cfg.ESP.Animal = v end)
Multi(ESPTab, "ESP สัตว์ตัวไหนบ้าง", names, { ALL }, function(set) Cfg.ESPAnimals = set end)
Toggle(ESPTab, "ESP ผู้เล่น", false, function(v) Cfg.ESP.Player = v end)
local locLabels = {}
for _, d in ipairs(LOCS) do locLabels[#locLabels + 1] = d.label end
Multi(ESPTab, "ESP สถานที่", locLabels, {}, function(set) Cfg.ESPLocs = set end)
Slider(ESPTab, "ระยะ ESP สถานที่ (studs)", 200, 10000, Cfg.LocDist, function(v) Cfg.LocDist = v end)
Toggle(ESPTab, "เรืองแสงทั้งตัว", false, function(v) Cfg.Glow = v end)
Slider(ESPTab, "ระยะ ESP (studs)", 50, 3000, Cfg.ESPDist, function(v) Cfg.ESPDist = v end)
ESPTab:Button({ Title = "ปิดสคริปต์", Callback = Stop })
