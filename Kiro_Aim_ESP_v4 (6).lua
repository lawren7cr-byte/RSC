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
	{ label = "TakhianSite (ที่เสกบอส)", key = "takhiansite", path = "TakhianSite" },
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
local PathfindingService = game:GetService("PathfindingService")
local Hunt = {
	On = false, Target = nil, Speed = 0, Stand = 30, Animals = { [ALL] = true }, Black = {},
	Way = nil, Idx = 2, Goal = Vector3.zero, PathT = 0, Fail = 0, StuckT = 0, StuckPos = Vector3.zero, OrigWS = nil,
}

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
	-- โหมดออโต้ล่า: เล็งตัวที่กำลังล่าอยู่เสมอ
	local ht = Hunt.On and Hunt.Target
	if ht and from and ht.Parent and alive(ht) then
		local hp = rootOf(ht, Cfg.Part)
		local dir = hp and (hp.Position + hp.AssemblyLinearVelocity * Cfg.Lead - from)
		if dir and dir.Magnitude > 0.1 then
			State.Dir, State.Name = dir.Unit, ht.Name
			return
		end
	end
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

-- ================= FREE CAM =================
-- W/A/S/D เดิน, E/Space ขึ้น, Q/Ctrl ลง, Shift เร็วขึ้น, กดเมาส์ขวาค้างแล้วลากเพื่อหมุนกล้อง
local UIS = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local CAS = game:GetService("ContextActionService")

local Free = { On = false, Speed = 60, Yaw = 0, Pitch = 0, Pos = Vector3.zero, Saved = nil }
local FC_ACTION, FC_BIND = "KiroFreecamSink", "KiroFreecam"

local function fcStep(dt)
	local cam = workspace.CurrentCamera
	if not cam then return end
	if UIS:IsMouseButtonPressed(Enum.UserInputType.MouseButton2) then
		UIS.MouseBehavior = Enum.MouseBehavior.LockCurrentPosition
		local d = UIS:GetMouseDelta()
		Free.Yaw = Free.Yaw - math.rad(d.X * 0.25)
		Free.Pitch = math.clamp(Free.Pitch - math.rad(d.Y * 0.25), -math.rad(89), math.rad(89))
	else
		UIS.MouseBehavior = Enum.MouseBehavior.Default
	end
	local rot = CFrame.fromOrientation(Free.Pitch, Free.Yaw, 0)
	local mv = Vector3.zero
	if UIS:IsKeyDown(Enum.KeyCode.W) then mv += rot.LookVector end
	if UIS:IsKeyDown(Enum.KeyCode.S) then mv -= rot.LookVector end
	if UIS:IsKeyDown(Enum.KeyCode.D) then mv += rot.RightVector end
	if UIS:IsKeyDown(Enum.KeyCode.A) then mv -= rot.RightVector end
	if UIS:IsKeyDown(Enum.KeyCode.E) or UIS:IsKeyDown(Enum.KeyCode.Space) then mv += Vector3.yAxis end
	if UIS:IsKeyDown(Enum.KeyCode.Q) or UIS:IsKeyDown(Enum.KeyCode.LeftControl) then mv -= Vector3.yAxis end
	local sp = Free.Speed * (UIS:IsKeyDown(Enum.KeyCode.LeftShift) and 3 or 1)
	if mv.Magnitude > 0 then Free.Pos += mv.Unit * sp * dt end
	cam.CFrame = CFrame.new(Free.Pos) * rot
end

