--[[
	DynamicMovement / HUD
	조준선(갈고리 조준 상태), 기동 모듈 카드(쿨타임), 속도계, 토스트 메시지, 터치 버튼.
]]

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Root = script.Parent
local Config = require(Root.Config)
local Util = require(Root.Util)

local HUD = {}
HUD.__index = HUD

local FONT = Enum.Font.GothamBold
local FONT_REG = Enum.Font.GothamMedium
local ACCENT = Color3.fromRGB(90, 210, 255)
local READY = Color3.fromRGB(120, 255, 170)
local DIM = Color3.fromRGB(150, 150, 160)

local function make(className: string, props, children)
	local inst = Instance.new(className)
	for k, v in pairs(props) do
		inst[k] = v
	end
	for _, c in ipairs(children or {}) do
		c.Parent = inst
	end
	return inst
end

local function corner(r: number)
	return make("UICorner", { CornerRadius = UDim.new(0, r) })
end

local function keyName(list): string
	local k = list and list[1]
	if not k then
		return "?"
	end
	local s = UserInputService:GetStringForKeyCode(k)
	if s == nil or s == "" then
		s = k.Name
	end
	return s
end

function HUD.new(input)
	local self = setmetatable({}, HUD)
	self.input = input
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
	local old = playerGui:FindFirstChild("DM_HUD")
	if old then
		old:Destroy()
	end

	local gui = make("ScreenGui", {
		Name = "DM_HUD",
		IgnoreGuiInset = true,
		ResetOnSpawn = false,
		DisplayOrder = 5,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Enabled = Config.HUD.Enabled,
	})
	self.gui = gui

	-- 조준선 -------------------------------------------------------------------
	local cross = make("Frame", {
		Name = "Crosshair",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(34, 34),
		BackgroundTransparency = 1,
		Visible = Config.HUD.Crosshair,
		Parent = gui,
	})
	make("Frame", {
		Name = "Dot",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(4, 4),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0,
		Parent = cross,
	}, { corner(2), make("UIStroke", { Thickness = 1, Transparency = 0.4 }) })
	local ring = make("Frame", {
		Name = "GrappleRing",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(26, 26),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = cross,
	}, { corner(13) })
	local ringStroke = make("UIStroke", { Thickness = 2, Color = ACCENT, Transparency = 0.1, Parent = ring })
	self.ring, self.ringStroke = ring, ringStroke

	-- 토스트
	self.toast = make("TextLabel", {
		Name = "Toast",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 0.5, -34),
		Size = UDim2.fromOffset(300, 22),
		BackgroundTransparency = 1,
		Font = FONT,
		TextSize = 16,
		TextColor3 = Color3.new(1, 1, 1),
		TextStrokeTransparency = 0.5,
		TextTransparency = 1,
		Text = "",
		Parent = gui,
	})

	-- 모듈 카드 -----------------------------------------------------------------
	local card = make("Frame", {
		Name = "ModuleCard",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -26),
		Size = UDim2.fromOffset(250, 60),
		BackgroundColor3 = Color3.fromRGB(12, 14, 20),
		BackgroundTransparency = 0.3,
		Parent = gui,
	}, { corner(10), make("UIStroke", { Thickness = 1, Color = Color3.fromRGB(255, 255, 255), Transparency = 0.85 }) })
	self.card = card
	local keyBadge = make("TextLabel", {
		Name = "Key",
		Position = UDim2.fromOffset(10, 10),
		Size = UDim2.fromOffset(40, 40),
		BackgroundColor3 = Color3.fromRGB(255, 255, 255),
		BackgroundTransparency = 0.88,
		Font = FONT,
		TextSize = 18,
		TextColor3 = Color3.new(1, 1, 1),
		Text = keyName(Config.Keybinds.Ability),
		Parent = card,
	}, { corner(8) })
	self.keyBadge = keyBadge
	self.nameLabel = make("TextLabel", {
		Name = "ModuleName",
		Position = UDim2.fromOffset(60, 9),
		Size = UDim2.new(1, -70, 0, 20),
		BackgroundTransparency = 1,
		Font = FONT,
		TextSize = 17,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = Color3.new(1, 1, 1),
		Text = "-",
		Parent = card,
	})
	self.statusLabel = make("TextLabel", {
		Name = "Status",
		Position = UDim2.fromOffset(60, 29),
		Size = UDim2.new(1, -70, 0, 14),
		BackgroundTransparency = 1,
		Font = FONT_REG,
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = READY,
		Text = "준비",
		Parent = card,
	})
	local barBg = make("Frame", {
		Name = "Bar",
		Position = UDim2.new(0, 60, 1, -12),
		Size = UDim2.new(1, -72, 0, 4),
		BackgroundColor3 = Color3.fromRGB(255, 255, 255),
		BackgroundTransparency = 0.85,
		BorderSizePixel = 0,
		Parent = card,
	}, { corner(2) })
	self.barFill = make("Frame", {
		Name = "Fill",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = READY,
		BorderSizePixel = 0,
		Parent = barBg,
	}, { corner(2) })

	-- 모듈 목록 (현재 장착 표시)
	local list = make("Frame", {
		Name = "ModuleList",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -92),
		Size = UDim2.fromOffset(250, 22),
		BackgroundTransparency = 1,
		Parent = gui,
	}, {
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	self.list = list
	self.pills = {}

	-- 속도계 ------------------------------------------------------------------
	local speedo = make("Frame", {
		Name = "Speedometer",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -24, 1, -26),
		Size = UDim2.fromOffset(130, 60),
		BackgroundTransparency = 1,
		Visible = Config.HUD.Speedometer,
		Parent = gui,
	})
	self.speedLabel = make("TextLabel", {
		Name = "Speed",
		Size = UDim2.new(1, 0, 0, 36),
		BackgroundTransparency = 1,
		Font = FONT,
		TextSize = 34,
		TextXAlignment = Enum.TextXAlignment.Right,
		TextColor3 = Color3.new(1, 1, 1),
		TextStrokeTransparency = 0.6,
		Text = "0",
		Parent = speedo,
	})
	self.stateLabel = make("TextLabel", {
		Name = "State",
		Position = UDim2.fromOffset(0, 38),
		Size = UDim2.new(1, 0, 0, 16),
		BackgroundTransparency = 1,
		Font = FONT_REG,
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Right,
		TextColor3 = DIM,
		TextStrokeTransparency = 0.7,
		Text = "studs/s",
		Parent = speedo,
	})

	-- 디버그
	self.debugLabel = make("TextLabel", {
		Name = "Debug",
		Position = UDim2.fromOffset(12, 60),
		Size = UDim2.fromOffset(380, 200),
		BackgroundTransparency = 1,
		Font = Enum.Font.Code,
		TextSize = 14,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		TextColor3 = Color3.new(1, 1, 1),
		TextStrokeTransparency = 0.4,
		Visible = false,
		Text = "",
		Parent = gui,
	})

	gui.Parent = playerGui
	self:_buildTouchButtons()
	return self
