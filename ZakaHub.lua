--[[
	ZakaHub — 通用脚本
	依赖: ZakaUI.lua (独立抽取的 UI 库)

	用法:
		loadstring(game:HttpGet("<你的 ZakaHub.lua 地址>"))()

	改功能只需要改这个文件; UI 库单独放一次即可。
--]]

---------------------------------------------------------------------------
-- 配置
---------------------------------------------------------------------------
local CONFIG = {
	-- UI 库地址, 换成你自己的 raw / jsdelivr 地址
	UI_URLS = {
		"https://raw.githubusercontent.com/akek143/zaka-hub/main/ZakaUI.lua",
		"https://cdn.jsdelivr.net/gh/akek143/zaka-hub@main/ZakaUI.lua",
	},
	SAVE_FOLDER = "ZakaHub",
	SAVE_FILE = "ZakaHub/config.json",
	AUTO_LOAD = true,
}

---------------------------------------------------------------------------
-- 基础服务
---------------------------------------------------------------------------
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Lighting = game:GetService("Lighting")
local TweenService = game:GetService("TweenService")
local TeleportService = game:GetService("TeleportService")
local StarterGui = game:GetService("StarterGui")
local HttpService = game:GetService("HttpService")

local LP = Players.LocalPlayer
local Camera = workspace.CurrentCamera

local RAY_EXCLUDE = Enum.RaycastFilterType.Exclude or Enum.RaycastFilterType.Blacklist

local function notify(text)
	pcall(function()
		StarterGui:SetCore("SendNotification", {
			Title = "ZakaHub",
			Text = tostring(text),
			Duration = 3,
		})
	end)
	print("[ZakaHub] " .. tostring(text))
end

local function getChar()
	return LP and LP.Character
end

local function getHum()
	local char = getChar()
	if not char then
		return nil
	end
	return char:FindFirstChildOfClass("Humanoid")
end

local function getHRP()
	local char = getChar()
	if not char then
		return nil
	end
	return char:FindFirstChild("HumanoidRootPart") or char:FindFirstChild("Torso") or char:FindFirstChild("UpperTorso")
end

local function alive(plr)
	local char = plr and plr.Character
	if not char then
		return false, nil, nil
	end
	local hum = char:FindFirstChildOfClass("Humanoid")
	local hrp = char:FindFirstChild("HumanoidRootPart")
	if not hum or not hrp or hum.Health <= 0 then
		return false, nil, nil
	end
	return true, hum, hrp
end

---------------------------------------------------------------------------
-- 加载 UI 库
---------------------------------------------------------------------------
local function httpGet(url)
	local ok, res = pcall(function()
		return game:HttpGet(url, true)
	end)
	if ok and type(res) == "string" and #res > 2000 then
		return res
	end
	return nil
end

local uiSource
for _, url in ipairs(CONFIG.UI_URLS) do
	uiSource = httpGet(url)
	if uiSource then
		break
	end
end

if not uiSource then
	notify("UI 库加载失败, 检查 CONFIG.UI_URLS")
	return
end

local compiler = loadstring or load
local buildUI = compiler(uiSource)
if not buildUI then
	notify("UI 库无法编译")
	return
end

local okBuild, requireModule = pcall(buildUI)
if not okBuild or type(requireModule) ~= "function" then
	notify("UI 库初始化失败")
	return
end

local okLib, Win = pcall(requireModule, "ui/library")
if not okLib or type(Win) ~= "table" then
	notify("UI 库加载异常")
	return
end

---------------------------------------------------------------------------
-- 清理管理
---------------------------------------------------------------------------
local Cache = {
	conns = {},
	drawings = {},
	fly = nil,
}

local function addConn(conn)
	table.insert(Cache.conns, conn)
	return conn
end

local function addDrawing(obj)
	table.insert(Cache.drawings, obj)
	return obj
end

local function clearDrawings()
	for _, d in ipairs(Cache.drawings) do
		pcall(function()
			d:Remove()
		end)
	end
	Cache.drawings = {}
end

local function clearConns()
	for _, c in ipairs(Cache.conns) do
		pcall(function()
			c:Disconnect()
		end)
	end
	Cache.conns = {}
end

---------------------------------------------------------------------------
-- flag 读取
---------------------------------------------------------------------------
local function fv(name, default)
	local v = Win.flags and Win.flags[name]
	if v == nil then
		return default
	end
	return v
end

local function enabled(name)
	return fv(name, false) == true
end