local function setFreecam(on)
	if on == Free.On then return end
	local cam = workspace.CurrentCamera
	if not cam then return end
	Free.On = on
	if on then
		Free.Saved = { Type = cam.CameraType, Subject = cam.CameraSubject, CFrame = cam.CFrame }
		Free.Pos = cam.CFrame.Position
		local rx, ry = cam.CFrame:ToOrientation()
		Free.Pitch, Free.Yaw = rx, ry
		cam.CameraType = Enum.CameraType.Scriptable
		-- กันตัวละครเดินตอนกดปุ่มบังคับกล้อง
		CAS:BindActionAtPriority(FC_ACTION, function() return Enum.ContextActionResult.Sink end,
			false, Enum.ContextActionPriority.High.Value,
			Enum.KeyCode.W, Enum.KeyCode.A, Enum.KeyCode.S, Enum.KeyCode.D,
			Enum.KeyCode.Q, Enum.KeyCode.E, Enum.KeyCode.Space, Enum.KeyCode.LeftControl)
		RunService:BindToRenderStep(FC_BIND, Enum.RenderPriority.Camera.Value + 1, fcStep)
	else
		pcall(function() RunService:UnbindFromRenderStep(FC_BIND) end)
		pcall(function() CAS:UnbindAction(FC_ACTION) end)
		UIS.MouseBehavior = Enum.MouseBehavior.Default
		local sv = Free.Saved
		if sv then
			cam.CameraType = sv.Type == Enum.CameraType.Scriptable and Enum.CameraType.Custom or sv.Type
			local hum = LP.Character and LP.Character:FindFirstChildOfClass("Humanoid")
			cam.CameraSubject = (sv.Subject and sv.Subject.Parent and sv.Subject) or hum
		end
	end
end

-- ================= กลับล็อบบี้เมื่อเลือดต่ำ =================
local TeleportService = game:GetService("TeleportService")
local LOBBY_ID = 82610847982078
local Safe = { On = false, Pct = 30, Last = 0 }

local function goLobby()
	Safe.Last = os.clock()
	Hunt.On = false
	pcall(function() TeleportService:Teleport(LOBBY_ID, LP) end)
end

task.spawn(function()
	while running do
		task.wait(0.2)
		if Safe.On and game.PlaceId ~= LOBBY_ID and os.clock() - Safe.Last > 8 then
			local hum = LP.Character and LP.Character:FindFirstChildOfClass("Humanoid")
			if hum and hum.MaxHealth > 0 and hum.Health > 0
				and hum.Health / hum.MaxHealth * 100 <= Safe.Pct then
				warn("[Kiro] เลือดต่ำกว่า " .. Safe.Pct .. "% -> กลับล็อบบี้")
				goLobby()
			end
		end
	end
end)

-- ================= เลือกด่าน (โหมด) ในห้องรอ =================
local MODES = { "EASY", "NORMAL", "HARD", "NIGHTMARE" }
local SelMode = "EASY"

-- ถ้ารู้ว่าฝั่งไคลเอนต์ยิง QueueRemote ด้วยอาร์กิวเมนต์อะไร ให้ใส่ตรงนี้ เช่น
-- local QUEUE_SET_MODE = function(remote, mode) remote:FireServer("SetMode", mode) end
local QUEUE_SET_MODE = nil

local function clickGui(btn)
	if type(firesignal) == "function" then
		for _, sig in ipairs({ "MouseButton1Click", "Activated", "MouseButton1Down", "MouseButton1Up" }) do
			pcall(function() firesignal(btn[sig]) end)
		end
		return true
	end
	if type(getconnections) == "function" then
		for _, sig in ipairs({ "MouseButton1Click", "Activated" }) do
			for _, c in ipairs(getconnections(btn[sig])) do pcall(function() c:Fire() end) end
		end
		return true
	end
	return false
end

