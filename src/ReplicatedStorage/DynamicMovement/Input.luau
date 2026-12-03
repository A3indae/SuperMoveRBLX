--[[
	DynamicMovement / Input (v2)
	핵심 조작은 이동키 + 점프(기본 조작 모듈에서 읽음). 여기서는 보조 키만 처리합니다:
	수동 슬라이드(선택) / 기동 모듈 / 모듈 전환(테스트) / 커서 해제 / 디버그 토글.
]]

local UserInputService = game:GetService("UserInputService")

local Root = script.Parent
local Config = require(Root.Config)
local Util = require(Root.Util)

local Input = {}
Input.__index = Input

local ACTIONS = { "Slide", "Ability", "CycleModule", "FreeCursor", "ToggleDebugDraw", "ToggleSpeedPanel" }

local function isTyping(): boolean
	return UserInputService:GetFocusedTextBox() ~= nil
end

local function actionFor(key: Enum.KeyCode): string?
	for _, name in ipairs(ACTIONS) do
		local list = Config.Keybinds[name]
		if list and Util.keyIn(list, key) then
			return name
		end
	end
	return nil
end

function Input.new()
	local self = setmetatable({}, Input)
	self.slideHeld = false
	self.abilityHeld = false
	self.freeCursor = false
	self.virtualSlide = false
	self.slidePressedAt = -math.huge
	self.lastInputType = UserInputService:GetLastInputType()

	self.SlidePressed = Util.Signal.new()
	self.AbilityPressed = Util.Signal.new()
	self.AbilityReleased = Util.Signal.new()
	self.CycleModule = Util.Signal.new()
	self.ToggleDebugDraw = Util.Signal.new()
	self.ToggleSpeedPanel = Util.Signal.new()

	self._conns = {}
	table.insert(self._conns, UserInputService.InputBegan:Connect(function(input)
		if isTyping() then
			return
		end
		local action = actionFor(input.KeyCode)
		if action then
			self:_press(action)
		end
	end))
	table.insert(self._conns, UserInputService.InputEnded:Connect(function(input)
		local action = actionFor(input.KeyCode)
		if action then
			self:_release(action)
		end
	end))
	table.insert(self._conns, UserInputService.LastInputTypeChanged:Connect(function(t)
		self.lastInputType = t
	end))
	table.insert(self._conns, UserInputService.WindowFocusReleased:Connect(function()
		self.slideHeld = false
		self.freeCursor = false
		if self.abilityHeld then
			self.abilityHeld = false
			self.AbilityReleased:Fire()
		end
	end))
	return self
end

function Input:_press(action: string)
	if action == "Slide" then
		self.slideHeld = true
		self.slidePressedAt = os.clock()
		self.SlidePressed:Fire()
	elseif action == "Ability" then
		self.abilityHeld = true
		self.AbilityPressed:Fire()
	elseif action == "CycleModule" then
		self.CycleModule:Fire()
	elseif action == "FreeCursor" then
		self.freeCursor = true
	elseif action == "ToggleDebugDraw" then
		self.ToggleDebugDraw:Fire()
	elseif action == "ToggleSpeedPanel" then
		self.ToggleSpeedPanel:Fire()
	end
end

function Input:_release(action: string)
	if action == "Slide" then
		self.slideHeld = false
	elseif action == "Ability" then
		self.abilityHeld = false
		self.AbilityReleased:Fire()
	elseif action == "FreeCursor" then
		self.freeCursor = false
	end
end

-- 터치 버튼 등 가상 입력
function Input:SetVirtual(action: string, down: boolean)
	if action == "Slide" or action == "Crouch" then
		self.virtualSlide = down
		if down then
			self.slidePressedAt = os.clock()
			self.SlidePressed:Fire()
		end
	elseif action == "Ability" then
		self.abilityHeld = down
		if down then
			self.AbilityPressed:Fire()
		else
			self.AbilityReleased:Fire()
		end
	elseif action == "CycleModule" and down then
		self.CycleModule:Fire()
	end
end

function Input:IsSlideHeld(): boolean
	return self.slideHeld or self.virtualSlide
end

function Input:Destroy()
	for _, c in ipairs(self._conns) do
		c:Disconnect()
	end
	table.clear(self._conns)
end

return Input