---------------------------------------------------------------------------
-- 视觉: 目标选择 / 射线
---------------------------------------------------------------------------
local function isVisible(part)
	local cam = workspace.CurrentCamera
	if not cam then
		return false
	end
	local params = RaycastParams.new()
	params.FilterType = RAY_EXCLUDE
	params.FilterDescendantsInstances = { LP.Character, part.Parent }
	local res = workspace:Raycast(cam.CFrame.Position, part.Position - cam.CFrame.Position, params)
	if res == nil then
		return true
	end
	return res.Instance and res.Instance:IsDescendantOf(part.Parent) or false
end

local function screenPos(worldPos)
	local cam = workspace.CurrentCamera
	if not cam then
		return nil, false
	end
	local p, onScreen = cam:WorldToViewportPoint(worldPos)
	if not onScreen then
		return nil, false
	end
	return Vector2.new(p.X, p.Y), true
end

---------------------------------------------------------------------------
-- Aimbot
---------------------------------------------------------------------------
local Aimbot = {
	fovCircle = nil,
}

local aimLastHeld = false

local function aimbotPart(char, mode)
	if mode == "Head" then
		return char:FindFirstChild("Head") or char:FindFirstChild("HumanoidRootPart")
	elseif mode == "Body" then
		return char:FindFirstChild("HumanoidRootPart")
	else
		return char:FindFirstChild("Head") or char:FindFirstChild("HumanoidRootPart")
	end
end

local function collectTargets(fov, maxDist, teamCheck, wallCheck, partMode)
	local cam = workspace.CurrentCamera
	if not cam then
		return {}
	end
	local center = Vector2.new(cam.ViewportSize.X / 2, cam.ViewportSize.Y / 2)
	local list = {}
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= LP then
			local aliveOk, hum, hrp = alive(plr)
			if aliveOk then
				local skip = false
				if teamCheck and LP.Team ~= nil and plr.Team == LP.Team then
					skip = true
				end
				if not skip then
					local part = aimbotPart(plr.Character, partMode)
					if part then
						local worldDist = (part.Position - cam.CFrame.Position).Magnitude
						if worldDist <= maxDist then
							local sp, onScreen = screenPos(part.Position)
							if onScreen and sp then
								local d = (sp - center).Magnitude
								if d <= fov then
									if (not wallCheck) or isVisible(part) then
										table.insert(list, {
											player = plr,
											part = part,
											screenDist = d,
											worldDist = worldDist,
										})
									end
								end
							end
						end
					end
				end
			end
		end
	end
	table.sort(list, function(a, b)
		return a.screenDist < b.screenDist
	end)
	return list
end

local function aimStep()
	local active = enabled("aim_enabled")
	if not active then
		if Aimbot.fovCircle then
			Aimbot.fovCircle.Visible = false
		end
		return
	end

	local cam = workspace.CurrentCamera
	if not cam then
		return
	end

	local fov = fv("aim_fov", 120)
	if fv("aim_show_fov", true) and Aimbot.fovCircle then
		Aimbot.fovCircle.Visible = true
		Aimbot.fovCircle.Position = Vector2.new(cam.ViewportSize.X / 2, cam.ViewportSize.Y / 2)
		Aimbot.fovCircle.Radius = fov
		Aimbot.fovCircle.Color = fv("aim_fov_color", Color3.fromRGB(255, 255, 255))
		Aimbot.fovCircle.Thickness = 1
	elseif Aimbot.fovCircle then
		Aimbot.fovCircle.Visible = false
	end

	local mode = fv("aim_activate", "Hold")
	local key = tostring(fv("aim_key", "Q"))
	local keyCode = Enum.KeyCode[key]
	local held = keyCode ~= nil and UserInputService:IsKeyDown(keyCode)
	local wantAim
	if mode == "Always" then
		wantAim = true
	elseif mode == "Toggle" then
		if held and not aimLastHeld then
			Win.setFlag("aim_toggled", not fv("aim_toggled", false))
		end
		aimLastHeld = held
		wantAim = fv("aim_toggled", false) == true
	else
		wantAim = held
	end
	if UserInputService:GetFocusedTextBox() then
		return
	end
	if not wantAim then
		return
	end

	local targets = collectTargets(
		fov,
		fv("aim_distance", 500),
		enabled("aim_team_check"),
		enabled("aim_wall_check"),
		fv("aim_part", "Head")
	)
	local target = targets[1]
	if not target then
		return
	end

	local from = cam.CFrame.Position
	local goal = CFrame.lookAt(from, target.part.Position)
	local smooth = math.clamp(fv("aim_smooth", 6), 1, 30)
	local alpha = math.clamp(1 / (smooth * 0.6), 0.03, 1)
	cam.CFrame = cam.CFrame:Lerp(goal, alpha)

	if enabled("aim_auto_fire") then
		pcall(function()
			game:GetService("VirtualUser"):ClickButton1(Vector2.new())
		end)
	end
