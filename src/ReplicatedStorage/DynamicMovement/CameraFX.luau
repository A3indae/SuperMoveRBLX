--[[
	DynamicMovement / CameraFX
	속도 기반 FOV, 카메라 기울기(롤), 착지 충격, 흔들림, 속도선, 숄더 시점(마우스 중앙 고정).
	기본 카메라 모듈이 카메라를 갱신한 직후(RenderPriority.Camera + 1)에 호출됩니다.
]]

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

local Root = script.Parent
local Config = require(Root.Config)
local Util = require(Root.Util)

local CameraFX = {}
CameraFX.__index = CameraFX

local LINE_COUNT = 26

function CameraFX.new()
	local self = setmetatable({}, CameraFX)
	local C = Config.Camera
	self.baseFOV = C.BaseFOV
	self.fov = C.BaseFOV
	self.punch = 0
	self.roll = 0
	self.dip = 0
	self.dipVel = 0
	self.shake = 0
	self.humanoid = nil
	self.lockedByUs = false
	self.linesT = 0
	if C.SpeedLines then
		self:_buildSpeedLines()
	end
	return self
end

function CameraFX:_buildSpeedLines()
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
	local old = playerGui:FindFirstChild("DM_SpeedLines")
	if old then
		old:Destroy()
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "DM_SpeedLines"
	gui.IgnoreGuiInset = true
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 1
	gui.Parent = playerGui
	self.linesGui = gui
	self.lines = {}
	local rng = Random.new(7)
	for i = 1, LINE_COUNT do
		local f = Instance.new("Frame")
		f.Name = "Line"
		f.AnchorPoint = Vector2.new(0.5, 0.5)
		f.BorderSizePixel = 0
		f.BackgroundColor3 = Color3.new(1, 1, 1)
		f.BackgroundTransparency = 1
		f.Size = UDim2.fromOffset(2, rng:NextInteger(60, 150))
		f.Parent = gui
		table.insert(self.lines, {
			frame = f,
			angle = (i / LINE_COUNT) * math.pi * 2 + rng:NextNumber(-0.1, 0.1),
			phase = rng:NextNumber(),
			speed = rng:NextNumber(1.6, 2.6),
			bright = rng:NextNumber(0.55, 1),
		})
	end
end

function CameraFX:SetHumanoid(humanoid: Humanoid?)
	self.humanoid = humanoid
	self.dip, self.dipVel, self.shake, self.punch = 0, 0, 0, 0
end

function CameraFX:SetBaseFOV(fov: number)
	self.baseFOV = fov
end

function CameraFX:Punch(amount: number)
	self.punch = math.clamp(self.punch + amount, -20, 25)
end

function CameraFX:Shake(amount: number)
	self.shake = math.max(self.shake, amount)
end

-- 부스트 순간의 짧은 카메라 임팩트 (FOV 펀치 + 흔들림 + 롤 킥)
function CameraFX:Impact(strength: number)
	local C = Config.Camera
	strength = strength or 1
	self:Punch(C.ImpactFOV * strength)
	self:Shake(C.ImpactShake * strength)
	self.rollKick = (self.rollKick or 0) + (math.random() < 0.5 and -1 or 1) * 2.2 * strength
end

-- 착지 충격 (impact = 지면으로 파고든 속도)
function CameraFX:Land(impact: number)
	if impact < 35 then
		return
	end
	local k = math.clamp((impact - 35) / 110, 0, 1)
	self.dipVel -= 6 + 22 * k
	if k > 0.4 then
		self:Shake(0.12 * k)
	end
end

local function isFirstPerson(cam: Camera): boolean
	return (cam.Focus.Position - cam.CFrame.Position).Magnitude < 1.5
end