end

function HUD:SetModules(order, displayNames)
	for _, p in ipairs(self.pills) do
		p.frame:Destroy()
	end
	self.pills = {}
	for i, name in ipairs(order) do
		local pill = make("TextLabel", {
			Name = name,
			LayoutOrder = i,
			Size = UDim2.fromOffset(0, 20),
			AutomaticSize = Enum.AutomaticSize.X,
			BackgroundColor3 = Color3.fromRGB(12, 14, 20),
			BackgroundTransparency = 0.45,
			Font = FONT_REG,
			TextSize = 12,
			TextColor3 = DIM,
			Text = displayNames[name] or name,
			Parent = self.list,
		}, { corner(10), make("UIPadding", { PaddingLeft = UDim.new(0, 9), PaddingRight = UDim.new(0, 9) }) })
		table.insert(self.pills, { name = name, frame = pill })
	end
	if Config.AllowTestModuleCycle then
		local hint = make("TextLabel", {
			Name = "Hint",
			LayoutOrder = 999,
			Size = UDim2.fromOffset(0, 20),
			AutomaticSize = Enum.AutomaticSize.X,
			BackgroundTransparency = 1,
			Font = FONT_REG,
			TextSize = 12,
			TextColor3 = DIM,
			Text = "[" .. keyName(Config.Keybinds.CycleModule) .. "] 전환",
			Parent = self.list,
		})
		table.insert(self.pills, { name = "_hint", frame = hint })
	end
end

function HUD:Toast(text: string, color: Color3?)
	local t = self.toast
	t.Text = text
	t.TextColor3 = color or Color3.new(1, 1, 1)
	t.TextTransparency = 0
	t.TextStrokeTransparency = 0.5
	if self.toastTween then
		self.toastTween:Cancel()
	end
	self.toastTween = TweenService:Create(t, TweenInfo.new(0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.In, 0, false, 0.7), {
		TextTransparency = 1,
		TextStrokeTransparency = 1,
	})
	self.toastTween:Play()
end