end

---------------------------------------------------------------------------
-- Triggerbot
---------------------------------------------------------------------------
local triggerNext = 0
local function triggerStep()
	if not enabled("trigger_enabled") then
		return
	end
	local cam = workspace.CurrentCamera
	if not cam then
		return
	end
	if os.clock() < triggerNext then
		return
	end
	local range = fv("trigger_range", 140)
	local list = collectTargets(range, fv("trigger_distance", 400), enabled("trigger_team_check"), enabled("trigger_wall_check"), "Body")
	local target = list[1]
	if not target then
		return
	end
	local dir = (target.part.Position - cam.CFrame.Position).Unit
	if cam.CFrame.LookVector:Dot(dir) > 0.985 then
		triggerNext = os.clock() + math.clamp(fv("trigger_delay", 5) * 0.01, 0.01, 2)
		pcall(function()
			game:GetService("VirtualUser"):ClickButton1(Vector2.new())
		end)
	end
end

---------------------------------------------------------------------------
-- Hitbox
---------------------------------------------------------------------------
local hitboxOrig = {}

local function hitboxStep()
	local on = enabled("hitbox_enabled")
	local size = fv("hitbox_size", 4)
	if not on and next(hitboxOrig) == nil then
		return
	end
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= LP and plr.Character then
			local hrp = plr.Character:FindFirstChild("HumanoidRootPart")
			if hrp then
				if on then
					if hitboxOrig[hrp] == nil then
						hitboxOrig[hrp] = {
							size = hrp.Size,
							transparency = hrp.Transparency,
							collide = hrp.CanCollide,
						}
					end
					local want = Vector3.new(size, size, size)
					if hrp.Size ~= want then
						hrp.Size = want
					end
					if hrp.Transparency < 1 then
						hrp.Transparency = 1
					end
				else
					local orig = hitboxOrig[hrp]
					if orig then
						hrp.Size = orig.size
						hrp.Transparency = orig.transparency
						hrp.CanCollide = orig.collide
						hitboxOrig[hrp] = nil
					end
				end
			end
		end
	end
end

---------------------------------------------------------------------------
-- ESP
---------------------------------------------------------------------------
local espStore = {}

local function newText()
	local t = Drawing.new("Text")
	t.Size = 13
	t.Center = true
	t.Outline = true
	t.OutlineColor = Color3.new(0, 0, 0)
	t.Visible = false
	return t
end

local function newSquare()
	local s = Drawing.new("Square")
	s.Thickness = 1
	s.Filled = false
	s.Visible = false
	return s
end

local function newLine()
	local l = Drawing.new("Line")
	l.Thickness = 1
	l.Visible = false
	return l
end

local function espFor(plr)
	local e = espStore[plr]
	if not e then
		e = {
			box = newSquare(),
			name = newText(),
			distance = newText(),
			healthBg = newSquare(),
			health = newSquare(),
			tracer = newLine(),
		}
		espStore[plr] = e
	end
	return e
end

local function hideEsp(e)
	e.box.Visible = false
	e.name.Visible = false
	e.distance.Visible = false
	e.healthBg.Visible = false
	e.health.Visible = false
	e.tracer.Visible = false
end

local function clearEspFor(plr)
	local e = espStore[plr]
	if e then
		for _, obj in pairs(e) do
			pcall(function()
				obj:Remove()
			end)
		end
		espStore[plr] = nil
	end
end

