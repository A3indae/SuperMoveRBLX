--[[
	DynamicMovement / DebugPanel
	속도 디버그 패널 (기본 F3): 현재/최고 속도, 모멘텀 바, 상태, 연계 수,
	동작별 진입 → 종료 속도 기록(동작 전후 속도 변화 확인용).
]]

local Players = game:GetService("Players")

local DebugPanel = {}
DebugPanel.__index = DebugPanel

local FONT = Enum.Font.Code
local FONT_BOLD = Enum.Font.GothamBold
local ROWS = 8

local function label(props)
	local t = Instance.new("TextLabel")
	t.BackgroundTransparency = 1
	t.Font = props.Font or FONT
	t.TextSize = props.TextSize or 14
	t.TextColor3 = props.Color or Color3.new(1, 1, 1)
	t.TextXAlignment = props.AlignX or Enum.TextXAlignment.Left
	t.TextStrokeTransparency = 0.6
	t.Size = props.Size
	t.Position = props.Position
	t.Text = props.Text or ""
	t.Parent = props.Parent
	return t
end

function DebugPanel.new()
	local self = setmetatable({}, DebugPanel)
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
	local old = playerGui:FindFirstChild("DM_SpeedPanel")
	if old then
		old:Destroy()
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "DM_SpeedPanel"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 6
	gui.Parent = playerGui
	self.gui = gui

	local frame = Instance.new("Frame")
	frame.Name = "Panel"
	frame.Position = UDim2.fromOffset(14, 70)
	frame.Size = UDim2.fromOffset(290, 118 + ROWS * 17)
	frame.BackgroundColor3 = Color3.fromRGB(8, 10, 16)
	frame.BackgroundTransparency = 0.35
	frame.Parent = gui
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = frame

	self.speed = label({ Parent = frame, Font = FONT_BOLD, TextSize = 30, Position = UDim2.fromOffset(10, 6), Size = UDim2.fromOffset(120, 32), Text = "0.0" })
	label({ Parent = frame, TextSize = 12, Position = UDim2.fromOffset(118, 18), Size = UDim2.fromOffset(60, 14), Text = "studs/s", Color = Color3.fromRGB(160, 170, 190) })
	self.peak = label({ Parent = frame, TextSize = 13, Position = UDim2.fromOffset(170, 8), Size = UDim2.fromOffset(115, 14), AlignX = Enum.TextXAlignment.Right, Text = "peak 0" })
	self.speed3 = label({ Parent = frame, TextSize = 13, Position = UDim2.fromOffset(170, 24), Size = UDim2.fromOffset(115, 14), AlignX = Enum.TextXAlignment.Right, Text = "3D 0", Color = Color3.fromRGB(160, 170, 190) })

	local bar = Instance.new("Frame")
	bar.Position = UDim2.fromOffset(10, 44)
	bar.Size = UDim2.new(1, -20, 0, 8)
	bar.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	bar.BackgroundTransparency = 0.85
	bar.BorderSizePixel = 0
	bar.Parent = frame
	self.barFill = Instance.new("Frame")
	self.barFill.Size = UDim2.fromScale(0, 1)
	self.barFill.BorderSizePixel = 0
	self.barFill.BackgroundColor3 = Color3.fromRGB(90, 210, 255)
	self.barFill.Parent = bar
	self.runMarker = Instance.new("Frame")
	self.runMarker.Size = UDim2.new(0, 2, 1, 6)
	self.runMarker.AnchorPoint = Vector2.new(0.5, 0.5)
	self.runMarker.Position = UDim2.fromScale(0.4, 0.5)
	self.runMarker.BorderSizePixel = 0
	self.runMarker.BackgroundColor3 = Color3.fromRGB(255, 220, 60)
	self.runMarker.Parent = bar

	self.state = label({ Parent = frame, TextSize = 14, Position = UDim2.fromOffset(10, 58), Size = UDim2.new(1, -20, 0, 16), Text = "" })
	self.chain = label({ Parent = frame, TextSize = 14, Position = UDim2.fromOffset(10, 58), Size = UDim2.new(1, -20, 0, 16), AlignX = Enum.TextXAlignment.Right, Text = "", Color = Color3.fromRGB(255, 220, 60) })
	label({ Parent = frame, TextSize = 12, Position = UDim2.fromOffset(10, 78), Size = UDim2.new(1, -20, 0, 14), Text = "동작        진입 → 종료   (변화)", Color = Color3.fromRGB(150, 155, 170) })
	self.rows = {}
	for i = 1, ROWS do
		self.rows[i] = label({ Parent = frame, TextSize = 14, Position = UDim2.fromOffset(10, 92 + (i - 1) * 17), Size = UDim2.new(1, -20, 0, 16), Text = "" })
	end
	self.footer = label({ Parent = frame, TextSize = 11, Position = UDim2.new(0, 10, 1, -18), Size = UDim2.new(1, -20, 0, 14), Text = "", Color = Color3.fromRGB(130, 135, 150) })

	self.history = {}
	self.samples = {}
	return self
end

function DebugPanel:SetVisible(visible: boolean)
	self.gui.Enabled = visible
end

function DebugPanel:IsVisible(): boolean
	return self.gui.Enabled
end

function DebugPanel:LogAction(name: string, before: number, after: number)
	table.insert(self.history, 1, { name = name, before = before, after = after })
	if #self.history > ROWS then
		table.remove(self.history)
	end
	for i = 1, ROWS do
		local e = self.history[i]
		local row = self.rows[i]
		if e then
			local delta = e.after - e.before
			row.Text = string.format("%-10s %6.1f → %6.1f  (%+.1f)", e.name, e.before, e.after, delta)
			row.TextColor3 = delta >= -0.5 and Color3.fromRGB(130, 255, 160) or Color3.fromRGB(255, 120, 120)
			row.TextTransparency = (i - 1) * 0.08
		else
			row.Text = ""
		end
	end
end

function DebugPanel:Update(_dt: number, info)
	if not self.gui.Enabled then
		return
	end
	local now = os.clock()
	table.insert(self.samples, { t = now, s = info.speed })
	while self.samples[1] and now - self.samples[1].t > 3 do
		table.remove(self.samples, 1)
	end
	local peak = 0
	for _, s in ipairs(self.samples) do
		peak = math.max(peak, s.s)
	end
	self.speed.Text = string.format("%.1f", info.speed)
	self.peak.Text = string.format("peak(3s) %.0f", peak)
	self.speed3.Text = string.format("3D %.0f", info.speed3)
	local maxSpeed = math.max(info.maxSpeed, 1)
	self.barFill.Size = UDim2.fromScale(math.clamp(info.speed / maxSpeed, 0, 1), 1)
	self.barFill.BackgroundColor3 = info.speed > info.runSpeed + 1 and Color3.fromRGB(255, 170, 60) or Color3.fromRGB(90, 210, 255)
	self.runMarker.Position = UDim2.fromScale(math.clamp(info.runSpeed / maxSpeed, 0, 1), 0.5)
	self.state.Text = "STATE " .. tostring(info.state)
	self.chain.Text = (info.chain and info.chain > 1) and ("CHAIN x" .. info.chain) or ""
	self.footer.Text = string.format("F2 판정 표시: %s   F3 패널 끄기", info.drawEnabled and "ON" or "OFF")
end

function DebugPanel:Destroy()
	self.gui:Destroy()
end

return DebugPanel
