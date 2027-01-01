repeat task.wait() until game:IsLoaded()

-- ป้องกันรันซ้ำ: ปิดตัวเก่าก่อน
local genv = (getgenv and getgenv()) or _G
if genv.KiroAimStop then pcall(genv.KiroAimStop) end

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local LP = Players.LocalPlayer
local Mouse = LP:GetMouse()

local running = true
local connections = {}
local WindowRef

local function track(c)
	connections[#connections + 1] = c
	return c
end

-- ที่เก็บ Highlight/ป้ายชื่อ (ซ่อนจากเกมถ้า executor มี gethui)
local guiParent
pcall(function()
	guiParent = (type(gethui) == "function" and gethui()) or game:GetService("CoreGui")
end)
if not guiParent then guiParent = LP:WaitForChild("PlayerGui") end

local DrawingOK = false
pcall(function()
	if Drawing and Drawing.new then
		local t = Drawing.new("Line")
		t:Remove()
		DrawingOK = true
	end
end)

-- ================= กลุ่มเป้าหมาย (ตามโฟลเดอร์ใน Workspace จากไฟล์ Dump) =================
local GROUPS = {
	{ label = "Animals", path = { "Animals" }, color = Color3.fromRGB(120, 255, 140) },
	{ label = "Beasts", path = { "Beasts" }, color = Color3.fromRGB(255, 160, 60) },
	{ label = "Bandits", path = { "Bandits" }, color = Color3.fromRGB(255, 80, 80) },
	{ label = "Ghosts (Normal)", path = { "Ghosts", "Normal" }, color = Color3.fromRGB(200, 140, 255) },
	{ label = "Ghosts (Boss)", path = { "Ghosts", "Boss" }, color = Color3.fromRGB(255, 90, 200) },
	{ label = "อื่นๆ (Humanoid ที่ไม่ใช่ผู้เล่น/NPC ร้าน)", other = true, color = Color3.fromRGB(255, 230, 120) },
}

local function defaultGroups(includeOther)
	local s = {}
	for _, g in ipairs(GROUPS) do
		if includeOther or not g.other then s[g.label] = true end
	end
	return s
end

-- ================= CONFIG =================
local Cfg = {
	Aim = {
		On = false,
		Method = "silent",      -- "silent" | "hitbox" | "both"
		PartName = "HumanoidRootPart",
		Range = 300,            -- ระยะล็อก (studs)
		FOV = 0,                -- 0 = ไม่จำกัดมุม
		Pick = "nearest",       -- "nearest" | "crosshair"
		Sticky = true,          -- ล็อกค้างจนตัวนั้นตาย/ออกนอกระยะ
		RequireTool = true,     -- ทำงานเฉพาะตอนถือปืน (Tool)
		Always = false,         -- true = เบี่ยงตลอดที่ถือปืน / false = เฉพาะช่วงกดยิง
		Window = 0.4,           -- ช่วงเวลา (วินาที) หลังกดยิงที่ยังเบี่ยงอยู่
		HitboxSize = 20,
		ShowLock = true,
		Groups = defaultGroups(false),
	},
	Animal = { On = false, Glow = true, Skeleton = false, Name = true, Dist = 400, Groups = defaultGroups(true) },
	Player = { On = false, Glow = true, Skeleton = false, Name = true, Dist = 500 },
	GlowFill = 0.55,
	MaxGlow = 28,               -- Roblox จำกัด Highlight ไม่เกิน ~31 อันพร้อมกัน
}

local LOCK_COLOR = Color3.fromRGB(255, 50, 50)
local PLAYER_COLOR = Color3.fromRGB(90, 200, 255)

-- ================= STATE ที่ hook ใช้ร่วมกัน (กัน hook ซ้อนตอนรันซ้ำ) =================
local State = genv.KiroAimState
if not State then
	State = {}
	genv.KiroAimState = State
end
State.Running = true
State.Active = false
State.Part, State.Model = nil, nil
State.Mouse = Mouse
State.ShootUntil = 0
State.SpyOn = false
State.SpyLog = {}
State.RemoteOn = false
State.RemoteName = ""
State.VecDir = false
State.MouseRedirect = false

-- ================= HELPERS =================
local function GetHRP(m)
	return m and (m:FindFirstChild("HumanoidRootPart") or m:FindFirstChild("Torso") or m.PrimaryPart)
end

local function rootOf(model, name)
	return (name and model:FindFirstChild(name)) or model:FindFirstChild("HumanoidRootPart")
		or model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart")
end

local function alive(m)
	local h = m:FindFirstChildOfClass("Humanoid")
	return (not h) or h.Health > 0
end

local function isPlayerModel(m)
	return Players:GetPlayerFromCharacter(m) ~= nil
end

local function rnd(x) return math.floor(x + 0.5) end

-- ---- รวบรวมสัตว์/มอนตามกลุ่ม (ไม่รวมผู้เล่น ไม่ว่ากรณีใด) ----
local function resolveFolder(path)
	local cur = workspace
	for _, n in ipairs(path) do
		cur = cur and cur:FindFirstChild(n)
	end
	return cur
end

local function gatherModels(folder, out, depth)
	for _, c in ipairs(folder:GetChildren()) do
		if c:IsA("Model") then
			out[#out + 1] = c
		elseif c:IsA("Folder") and depth < 2 then
			gatherModels(c, out, depth + 1)
		end
	end
end

local otherCache = setmetatable({}, { __mode = "k" })
local function isOtherCreature(m)
	local c = otherCache[m]
	if c and os.clock() - c.t < 10 then return c.v end
	local ok = false
	if m:FindFirstChildOfClass("Humanoid") and not m:GetAttribute("NoDamage") then
		ok = true
		for _, d in ipairs(m:GetDescendants()) do
			if d:IsA("ProximityPrompt") then ok = false break end -- NPC ร้าน/คุย
		end
	end
	otherCache[m] = { v = ok, t = os.clock() }
	return ok
end

local function collectCreatures(selected)
	local list, seen = {}, {}
	for _, g in ipairs(GROUPS) do
		if selected[g.label] then
			local models = {}
			if g.other then
				for _, c in ipairs(workspace:GetChildren()) do
					if c:IsA("Model") and isOtherCreature(c) then models[#models + 1] = c end
				end
			else
				local f = resolveFolder(g.path)
				if f then gatherModels(f, models, 0) end
			end
			for _, m in ipairs(models) do
				if not seen[m] and m ~= LP.Character and not isPlayerModel(m) and rootOf(m) then
					seen[m] = true
					list[#list + 1] = { model = m, color = g.color, group = g.label }
				end
			end
		end
	end
	return list
end

-- ================= ESP =================
local Records = {}

local function newLine()
	local l = Drawing.new("Line")
	l.Thickness = 1.5
	l.Transparency = 1
	l.Visible = false
	return l
end

local function destroyRecord(model)
	local rec = Records[model]
	if not rec then return end
	if rec.hl then pcall(function() rec.hl:Destroy() end) end
	if rec.bb then pcall(function() rec.bb:Destroy() end) end
	if rec.lines then
		for _, l in ipairs(rec.lines) do pcall(function() l:Remove() end) end
	end
	Records[model] = nil
end

local function setGlow(rec, on, color)
	if on then
		if not rec.hl or not rec.hl.Parent then
			local hl = Instance.new("Highlight")
			hl.Name = "KiroGlow"
			hl.Adornee = rec.model
			hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
			hl.OutlineColor = Color3.new(1, 1, 1)
			hl.Parent = guiParent
			rec.hl = hl
		end
		rec.hl.FillColor = color
		rec.hl.FillTransparency = Cfg.GlowFill
		rec.hl.OutlineTransparency = 0
	elseif rec.hl then
		pcall(function() rec.hl:Destroy() end)
		rec.hl = nil
	end
end

local function setName(rec, on, spec, color)
	if not on then
		if rec.bb then
			pcall(function() rec.bb:Destroy() end)
			rec.bb, rec.tl = nil, nil
		end
		return
	end
	if not rec.bb or not rec.bb.Parent or rec.bb.Adornee ~= spec.root then
		if rec.bb then pcall(function() rec.bb:Destroy() end) end
		local bb = Instance.new("BillboardGui")
		bb.Name = "KiroName"
		bb.AlwaysOnTop = true
		bb.Size = UDim2.fromOffset(200, 34)
		bb.StudsOffset = Vector3.new(0, 3.5, 0)
		bb.Adornee = spec.root
		bb.Parent = guiParent
		local tl = Instance.new("TextLabel")
		tl.Size = UDim2.fromScale(1, 1)
		tl.BackgroundTransparency = 1
		tl.Font = Enum.Font.GothamBold
		tl.TextSize = 13
		tl.TextStrokeTransparency = 0.35
		tl.Parent = bb
		rec.bb, rec.tl = bb, tl
	end
	local hum = rec.model:FindFirstChildOfClass("Humanoid")
	local hp = hum and ("  HP " .. rnd(hum.Health)) or ""
	local lock = (State.Model == rec.model) and "🔒 " or ""
	rec.tl.Text = string.format("%s%s  [%dm]%s", lock, spec.label, rnd(spec.dist), hp)
	rec.tl.TextColor3 = color
end

local function ensureSkeleton(rec)
	if not rec.bones then
		local bones = {}
		for _, d in ipairs(rec.model:GetDescendants()) do
			if d:IsA("Motor6D") and d.Part0 and d.Part1 then
				bones[#bones + 1] = { d.Part0, d.Part1 }
				if #bones >= 40 then break end
			end
		end
		rec.bones = bones
	end
	if not rec.lines then
		rec.lines = {}
		for i = 1, #rec.bones do rec.lines[i] = newLine() end
	end
end

local function clearSkeleton(rec)
	if rec.lines then
		for _, l in ipairs(rec.lines) do pcall(function() l:Remove() end) end
	end
	rec.lines, rec.bones = nil, nil
end

local function espTick()
	local cam = workspace.CurrentCamera
	local hrp = GetHRP(LP.Character)
	local origin = (hrp and hrp.Position) or (cam and cam.CFrame.Position)
	if not origin then return end

	local wanted = {}
	if Cfg.Animal.On then
		for _, e in ipairs(collectCreatures(Cfg.Animal.Groups)) do
			wanted[e.model] = { color = e.color, cfg = Cfg.Animal, label = e.model.Name }
		end
	end
	if Cfg.Player.On then
		for _, p in ipairs(Players:GetPlayers()) do
			if p ~= LP and p.Character then
				local nm = (p.DisplayName and p.DisplayName ~= "") and p.DisplayName or p.Name
				wanted[p.Character] = { color = PLAYER_COLOR, cfg = Cfg.Player, label = nm }
			end
		end
	end

	local order = {}
	for model, spec in pairs(wanted) do
		local root = model.Parent and rootOf(model)
		if root then
			local d = (root.Position - origin).Magnitude
			if d <= spec.cfg.Dist and alive(model) then
				spec.root, spec.dist = root, d
				order[#order + 1] = model
			else
				wanted[model] = nil
			end
		else
			wanted[model] = nil
		end
	end
	table.sort(order, function(a, b) return wanted[a].dist < wanted[b].dist end)

	for model in pairs(Records) do
		if not wanted[model] then destroyRecord(model) end
	end

	local glowCount = 0
	for _, model in ipairs(order) do
		local spec = wanted[model]
		local rec = Records[model]
		if not rec then
			rec = { model = model }
			Records[model] = rec
		end
		local c = spec.cfg
		local color = (State.Model == model) and LOCK_COLOR or spec.color
		rec.color = color
		local glow = c.Glow and glowCount < Cfg.MaxGlow
		if glow then glowCount = glowCount + 1 end
		setGlow(rec, glow, color)
		setName(rec, c.Name, spec, color)
		if c.Skeleton and DrawingOK then
			ensureSkeleton(rec)
			rec.wantSkel = true
		else
			if rec.lines then clearSkeleton(rec) end
			rec.wantSkel = false
		end
	end
end

task.spawn(function()
	while running do
		local ok, err = pcall(espTick)
		if not ok then warn("[Kiro] ESP error:", err) end
		task.wait(0.25)
	end
end)

track(RunService.RenderStepped:Connect(function()
	if not DrawingOK then return end
	local cam = workspace.CurrentCamera
	if not cam then return end
	for model, rec in pairs(Records) do
		if rec.lines and rec.wantSkel and model.Parent then
			for i, b in ipairs(rec.bones) do
				local line = rec.lines[i]
				if line then
					local p0, on0 = cam:WorldToViewportPoint(b[1].Position)
					local p1, on1 = cam:WorldToViewportPoint(b[2].Position)
					if on0 and on1 then
						line.From = Vector2.new(p0.X, p0.Y)
						line.To = Vector2.new(p1.X, p1.Y)
						line.Color = rec.color or Color3.new(1, 1, 1)
						line.Visible = true
					else
						line.Visible = false
					end
				end
			end
		elseif rec.lines then
			for _, l in ipairs(rec.lines) do l.Visible = false end
		end
	end
end))

-- ================= GUN AURA (ล็อกเป้า + ยิงโดนเลย) — ล็อกเฉพาะสัตว์/มอน ไม่ล็อกผู้เล่น =================
local lockedModel, lockHL
local expanded = {}

local function aimPartOf(model)
	return model:FindFirstChild(Cfg.Aim.PartName) or rootOf(model)
end

local function currentTool()
	local c = LP.Character
	return c and c:FindFirstChildOfClass("Tool")
end

local toolConn, toolRef
local function trackTool(tool)
	if tool == toolRef then return end
	if toolConn then
		toolConn:Disconnect()
		toolConn = nil
	end
	toolRef = tool
	if tool then
		toolConn = tool.Activated:Connect(function()
			State.ShootUntil = os.clock() + Cfg.Aim.Window
		end)
	end
end

track(UIS.InputBegan:Connect(function(input)
	local t = input.UserInputType
	if t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch then
		State.ShootUntil = os.clock() + Cfg.Aim.Window
	end
end))

local function setLockHL(model)
	if model and Cfg.Aim.ShowLock then
		if not lockHL or not lockHL.Parent then
			lockHL = Instance.new("Highlight")
			lockHL.Name = "KiroLock"
			lockHL.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
			lockHL.FillColor = LOCK_COLOR
			lockHL.FillTransparency = 0.75
			lockHL.OutlineColor = LOCK_COLOR
			lockHL.OutlineTransparency = 0
			lockHL.Parent = guiParent
		end
		lockHL.Adornee = model
	elseif lockHL then
		pcall(function() lockHL:Destroy() end)
		lockHL = nil
	end
end

local function restoreHitboxes()
	for part, o in pairs(expanded) do
		if part.Parent then
			pcall(function()
				part.Size = o.Size
				part.CanCollide = o.CanCollide
				part.Transparency = o.Transparency
				part.Massless = o.Massless
			end)
		end
		expanded[part] = nil
	end
end

local function updateHitboxes(cands, origin)
	local keep, n = {}, 0
	for _, e in ipairs(cands) do
		local part = aimPartOf(e.model)
		if part and part:IsA("BasePart") and (part.Position - origin).Magnitude <= Cfg.Aim.Range and alive(e.model) then
			n = n + 1
			if n > 40 then break end
			keep[part] = true
			if not expanded[part] then
				expanded[part] = { Size = part.Size, CanCollide = part.CanCollide, Transparency = part.Transparency, Massless = part.Massless }
			end
			local s = Cfg.Aim.HitboxSize
			part.Size = Vector3.new(s, s, s)
			part.CanCollide = false
			part.Massless = true
			part.Transparency = 1
		end
	end
	for part, o in pairs(expanded) do
		if not keep[part] then
			if part.Parent then
				pcall(function()
					part.Size = o.Size
					part.CanCollide = o.CanCollide
					part.Transparency = o.Transparency
					part.Massless = o.Massless
				end)
			end
			expanded[part] = nil
		end
	end
end

local function pickTarget(cands, origin, cam)
	local best, bestScore
	for _, e in ipairs(cands) do
		local part = aimPartOf(e.model)
		if part and alive(e.model) then
			local d = (part.Position - origin).Magnitude
			if d <= Cfg.Aim.Range then
				local score, ok = d, true
				if Cfg.Aim.FOV > 0 or Cfg.Aim.Pick == "crosshair" then
					local dir = part.Position - cam.CFrame.Position
					if dir.Magnitude > 0.01 then
						local angle = math.deg(math.acos(math.clamp(cam.CFrame.LookVector:Dot(dir.Unit), -1, 1)))
						if Cfg.Aim.FOV > 0 and angle > Cfg.Aim.FOV then ok = false end
						if Cfg.Aim.Pick == "crosshair" then score = angle end
					end
				end
				if ok and (not bestScore or score < bestScore) then best, bestScore = e.model, score end
			end
		end
	end
	return best
end

local function aimStep()
	local cam = workspace.CurrentCamera
	local hrp = GetHRP(LP.Character)
	trackTool(currentTool())
	local A = Cfg.Aim
	if not (A.On and cam and hrp) then
		State.Active, State.Part, State.Model = false, nil, nil
		lockedModel = nil
		setLockHL(nil)
		restoreHitboxes()
		return
	end
	local cands = collectCreatures(A.Groups)
	local origin = hrp.Position

	if lockedModel then
		local inList = false
		for _, e in ipairs(cands) do
			if e.model == lockedModel then inList = true break end
		end
		local part = inList and aimPartOf(lockedModel)
		if not (inList and part and alive(lockedModel) and (part.Position - origin).Magnitude <= A.Range) then
			lockedModel = nil
		end
	end
	if (not lockedModel) or (not A.Sticky) then
		lockedModel = pickTarget(cands, origin, cam)
	end

	local part = lockedModel and aimPartOf(lockedModel)
	State.Model, State.Part = lockedModel, part
	local silent = (A.Method == "silent" or A.Method == "both")
	State.Active = silent and part ~= nil and ((not A.RequireTool) or currentTool() ~= nil)
	setLockHL(lockedModel)
	if A.Method == "hitbox" or A.Method == "both" then
		updateHitboxes(cands, origin)
	else
		restoreHitboxes()
	end
end

task.spawn(function()
	local lastErr = 0
	while running do
		local ok, err = pcall(aimStep)
		if not ok and os.clock() - lastErr > 5 then
			lastErr = os.clock()
			print("[Kiro] Aim error:", err)
		end
		task.wait(0.12)
	end
end)

-- ================= HOOK (เบี่ยงวิถี Raycast / Mouse / Remote ที่ตั้งชื่อ + Spy) =================
State.canRedirect = function()
	return Cfg.Aim.Always or os.clock() < (State.ShootUntil or 0)
end

State.nearOrigin = function(o)
	local cam = workspace.CurrentCamera
	if cam and (o - cam.CFrame.Position).Magnitude < 35 then return true end
	local hrp = GetHRP(LP.Character)
	return hrp ~= nil and (o - hrp.Position).Magnitude < 35
end

State.redirect = function(v, depth)
	local part = State.Part
	if not part then return v end
	local t = typeof(v)
	if t == "Vector3" then
		if State.VecDir then
			local cam = workspace.CurrentCamera
			local o = cam and cam.CFrame.Position or part.Position
			local d = part.Position - o
			return d.Magnitude > 0.01 and d.Unit or v
		end
		return part.Position
	elseif t == "CFrame" then
		if State.VecDir then
			local cam = workspace.CurrentCamera
			if cam and (part.Position - cam.CFrame.Position).Magnitude > 0.01 then
				return CFrame.lookAt(cam.CFrame.Position, part.Position)
			end
			return v
		end
		return CFrame.new(part.Position)
	elseif t == "Instance" then
		if v:IsA("BasePart") and not (LP.Character and v:IsDescendantOf(LP.Character)) then return part end
		if v:IsA("Model") and v ~= LP.Character and State.Model and v:FindFirstChildOfClass("Humanoid") then return State.Model end
		return v
	elseif t == "table" and depth < 2 then
		local c = {}
		for k, x in pairs(v) do c[k] = State.redirect(x, depth + 1) end
		return c
	end
	return v
end

State.describeArg = function(v)
	local t = typeof(v)
	if t == "Vector3" then return string.format("V3(%.0f,%.0f,%.0f)", v.X, v.Y, v.Z)
	elseif t == "CFrame" then return string.format("CF(%.0f,%.0f,%.0f)", v.X, v.Y, v.Z)
	elseif t == "Instance" then return "Instance:" .. v.ClassName .. ":" .. v.Name
	elseif t == "string" then return '"' .. v:sub(1, 24) .. '"'
	elseif t == "number" or t == "boolean" then return tostring(v)
	elseif t == "table" then
		local n = 0
		for _ in pairs(v) do n = n + 1 end
		return "table#" .. n
	end
	return t
end

local hookStatus = { namecall = false, index = false }

local function installNamecallHook()
	if genv.KiroAimNC then hookStatus.namecall = true return true end
	if type(hookmetamethod) ~= "function" or type(getnamecallmethod) ~= "function" then return false end
	local wrap = newcclosure or function(f) return f end
	local isCaller = checkcaller or function() return false end
	local ok = pcall(function()
		local old
		old = hookmetamethod(game, "__namecall", wrap(function(self, ...)
			local method = getnamecallmethod()
			local S = genv.KiroAimState
			if S and S.Running and not isCaller() then
				-- Spy: ดัก Remote ที่เกมยิงออกไป
				if S.SpyOn and (method == "FireServer" or method == "InvokeServer") and #S.SpyLog < 400 then
					local spyArgs = { ... }
					local spyN = select("#", ...)
					pcall(function()
						local parts = {}
						for i = 1, math.min(spyN, 8) do
							parts[#parts + 1] = S.describeArg(spyArgs[i])
						end
						S.SpyLog[#S.SpyLog + 1] = string.format("%s:%s(%s)", self:GetFullName(), method, table.concat(parts, ", "))
					end)
					if setnamecallmethod then setnamecallmethod(method) end
				end
				-- เบี่ยงวิถี Raycast
				if S.Active and S.Part and S.Part.Parent and self == workspace and S.canRedirect() then
					if method == "Raycast" then
						local a = { ... }
						local n = select("#", ...)
						local origin, dir = a[1], a[2]
						if typeof(origin) == "Vector3" and typeof(dir) == "Vector3" and dir.Magnitude >= 40 and S.nearOrigin(origin) then
							local d = S.Part.Position - origin
							if d.Magnitude > 0.1 then
								a[2] = d.Unit * math.max(dir.Magnitude, d.Magnitude + 5)
								return old(self, table.unpack(a, 1, n))
							end
						end
					elseif method == "FindPartOnRay" or method == "FindPartOnRayWithIgnoreList" or method == "FindPartOnRayWithWhitelist" then
						local a = { ... }
						local n = select("#", ...)
						local ray = a[1]
						if typeof(ray) == "Ray" and ray.Direction.Magnitude >= 40 and S.nearOrigin(ray.Origin) then
							local d = S.Part.Position - ray.Origin
							if d.Magnitude > 0.1 then
								a[1] = Ray.new(ray.Origin, d.Unit * math.max(ray.Direction.Magnitude, d.Magnitude + 5))
								return old(self, table.unpack(a, 1, n))
							end
						end
					end
				end
				-- แก้อาร์กิวเมนต์ของ Remote ที่ตั้งชื่อไว้
				if S.Active and S.Part and S.RemoteOn and S.RemoteName ~= "" and method == "FireServer" and S.canRedirect() then
					local isTarget = false
					pcall(function() isTarget = (self.Name == S.RemoteName) end)
					if isTarget then
						local a = { ... }
						local n = select("#", ...)
						for i = 1, n do a[i] = S.redirect(a[i], 0) end
						if setnamecallmethod then setnamecallmethod(method) end
						return old(self, table.unpack(a, 1, n))
					end
				end
			end
			return old(self, ...)
		end))
	end)
	if ok then
		genv.KiroAimNC = true
		hookStatus.namecall = true
	end
	return ok
end

local function installMouseHook()
	if genv.KiroAimIdx then hookStatus.index = true return true end
	if type(hookmetamethod) ~= "function" then return false end
	local wrap = newcclosure or function(f) return f end
	local isCaller = checkcaller or function() return false end
	local ok = pcall(function()
		local old
		old = hookmetamethod(game, "__index", wrap(function(self, key)
			local S = genv.KiroAimState
			if S and S.Running and S.MouseRedirect and S.Active and S.Part and self == S.Mouse
				and (key == "Hit" or key == "Target" or key == "UnitRay") and not isCaller() and S.canRedirect() then
				if key == "Hit" then return CFrame.new(S.Part.Position) end
				if key == "Target" then return S.Part end
				local cam = workspace.CurrentCamera
				if cam then
					local d = S.Part.Position - cam.CFrame.Position
					if d.Magnitude > 0.1 then return Ray.new(cam.CFrame.Position, d.Unit) end
				end
			end
			return old(self, key)
		end))
	end)
	if ok then
		genv.KiroAimIdx = true
		hookStatus.index = true
	end
	return ok
end

pcall(installNamecallHook)
print("[Kiro] hook namecall: " .. (hookStatus.namecall and "พร้อม" or "ไม่รองรับ (executor ไม่มี hookmetamethod) -> ใช้โหมด Hitbox แทน"))

-- ================= Remote tools =================
local AllRemotePaths = ""
local function scanRemotes()
	AllRemotePaths = ""
	local count = 0
	for _, v in pairs(game:GetDescendants()) do
		if v:IsA("RemoteEvent") or v:IsA("RemoteFunction") then
			AllRemotePaths = AllRemotePaths .. v:GetFullName() .. "\n"
			count = count + 1
		end
	end
	print("Scanned " .. count .. " remotes. Ready to copy!")
end

local function copyRemotes()
	if AllRemotePaths ~= "" then
		if type(setclipboard) == "function" then
			setclipboard(AllRemotePaths)
			print("Successfully copied all " .. #AllRemotePaths .. " characters to clipboard!")
		else
			print(AllRemotePaths)
		end
	else
		print("Please scan first!")
	end
end

local function startSpy()
	if not hookStatus.namecall then
		print("[Kiro] Spy ใช้ไม่ได้: executor ไม่มี hookmetamethod")
		return
	end
	State.SpyLog = {}
	State.SpyOn = true
	print("[Kiro] Spy เริ่มแล้ว: ยิงปืน 2-3 นัด แล้วกด 'หยุด Spy + ปริ้น'")
end

local function stopSpy()
	State.SpyOn = false
	local log = State.SpyLog
	print("[Kiro] Spy หยุดแล้ว: เจอ " .. #log .. " ครั้ง")
	local shown, seen = 0, {}
	for _, l in ipairs(log) do
		if not seen[l] then
			seen[l] = true
			shown = shown + 1
			if shown <= 40 then print("  " .. l) end
		end
	end
	if #log > 0 and type(writefile) == "function" then
		local fname = "Kiro_RemoteSpy_" .. os.date("%H%M%S") .. ".txt"
		pcall(writefile, fname, table.concat(log, "\n"))
		print("[Kiro] เซฟทั้งหมดแล้ว: " .. fname)
	end
end

-- ================= Stop =================
local function Stop()
	running = false
	State.Running = false
	State.Active = false
	State.SpyOn = false
	if toolConn then pcall(function() toolConn:Disconnect() end) end
	for _, c in ipairs(connections) do pcall(function() c:Disconnect() end) end
	table.clear(connections)
	restoreHitboxes()
	for model in pairs(Records) do destroyRecord(model) end
	if lockHL then pcall(function() lockHL:Destroy() end) end
	if WindowRef then pcall(function() WindowRef:Destroy() end) end
	genv.KiroAimStop = nil
	print("[Kiro] ปิด Aim/ESP แล้ว")
end
genv.KiroAimStop = Stop

-- ================= UI (WindUI เหมือนสคริปต์ Remote Logger) =================
local WindUI = loadstring(game:HttpGet("https://github.com/Footagesus/WindUI/releases/latest/download/main.lua"))()
local Window = WindUI:CreateWindow({ Title = "Kiro Hub | Aim & ESP", Author = "Kiro" })
WindowRef = Window

local AimTab = Window:Tab({ Title = "Aim" })
local ESPTab = Window:Tab({ Title = "ESP" })
local RemoteTab = Window:Tab({ Title = "Remote" })

local function AddToggle(tab, title, default, cb)
	tab:Toggle({ Title = title, Value = default, Default = default, Callback = cb })
end
local function AddSlider(tab, title, min, max, default, cb)
	tab:Slider({
		Title = title,
		Value = { Min = min, Max = max, Default = default },
		Min = min, Max = max, Default = default,
		Callback = cb,
	})
end
local function AddButton(tab, title, cb)
	tab:Button({ Title = title, Callback = cb })
end

local function parseSel(v)
	local set = {}
	if type(v) == "string" then
		set[v] = true
	elseif type(v) == "table" then
		for k, x in pairs(v) do
			if type(x) == "string" then set[x] = true
			elseif type(x) == "boolean" and x and type(k) == "string" then set[k] = true
			elseif type(x) == "table" and type(x.Title) == "string" then set[x.Title] = true end
		end
	end
	return set
end

local function AddMulti(tab, title, values, defaults, apply)
	local ok = pcall(function()
		tab:Dropdown({
			Title = title, Values = values, Value = defaults, Multi = true, AllowNone = true,
			Callback = function(v) apply(parseSel(v)) end,
		})
	end)
	if not ok then
		warn("[Kiro] Multi dropdown ใช้ไม่ได้ ใช้สวิตช์แทน:", title)
		local cur = {}
		for _, n in ipairs(defaults) do cur[n] = true end
		for _, n in ipairs(values) do
			AddToggle(tab, title .. ": " .. n, cur[n] == true, function(v)
				cur[n] = v or nil
				apply(cur)
			end)
		end
	end
end

-- ดรอปดาวน์เลือกอย่างเดียว: labels = { {key, text}, ... }
local function AddSingle(tab, title, options, currentKey, apply)
	local values, keyOf, textOf = {}, {}, {}
	for _, o in ipairs(options) do
		values[#values + 1] = o[2]
		keyOf[o[2]] = o[1]
		textOf[o[1]] = o[2]
	end
	local ok = pcall(function()
		tab:Dropdown({
			Title = title, Values = values, Value = textOf[currentKey],
			Callback = function(v)
				if type(v) == "table" then v = v[1] end
				if type(v) == "table" and v.Title then v = v.Title end
				if keyOf[v] then apply(keyOf[v]) end
			end,
		})
	end)
	if not ok then
		local idx = 1
		for i, o in ipairs(options) do if o[1] == currentKey then idx = i end end
		AddButton(tab, title .. " (กดสลับ)", function()
			idx = idx % #options + 1
			apply(options[idx][1])
			print("[Kiro] " .. title .. ": " .. options[idx][2])
		end)
	end
end

local groupLabels, groupDefaultsAim, groupDefaultsAnimal = {}, {}, {}
for _, g in ipairs(GROUPS) do
	groupLabels[#groupLabels + 1] = g.label
	if not g.other then groupDefaultsAim[#groupDefaultsAim + 1] = g.label end
	groupDefaultsAnimal[#groupDefaultsAnimal + 1] = g.label
end

-- ---------------- Aim tab ----------------
AddToggle(AimTab, "Gun Aura (ล็อกเป้า ยิงโดนเลย เล็งตรงไหนก็โดน)", false, function(v)
	Cfg.Aim.On = v
	if not v then
		State.Active, State.Part, State.Model = false, nil, nil
		lockedModel = nil
	end
end)
AddSingle(AimTab, "วิธีล็อกยิง", {
	{ "silent", "Silent Aim (เบี่ยงวิถีกระสุน)" },
	{ "hitbox", "Hitbox Expander (ขยายตัวเป้า)" },
	{ "both", "ทั้งสองอย่าง" },
}, Cfg.Aim.Method, function(k) Cfg.Aim.Method = k end)
AddMulti(AimTab, "เป้าหมาย (สัตว์/มอนเท่านั้น ไม่ล็อกผู้เล่น)", groupLabels, groupDefaultsAim, function(set) Cfg.Aim.Groups = set end)
AddSingle(AimTab, "ส่วนที่จะโดน", {
	{ "HumanoidRootPart", "HumanoidRootPart (ลำตัว)" },
	{ "Head", "Head (หัว)" },
	{ "Torso", "Torso" },
	{ "UpperTorso", "UpperTorso" },
}, Cfg.Aim.PartName, function(k) Cfg.Aim.PartName = k end)
AddSingle(AimTab, "เลือกตัวที่จะล็อก", {
	{ "nearest", "ใกล้ตัวเราที่สุด" },
	{ "crosshair", "ใกล้จุดเล็งที่สุด" },
}, Cfg.Aim.Pick, function(k) Cfg.Aim.Pick = k end)
AddToggle(AimTab, "ล็อกค้างจนตัวนั้นตาย/ออกนอกระยะ", Cfg.Aim.Sticky, function(v) Cfg.Aim.Sticky = v end)
AddSlider(AimTab, "ระยะล็อก (studs)", 30, 1000, Cfg.Aim.Range, function(v) Cfg.Aim.Range = v end)
AddSlider(AimTab, "มุมล็อกจากจุดเล็ง (องศา, 0 = ไม่จำกัด)", 0, 180, Cfg.Aim.FOV, function(v) Cfg.Aim.FOV = v end)
AddSlider(AimTab, "ขนาด Hitbox (โหมดขยายตัวเป้า)", 5, 80, Cfg.Aim.HitboxSize, function(v) Cfg.Aim.HitboxSize = v end)
AddToggle(AimTab, "ทำงานเฉพาะตอนถือปืน (Tool)", Cfg.Aim.RequireTool, function(v) Cfg.Aim.RequireTool = v end)
AddToggle(AimTab, "เบี่ยงตลอดที่ถือปืน (ปิด = เฉพาะตอนกดยิง)", Cfg.Aim.Always, function(v) Cfg.Aim.Always = v end)
AddSlider(AimTab, "ช่วงที่ยังเบี่ยงหลังกดยิง (x0.1 วินาที)", 1, 15, math.floor(Cfg.Aim.Window * 10 + 0.5), function(v) Cfg.Aim.Window = v * 0.1 end)
AddToggle(AimTab, "เบี่ยง Mouse.Hit / Mouse.Target ด้วย (ปืนแบบเก่า)", false, function(v)
	State.MouseRedirect = v
	if v and not installMouseHook() then print("[Kiro] ติดตั้ง hook Mouse ไม่ได้บน executor นี้") end
end)
AddToggle(AimTab, "แสดงกรอบแดงที่ตัวที่ล็อก", Cfg.Aim.ShowLock, function(v) Cfg.Aim.ShowLock = v end)
AddButton(AimTab, "ปลดล็อก / เลือกตัวใหม่", function()
	lockedModel = nil
	State.Model, State.Part = nil, nil
end)
AddButton(AimTab, "ปริ้นตัวที่ล็อกอยู่ (F9)", function()
	local hrp = GetHRP(LP.Character)
	if lockedModel and hrp then
		local p = aimPartOf(lockedModel)
		print("[Kiro] ล็อก:", lockedModel:GetFullName(), "| ห่าง", p and rnd((p.Position - hrp.Position).Magnitude) or "?", "studs | Active=" .. tostring(State.Active))
	else
		print("[Kiro] ยังไม่ได้ล็อกใครอยู่ (ไม่เจอสัตว์ในระยะ/กลุ่มที่เลือก) | hook=" .. tostring(hookStatus.namecall))
	end
end)

-- ---------------- ESP tab ----------------
AddToggle(ESPTab, "ESP สัตว์/มอน", false, function(v) Cfg.Animal.On = v end)
AddToggle(ESPTab, "  สัตว์: เรืองแสงทั้งตัว (Highlight)", Cfg.Animal.Glow, function(v) Cfg.Animal.Glow = v end)
AddToggle(ESPTab, "  สัตว์: Skeleton" .. (DrawingOK and "" or " (executor ไม่มี Drawing)"), Cfg.Animal.Skeleton, function(v) Cfg.Animal.Skeleton = v end)
AddToggle(ESPTab, "  สัตว์: ชื่อ + ระยะ + เลือด", Cfg.Animal.Name, function(v) Cfg.Animal.Name = v end)
AddSlider(ESPTab, "  สัตว์: ระยะแสดง (studs)", 50, 2000, Cfg.Animal.Dist, function(v) Cfg.Animal.Dist = v end)
AddMulti(ESPTab, "กลุ่มสัตว์ที่แสดง", groupLabels, groupDefaultsAnimal, function(set) Cfg.Animal.Groups = set end)

AddToggle(ESPTab, "ESP ผู้เล่น", false, function(v) Cfg.Player.On = v end)
AddToggle(ESPTab, "  ผู้เล่น: เรืองแสงทั้งตัว (Highlight)", Cfg.Player.Glow, function(v) Cfg.Player.Glow = v end)
AddToggle(ESPTab, "  ผู้เล่น: Skeleton" .. (DrawingOK and "" or " (executor ไม่มี Drawing)"), Cfg.Player.Skeleton, function(v) Cfg.Player.Skeleton = v end)
AddToggle(ESPTab, "  ผู้เล่น: ชื่อ + ระยะ + เลือด", Cfg.Player.Name, function(v) Cfg.Player.Name = v end)
AddSlider(ESPTab, "  ผู้เล่น: ระยะแสดง (studs)", 50, 3000, Cfg.Player.Dist, function(v) Cfg.Player.Dist = v end)

AddSlider(ESPTab, "ความโปร่งของสีเรืองแสง (x0.05)", 0, 19, math.floor(Cfg.GlowFill / 0.05 + 0.5), function(v) Cfg.GlowFill = v * 0.05 end)
AddSlider(ESPTab, "เรืองแสงสูงสุดกี่ตัว (จำกัดโดย Roblox ~31)", 5, 30, Cfg.MaxGlow, function(v) Cfg.MaxGlow = v end)

-- ---------------- Remote tab ----------------
AddButton(RemoteTab, "Scan & Format All", scanRemotes)
AddButton(RemoteTab, "Copy ALL to Clipboard", copyRemotes)
AddButton(RemoteTab, "▶ เริ่ม Spy (แล้วยิงปืน 2-3 นัด)", startSpy)
AddButton(RemoteTab, "⏹ หยุด Spy + ปริ้น/เซฟ", stopSpy)
pcall(function()
	RemoteTab:Input({
		Title = "ชื่อ Remote ปืน (ให้ Gun Aura แก้อาร์กิวเมนต์)",
		Placeholder = "ดูชื่อจาก Spy เช่น Shoot / Fire",
		Callback = function(v) State.RemoteName = tostring(v or "") end,
	})
end)
AddToggle(RemoteTab, "เปิดแก้อาร์กิวเมนต์ Remote ที่ตั้งชื่อไว้", false, function(v) State.RemoteOn = v end)
AddToggle(RemoteTab, "Vector3/CFrame ในอาร์กิวเมนต์เป็น 'ทิศทาง' (ไม่ใช่ตำแหน่ง)", false, function(v) State.VecDir = v end)
AddButton(RemoteTab, "❌ ปิดสคริปต์ (Unload)", Stop)