local function espStep()
	local on = enabled("esp_enabled")
	local cam = workspace.CurrentCamera
	if not cam then
		return
	end
	local maxDist = fv("esp_distance", 1000)
	local drawBox = enabled("esp_box")
	local drawName = enabled("esp_name")
	local drawDist = enabled("esp_distance_text")
	local drawHealth = enabled("esp_health")
	local drawTracer = enabled("esp_tracer")
	local teamColor = enabled("esp_team_color")
	local enemyColor = fv("esp_enemy_color", Color3.fromRGB(255, 60, 60))
	local allyColor = fv("esp_ally_color", Color3.fromRGB(80, 200, 255))

	for _, plr in ipairs(Players:GetPlayers()) do
		local e = espStore[plr]
		if on and plr ~= LP then
			local aliveOk, hum, hrp = alive(plr)
			local dist = hrp and (hrp.Position - cam.CFrame.Position).Magnitude or math.huge
			if aliveOk and dist <= maxDist then
				e = e or espFor(plr)
				local head = plr.Character:FindFirstChild("Head") or hrp
				local topPos = head.Position + Vector3.new(0, 0.6, 0)
				local botPos = hrp.Position - Vector3.new(0, 3.1, 0)
				local spTop, topOk = screenPos(topPos)
				local spBot, botOk = screenPos(botPos)
				local color = enemyColor
				if teamColor and LP.Team ~= nil and plr.Team == LP.Team then
					color = allyColor
				end
				if topOk and botOk and spTop and spBot then
					local h = math.abs(spBot.Y - spTop.Y)
					local w = h * 0.55
					local x = spTop.X - w / 2
					local y = spTop.Y

					if drawBox then
						e.box.Visible = true
						e.box.Size = Vector2.new(w, h)
						e.box.Position = Vector2.new(x, y)
						e.box.Color = color
						e.box.Thickness = 1
					else
						e.box.Visible = false
					end

					if drawName then
						e.name.Visible = true
						e.name.Text = plr.DisplayName or plr.Name
						e.name.Position = Vector2.new(spTop.X, y - 16)
						e.name.Color = color
					else
						e.name.Visible = false
					end

					if drawDist then
						e.distance.Visible = true
						e.distance.Text = string.format("%dm", math.floor(dist))
						e.distance.Position = Vector2.new(spTop.X, y + h + 2)
						e.distance.Color = color
					else
						e.distance.Visible = false
					end

					if drawHealth then
						local pct = math.clamp(hum.Health / math.max(hum.MaxHealth, 1), 0, 1)
						e.healthBg.Visible = true
						e.healthBg.Filled = true
						e.healthBg.Color = Color3.fromRGB(20, 20, 20)
						e.healthBg.Size = Vector2.new(3, h)
						e.healthBg.Position = Vector2.new(x - 5, y)
						e.health.Visible = true
						e.health.Filled = true
						e.health.Color = Color3.fromRGB(
							math.floor(255 * (1 - pct)),
							math.floor(255 * pct),
							60
						)
						e.health.Size = Vector2.new(3, h * pct)
						e.health.Position = Vector2.new(x - 5, y + h * (1 - pct))
					else
						e.healthBg.Visible = false
						e.health.Visible = false
					end

					if drawTracer then
						e.tracer.Visible = true
						e.tracer.From = Vector2.new(cam.ViewportSize.X / 2, cam.ViewportSize.Y)
						e.tracer.To = Vector2.new(spBot.X, spBot.Y + h * 0.06)
						e.tracer.Color = color
						e.tracer.Thickness = 1
					else
						e.tracer.Visible = false
					end
				else
					hideEsp(e)
				end
			elseif e then
				hideEsp(e)
			end
		elseif e then
			hideEsp(e)
		end
	end

	if not on then
		for plr, e in pairs(espStore) do
			hideEsp(e)
		end
	end
end

---------------------------------------------------------------------------
-- 世界视觉
---------------------------------------------------------------------------
local worldBackup = nil
local defaultFov = nil

local function applyWorld()
	local fb = enabled("visual_fullbright")
	if fb then
		if not worldBackup then
			worldBackup = {
				Brightness = Lighting.Brightness,
				Ambient = Lighting.Ambient,
				OutdoorAmbient = Lighting.OutdoorAmbient,
				FogEnd = Lighting.FogEnd,
				FogStart = Lighting.FogStart,
				ClockTime = Lighting.ClockTime,
			}
		end
		Lighting.Brightness = 2
		Lighting.Ambient = Color3.fromRGB(180, 180, 180)
		Lighting.OutdoorAmbient = Color3.fromRGB(180, 180, 180)
		Lighting.FogEnd = 100000
		Lighting.FogStart = 0
	elseif worldBackup then
		Lighting.Brightness = worldBackup.Brightness
		Lighting.Ambient = worldBackup.Ambient
		Lighting.OutdoorAmbient = worldBackup.OutdoorAmbient
		Lighting.FogEnd = worldBackup.FogEnd
		Lighting.FogStart = worldBackup.FogStart
		Lighting.ClockTime = worldBackup.ClockTime
		worldBackup = nil
	end

	local cam = workspace.CurrentCamera
	if cam then
		if enabled("visual_fov_enabled") then
			if defaultFov == nil then
				defaultFov = cam.FieldOfView
			end
			local fov = fv("visual_fov", 70)
			if cam.FieldOfView ~= fov then
				cam.FieldOfView = fov
			end
		elseif defaultFov then
			if cam.FieldOfView ~= defaultFov then
				cam.FieldOfView = defaultFov
			end
			defaultFov = nil
		end
	end