local function selectMode(mode)
	-- 1) ใช้ remote ที่ผู้ใช้กำหนด
	local q = RS:FindFirstChild("Remotes") and RS.Remotes:FindFirstChild("QueueRemote")
	if QUEUE_SET_MODE and q then
		local ok = pcall(QUEUE_SET_MODE, q, mode)
		if ok then return true end
	end
	-- 2) หาปุ่มที่ชื่อ/ข้อความตรงกับโหมดใน PlayerGui แล้วกดให้
	local pg = LP:FindFirstChildOfClass("PlayerGui")
	if not pg then return false end
	local want = mode:lower()
	for _, b in ipairs(pg:GetDescendants()) do
		if b:IsA("GuiButton") then
			local txt = b:IsA("TextButton") and b.Text or ""
			if txt == "" then
				local tl = b:FindFirstChildWhichIsA("TextLabel", true)
				txt = tl and tl.Text or ""
			end
			if txt:lower():gsub("%s", "") == want or b.Name:lower() == want then
				if clickGui(b) then return true end
			end
		end
	end
	warn("[Kiro] ไม่พบปุ่มโหมด " .. mode .. " (ต้องอยู่ในห้องรอ/หน้าเลือกด่าน) — ถ้ายังไม่ได้ ให้ตั้ง QUEUE_SET_MODE")
	return false
end

-- ================= เดินไปจุดเข้าด่าน (ไม่วาร์ป) =================
local Walk = { Token = 0 }

-- เดินด้วย Pathfinding ไปยังตำแหน่ง จนอยู่ในระยะ stop (คืน true ถ้าถึง)
local function walkTo(pos, stop, maxT, flat)
	Walk.Token += 1
	local my = Walk.Token
	local t0 = os.clock()
	local way, idx, pathT, stuckT, stuckPos = nil, 2, 0, 0, Vector3.zero
	while running and Walk.Token == my and os.clock() - t0 < (maxT or 90) do
		local char = LP.Character
		local hrp = char and char:FindFirstChild("HumanoidRootPart")
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if not hrp or not hum or hum.Health <= 0 then return false end
		local off = pos - hrp.Position
		local reached
		if flat then
			reached = Vector3.new(off.X, 0, off.Z).Magnitude <= stop and math.abs(off.Y) < 10
		else
			reached = off.Magnitude <= stop
		end
		if reached then
			hum:MoveTo(hrp.Position)
			return true
		end
		local now = os.clock()
		if not way or now - pathT > 2 then
			pathT = now
			local path = PathfindingService:CreatePath({
				AgentRadius = 2, AgentHeight = 5, AgentCanJump = true, AgentCanClimb = false,
			})
			local ok = pcall(function() path:ComputeAsync(hrp.Position, pos) end)
			if ok and path.Status == Enum.PathStatus.Success then
				way, idx = path:GetWaypoints(), 2
			else
				way = nil
				hum:MoveTo(pos) -- สำรอง: เดินตรง
			end
		end
		local wp = way and way[idx]
		if wp then
			hum:MoveTo(wp.Position)
			if wp.Action == Enum.PathWaypointAction.Jump then hum.Jump = true end
			local hd = Vector3.new(hrp.Position.X - wp.Position.X, 0, hrp.Position.Z - wp.Position.Z).Magnitude
			if hd < 3.5 then idx += 1 end
		end
		if now - stuckT > 1.5 then
			if (hrp.Position - stuckPos).Magnitude < 1 then hum.Jump = true way = nil end
			stuckT, stuckPos = now, hrp.Position
		end
		task.wait(0.1)
	end
	return false
end

local PadSel = "Pad_1"