function HUD:_buildTouchButtons()
	if not UserInputService.TouchEnabled then
		return
	end
	local holder = make("Frame", {
		Name = "TouchButtons",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -20, 1, -170),
		Size = UDim2.fromOffset(150, 150),
		BackgroundTransparency = 1,
		Parent = self.gui,
	})
	local function button(name: string, text: string, pos: UDim2, action: string)
		local b = make("TextButton", {
			Name = name,
			Position = pos,
			Size = UDim2.fromOffset(64, 64),
			BackgroundColor3 = Color3.fromRGB(12, 14, 20),
			BackgroundTransparency = 0.35,
			Font = FONT,
			TextSize = 13,
			TextColor3 = Color3.new(1, 1, 1),
			Text = text,
			AutoButtonColor = true,
			Parent = holder,
		}, { corner(32) })
		b.InputBegan:Connect(function(io)
			if io.UserInputType == Enum.UserInputType.Touch or io.UserInputType == Enum.UserInputType.MouseButton1 then
				self.input:SetVirtual(action, true)
			end
		end)
		b.InputEnded:Connect(function(io)
			if io.UserInputType == Enum.UserInputType.Touch or io.UserInputType == Enum.UserInputType.MouseButton1 then
				self.input:SetVirtual(action, false)
			end
		end)
		return b
	end
	button("Ability", "기동", UDim2.fromOffset(0, 0), "Ability")
	button("Slide", "슬라이드", UDim2.fromOffset(80, 30), "Slide")
	if Config.AllowTestModuleCycle then
		button("Cycle", "전환", UDim2.fromOffset(86, 100), "CycleModule")
	end
end

local STATE_TEXT = {
	Ground = "달리기",
	Air = "공중",
	Slide = "슬라이드",
	Traverse = "파쿠르",
	WallRun = "월런",
	Ability = "기동",
}

function HUD:Update(dt: number, info)
	if not self.gui.Enabled then
		return
	end
	-- 속도계
	self.speedLabel.Text = tostring(math.floor(info.speed + 0.5))
	local heat = Util.smoothstep((info.speed - 52) / 60)
	self.speedLabel.TextColor3 = Color3.new(1, 1, 1):Lerp(ACCENT, heat)
	local st = STATE_TEXT[info.state] or info.state
	if info.state == "Ground" and info.crouching then
		st = "웅크리기"
	elseif info.state == "Traverse" then
		st = (info.traverseKind == "vault") and "볼트" or "맨틀"
	end
	self.stateLabel.Text = st .. "  ·  studs/s"

	-- 모듈 카드
	local m = info.module
	if m then
		self.card.Visible = true
		self.nameLabel.Text = m.displayName
		local usingGamepad = self.input.lastInputType == Enum.UserInputType.Gamepad1
		local list = Config.Keybinds.Ability
		self.keyBadge.Text = usingGamepad and (list[2] and list[2].Name:gsub("Button", "") or "?") or keyName(list)
		if m.active then
			self.statusLabel.Text = "사용 중"
			self.statusLabel.TextColor3 = ACCENT
			self.barFill.Size = UDim2.fromScale(1, 1)
			self.barFill.BackgroundColor3 = ACCENT
		elseif m.cooldownRemaining > 0 then
			self.statusLabel.Text = string.format("%.1fs", m.cooldownRemaining)
			self.statusLabel.TextColor3 = DIM
			local p = 1 - m.cooldownRemaining / math.max(m.cooldownTotal, 0.01)
			self.barFill.Size = UDim2.fromScale(math.clamp(p, 0, 1), 1)
			self.barFill.BackgroundColor3 = DIM
		else
			self.statusLabel.Text = m.hint or "준비"
			self.statusLabel.TextColor3 = READY
			self.barFill.Size = UDim2.fromScale(1, 1)
			self.barFill.BackgroundColor3 = READY
		end
		for _, p in ipairs(self.pills) do
			if p.name ~= "_hint" then
				local on = p.name == m.name
				p.frame.TextColor3 = on and Color3.new(1, 1, 1) or DIM
				p.frame.BackgroundTransparency = on and 0.15 or 0.5
			end
		end
	else
		self.card.Visible = false
	end

	-- 갈고리 조준 링
	if info.grappleAim == nil then
		self.ring.Visible = false
	else
		self.ring.Visible = true
		self.ringStroke.Color = info.grappleAim and ACCENT or Color3.fromRGB(255, 120, 120)
		self.ringStroke.Transparency = info.grappleAim and 0.05 or 0.55
	end

	if false and info.debug then
		self.debugLabel.Text = info.debug
	end
end

function HUD:Destroy()
	self.gui:Destroy()
end

return HUD