end

---------------------------------------------------------------------------
-- 移动
---------------------------------------------------------------------------
local moveBackup = {
	speed = nil,
	jump = nil,
}

local function movementStep()
	local hum = getHum()

	if hum then
		if enabled("move_speed_enabled") then
			if moveBackup.speed == nil then
				moveBackup.speed = hum.WalkSpeed
			end
			hum.WalkSpeed = fv("move_speed", 32)
		elseif moveBackup.speed then
			hum.WalkSpeed = moveBackup.speed
			moveBackup.speed = nil
		end

		if enabled("move_jump_enabled") then
			if moveBackup.jump == nil then
				moveBackup.jump = hum.JumpPower
			end
			hum.JumpPower = fv("move_jump", 80)
			hum.UseJumpPower = true
		elseif moveBackup.jump then
			hum.JumpPower = moveBackup.jump
			moveBackup.jump = nil
		end
	end

	-- noclip
	if enabled("move_noclip") then
		local char = getChar()
		if char then
			for _, part in ipairs(char:GetDescendants()) do
				if part:IsA("BasePart") and part.CanCollide then
					part.CanCollide = false
				end
			end
		end
	end

	-- fly
	local flyOn = enabled("move_fly")
	if flyOn and not Cache.fly then
		local hrp = getHRP()
		local h = getHum()
		if hrp and h then
			h.PlatformStand = true
			local bv = Instance.new("BodyVelocity")
			bv.MaxForce = Vector3.new(1e5, 1e5, 1e5)
			bv.Velocity = Vector3.zero
			bv.Parent = hrp
			Cache.fly = { bv = bv, hrp = hrp, hum = h }
		end
	elseif flyOn and Cache.fly then
		local fly = Cache.fly
		local cam = workspace.CurrentCamera
		local dir = Vector3.zero
		if UserInputService:IsKeyDown(Enum.KeyCode.W) then
			dir = dir + cam.CFrame.LookVector
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.S) then
			dir = dir - cam.CFrame.LookVector
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.A) then
			dir = dir - cam.CFrame.RightVector
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.D) then
			dir = dir + cam.CFrame.RightVector
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.Space) then
			dir = dir + Vector3.new(0, 1, 0)
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) then
			dir = dir - Vector3.new(0, 1, 0)
		end
		local speed = fv("move_fly_speed", 60)
		if dir.Magnitude > 0 then
			fly.bv.Velocity = dir.Unit * speed
		else
			fly.bv.Velocity = Vector3.zero
		end
	elseif (not flyOn) and Cache.fly then
		pcall(function()
			Cache.fly.bv:Destroy()
		end)
		pcall(function()
			if Cache.fly.hum then
				Cache.fly.hum.PlatformStand = false
			end
		end)
		Cache.fly = nil
	end

	-- teleport to cursor (hold key)
	if enabled("move_click_tp") then
		local tpKey = Enum.KeyCode[tostring(fv("move_tp_key", "T"))] or Enum.KeyCode.T
		if UserInputService:IsKeyDown(tpKey) then
			local mouse = LP:GetMouse()
			local hrp = getHRP()
			if mouse and hrp and mouse.Target then
				local target = mouse.Hit.Position + Vector3.new(0, 3, 0)
				if (target - hrp.Position).Magnitude <= fv("move_tp_distance", 200) then
					hrp.CFrame = CFrame.new(target)
				end
			end
		end
	end
end

---------------------------------------------------------------------------
-- 杂项
---------------------------------------------------------------------------
local respawnTimer = 0
local function miscStep()
	if not enabled("misc_auto_respawn") then
		respawnTimer = 0
		return
	end
	local hum = getHum()
	if hum and hum.Health <= 0 then
		if respawnTimer == 0 then
			respawnTimer = os.clock() + fv("misc_respawn_delay", 1)
		elseif os.clock() >= respawnTimer then
			respawnTimer = 0
			pcall(function()
				LP:LoadCharacter()
			end)
		end
	else
		respawnTimer = 0
	end