local function padList()
	local z = workspace:FindFirstChild("TeleportZones")
	local l = {}
	if z then for _, c in ipairs(z:GetChildren()) do l[#l + 1] = c.Name end end
	table.sort(l)
	if #l == 0 then l = { "Pad_1" } end
	return l
end

local function padInfo(name)
	local z = workspace:FindFirstChild("TeleportZones")
	local pad = z and z:FindFirstChild(name)
	if not pad then return nil end
	if pad:IsA("BasePart") then
		return pad, pad.Position, math.max(1.5, math.min(pad.Size.X, pad.Size.Z) / 4)
	end
	local ok, cf = pcall(function() return pad:GetPivot() end)
	if ok then return pad, cf.Position, 2 end
	local a = anchorOf(pad)
	return pad, a and a.Position, 2
end

-- เดินขึ้นไปยืนบนแพด (workspace.TeleportZones.Pad_N) -> รอเข้าห้องรอ -> เลือกด่าน
local function goQueue()
	local pad, pos, stop = padInfo(PadSel)
	if not pad or not pos then warn("[Kiro] ไม่พบ workspace.TeleportZones." .. tostring(PadSel)) return end
	warn("[Kiro] เดินไปแพด: " .. PadSel)
	if not walkTo(pos, stop, 120, true) then
		warn("[Kiro] เดินไม่ถึงแพด")
		return
	end
	local t = os.clock()
	while running and os.clock() - t < 10 and not LP:GetAttribute("InPartyRoom") do task.wait(0.2) end
	if LP:GetAttribute("InPartyRoom") then
		task.wait(0.8)
		selectMode(SelMode)
	else
		warn("[Kiro] ยืนบนแพดแล้วแต่ยังไม่เข้าห้องรอ ลองเลือกแพดอื่น")
	end
end

-- ================= AUTO HUNT =================
-- เดินเข้าหาสัตว์ใกล้สุด (หลบสิ่งกีดขวางด้วย Pathfinding) ยืนห่างตามระยะที่ตั้ง แล้วยิงอัตโนมัติ (กระสุนถูกเบี่ยงเข้าตัวด้วย aim hook)
local function pickAnimal(hrp)
	local best, bd
	local now = os.clock()
	for _, e in ipairs(creatures()) do
		local m = e.model
		if e.kind == "Animal" and (Hunt.Animals[ALL] or Hunt.Animals[m.Name]) and (Hunt.Black[m] or 0) < now then
			local r = rootOf(m)
			local d = r and (r.Position - hrp.Position).Magnitude
			if d and (not bd or d < bd) then best, bd = m, d end
		end
	end
	return best
end

local function equipGun(char)
	local tool = char:FindFirstChildOfClass("Tool")
	if tool then return tool end
	local hum = char:FindFirstChildOfClass("Humanoid")
	local bp = LP:FindFirstChildOfClass("Backpack")
	local t = bp and bp:FindFirstChildOfClass("Tool")
	if t and hum then hum:EquipTool(t) end
	return char:FindFirstChildOfClass("Tool")
end

task.spawn(function()
	local lastShot, since, lastHP = 0, 0, 0
	while running do
		local dt = RunService.Heartbeat:Wait()
		if Hunt.On then
			local ok, err = pcall(function()
				local char = LP.Character
				local hrp = char and char:FindFirstChild("HumanoidRootPart")
				local hum = char and char:FindFirstChildOfClass("Humanoid")
				if not hrp or not hum or hum.Health <= 0 then return end
				local tg = Hunt.Target
				if not tg or not tg.Parent or not alive(tg) then
					Hunt.Target = pickAnimal(hrp)
					tg = Hunt.Target
					since, lastHP = os.clock(), 0
				end
				local root = tg and rootOf(tg)
				if not root then return end
				-- ติดอยู่นานไม่ลดเลือด = ข้ามตัวนี้ชั่วคราว
				local th = tg:FindFirstChildOfClass("Humanoid")
				local hpNow = th and th.Health or 0
				if hpNow < lastHP or lastHP == 0 then since = os.clock() end
				lastHP = hpNow
				if os.clock() - since > 20 then
					Hunt.Black[tg] = os.clock() + 60
					Hunt.Target = nil
					return
				end
				local stand = math.min(Hunt.Stand, Cfg.Range * 0.7)
				local dist = (root.Position - hrp.Position).Magnitude
				local eye = hrp.Position + Vector3.new(0, 1.5, 0)
				if dist <= stand + 6 and visible(eye, root, tg) then
					-- เข้าระยะและมองเห็น: หยุดเดิน หันหน้า แล้วยิง
					hum:MoveTo(hrp.Position)
					Hunt.Way = nil
					hrp.CFrame = CFrame.lookAt(hrp.Position, Vector3.new(root.Position.X, hrp.Position.Y, root.Position.Z))
					if os.clock() - lastShot > 0.15 then
						lastShot = os.clock()
						local tool = equipGun(char)
						if tool then tool:Activate() end
					end
					return
				end
				-- ยังไม่ถึง/มีของบัง: เดินตามเส้นทาง Pathfinding (หลบสิ่งกีดขวาง)
				local now = os.clock()
				if not Hunt.Way or now - Hunt.PathT > 1 or (root.Position - Hunt.Goal).Magnitude > 12 then
					Hunt.PathT, Hunt.Goal = now, root.Position
					local path = PathfindingService:CreatePath({
						AgentRadius = 2, AgentHeight = 5, AgentCanJump = true, AgentCanClimb = false,
					})
					local okc = pcall(function() path:ComputeAsync(hrp.Position, root.Position) end)
					if okc and path.Status == Enum.PathStatus.Success then
						Hunt.Way, Hunt.Idx, Hunt.Fail = path:GetWaypoints(), 2, 0
					else
						Hunt.Way = nil
						Hunt.Fail += 1
						hum:MoveTo(root.Position) -- สำรอง: เดินตรง
						if Hunt.Fail >= 4 then
							Hunt.Black[tg] = now + 60
							Hunt.Target, Hunt.Fail = nil, 0
						end
						return
					end
				end
				local wp = Hunt.Way[Hunt.Idx]
				if wp then
					hum:MoveTo(wp.Position)
					if wp.Action == Enum.PathWaypointAction.Jump then hum.Jump = true end
					local hd = Vector3.new(hrp.Position.X - wp.Position.X, 0, hrp.Position.Z - wp.Position.Z).Magnitude
					if hd < 3.5 then Hunt.Idx += 1 end
				end
				-- ติดขัด: ไม่ขยับเกิน 1 stud ใน 1.5 วินาที -> กระโดด + คำนวณเส้นทางใหม่
				if now - Hunt.StuckT > 1.5 then
					if (hrp.Position - Hunt.StuckPos).Magnitude < 1 then
						hum.Jump = true
						Hunt.Way = nil
					end
					Hunt.StuckT, Hunt.StuckPos = now, hrp.Position
				end
			end)
			if not ok then warn("[Kiro] Hunt:", err) task.wait(1) end
		else
			Hunt.Target = nil
		end
	end
end)

local function Stop()
	running, State.On, State.Dir = false, false, nil
	Hunt.On = false
	pcall(function()
		local hum = LP.Character and LP.Character:FindFirstChildOfClass("Humanoid")
		if hum and Hunt.OrigWS then hum.WalkSpeed, Hunt.OrigWS = Hunt.OrigWS, nil end
	end)
	pcall(setFreecam, false)
	for m in pairs(Records) do destroy(m) end
	for _, r in pairs(LocRecords) do pcall(function() r.bb:Destroy() end) end
	if WindowRef then pcall(function() WindowRef:Destroy() end) end
	genv.KiroAimStop = nil
end
genv.KiroAimStop = Stop

-- ================= UI =================
local HttpService = game:GetService("HttpService")
local SAVE_FILE = "KiroHub_v4.json"
local Saved = {}
pcall(function()
	if isfile and readfile and isfile(SAVE_FILE) then
		local t = HttpService:JSONDecode(readfile(SAVE_FILE))
		if type(t) == "table" then Saved = t end
	end
end)
local saveQueued = false
local function flushSave()
	pcall(function() if writefile then writefile(SAVE_FILE, HttpService:JSONEncode(Saved)) end end)
end
local function remember(k, v)
	Saved[k] = v
	if saveQueued then return end
	saveQueued = true
	task.delay(0.5, function() saveQueued = false flushSave() end)
end
local function saved(k, d)
	local v = Saved[k]
	if v == nil then return d end
	return v
end

local WindUI = loadstring(game:HttpGet("https://github.com/Footagesus/WindUI/releases/latest/download/main.lua"))()
local Window = WindUI:CreateWindow({ Title = "Kiro Hub | Aim & ESP", Author = "Kiro" })
WindowRef = Window
local AimTab = Window:Tab({ Title = "ล็อกเป้า" })
local ESPTab = Window:Tab({ Title = "ESP" })
local CamTab = Window:Tab({ Title = "กล้องอิสระ" })
local HuntTab = Window:Tab({ Title = "ออโต้ล่าสัตว์" })
local StageTab = Window:Tab({ Title = "ด่าน / ปลอดภัย" })

-- transient = true: ไม่เซฟ/ไม่เปิดเองตอนโหลด (ใช้กับสวิตช์ที่เป็นการกระทำ เช่น ฟรีแคม ออโต้ล่า)
local function Toggle(tab, title, default, cb, transient)
	local v = default
	if not transient then v = saved(title, default) == true end
	local obj = tab:Toggle({ Title = title, Value = v, Default = v, Callback = function(x)
		if not transient then remember(title, x) end
		cb(x)
	end })
	if not transient then pcall(cb, v) end
	return obj
end

local function Slider(tab, title, min, max, default, cb)
	local v = math.clamp(tonumber(saved(title, default)) or default, min, max)
	tab:Slider({ Title = title, Value = { Min = min, Max = max, Default = v }, Min = min, Max = max, Default = v,
		Callback = function(x) remember(title, x) cb(x) end })
	pcall(cb, v)
end

local function Drop(tab, title, values, default, cb)
	local v = saved(title, default)
	local okv = false
	for _, x in ipairs(values) do if x == v then okv = true end end
	if not okv then v = default end
	local obj = tab:Dropdown({ Title = title, Values = values, Value = v, Callback = function(x)
		if type(x) == "table" then x = x[1] end
		if x then remember(title, x) cb(x) end
	end })
	pcall(cb, v)
	return obj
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
	local valid = {}
	for _, n in ipairs(values) do valid[n] = true end
	local list = saved(title, nil)
	if type(list) ~= "table" then list = defaults end
	local init, cur = {}, {}
	for _, n in ipairs(list) do
		if valid[n] then init[#init + 1] = n cur[n] = true end
	end
	local function commit(set)
		local arr = {}
		for _, n in ipairs(values) do if set[n] then arr[#arr + 1] = n end end
		remember(title, arr)
		apply(set)
	end
	local ok = pcall(function()
		tab:Dropdown({ Title = title, Values = values, Value = init, Multi = true, AllowNone = true,
			Callback = function(v) commit(parseSel(v)) end })
	end)
	if not ok then
		for _, n in ipairs(values) do
			Toggle(tab, title .. ": " .. n, cur[n] == true, function(v) cur[n] = v or nil commit(cur) end, true)
		end
	end
	apply(cur)
end

-- ---- ล็อกเป้า ----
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
Drop(AimTab, "ไกลแล้วเบี่ยง ลองเปลี่ยนจุดยิง", { "Head", "Gun", "Camera" }, "Head", function(v) Cfg.Origin = v end)

-- ---- ESP ----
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

-- ---- กล้อง ----
Toggle(CamTab, "เปิดกล้องอิสระ (Free Cam)", false, function(v) setFreecam(v) end, true)
Slider(CamTab, "ความเร็วกล้อง", 10, 300, Free.Speed, function(v) Free.Speed = v end)
pcall(function()
	CamTab:Paragraph({ Title = "วิธีใช้", Desc = "WASD เคลื่อนที่ | E/Space ขึ้น | Q/Ctrl ลง | Shift เร็วx3 | กดเมาส์ขวาค้างแล้วลากเพื่อหมุน" })
end)

-- ---- ออโต้ล่า ----
local function applyWalkSpeed()
	local hum = LP.Character and LP.Character:FindFirstChildOfClass("Humanoid")
	if not hum then return end
	if Hunt.On and Hunt.Speed > 0 then
		Hunt.OrigWS = Hunt.OrigWS or hum.WalkSpeed
		hum.WalkSpeed = Hunt.Speed
	elseif Hunt.OrigWS then
		hum.WalkSpeed, Hunt.OrigWS = Hunt.OrigWS, nil
	end
end
Toggle(HuntTab, "ออโต้ล่าสัตว์ (เดินไปหา + ยิงอัตโนมัติ)", false, function(v)
	Hunt.On = v
	Hunt.Way = nil
	if not v then
		local hum = LP.Character and LP.Character:FindFirstChildOfClass("Humanoid")
		local hrp = LP.Character and LP.Character:FindFirstChild("HumanoidRootPart")
		if hum and hrp then hum:MoveTo(hrp.Position) end
	end
	applyWalkSpeed()
end, true)
Multi(HuntTab, "สัตว์ที่จะล่า", names, { ALL }, function(set) Hunt.Animals = set end)
Slider(HuntTab, "ระยะยืนยิง (studs)", 10, 80, Hunt.Stand, function(v) Hunt.Stand = v end)
Slider(HuntTab, "ความเร็วเดิน (0 = ค่าเดิมของเกม)", 0, 100, Hunt.Speed, function(v) Hunt.Speed = v applyWalkSpeed() end)

-- ---- ด่าน / ปลอดภัย ----
-- ปุ่มเปิด/ปิดเลือกด่าน (เลือกได้ทีละด่าน: เปิดอันใหม่ อันเก่าจะปิดเอง)
local savedMode = saved("SelMode", "EASY")
local modeOk = false
for _, m in ipairs(MODES) do if m == savedMode then modeOk = true end end
SelMode = modeOk and savedMode or "EASY"

local modeObjs, modeBusy = {}, false
for _, m in ipairs(MODES) do
	modeObjs[m] = Toggle(StageTab, "ด่าน " .. m, m == SelMode, function(on)
		if modeBusy or not on then return end
		SelMode = m
		remember("SelMode", m)
		modeBusy = true
		for o, obj in pairs(modeObjs) do
			if o ~= m and obj then pcall(function() obj:Set(false) end) end
		end
		modeBusy = false
		if LP:GetAttribute("InPartyRoom") then task.spawn(selectMode, m) end
	end, true)
end
StageTab:Button({ Title = "ตั้งด่านที่เลือกตอนนี้ (ต้องอยู่ในห้องรอ)", Callback = function() task.spawn(selectMode, SelMode) end })

local PadDD = Drop(StageTab, "แพดเข้าด่าน (TeleportZones)", padList(), "Pad_1", function(v) PadSel = v end)
StageTab:Button({ Title = "รีเฟรชรายการแพด", Callback = function()
	pcall(function() PadDD:Refresh(padList()) end)
end })
StageTab:Button({ Title = "เดินไปแพด + เลือกด่าน", Callback = function() task.spawn(goQueue) end })
StageTab:Button({ Title = "หยุดเดิน", Callback = function()
	Walk.Token += 1
	local hum = LP.Character and LP.Character:FindFirstChildOfClass("Humanoid")
	local hrp = LP.Character and LP.Character:FindFirstChild("HumanoidRootPart")
	if hum and hrp then hum:MoveTo(hrp.Position) end
end })

Toggle(StageTab, "กลับล็อบบี้เมื่อเลือดต่ำ", false, function(v) Safe.On = v end)
Slider(StageTab, "กลับเมื่อเลือดเหลือ ≤ (%)", 5, 90, Safe.Pct, function(v) Safe.Pct = v end)
StageTab:Button({ Title = "กลับล็อบบี้ตอนนี้", Callback = goLobby })
StageTab:Button({ Title = "ล้างค่าที่บันทึกไว้ (มีผลครั้งหน้า)", Callback = function()
	Saved = {}
	flushSave()
end })