function CameraFX:Update(dt: number, info)
	local cam = workspace.CurrentCamera
	if not cam then
		return
	end
	local C = Config.Camera

	-- FOV ---------------------------------------------------------------------
	if C.ControlFOV then
		local t = Util.smoothstep((info.speed - C.SpeedFOVStart) / (C.SpeedFOVFull - C.SpeedFOVStart))
		self.punch = Util.damp(self.punch, 0, C.PunchDecay, dt)
		local target = self.baseFOV + C.SpeedFOV * t + self.punch
		self.fov = Util.damp(self.fov, target, C.FOVResponse, dt)
		cam.FieldOfView = math.clamp(self.fov, 1, 120)
	end

	-- 롤 -----------------------------------------------------------------------
	local camRight = cam.CFrame.RightVector
	local flatRight = Util.safeUnit(Vector3.new(camRight.X, 0, camRight.Z))
	local lateral = info.velocity:Dot(flatRight)
	local rollTarget = -math.clamp(lateral / Config.Move.RunSpeed, -1.5, 1.5) * C.StrafeTilt
	if info.state == "Slide" then
		local side = (lateral >= 0) and 1 or -1
		rollTarget += -side * C.SlideTilt
	elseif info.state == "WallRun" and info.wallNormal then
		-- 월런: 벽 반대쪽으로 기울임
		rollTarget = info.wallNormal:Dot(flatRight) * C.WallRunTilt
	elseif info.state == "Ability" and info.abilityName == "Grapple" then
		rollTarget = -math.clamp(lateral / 40, -1, 1) * C.GrappleTilt
	end
	self.rollKick = Util.damp(self.rollKick or 0, 0, 10, dt)
	self.roll = Util.damp(self.roll, rollTarget, C.TiltResponse, dt)
	local totalRoll = self.roll + (self.rollKick or 0)
	if math.abs(totalRoll) > 0.01 then
		cam.CFrame = cam.CFrame * CFrame.Angles(0, 0, math.rad(totalRoll))
	end

	-- 착지 충격 스프링 + 흔들림 --------------------------------------------------
	self.dipVel += (-self.dip * 160 - self.dipVel * 16) * dt
	self.dip = math.clamp(self.dip + self.dipVel * dt, -C.LandingDip, 0.4)
	self.shake = math.max(self.shake - dt * 0.6, 0)
	local jitter = Vector3.zero
	if self.shake > 0 then
		local s = self.shake
		jitter = Vector3.new(math.noise(os.clock() * 25, 0.3) * s, math.noise(0.7, os.clock() * 25) * s, 0)
	end

	-- 숄더 시점 ----------------------------------------------------------------
	local hum = self.humanoid
	local firstPerson = isFirstPerson(cam)
	local shoulder = Vector3.zero
	if C.ShoulderLock and not firstPerson then
		shoulder = C.ShoulderOffset
	end
	if hum and hum.Parent then
		hum.CameraOffset = shoulder + Vector3.new(0, self.dip, 0) + jitter
	end
	if C.ShoulderLock then
		if info.freeCursor then
			if self.lockedByUs then
				UserInputService.MouseBehavior = Enum.MouseBehavior.Default
				self.lockedByUs = false
			end
		elseif info.alive then
			UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
			self.lockedByUs = true
		end
	end

	-- 속도선 -------------------------------------------------------------------
	if self.lines then
		local target = Util.smoothstep((info.speed - C.SpeedLinesStart) / (C.SpeedLinesFull - C.SpeedLinesStart))
		self.linesT = Util.damp(self.linesT, target, 6, dt)
		local t = self.linesT
		local visible = t > 0.02
		self.linesGui.Enabled = visible
		if visible then
			for _, line in ipairs(self.lines) do
				line.phase = (line.phase + dt * line.speed * (0.6 + t)) % 1
				local r = 0.36 + line.phase * 0.42
				local a = line.angle
				line.frame.Position = UDim2.fromScale(0.5 + math.cos(a) * r * 0.62, 0.5 + math.sin(a) * r)
				line.frame.Rotation = math.deg(a) + 90
				line.frame.BackgroundTransparency = 1 - t * 0.55 * line.bright * (1 - line.phase)
			end
		end
	end
end

-- 사망 / 해제 시 원래 상태로
function CameraFX:Reset()
	local cam = workspace.CurrentCamera
	if cam and Config.Camera.ControlFOV then
		cam.FieldOfView = self.baseFOV
	end
	self.fov = self.baseFOV
	self.punch, self.roll, self.dip, self.dipVel, self.shake = 0, 0, 0, 0, 0
	if self.lockedByUs then
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
		self.lockedByUs = false
	end
	if self.linesGui then
		self.linesGui.Enabled = false
	end
end

function CameraFX:Destroy()
	self:Reset()
	if self.linesGui then
		self.linesGui:Destroy()
	end
end

return CameraFX