end

---------------------------------------------------------------------------
-- 主循环
---------------------------------------------------------------------------
local heartbeat
local function startLoop()
	heartbeat = RunService.RenderStepped:Connect(function()
		pcall(aimStep)
		pcall(triggerStep)
		pcall(hitboxStep)
		pcall(espStep)
		pcall(applyWorld)
		pcall(movementStep)
		pcall(miscStep)
	end)
	addConn(heartbeat)
end

---------------------------------------------------------------------------
-- 输入
---------------------------------------------------------------------------
local function bindInput()
	addConn(UserInputService.InputBegan:Connect(function(input, processed)
		if processed then
			return
		end
		if input.KeyCode == Enum.KeyCode.E and fv("aim_activate", "Hold") == "Toggle" then
			Win.setFlag("aim_toggled", not fv("aim_toggled", false))
		end
	end))
end

---------------------------------------------------------------------------
-- 菜单
---------------------------------------------------------------------------
Win.title = "ZakaHub"
Win.SetLink("ZakaHub")

-- ===== 战斗 =====
do
	local tab = Win.AddTab("combat", "crosshair")
	local col = tab:AddColumn()

	local aim = col:AddSection("aimbot")
	aim:AddToggle({ text = "aimbot", flag = "aim_enabled", state = false, tip = "master switch" })
	aim:AddList({ text = "activate", flag = "aim_activate", values = { "Hold", "Toggle", "Always" }, value = "Hold" })
	aim:AddBox({ text = "key", flag = "aim_key", value = "Q", tip = "hold this key to aim" })
	aim:AddSlider({ text = "fov", flag = "aim_fov", min = 10, max = 600, value = 120, suffix = " px" })
	aim:AddSlider({ text = "smoothing", flag = "aim_smooth", min = 1, max = 30, value = 6 })
	aim:AddSlider({ text = "max distance", flag = "aim_distance", min = 50, max = 2000, value = 500 })
	aim:AddList({ text = "target part", flag = "aim_part", values = { "Head", "Body" }, value = "Head" })
	aim:AddToggle({ text = "team check", flag = "aim_team_check", state = true })
	aim:AddToggle({ text = "wall check", flag = "aim_wall_check", state = false })
	aim:AddToggle({ text = "auto fire", flag = "aim_auto_fire", state = false, tip = "clicks while aiming" })
	aim:AddToggle({ text = "draw fov", flag = "aim_show_fov", state = true })
	aim:AddColor({ text = "fov color", flag = "aim_fov_color", value = Color3.fromRGB(255, 255, 255) })

	local trig = col:AddSection("triggerbot")
	trig:AddToggle({ text = "enabled", flag = "trigger_enabled", state = false })
	trig:AddSlider({ text = "cone", flag = "trigger_range", min = 20, max = 500, value = 120, suffix = " px" })
	trig:AddSlider({ text = "max distance", flag = "trigger_distance", min = 50, max = 1500, value = 400 })
	trig:AddSlider({ text = "delay", flag = "trigger_delay", min = 1, max = 100, value = 5, suffix = " x10ms" })
	trig:AddToggle({ text = "team check", flag = "trigger_team_check", state = true })
	trig:AddToggle({ text = "wall check", flag = "trigger_wall_check", state = false })

	local hit = col:AddSection("hitbox")
	hit:AddToggle({ text = "expander", flag = "hitbox_enabled", state = false })
	hit:AddSlider({ text = "size", flag = "hitbox_size", min = 2, max = 20, value = 5 })
end

-- ===== 视觉 =====
do
	local tab = Win.AddTab("visuals", "swatches")
	local col = tab:AddColumn()

	local esp = col:AddSection("esp")
	esp:AddToggle({ text = "enabled", flag = "esp_enabled", state = false })
	esp:AddToggle({ text = "box", flag = "esp_box", state = true })
	esp:AddToggle({ text = "name", flag = "esp_name", state = true })
	esp:AddToggle({ text = "distance", flag = "esp_distance_text", state = true })
	esp:AddToggle({ text = "health bar", flag = "esp_health", state = true })
	esp:AddToggle({ text = "tracer", flag = "esp_tracer", state = false })
	esp:AddToggle({ text = "team colors", flag = "esp_team_color", state = true })
	esp:AddSlider({ text = "max distance", flag = "esp_distance", min = 50, max = 5000, value = 1000 })
	esp:AddColor({ text = "enemy", flag = "esp_enemy_color", value = Color3.fromRGB(255, 60, 60) })
	esp:AddColor({ text = "ally", flag = "esp_ally_color", value = Color3.fromRGB(80, 200, 255) })

	local world = col:AddSection("world")
	world:AddToggle({ text = "fullbright", flag = "visual_fullbright", state = false })
	world:AddToggle({ text = "custom fov", flag = "visual_fov_enabled", state = false })
	world:AddSlider({ text = "fov", flag = "visual_fov", min = 30, max = 120, value = 70 })
end

-- ===== 移动 =====
do
	local tab = Win.AddTab("movement", "wind")
	local col = tab:AddColumn()

	local mv = col:AddSection("movement")
	mv:AddToggle({ text = "speed", flag = "move_speed_enabled", state = false })
	mv:AddSlider({ text = "walkspeed", flag = "move_speed", min = 16, max = 200, value = 40 })
	mv:AddToggle({ text = "jump power", flag = "move_jump_enabled", state = false })
	mv:AddSlider({ text = "jump", flag = "move_jump", min = 50, max = 300, value = 90 })
	mv:AddToggle({ text = "fly", flag = "move_fly", state = false, tip = "WASD + space / ctrl" })
	mv:AddSlider({ text = "fly speed", flag = "move_fly_speed", min = 10, max = 300, value = 60 })
	mv:AddToggle({ text = "noclip", flag = "move_noclip", state = false })
	mv:AddToggle({ text = "cursor teleport", flag = "move_click_tp", state = false, tip = "hold the key to move to your cursor" })
	mv:AddBox({ text = "teleport key", flag = "move_tp_key", value = "T" })
	mv:AddSlider({ text = "tp range", flag = "move_tp_distance", min = 10, max = 1000, value = 200 })
end

-- ===== 玩家 =====
do
	local tab = Win.AddTab("players", "users")
	local col = tab:AddColumn()

	local pl = col:AddSection("players")
	local list = pl:AddList({ text = "target", flag = "misc_target_player", values = {}, value = "" })

	local function refreshPlayers()
		local names = {}
		for _, p in ipairs(Players:GetPlayers()) do
			if p ~= LP then
				table.insert(names, p.Name)
			end
		end
		table.sort(names)
		list.values = names
		pcall(function()
			list:repaint()
		end)
	end
	refreshPlayers()
	addConn(Players.PlayerAdded:Connect(refreshPlayers))
	addConn(Players.PlayerRemoving:Connect(function()
		task.wait(0.2)
		refreshPlayers()
	end))

	pl:AddButton({
		text = "teleport to player",
		callback = function()
			local name = fv("misc_target_player", "")
			local target = Players:FindFirstChild(name)
			local hrp = getHRP()
			if target and target.Character and hrp then
				local thrp = target.Character:FindFirstChild("HumanoidRootPart")
				if thrp then
					hrp.CFrame = thrp.CFrame * CFrame.new(0, 0, 3)
				end
			end
		end,
	})
end

-- ===== 杂项 =====
do
	local tab = Win.AddTab("misc", "flask")
	local col = tab:AddColumn()

	local mi = col:AddSection("misc")
	mi:AddToggle({ text = "auto respawn", flag = "misc_auto_respawn", state = false })
	mi:AddSlider({ text = "delay", flag = "misc_respawn_delay", min = 1, max = 10, value = 1 })

	mi:AddButton({
		text = "rejoin server",
		callback = function()
			pcall(function()
				TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, LP)
			end)
		end,
	})
	mi:AddButton({
		text = "copy job id",
		callback = function()
			pcall(function()
				setclipboard(game.JobId)
				notify("JobId 已复制")
			end)
		end,
	})
	mi:AddButton({
		text = "reset character",
		callback = function()
			local hum = getHum()
			if hum then
				hum.Health = 0
			end
		end,
	})
end

-- ===== 设置 =====
do
	local tab = Win.AddTab("settings", "gear")
	local col = tab:AddColumn()

	local st = col:AddSection("interface")
	st:AddBox({ text = "menu key", flag = "ui_key", value = "Insert" })
	st:AddButton({
		text = "apply menu key",
		callback = function()
			local code = Enum.KeyCode[string.upper(tostring(fv("ui_key", "Insert")))]
			if code then
				Win.SetToggleKey(code)
				notify("菜单按键已改为 " .. tostring(code))
			end
		end,
	})
	st:AddColor({
		text = "accent",
		flag = "ui_accent",
		value = Color3.fromRGB(255, 125, 247),
		callback = function(c)
			if typeof(c) == "Color3" then
				Win.Theme.set(c)
			end
		end,
	})
	st:AddToggle({
		text = "watermark",
		flag = "ui_watermark",
		state = true,
		callback = function(v)
			Win.SetWatermark(v == true)
		end,
	})
	st:AddToggle({
		text = "keybind list",
		flag = "ui_keybinds",
		state = true,
		callback = function(v)
			Win.SetKeybinds(v == true)
		end,
	})

	local cfg = col:AddSection("config")
	cfg:AddButton({
		text = "save config",
		callback = function()
			pcall(function()
				if not isfolder(CONFIG.SAVE_FOLDER) then
					makefolder(CONFIG.SAVE_FOLDER)
				end
				local data = {}
				for k, v in pairs(Win.flags) do
					if type(v) == "Color3" then
						data[k] = { __color = true, r = v.R, g = v.G, b = v.B }
					elseif type(v) == "string" or type(v) == "number" or type(v) == "boolean" then
						data[k] = v
					end
				end
				writefile(CONFIG.SAVE_FILE, HttpService:JSONEncode(data))
				notify("配置已保存")
			end)
		end,
	})
	cfg:AddButton({
		text = "load config",
		callback = function()
			pcall(function()
				if not isfile(CONFIG.SAVE_FILE) then
					notify("没有找到配置文件")
					return
				end
				local data = HttpService:JSONDecode(readfile(CONFIG.SAVE_FILE))
				for k, v in pairs(data) do
					if type(v) == "table" and v.__color then
						v = Color3.new(v.r, v.g, v.b)
					end
					Win.setFlag(k, v)
					local opt = Win.options[k]
					if opt and type(opt.Set) == "function" then
						pcall(opt.Set, opt, v, true)
					end
				end
				notify("配置已载入")
			end)
		end,
	})

	local un = col:AddSection("danger")
	un:AddButton({
		text = "unload script",
		callback = function()
			clearConns()
			clearDrawings()
			if Cache.fly then
				pcall(function()
					Cache.fly.bv:Destroy()
				end)
				Cache.fly = nil
			end
			if worldBackup then
				Lighting.Brightness = worldBackup.Brightness
				Lighting.Ambient = worldBackup.Ambient
				Lighting.OutdoorAmbient = worldBackup.OutdoorAmbient
				Lighting.FogEnd = worldBackup.FogEnd
				Lighting.FogStart = worldBackup.FogStart
				Lighting.ClockTime = worldBackup.ClockTime
			end
			if defaultFov and workspace.CurrentCamera then
				workspace.CurrentCamera.FieldOfView = defaultFov
			end
			for _, p in pairs(espStore) do
				for _, obj in pairs(p) do
					pcall(function()
						obj:Remove()
					end)
				end
			end
			espStore = {}
			pcall(function()
				Win.Unload()
			end)
			notify("已卸载")
		end,
	})
end

---------------------------------------------------------------------------
-- 颜色 / 主题
---------------------------------------------------------------------------
local function applyAccent()
	local c = fv("ui_accent", nil)
	if typeof(c) == "Color3" then
		Win.Theme.set(c)
	end
end

---------------------------------------------------------------------------
-- 绘制初始化
---------------------------------------------------------------------------
if Drawing then
	pcall(function()
		Aimbot.fovCircle = addDrawing(Drawing.new("Circle"))
		Aimbot.fovCircle.Visible = false
		Aimbot.fovCircle.NumSides = 60
		Aimbot.fovCircle.Thickness = 1
	end)
else
	notify("执行器不支持 Drawing, ESP 不可用")
end

---------------------------------------------------------------------------
-- 启停
---------------------------------------------------------------------------
startLoop()
bindInput()

addConn(Players.PlayerRemoving:Connect(function(plr)
	clearEspFor(plr)
end))

addConn(UserInputService.InputBegan:Connect(function(input, processed)
	if processed then
		return
	end
	if input.KeyCode == Enum.KeyCode.RightShift then
		applyAccent()
	end
end))

applyAccent()

Win.Init()

pcall(function()
	Win.SetWatermark(fv("ui_watermark", true))
	Win.SetKeybinds(fv("ui_keybinds", true))
	Win.SetWatermarkContent({ "ZakaHub", "v1.0" })
end)

applyAccent()

notify("加载完成, 按 " .. tostring(fv("ui_key", "Insert")) .. " 打开菜单")
