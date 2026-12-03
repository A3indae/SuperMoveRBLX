--[[
	DynamicMovement / MovementController (v2)
	R6 클라이언트 사이드 다이나믹 무브먼트 코어.

	원칙: "판정은 관대하게, 결과는 화려하게" / "모든 동작은 운동량을 유지하고 가능하면 가속"

	구조
	· Humanoid는 상태/애니메이션/지면 붙이기용으로 유지하고, 속도는 매 렌더 프레임 직접 계산해 기록.
	  Move/WalkSpeed는 계산된 속도를 따라가는 서보로만 사용.
	· 충돌: 몸통(HRP/Torso/Head)은 충돌 그룹 DM_Ghost로 빼고, 둥근 캡슐(구 2개)이 대신 충돌.
	  매 프레임 예측 Collide & Slide(입사각 기반 감속) + 자동 스텝업 + 모서리 비켜가기.
	· 파쿠르(Parkour 모듈): 스페이스 상황 인식(볼트/맨틀/월런/월점프/점프) + 자동 볼트/맨틀/월런.
	· 모멘텀: RunSpeed 초과 속도는 천천히 감쇠, 파쿠르 동작 성공 시 보너스(연계할수록 커짐).

	외부 API (다른 LocalScript):
		local Movement = require(ReplicatedStorage.DynamicMovement.MovementController).Get()
		Movement:EquipModule("Grapple") / Movement:SetEnabled(false) / Movement:SetBaseFOV(50)
		Movement.StateChanged / Landed / Jumped / ModuleChanged / ActionPerformed (Connect)
		Movement:GetState(), Movement:GetSpeed()
		Movement:AddImpulse(Vector3) -- 넉백/폭발/점프패드 (지면에서는 속도를 직접 쓰지 말고 이 함수를 사용)
]]

local Players = game:GetService("Players")
local PhysicsService = game:GetService("PhysicsService")
local RunService = game:GetService("RunService")
local StarterPlayer = game:GetService("StarterPlayer")
local Workspace = game:GetService("Workspace")

local Root = script.Parent
local Config = require(Root.Config)
local Util = require(Root.Util)
local Collision = require(Root.Collision)
local InputHandler = require(Root.Input)
local Parkour = require(Root.Parkour)
local PoseController = require(Root.PoseController)
local CameraFX = require(Root.CameraFX)
local Effects = require(Root.Effects)
local HUD = require(Root.HUD)
local DebugDraw = require(Root.DebugDraw)
local DebugPanel = require(Root.DebugPanel)

local HST = Enum.HumanoidStateType
local UP = Vector3.yAxis

local Controller = {}
Controller.__index = Controller

local singleton = nil

local ACCENT = Color3.fromRGB(90, 210, 255)
local RENDER_STEP = "DynamicMovement_Step"
local RENDER_CAMERA = "DynamicMovement_Camera"
local GHOST_GROUP = "DM_Ghost"
-- 주의: HumanoidRootPart는 그룹에 넣지 않음 (Humanoid의 바닥 감지가 루트의 충돌 그룹을 따름)
local GHOST_PARTS = { "Torso", "Head" }

local PASSIVE_STATES = {
	[HST.Climbing] = true,
	[HST.Swimming] = true,
	[HST.Seated] = true,
	[HST.Dead] = true,
	[HST.Physics] = true,
	[HST.Ragdoll] = true,
	[HST.FallingDown] = true,
	[HST.GettingUp] = true,
}

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

-- 수평 진행 방향 hdir을 유지한 채 법선 n 인 면 위로 세운 단위 방향과, 그 방향의 수평 성분 비율(cos 경사)
local function surfaceHeading(hdir: Vector3, n: Vector3): (Vector3, number)
	local ny = math.max(n.Y, 0.2)
	local d = Vector3.new(hdir.X, -(hdir.X * n.X + hdir.Z * n.Z) / ny, hdir.Z)
	local m = d.Magnitude
	return d / m, 1 / m
end

------------------------------------------------------------------------------------
-- 생성 / 시작
------------------------------------------------------------------------------------
function Controller.new()
	if singleton then
		return singleton
	end
	local self = setmetatable({}, Controller)
	self.player = Players.LocalPlayer
	self.gravity = Workspace.Gravity
	self.enabled = true

	local oldFolder = Workspace:FindFirstChild("DM_LocalFX")
	if oldFolder then
		oldFolder:Destroy()
	end
	local folder = Instance.new("Folder")
	folder.Name = "DM_LocalFX"
	folder.Parent = Workspace
	self.localFolder = folder

	DebugDraw.Init(folder)
	DebugDraw.Enabled = Config.Debug.DrawScans

	-- 개발용: 내부 상태 스냅샷 (테스트 도구에서 Workspace.DM_LocalFX.DM_Snapshot:Invoke())
	local snapshot = Instance.new("BindableFunction")
	snapshot.Name = "DM_Snapshot"
	snapshot.OnInvoke = function()
		return self:_debugSnapshot()
	end
	snapshot.Parent = folder

	self.input = InputHandler.new()
	self.collision = Collision.new(folder)
	self.effects = Effects.new(folder)
	self.cameraFX = CameraFX.new()
	self.hud = HUD.new(self.input)
	self.debugPanel = DebugPanel.new()
	self.debugPanel:SetVisible(Config.Debug.SpeedPanel)
	self.poses = PoseController.new()
	if Config.General.Replicate then
		self.poses.remoteFX = function(character, state, target)
			self.effects:UpdateRemote(character, state, target)
		end
	end
	self.parkour = Parkour.new(self)
	self.remote = Root:FindFirstChild("Remote")
	self.ghostAvailable = PhysicsService:IsCollisionGroupRegistered(GHOST_GROUP)

	self.StateChanged = Util.Signal.new()
	self.ModuleChanged = Util.Signal.new()
	self.Landed = Util.Signal.new()
	self.Jumped = Util.Signal.new()
	self.ActionPerformed = Util.Signal.new()

	self.modules = {}
	local displayNames = {}
	for _, name in ipairs(Config.Modules.Order) do
		local moduleScript = Root.Mobility:FindFirstChild(name)
		if moduleScript then
			local m = require(moduleScript).new(self, Config.Modules[name] or {})
			self.modules[name] = m
			displayNames[name] = m.displayName
		else
			warn("[DynamicMovement] 기동 모듈을 찾을 수 없습니다: " .. name)
		end
	end
	self.hud:SetModules(Config.Modules.Order, displayNames)

	self:_resetRuntimeState()
	singleton = self
	return self
end

function Controller.Get()
	return singleton
end

function Controller:_debugSnapshot()
	local g = self.ground
	return {
		state = self.state,
		grounded = self.grounded,
		heightOver = self.groundHeightOver,
		normal = g and g.normal or nil,
		planeSpeed = self.planeSpeedCmd,
		velocity = self.velocity,
		speed = flat(self.velocity).Magnitude,
		chain = self.chain,
		traverse = self.traverseKind,
		wallSide = self.wallSide,
		position = self.root and self.root.Position or nil,
		groundY = g and g.position.Y or nil,
		humState = self.humanoid and self.humanoid:GetState().Name or nil,
		stepUpAt = self.dbgStepUpAt,
		stepUpVy = self.dbgStepUpVy,
		lift = self.dbgLift,
		module = self.activeModule and self.activeModule.name or nil,
		grappleLock = (self.activeModule and self.activeModule.lock and self.activeModule._lockPos) and self.activeModule:_lockPos(self.activeModule.lock) or nil,
		grapplePhase = self.activeModule and self.activeModule.phase or nil,
		narrow = self.narrowLoc and { width = self.narrowLoc.width, center = self.narrowLoc.offset, active = self.narrowActive, points = self.narrowPath and #self.narrowPath.points or 0 } or nil,
	}
end

function Controller:_resetRuntimeState()
	self.state = "Air"
	self.crouching = false
	self.grounded = false
	self.wasGrounded = false
	self.ground = nil
	self.groundHeightOver = math.huge
	self.moveInput = Vector3.zero
	self.moveInputLocal = Vector2.zero
	self.jumpHeld = false
	self.jumpPressedAt = -math.huge
	self.lastJumpTime = -math.huge
	self.coyoteUntil = 0
	self.landingGraceUntil = 0
	self.slideReason = nil
	self.slideStart = 0
	self.slideBoostReadyAt = 0
	self.lastGapScan = 0
	self.narrow = nil
	self.lastNarrowProbe = 0
	self.override = nil
	self.velocity = Vector3.zero
	self.surfaceNormal = nil
	self.planeSpeedCmd = nil
	self.launchVelocity = nil
	self.nudgeFailInstance = nil
	self.nudgeFailUntil = 0
	self.duckUntil = 0
	self.passive = false
	self.wasPassive = false
	self.lastReplicated = nil
	self.pulseState = nil
	self.pulseUntil = 0
	self.lastStateSignal = nil
	self.chain = 0
	self.lastAwardTime = -math.huge
	self.airSteerLockUntil = 0
	self.airSteerLockNormal = nil
	self.bodyCollision = true
	self.collisionRestorePending = false
	self.platformStandByUs = false
	self.traverseKind = nil
	self.wallSide = nil
	self.wallNormal = nil
	if self.parkour then
		self.parkour:Reset()
	end
end

function Controller:Start()
	if self.started then
		return
	end
	self.started = true

	self.input.AbilityPressed:Connect(function()
		self:_onAbilityPressed()
	end)
	self.input.AbilityReleased:Connect(function()
		if self.activeModule and self.alive then
			self.activeModule:OnAbilityReleased()
		end
	end)
	self.input.SlidePressed:Connect(function()
		if self.override and self.alive then
			self.override:OnCrouchPressed()
		end
	end)
	self.input.CycleModule:Connect(function()
		self:_requestCycleModule()
	end)
	self.input.ToggleDebugDraw:Connect(function()
		DebugDraw.Enabled = not DebugDraw.Enabled
		self.hud:Toast("판정 표시 " .. (DebugDraw.Enabled and "ON" or "OFF"), ACCENT)
	end)
	self.input.ToggleSpeedPanel:Connect(function()
		self.debugPanel:SetVisible(not self.debugPanel:IsVisible())
	end)

	local function applyAttribute()
		local name = self.player:GetAttribute("MobilityModule")
		if type(name) == "string" and self.modules[name] then
			self:EquipModule(name)
		end
	end
	self.player:GetAttributeChangedSignal("MobilityModule"):Connect(applyAttribute)
	applyAttribute()
	if not self.activeModule then
		self:EquipModule(Config.Modules.Default, true)
	end

	self.player.CharacterAdded:Connect(function(character)
		self:_onCharacter(character)
	end)
	self.player.CharacterRemoving:Connect(function(character)
		if character == self.character then
			self:_cleanupCharacter()
		end
	end)
	if self.player.Character then
		task.spawn(function()
			self:_onCharacter(self.player.Character)
		end)
	end

	-- 매 렌더 프레임: [기본 조작 모듈] → 이동 계산(Input+1) → [기본 카메라] → 연출(Camera+1)
	-- (PreSimulation은 물리 서브스텝마다 호출되지만 Humanoid는 프레임 단위로 목표를 읽으므로 프레임당 1회 계산)
	RunService:BindToRenderStep(RENDER_STEP, Enum.RenderPriority.Input.Value + 1, function(dt)
		self:_step(dt)
	end)
	RunService:BindToRenderStep(RENDER_CAMERA, Enum.RenderPriority.Camera.Value + 1, function(dt)
		self:_renderStep(dt)
	end)
end

------------------------------------------------------------------------------------
-- 캐릭터 / 충돌체
------------------------------------------------------------------------------------
function Controller:_onCharacter(character: Model)
	self:_cleanupCharacter()
	local humanoid = character:WaitForChild("Humanoid", 10)
	local root = character:WaitForChild("HumanoidRootPart", 10)
	character:WaitForChild("Torso", 5)
	character:WaitForChild("Head", 5)
	if not (humanoid and root) or character ~= self.player.Character then
		return
	end
	if humanoid.RigType ~= Enum.HumanoidRigType.R6 then
		warn("[DynamicMovement] R6 캐릭터 전용입니다. 현재 RigType: " .. tostring(humanoid.RigType))
	end
	self:_resetRuntimeState()
	self.character = character
	self.humanoid = humanoid
	self.root = root
	self.alive = humanoid.Health > 0
	self.baseHipHeight = humanoid.HipHeight
	self.defaults = {
		WalkSpeed = humanoid.WalkSpeed,
		JumpHeight = humanoid.JumpHeight,
		UseJumpPower = humanoid.UseJumpPower,
		AutoRotate = humanoid.AutoRotate,
	}
	self:_applyHumanoidSetup()
	self:_buildCapsule(character, root)

	self.collision:SetBaseIgnore({ self.localFolder, character })
	self.effects:AttachCharacter(character, root)
	self.cameraFX:SetHumanoid(humanoid)
	self.poses:SetLocalCharacter(character)
	for _, m in pairs(self.modules) do
		m:OnCharacterReset()
	end
	self.charConnections = {
		humanoid.Died:Connect(function()
			self:_onDied()
		end),
	}
	self.velocity = root.AssemblyLinearVelocity
	self:_replicate("S", "None")
	self:_replicate("G", false)
end

function Controller:_applyHumanoidSetup()
	local humanoid = self.humanoid
	if not humanoid then
		return
	end
	humanoid.UseJumpPower = false
	humanoid.JumpHeight = 0 -- 점프는 컨트롤러가 직접 처리
	humanoid.AutoRotate = not Config.General.FaceCamera
	humanoid.MaxSlopeAngle = Config.Slope.MaxWalkAngle
	humanoid:SetStateEnabled(HST.FallingDown, false)
	humanoid:SetStateEnabled(HST.Ragdoll, false)
	humanoid:SetStateEnabled(HST.Climbing, Config.General.AllowClimbing)
end

function Controller:_restoreHumanoid()
	local humanoid, d = self.humanoid, self.defaults
	if not (humanoid and d and humanoid.Parent) then
		return
	end
	humanoid.WalkSpeed = d.WalkSpeed
	humanoid.JumpHeight = d.JumpHeight
	humanoid.UseJumpPower = d.UseJumpPower
	humanoid.AutoRotate = d.AutoRotate
	humanoid.HipHeight = self.baseHipHeight or humanoid.HipHeight
	humanoid.PlatformStand = false
end

-- 둥근 캡슐 충돌체(구 2개): 박스 몸통보다 모서리에 덜 걸리고 벽을 따라 미끄러짐
function Controller:_buildCapsule(character: Model, root: BasePart)
	local C = Config.Collision
	self.capsule = {}
	for i, oy in ipairs({ 0, C.CapsuleUpper }) do
		local b = Instance.new("Part")
		b.Name = (i == 1) and "DM_CapsuleLow" or "DM_CapsuleHigh"
		b.Shape = Enum.PartType.Ball
		b.Size = Vector3.one * (C.CapsuleRadius * 2)
		b.Massless = true
		b.CanCollide = true
		b.CanQuery = false
		b.CanTouch = true
		b.CastShadow = false
		b.Transparency = 1
		b.CustomPhysicalProperties = PhysicalProperties.new(0.7, 0, 0, 100, 100)
		b.CFrame = root.CFrame * CFrame.new(0, oy, 0)
		local weld = Instance.new("Weld") -- C0로 높이를 바꿀 수 있게 (슬라이드 시 위쪽 구를 내림)
		weld.Part0 = root
		weld.Part1 = b
		weld.C0 = CFrame.new(0, oy, 0)
		weld.Parent = b
		b.Parent = character
		table.insert(self.capsule, b)
		if i == 1 then
			self.capsuleLowerWeld = weld
		else
			self.capsuleUpperWeld = weld
		end
	end
	self.capsuleLower = 0
	self.capsuleUpper = C.CapsuleUpper
	-- 몸통은 월드와 충돌하지 않게 (Humanoid가 상태마다 CanCollide를 되돌리므로 충돌 그룹 사용)
	root.CanCollide = false
	root.CustomPhysicalProperties = PhysicalProperties.new(0.7, 0, 0, 100, 100)
	for _, name in ipairs(GHOST_PARTS) do
		local p = character:FindFirstChild(name)
		if p and p:IsA("BasePart") then
			if self.ghostAvailable then
				p.CollisionGroup = GHOST_GROUP
			else
				p.CanCollide = false
			end
			p.CustomPhysicalProperties = PhysicalProperties.new(0.7, 0, 0, 100, 100)
		end
	end
	self.bodyCollision = true
end

-- 캡슐 모양: "stand"(0 / CapsuleUpper) · "low"(슬라이드/웅크리기: 0 / 0) · "duck"(공중에서 낮은 틈 진입: -1 / -1)
-- 캡슐을 위로 키울 때는 그 공간이 비어 있을 때만 (천장 아래에서는 낮은 채 유지)
function Controller:_setCapsuleMode(mode: string)
	if not (self.capsuleUpperWeld and self.capsuleLowerWeld) then
		return
	end
	local lo, hi = 0, Config.Collision.CapsuleUpper
	if mode == "duck" then
		lo, hi = -1, -1
	elseif mode == "low" then
		lo, hi = 0, 0
	end
	if self.capsuleLower == lo and self.capsuleUpper == hi then
		return
	end
	if hi > self.capsuleUpper and self.root and self.collision:CapsuleBlocked(self.root.Position, 0.92, nil, hi, lo) then
		return
	end
	self.capsuleLower, self.capsuleUpper = lo, hi
	self.capsuleLowerWeld.C0 = CFrame.new(0, lo, 0)
	self.capsuleUpperWeld.C0 = CFrame.new(0, hi, 0)
end

function Controller:_setBodyCollision(enabled: boolean)
	self.bodyCollision = enabled
	for _, b in ipairs(self.capsule or {}) do
		b.CanCollide = enabled
	end
end

-- 동작 종료 후: 지형과 겹치지 않을 때 충돌 복원 (겹친 채 켜면 튕겨나가므로)
function Controller:_requestBodyCollision()
	self.collisionRestorePending = true
	self.collisionRestoreDeadline = os.clock() + 1.5
end

function Controller:_updateBodyCollision()
	if self.collisionRestorePending and self.root then
		-- 지형과 겹친 채 충돌을 켜면 물리 엔진이 한번에 밀어내므로(순간이동), 겹치지 않을 때까지 기다림
		if os.clock() > self.collisionRestoreDeadline or not self.collision:CapsuleBlocked(self.root.Position, 0.98, nil, self.capsuleUpper, self.capsuleLower) then
			self.collisionRestorePending = false
			self:_setBodyCollision(true)
		end
	end
	if self.root and self.root.CanCollide then
		self.root.CanCollide = false
	end
	if not self.ghostAvailable and self.character then
		for _, name in ipairs(GHOST_PARTS) do
			local p = self.character:FindFirstChild(name)
			if p then
				p.CanCollide = false
			end
		end
	end
end

function Controller:_cleanupCharacter()
	if self.charConnections then
		for _, c in ipairs(self.charConnections) do
			c:Disconnect()
		end
		self.charConnections = nil
	end
	for _, m in pairs(self.modules) do
		m:Cancel("cleanup")
	end
	self.parkour:Reset()
	if self.capsule then
		for _, b in ipairs(self.capsule) do
			b:Destroy()
		end
		self.capsule = nil
	end
	self.effects:DetachCharacter()
	self.poses:SetLocalCharacter(nil)
	self.cameraFX:SetHumanoid(nil)
	self.character, self.humanoid, self.root = nil, nil, nil
	self.alive = false
	self.override = nil
end

function Controller:_onDied()
	self.alive = false
	for _, m in pairs(self.modules) do
		m:Cancel("died")
	end
	self.override = nil
	self.parkour:Reset()
	self.poses:SetLocalPose("None")
	self.cameraFX:Reset()
	self:_replicate("S", "None")
	self:_replicate("G", false)
end

------------------------------------------------------------------------------------
-- 모듈
------------------------------------------------------------------------------------
function Controller:EquipModule(name: string, silent: boolean?)
	local m = self.modules[name]
	if not m or m == self.activeModule then
		return
	end
	if self.activeModule then
		self.activeModule:OnUnequip()
	end
	self.activeModule = m
	m:OnEquip()
	self.ModuleChanged:Fire(name)
	if not silent and self.started then
		self.effects:Play("ModuleSwitch")
		self.hud:Toast(m.displayName .. " 장착", ACCENT)
	end
end

function Controller:_requestCycleModule()
	if not Config.General.AllowTestModuleCycle then
		return
	end
	local order = Config.Modules.Order
	local current = self.activeModule and self.activeModule.name
	local index = table.find(order, current) or 0
	local nextName = order[(index % #order) + 1]
	if self.remote then
		self.remote:FireServer("M", nextName)
	end
	self:EquipModule(nextName)
end

function Controller:_onAbilityPressed()
	if not (self.alive and self.enabled) or self.passive then
		return
	end
	if self.activeModule then
		self.activeModule:OnAbilityPressed()
	end
end

------------------------------------------------------------------------------------
-- 공개 API (모듈 / 외부 스크립트)
------------------------------------------------------------------------------------
function Controller:IsAlive(): boolean
	return self.alive == true and self.root ~= nil and self.enabled
end

function Controller:GetVelocity(): Vector3
	return self.root and self.root.AssemblyLinearVelocity or self.velocity
end

function Controller:SetVelocity(v: Vector3)
	if not Util.isFinite(v) then
		return
	end
	self.velocity = v
	self.launchVelocity = v
	-- 지면 속도 상한(명령 면 속도)을 풀어 다음 프레임이 새 속도를 그대로 받아들이게
	self.planeSpeedCmd = nil
	self.surfaceNormal = nil
	if self.root then
		self.root.AssemblyLinearVelocity = v
	end
end

-- 외부 충격(넉백/폭발/점프패드 등): 현재 속도에 더함. 위쪽 성분이 크면 지면에서 떨어짐
function Controller:AddImpulse(impulse: Vector3)
	if not Util.isFinite(impulse) then
		return
	end
	local v = self:GetVelocity() + impulse
	if impulse.Y > 6 and (self.state == "Ground" or self.state == "Slide") then
		self:NotifyJumped()
	end
	self:SetVelocity(v)
end

function Controller:GetMoveInput(): Vector3
	return self.moveInput
end

-- 유저가 가려는 방향: 이동 입력이 있으면 그 방향(카메라 기준), 없으면 카메라가 보는 방향
function Controller:GetIntentDirection(): Vector3
	local wish = self.moveInput
	if wish.Magnitude > 0.2 then
		return wish.Unit
	end
	local look = flat(Workspace.CurrentCamera.CFrame.LookVector)
	if look.Magnitude > 0.05 then
		return look.Unit
	end
	return self.root and Util.safeUnit(flat(self.root.CFrame.LookVector)) or Vector3.new(0, 0, -1)
end

function Controller:GetStandHeight(): number
	return 3 + (self.humanoid and self.humanoid.HipHeight or 0)
end

function Controller:GetBaseStandHeight(): number
	return 3 + (self.baseHipHeight or 0)
end

function Controller:GetFeetY(): number
	local y = self.root.Position.Y - self:GetStandHeight()
	-- 지면 위에서는 실제 바닥면보다 아래로 내려가지 않음
	-- (급경사를 오를 때 몸이 면 아래로 처져도 판정 레이가 경사면 속에서 시작하지 않게)
	local g = self.ground
	if self.grounded and g then
		y = math.max(y, g.position.Y)
	end
	return y
end

function Controller:GetFeetPosition(): Vector3
	local p = self.root.Position
	return Vector3.new(p.X, p.Y - self:GetStandHeight(), p.Z)
end

function Controller:GetGroundDistance(): number
	return self.groundHeightOver
end

function Controller:GetState(): string
	return self.state
end

function Controller:GetSpeed(): number
	return flat(self:GetVelocity()).Magnitude
end

function Controller:Toast(text: string, color: Color3?)
	self.hud:Toast(text, color)
end

function Controller:SetBaseFOV(fov: number)
	self.cameraFX:SetBaseFOV(fov)
end

-- 디버그 시각화 지속 시간 (꺼져 있으면 nil)
function Controller:DrawTime(eventful: boolean?): number?
	if not DebugDraw.Enabled then
		return nil
	end
	return eventful and Config.Debug.DrawDuration or 0.03
end

function Controller:DebugEvent(message: string)
	if not Config.Debug.Events then
		return
	end
	self.debugEvents = self.debugEvents or {}
	table.insert(self.debugEvents, string.format("%.2f %s", os.clock() % 1000, message))
	if #self.debugEvents > 14 then
		table.remove(self.debugEvents, 1)
	end
	self.player:SetAttribute("DM_Debug", table.concat(self.debugEvents, "\n"))
end

-- 파쿠르 동작 보너스: 연계 시간 안에 이어지면 보너스가 커짐
function Controller:Award(_kind: string, amount: number): number
	local M = Config.Momentum
	local now = os.clock()
	if now - self.lastAwardTime <= M.ChainWindow then
		self.chain = math.min(self.chain + 1, M.ChainMax)
	else
		self.chain = 1
	end
	self.lastAwardTime = now
	return amount * (1 + M.ChainStep * (self.chain - 1))
end

function Controller:LogAction(name: string, before: number, after: number)
	self.debugPanel:LogAction(name, before, after)
	self.ActionPerformed:Fire(name, before, after)
	self:DebugEvent(string.format("%s %.1f -> %.1f", name, before, after))
end

function Controller:SetAirSteerLock(normal: Vector3, duration: number)
	self.airSteerLockNormal = normal
	self.airSteerLockUntil = os.clock() + duration
end

function Controller:SetEnabled(enabled: boolean)
	if self.enabled == enabled then
		return
	end
	self.enabled = enabled
	if not enabled then
		for _, m in pairs(self.modules) do
			m:Cancel("disabled")
		end
		self.override = nil
		self.parkour:Reset()
		self.state = "Air"
		self.crouching = false
		self:_setBodyCollision(true)
		self:_restoreHumanoid()
		self.poses:SetLocalPose("None")
		self.cameraFX:Reset()
	else
		self:_applyHumanoidSetup()
	end
end

-- 모듈이 물리를 점유 (갈고리 / 추진기)
function Controller:BeginOverride(module)
	if self.state == "Traverse" then
		self.parkour:CancelTraverse()
	end
	if self.state == "WallRun" then
		self.parkour:EndWallRun("override", 0)
	end
	self.override = module
	self.state = "Ability"
	self.crouching = false
	self.grounded = false
	if self.humanoid then
		self.humanoid:ChangeState(HST.Freefall)
	end
end

function Controller:EndOverride(module)
	if self.override ~= module then
		return
	end
	self.override = nil
	if self.state == "Ability" then
		self.state = "Air"
	end
end

-- 볼트/맨틀 진입/종료 (Parkour 모듈이 호출)
function Controller:EnterTraverse(kind: string)
	if self.override then
		local o = self.override
		self.override = nil
		o:Cancel("traverse")
	end
	self.state = "Traverse"
	self.traverseKind = kind
	self.crouching = false
	self.grounded = false
	self.collisionRestorePending = false
	self:_setBodyCollision(false) -- 동작 중에는 장애물 모서리를 무시
	self:_setCapsuleMode("stand")
	local hum = self.humanoid
	hum.HipHeight = self.baseHipHeight
	self.platformStandByUs = true
	hum.PlatformStand = true -- Humanoid가 궤적에 간섭하지 않게
	self.effects:Play(kind == "vault" and "Vault" or "Mantle")
end

function Controller:ExitTraverse(_kind: string, _velocity: Vector3)
	local hum = self.humanoid
	self.platformStandByUs = false
	if hum then
		hum.PlatformStand = false
		hum:ChangeState(HST.Freefall)
	end
	self.state = "Air"
	self.traverseKind = nil
	self.lastJumpTime = os.clock() - 1
	self.landingGraceUntil = os.clock() + Config.Momentum.LandingGrace + 0.1
	self:_requestBodyCollision()
end

function Controller:EnterWallRun(side: string, normal: Vector3)
	self.state = "WallRun"
	self.wallSide = side
	self.wallNormal = normal
	self.crouching = false
	self.grounded = false
end

function Controller:ExitWallRun(_reason: string)
	if self.state == "WallRun" then
		self.state = "Air"
	end
	self.wallSide = nil
	self.wallNormal = nil
end

-- 도착한 턱 위로 올라타기 (갈고리 등에서 사용)
function Controller:StartLedgeMantle(top: Vector3, into: Vector3, velocity: Vector3)
	self.parkour:MantleOntoLedge(top, into, velocity)
end

function Controller:NotifyJumped()
	local now = os.clock()
	self.lastJumpTime = now
	self.coyoteUntil = 0
	self.grounded = false
	if self.state == "Ground" or self.state == "Slide" then
		self.state = "Air"
	end
	self.crouching = false
	if self.humanoid then
		self.humanoid:ChangeState(HST.Jumping)
	end
	self.Jumped:Fire()
end

function Controller:PulseState(name: string, duration: number?)
	self.pulseState = name
	self.pulseUntil = os.clock() + (duration or 0.3)
end

function Controller:ReplicateGrapple(position: Vector3?)
	self:_replicate("G", position or false)
end

function Controller:_replicate(kind: string, value)
	if Config.General.Replicate and self.remote then
		self.remote:FireServer(kind, value)
	end
end

------------------------------------------------------------------------------------
-- 입력
------------------------------------------------------------------------------------
function Controller:_findMoveAction()
	if self.moveAction and self.moveAction.Parent then
		return self.moveAction
	end
	local now = os.clock()
	if now < (self.nextMoveActionSearch or 0) then
		return nil
	end
	self.nextMoveActionSearch = now + 2
	local candidates = {}
	local pm = StarterPlayer:FindFirstChild("PlayerModule")
	if pm then
		table.insert(candidates, pm:FindFirstChild("InputContexts"))
		if not self.playerModuleAPI and pm:IsA("ModuleScript") then
			local ok, api = pcall(require, pm)
			if ok and type(api) == "table" then
				self.playerModuleAPI = api
			end
		end
	end
	table.insert(candidates, self.player:FindFirstChild("InputContexts"))
	for _, contexts in ipairs(candidates) do
		local cc = contexts and contexts:FindFirstChild("CharacterContext")
		local action = cc and cc:FindFirstChild("MoveAction")
		if action and action:IsA("InputAction") then
			self.moveAction = action
			return action
		end
	end
	return nil
end

-- 반환: 월드 수평 이동 벡터(카메라 기준 변환), 로컬 입력(Vector2: X=오른쪽, Y=앞)
function Controller:_readMoveInput(hum: Humanoid): (Vector3, Vector2)
	local cf = Workspace.CurrentCamera.CFrame
	local forward = flat(cf.LookVector)
	if forward.Magnitude < 0.01 then
		forward = flat(cf.UpVector)
	end
	forward = Util.safeUnit(forward)
	local right = forward:Cross(UP)
	local action = self:_findMoveAction()
	if action then
		local api = self.playerModuleAPI
		if api and api.ControlModule and api.ControlModule.Enabled == false then
			return Vector3.zero, Vector2.zero
		end
		local ok, s = pcall(action.GetState, action)
		if ok and typeof(s) == "Vector2" then
			local move = forward * s.Y + right * s.X
			if move.Magnitude > 1 then
				move = move.Unit
			end
			return move, s
		end
	end
	local md = flat(hum.MoveDirection)
	if md.Magnitude > 1 then
		md = md.Unit
	end
	return md, Vector2.new(md:Dot(right), md:Dot(forward))
end

function Controller:_isPassive(): boolean
	local hum = self.humanoid
	if not self.enabled then
		return true
	end
	if hum.Sit or hum.SeatPart or (hum.PlatformStand and not self.platformStandByUs) then
		return true
	end
	return PASSIVE_STATES[hum:GetState()] == true
end

-- 입력 방향별 목표 속도 배율 (앞 1 / 옆 StrafeFactor / 뒤 BackFactor)
function Controller:_directionFactor(): number
	local s = self.moveInputLocal
	local m = s.Magnitude
	if m < 0.05 then
		return 1
	end
	local y = s.Y / m
	local M = Config.Move
	if y >= 0 then
		return M.StrafeFactor + (1 - M.StrafeFactor) * y
	end
	return M.StrafeFactor + (M.BackFactor - M.StrafeFactor) * (-y)
end

------------------------------------------------------------------------------------
-- 메인 스텝 (렌더 프레임당 1회, 물리 스텝 전)
------------------------------------------------------------------------------------
function Controller:_step(dt: number)
	local hum, root = self.humanoid, self.root
	if not (self.alive and hum and root and root.Parent) then
		return
	end
	dt = math.clamp(dt, 1 / 480, 1 / 20)
	local now = os.clock()
	self.gravity = Workspace.Gravity
	self.collision:Refresh(now)

	-- 입력 ---------------------------------------------------------------------
	self.moveInput, self.moveInputLocal = self:_readMoveInput(hum)
	local jump = hum.Jump
	self.passive = self:_isPassive()
	if self.passive then
		self.jumpHeld = false
		self:_passiveStep()
		return
	elseif self.wasPassive then
		self:_exitPassive()
	end
	hum.Jump = false -- 기본 점프 대신 상황 인식 점프
	if jump and not self.jumpHeld then
		self.jumpPressedAt = now
	end
	self.jumpHeld = jump
	self:_updateBodyCollision()

	local vel = root.AssemblyLinearVelocity
	if not Util.isFinite(vel) then
		vel = Vector3.zero
	end
	local standHeight = 3 + hum.HipHeight
	local ground = self.collision:ProbeGround(root.Position, standHeight + 4)
	self.ground = ground
	local heightOver = ground and (ground.height - standHeight) or math.huge
	self.groundHeightOver = heightOver

	-- 접지 판정 ------------------------------------------------------------------
	local grounded = false
	if ground and ground.walkable and (now - self.lastJumpTime) > 0.1 and self.state ~= "Traverse" then
		local tolerance = self.wasGrounded and Config.Collision.SnapDistance or Config.Collision.GroundTolerance
		if heightOver <= tolerance then
			-- 직전 프레임에 기록한 속도 기준으로 위로 솟으며 지면에서 빠르게 멀어지면(킥커 램프 끝) 공중으로.
			-- 수평으로 달리다 능선 너머 내리막을 만나는 경우는 붙여서 계속 달린다.
			local lv = self.launchVelocity or self.velocity
			local away = lv:Dot(ground.normal)
			local rising = lv.Y > Config.Slope.LaunchSpeed * 0.5
			if not (rising and away > Config.Slope.LaunchSpeed and heightOver > -0.1) then
				grounded = true
			end
		end
	end
	if self.state == "Ability" or self.state == "WallRun" then
		grounded = grounded and vel.Y <= 2 and heightOver <= Config.Collision.GroundTolerance
	end
	local wasGrounded = self.wasGrounded
	self.grounded = grounded
	local v = vel

	-- 착지 / 이탈 -----------------------------------------------------------------
	local st = self.state
	if st == "Ground" or st == "Air" or st == "Slide" then
		if grounded and not wasGrounded then
			v = self:_onLand(vel, ground, now)
		elseif not grounded and wasGrounded then
			if now - self.lastJumpTime > 0.2 then
				self.coyoteUntil = now + Config.Jump.CoyoteTime
			end
			-- 램프 끝에서 떠오를 때: Humanoid가 감쇠시킨 수직 속도 대신 의도한 면 속도의 상승분으로 발사
			local lv = self.launchVelocity
			if lv and lv.Y > v.Y then
				v = Vector3.new(v.X, lv.Y, v.Z)
			end
			self.state = "Air"
			if v.Y > 4 then
				hum:ChangeState(HST.Freefall)
			end
		elseif grounded and st == "Air" then
			self.state = "Ground"
		elseif not grounded and st ~= "Air" then
			self.state = "Air"
		end
	elseif st == "WallRun" and grounded then
		v = self.parkour:EndWallRun("ground", 0)
	end

	-- 지면 굴곡(능선/골짜기)을 지날 때 평면 투영으로 속도가 깎이지 않도록 크기 보존
	if self.grounded and (self.state == "Ground" or self.state == "Slide") then
		v = self:_followSurface(v, ground.normal)
	else
		self.surfaceNormal = nil
	end

	-- 좁은 길(밸런스 모드): 앞쪽 경로를 예측해 입력을 길 방향으로 정렬 ------------------
	self:_updateNarrowPath(now)
	self:_applyNarrowWish(now)

	-- 스페이스 (상황 인식) ------------------------------------------------------
	local acted
	v, acted = self:_handleJump(v, now)

	-- 자동 동작 ----------------------------------------------------------------
	if not acted then
		if (self.state == "Ground" or self.state == "Slide") and self.grounded then
			v = self:_updateSlideState(v, ground, now)
		elseif self.state == "Air" then
			self.parkour:TryAutoWallRun(v)
		end
	end

	-- 상태별 물리 --------------------------------------------------------------
	st = self.state
	if st == "Traverse" then
		v = self.parkour:StepTraverse(dt)
	elseif st == "WallRun" then
		v = self.parkour:StepWallRun(dt)
	elseif st == "Ability" and self.override then
		v = self.override:PhysicsStep(dt, v)
		if self.state == "Traverse" then
			v = self.parkour:StepTraverse(dt)
		end
	elseif st == "Slide" and self.grounded then
		v = self:_slidePhysics(dt, v, ground)
		v = self:_narrowEdgeGuard(dt, v)
	elseif st == "Ground" and self.grounded then
		v = self:_groundPhysics(dt, v, ground, now)
		v = self:_narrowEdgeGuard(dt, v)
	else
		if st == "Ability" then
			self.state = "Air"
		end
		v = self:_airPhysics(dt, v, now)
	end

	-- 진행 방향 예측 (스텝업 / 자동 볼트·맨틀) + Collide & Slide -------------------
	if self.state == "Ground" or self.state == "Slide" or self.state == "Air" then
		v = self:_forwardProbe(dt, v, now)
	end
	if self.state ~= "Traverse" then
		v = self:_collideAndSlide(dt, v)
	end

	-- 지면 위: (벽 미끄러짐 등으로 바뀐) 수평 방향에 맞춰 면을 따르는 속도로 재구성, 명령 면 속도 기록
	if self.grounded and ground and (self.state == "Ground" or self.state == "Slide") then
		local hh = flat(v)
		local hm = hh.Magnitude
		if hm > 0.05 then
			local d, cosA = surfaceHeading(hh / hm, ground.normal)
			self.planeSpeedCmd = hm / cosA
			v = d * self.planeSpeedCmd
		else
			self.planeSpeedCmd = 0
			v = Vector3.zero
		end
	else
		self.planeSpeedCmd = nil
	end
	self.launchVelocity = v -- 발사(킥커) 판정은 지면 붙이기 보정 전 속도로

	-- 지면 수직 처리: 내리막/작은 턱은 붙이고, 오르막/계단은 Humanoid 리프트 존중
	if self.grounded and (self.state == "Ground" or self.state == "Slide") then
		local CC = Config.Collision
		if heightOver > 0.03 then
			v = Vector3.new(v.X, math.min(v.Y, -math.min(heightOver * CC.SnapDownRate, CC.MaxCorrectionSpeed)), v.Z)
		elseif not (v.Y < -0.05 and heightOver > -0.25) then
			-- 급경사를 빠르게 오를 때 Humanoid 수직 감쇠로 몸이 면 아래로 처지면 밀어 올림 (프레임당 보정량 상한)
			local lift = 0
			if heightOver < -0.2 then
				lift = math.min((-heightOver - 0.2) * Config.Slope.SinkLift, CC.MaxCorrectionSpeed)
			end
			self.dbgLift = lift
			-- Humanoid가 들어 올리는 속도(계단 등)는 존중하되, 면 추종 속도 + 보정 상한을 넘지 않게
			-- (이전 프레임의 상승 속도에 리프트를 계속 더하면 누적되어 튀어 오르는 현상 방지)
			local vy = math.max(v.Y + lift, math.min(vel.Y, v.Y + CC.MaxCorrectionSpeed))
			v = Vector3.new(v.X, vy, v.Z)
		end
	end

	self:_updateHipHeight(dt)

	-- 속도 기록 + Humanoid 서보 ---------------------------------------------------
	if not Util.isFinite(v) then
		v = Vector3.zero
	end
	root.AssemblyLinearVelocity = v
	if self.state == "Traverse" then
		root.AssemblyAngularVelocity = Vector3.zero
	end
	self.velocity = v
	local h = flat(v)
	local hs = h.Magnitude
	if hs > 0.05 then
		-- WalkSpeed는 지면(경사면)을 따라가는 속도 → 지면에서는 경사면 평면 속도를 넣음
		local servo = self.planeSpeedCmd or hs
		hum:Move(h / hs, false)
		hum.WalkSpeed = servo
	else
		hum:Move(Vector3.zero, false)
		hum.WalkSpeed = Config.Move.RunSpeed
	end

	self:_updateFacing(dt)
	self.wasGrounded = self.grounded
	self:_updatePoseAndReplication(now, hs)
end

function Controller:_passiveStep()
	local hum = self.humanoid
	if not self.wasPassive then
		self.wasPassive = true
		for _, m in pairs(self.modules) do
			m:Cancel("passive")
		end
		self.override = nil
		self.parkour:Reset()
		if self.platformStandByUs then
			self.platformStandByUs = false
			hum.PlatformStand = false
		end
		self.state = "Air"
		self.crouching = false
		self:_setBodyCollision(true)
		if self.enabled then
			hum.WalkSpeed = Config.Move.RunSpeed * 0.4
			hum.JumpHeight = (self.defaults and self.defaults.JumpHeight > 0) and self.defaults.JumpHeight or 7.2
			hum.HipHeight = self.baseHipHeight
		end
		self.poses:SetLocalPose("None")
		self.poses:SetPassive(true) -- 사다리/수영/앉기 등은 기본 애니메이션
	end
	self.grounded = false
	self.wasGrounded = false
end

function Controller:_exitPassive()
	self.wasPassive = false
	self.poses:SetPassive(false)
	if self.enabled and self.humanoid then
		self.humanoid.JumpHeight = 0
	end
end

------------------------------------------------------------------------------------
-- 점프 / 착지
------------------------------------------------------------------------------------
function Controller:_handleJump(v: Vector3, now: number): (Vector3, boolean)
	local J = Config.Jump
	local fresh = (now - self.jumpPressedAt) <= J.BufferTime
	local hold = J.HoldToRepeat and self.jumpHeld and (now - self.lastJumpTime) > 0.25
	if not (fresh or hold) then
		return v, false
	end
	local st = self.state
	if st == "Traverse" then
		return v, false -- 버퍼 유지: 동작이 끝나면 바로 이어서 점프
	end
	if st == "Ability" then
		if fresh and self.override and self.override:OnJumpDuringOverride() then
			self.jumpPressedAt = -math.huge
			return self:GetVelocity(), true
		end
		return v, false
	end
	if st == "WallRun" then
		if fresh then
			self.jumpPressedAt = -math.huge
			return self.parkour:WallJumpFromRun(), true
		end
		return v, false
	end
	if self.grounded or now <= self.coyoteUntil then
		if fresh and self.parkour:TryGroundAction(v) then
			self.jumpPressedAt = -math.huge
			return v, true
		end
		self.jumpPressedAt = -math.huge
		return self:_groundJump(v, now), true
	end
	if fresh then
		if self.parkour:TryAirAction(v) then
			self.jumpPressedAt = -math.huge
			return self:GetVelocity(), true
		end
		if self.activeModule and self.activeModule:OnJumpPressedInAir() then
			self.jumpPressedAt = -math.huge
			return self:GetVelocity(), true
		end
	end
	return v, false
end

function Controller:_groundJump(vel: Vector3, now: number): Vector3
	local v = vel
	if self.ground and self.grounded then
		v = Util.projectOnPlane(vel, self.ground.normal)
	end
	local h = flat(v)
	local hs = h.Magnitude
	-- 착지 직후 점프(버니합) 보너스
	-- (연계 배율 없음, BhopMaxSpeed 이상에서는 보너스 없음 → 평지 점프 연타로 무한 가속 불가)
	if now <= self.landingGraceUntil and hs >= Config.Move.RunSpeed * 0.9 and hs < Config.Momentum.BhopMaxSpeed then
		local newSpeed = math.min(hs + Config.Momentum.BhopBoost, Config.Momentum.BhopMaxSpeed)
		self:LogAction("BHOP", hs, newSpeed)
		h = Util.safeUnit(h) * newSpeed
	end
	local vy = math.max(v.Y, 0) + Config.Jump.Velocity -- 오르막에서 뛰면 더 높이 (램프 점프)
	self:NotifyJumped()
	self.effects:Play("Jump", 1, 0.95 + math.random() * 0.1)
	return Vector3.new(h.X, vy, h.Z)
end

function Controller:_onLand(vel: Vector3, ground, now: number): Vector3
	local n = ground.normal
	local into = math.max(-vel:Dot(n), 0)
	local v = Util.projectOnPlane(vel, n) -- 법선 성분만 제거 (경사면 착지 시 낙하 속도 일부 → 경사 속도)
	local M = Config.Momentum
	-- 높은 곳 착지: 구르기처럼 낙하 속도 일부를 전진 속도로
	if into > M.RollMinImpact then
		local h = flat(v)
		local dir = (h.Magnitude > 2) and h.Unit or self:GetIntentDirection()
		local before = h.Magnitude
		local add = (into - M.RollMinImpact) * M.RollConvert
		local after = math.min(before + add, M.MaxSpeed)
		v += dir * (after - before)
		self:LogAction("ROLL", before, after)
	end
	self.landingGraceUntil = now + M.LandingGrace
	self.state = "Ground"
	self.parkour:OnLanded()
	self.cameraFX:Land(into)
	self.poses:OnLand(into)
	if into > M.RollMinImpact then
		self:PulseState("Roll", 0.4)
	end
	if into > 28 then
		self.effects:Play("Land", math.clamp(into / 90, 0.25, 1.2))
		self.effects:Puff(math.clamp(into / 7, 3, 18))
	end
	for _, m in pairs(self.modules) do
		m:OnLanded(into)
	end
	self.Landed:Fire(into)
	return v
end

------------------------------------------------------------------------------------
-- 슬라이드 (자동: 내리막 / 낮은 틈, 수동: Slide 키) / 웅크리기(천장)
------------------------------------------------------------------------------------
function Controller:_updateSlideState(v: Vector3, ground, now: number): Vector3
	local S = Config.Slide
	local n = ground.normal
	local planeV = Util.projectOnPlane(v, n)
	local speed = planeV.Magnitude
	local slopeSin = math.sqrt(math.max(0, 1 - n.Y * n.Y))
	local downhill = Util.safeUnit(Util.projectOnPlane(Vector3.new(0, -1, 0), n))
	local movingDown = speed > 1 and (planeV / speed):Dot(downhill) > 0.5
	local canStand = self.collision:CanStand(self.root.CFrame, self.humanoid.HipHeight, self.baseHipHeight)

	-- 자동 경사 슬라이드는 유저가 내리막 쪽으로 입력하고 있을 때만 (키를 떼면 멈춤)
	local wishDir, wishMag = self:_wishOnPlane(n)
	local wantsDown = wishMag > 0.2 and wishDir:Dot(downhill) > S.AutoSlopeIntent
	if self.state == "Ground" then
		if self.input:IsSlideHeld() and now - self.input.slidePressedAt < 0.3 and speed >= 18 then
			return self:_startSlide("manual", planeV, now)
		end
		if S.AutoOnSlopes and movingDown and wantsDown and speed >= S.AutoMinSpeed and slopeSin >= math.sin(math.rad(S.AutoSlopeAngle)) then
			return self:_startSlide("slope", planeV, now)
		end
		if S.SlideUnder and speed >= 15 and now - self.lastGapScan > 0.05 then
			self.lastGapScan = now
			local dir = Util.safeUnit(flat(planeV))
			if self.collision:FindLowGap(self.root.Position, self:GetFeetY(), dir, 3 + speed * 0.22, self:DrawTime(false)) then
				return self:_startSlide("under", planeV, now)
			end
		end
		-- 천장이 낮아 일어설 수 없으면: 속도가 있으면 슬라이드, 없으면 웅크리기
		if not canStand then
			if speed >= 12 then
				return self:_startSlide("under", planeV, now)
			end
			self.crouching = true
		else
			self.crouching = false
		end
	elseif self.state == "Slide" then
		local reason = self.slideReason
		local elapsed = now - self.slideStart
		local finished = false
		if reason == "manual" then
			finished = not self.input:IsSlideHeld() and elapsed > 0.25
		elseif reason == "slope" then
			finished = (not wantsDown) or (elapsed > 0.2 and (not movingDown or slopeSin < math.sin(math.rad(math.max(S.AutoSlopeAngle - 3, 1)))))
		else
			finished = elapsed > 0.15
		end
		if finished then
			if canStand then
				self:_endSlide()
			else
				self.slideReason = "under" -- 천장 아래에서는 계속 슬라이드
			end
		end
	end
	return v
end

function Controller:_startSlide(reason: string, v: Vector3, now: number): Vector3
	local S = Config.Slide
	self.state = "Slide"
	self.slideReason = reason
	self.slideStart = now
	self.crouching = true
	local speed = v.Magnitude
	if reason == "manual" and now >= self.slideBoostReadyAt then
		local dir = (speed > 0.5) and (v / speed) or self:GetIntentDirection()
		local newSpeed = math.min(speed + S.ManualBoost, Config.Momentum.MaxSpeed)
		self:LogAction("SLIDE", speed, newSpeed)
		v = dir * newSpeed
		self.slideBoostReadyAt = now + S.BoostCooldown
		self.cameraFX:Punch(4)
	end
	self.effects:Puff(10)
	return v
end

function Controller:_endSlide()
	self.state = self.grounded and "Ground" or "Air"
	self.slideReason = nil
	self.crouching = false
end

function Controller:_updateHipHeight(dt: number)
	local hum = self.humanoid
	if self.state == "Traverse" then
		return
	end
	local capsuleMode = "stand"
	if self.state == "Slide" or (self.crouching and self.grounded) then
		capsuleMode = "low"
	elseif os.clock() < self.duckUntil then
		capsuleMode = self.grounded and "low" or "duck"
	end
	self:_setCapsuleMode(capsuleMode)
	local offset = 0
	if self.state == "Slide" then
		offset = Config.Slide.HipOffset
	elseif self.crouching and self.grounded then
		offset = Config.Crouch.HipOffset
	end
	local target = self.baseHipHeight + offset
	local current = hum.HipHeight
	if target > current + 0.01 and not self.collision:CanStand(self.root.CFrame, current, target) then
		target = current
	end
	if math.abs(target - current) > 0.001 then
		hum.HipHeight = Util.damp(current, target, 18, dt)
	end
end

------------------------------------------------------------------------------------
-- 상태별 물리
------------------------------------------------------------------------------------
-- 지면 속도 재구성: 물리 결과의 "수평 이동"만 믿고 면을 따르는 속도를 다시 만든다.
--  · Humanoid가 수직 속도를 감쇠시켜도(급경사 진입) 면 속도가 깎이지 않음
--  · 능선/골짜기(법선 변화)에서는 이전 면 기준 속도를 그대로 새 면 방향으로 옮김
--  · 물리 엔진이 더한 속도(경사 중력 등)는 무시: 지난 프레임에 명령한 면 속도가 상한 (경사 가속은 직접 계산)
--  · 벽 등으로 실제 수평 이동이 막혔다면 그만큼은 반영
function Controller:_followSurface(vel: Vector3, n: Vector3): Vector3
	local prevN = self.surfaceNormal
	self.surfaceNormal = n
	if not prevN then
		return Util.projectOnPlane(vel, n) -- 착지 직후 (_onLand에서 이미 처리)
	end
	local h = flat(vel)
	local hs = h.Magnitude
	if hs < 0.05 then
		return Vector3.zero
	end
	local hdir = h / hs
	local _, prevCos = surfaceHeading(hdir, prevN)
	local dir = surfaceHeading(hdir, n)
	local speed = hs / prevCos
	if self.planeSpeedCmd then
		speed = math.min(speed, self.planeSpeedCmd + 0.05)
	end
	return dir * speed
end

function Controller:_wishOnPlane(n: Vector3): (Vector3, number)
	local wish = self.moveInput
	local mag = wish.Magnitude
	if mag < 0.05 then
		return Vector3.zero, 0
	end
	return Util.safeUnit(Util.projectOnPlane(wish / mag, n)), math.min(mag, 1)
end

-- 지상: 속도 크기는 유지한 채 카메라(입력) 방향으로 빠르게 선회 + 가속 / 모멘텀은 천천히 감쇠
function Controller:_groundPhysics(dt: number, vel: Vector3, ground, now: number): Vector3
	local M = Config.Move
	local n = ground.normal
	local v = Util.projectOnPlane(vel, n)
	local speed = v.Magnitude
	local dir = (speed > 0.01) and (v / speed) or Vector3.zero
	local wishDir, wishMag = self:_wishOnPlane(n)
	local run = M.RunSpeed
	if self.crouching then
		run *= 0.5
	end
	-- 원칙: 유저의 명시적 입력 > 모멘텀 유지 > 자동 보조
	local aligned = false -- 입력과 진행 방향이 같은 쪽일 때만 모멘텀/경사 가속을 적용
	if wishMag > 0.05 then
		local target = run * wishMag * self:_directionFactor()
		local braking = false
		if speed < 0.5 then
			dir = wishDir
			aligned = true
		else
			local angle = math.deg(math.acos(math.clamp(dir:Dot(wishDir), -1, 1)))
			if angle > M.ReverseAngle then
				-- 반대 방향 입력: 가속 없이 강하게 제동(모멘텀 포함) → 낮아지면 즉시 방향 전환
				braking = true
				speed = math.max(speed - M.BrakeDecel * dt, 0)
				if speed < M.ReverseFlipSpeed then
					dir = wishDir
					braking = false
					aligned = true
				end
			else
				dir = Util.rotateTowards(dir, wishDir, math.rad(M.TurnRate) * dt)
				aligned = dir:Dot(wishDir) > 0.5
			end
		end
		if not braking then
			if speed < target then
				speed = math.min(speed + M.Accel * dt, target)
			elseif speed > run then
				if now > self.landingGraceUntil then
					speed = math.max(speed - Config.Momentum.DecayGround * dt, math.max(target, run))
				end
			elseif speed > target then
				speed = math.max(speed - M.StopDecel * dt, target)
			end
		end
	else
		-- 입력 없음: 정지 마찰 (걸을 수 있는 경사면에서도 그 자리에 섬, 경사 가속 없음)
		speed = math.max(speed - M.StopDecel * dt, 0)
		if speed < M.StandStillSpeed then
			speed = 0
		end
	end
	-- 경사: 입력 방향으로 달릴 때만 내리막 가속 / 오르막 감속 (오르막 최소 속도도 같은 조건)
	if aligned and speed > 0.5 and math.abs(dir.Y) > 0.02 then
		speed += -dir.Y * self.gravity * Config.Slope.RunGravity * dt
		speed = math.max(speed, run * Config.Slope.UphillMinFactor * wishMag)
	end
	speed = math.clamp(speed, 0, Config.Momentum.MaxSpeed)
	dir = Util.safeUnit(Util.projectOnPlane(dir, n))
	return dir * speed
end

function Controller:_slidePhysics(dt: number, vel: Vector3, ground): Vector3
	local S = Config.Slide
	local n = ground.normal
	local run = Config.Move.RunSpeed
	local v = Util.projectOnPlane(vel, n)
	v += Util.projectOnPlane(Vector3.new(0, -self.gravity, 0), n) * (S.GravityScale * dt)
	local speed = v.Magnitude
	local dir = (speed > 0.01) and (v / speed) or self:GetIntentDirection()
	if speed > run then
		speed = math.max(speed - (S.Friction + S.Drag * (speed - run)) * dt, run)
	end
	local wishDir, wishMag = self:_wishOnPlane(n)
	if wishMag > 0.1 and dir:Dot(wishDir) > -0.3 then
		dir = Util.rotateTowards(dir, wishDir, math.rad(S.SteerRate) * wishMag * dt)
	end
	if wishMag > 0.3 then
		speed = math.max(speed, run * S.MinSpeedFactor * wishMag)
	end
	speed = math.min(speed, S.MaxSpeed)
	return Util.safeUnit(Util.projectOnPlane(dir, n)) * speed
end

function Controller:_airPhysics(dt: number, vel: Vector3, now: number): Vector3
	local A = Config.Air
	local run = Config.Move.RunSpeed
	local h = flat(vel)
	local speed = h.Magnitude
	local dir = (speed > 0.01) and (h / speed) or Vector3.zero
	local wish = self.moveInput
	-- 월점프 직후에는 벽 쪽으로 다시 꺾이지 않게
	if now < self.airSteerLockUntil and self.airSteerLockNormal then
		local n = self.airSteerLockNormal
		local into = -wish:Dot(n)
		if into > 0 then
			wish += n * into
		end
	end
	local wishMag = math.min(wish.Magnitude, 1)
	if wishMag > 0.05 then
		local wishDir = wish.Unit
		local target = run * wishMag * self:_directionFactor()
		local braking = false
		if speed < 0.5 then
			dir = wishDir
		else
			local angle = math.deg(math.acos(math.clamp(dir:Dot(wishDir), -1, 1)))
			if angle > A.ReverseAngle then
				-- 공중 반대 입력: 가속 없이 제동 → 낮아지면 방향 전환
				braking = true
				speed = math.max(speed - A.ReverseBrake * dt, 0)
				if speed < 4 then
					dir = wishDir
					braking = false
				end
			else
				dir = Util.rotateTowards(dir, wishDir, math.rad(A.TurnRate) * dt)
			end
		end
		if speed < target and not braking then
			speed = math.min(speed + A.Accel * dt, target)
		end
	end
	if speed > run then
		speed = math.max(speed - Config.Momentum.DecayAir * dt, run)
	end
	speed = math.min(speed, Config.Momentum.MaxSpeed)
	local vy = vel.Y
	if vy < 0 then
		vy -= self.gravity * (A.FallGravityMultiplier - 1) * dt
	end
	vy = math.max(vy, -A.MaxFallSpeed)
	return dir * speed + UP * vy
end

-- 좁은 길 "밸런스 모드" ------------------------------------------------------------
-- 원칙: 보조는 유저 의도를 돕기만 하고 이기지 않는다.
--  · 입력이 길 방향(앞/뒤) 쪽이면 입력 자체를 중심선 위 목표점으로 정렬 (pure pursuit)
--  · 가장자리를 넘어갈 옞 이동은 차단 (속도 크기는 유지)
--  · 유저가 길 밖(측면)을 정면으로 향하고 누르면 보조 해제 → 떨어질 수 있음

-- 중심선(점 목록)에서 pos에 가장 가까운 지점 → 구간/접선/오른쪽/폭, 그리고 옞 오프셋(오른쪽 +)
local function pathLocate(path, pos: Vector3)
	local pts = path.points
	local p = flat(pos)
	if #pts == 1 then
		local pt = pts[1]
		local right = pt.dir:Cross(UP)
		return { seg = 1, q = flat(pt.pos), tangent = pt.dir, right = right, width = pt.width }, (p - flat(pt.pos)):Dot(right)
	end
	local best, bestD = nil, math.huge
	for i = 1, #pts - 1 do
		local a, b = flat(pts[i].pos), flat(pts[i + 1].pos)
		local ab = b - a
		local len2 = ab:Dot(ab)
		if len2 > 1e-4 then
			local t = math.clamp((p - a):Dot(ab) / len2, 0, 1)
			local q = a + ab * t
			local d = (p - q).Magnitude
			if d < bestD then
				bestD = d
				local tangent = ab.Unit
				best = { seg = i, q = q, tangent = tangent, right = tangent:Cross(UP), width = pts[i].width + (pts[i + 1].width - pts[i].width) * t }
			end
		end
	end
	if not best then
		return nil, 0
	end
	return best, (p - best.q):Dot(best.right)
end

-- 중심선을 따라 loc에서 L만큼 앞의 점 (끝을 넘으면 마지막 방향으로 연장)
local function pathWalk(path, loc, L: number): Vector3
	local pts = path.points
	if #pts == 1 then
		return loc.q + loc.tangent * L
	end
	local pos = loc.q
	local i = loc.seg
	local remaining = L
	while true do
		local b = flat(pts[i + 1].pos)
		local d = (b - pos).Magnitude
		if remaining <= d then
			return pos + Util.safeUnit(b - pos) * remaining
		end
		remaining -= d
		pos = b
		if i + 1 >= #pts then
			local lastDir = Util.safeUnit(flat(pts[#pts].pos) - flat(pts[#pts - 1].pos))
			return pos + lastDir * remaining
		end
		i += 1
	end
end

function Controller:_updateNarrowPath(now: number)
	local N = Config.Narrow
	if not N.Enabled then
		self.narrowPath = nil
		return
	end
	if not (self.grounded and (self.state == "Ground" or self.state == "Slide")) then
		-- 공중: 직전 경로를 잠시 유지 (작은 점프 후 다시 길 위로 착지하도록)
		local path = self.narrowPath
		if path and now - path.time > N.AirHoldTime then
			self.narrowPath = nil
		end
		return
	end
	if now - self.lastNarrowProbe < 1 / N.ProbeRate then
		return
	end
	self.lastNarrowProbe = now
	local h = flat(self.velocity)
	local wish = self.moveInput
	local dir
	if wish.Magnitude > 0.1 then
		dir = wish.Unit
		-- 이미 길을 따라 달리는 중이면 진행 방향 기준 (입력이 조금 틀어져도 길을 놓치지 않게)
		if h.Magnitude > 4 and h.Unit:Dot(dir) > 0.5 then
			dir = h.Unit
		end
	elseif h.Magnitude > 2 then
		dir = h.Unit
	else
		dir = self:GetIntentDirection()
	end
	local path = self.collision:ProbeNarrowPath(self.root.Position, self:GetFeetY(), dir, N.MaxWidth, h.Magnitude, self:DrawTime(false))
	if path then
		path.time = now
	end
	self.narrowPath = path
end

-- 입력 정렬 (물리 계산 전)
function Controller:_applyNarrowWish(now: number)
	self.narrowActive = false
	self.narrowLoc = nil
	local path = self.narrowPath
	if not path then
		return
	end
	local N = Config.Narrow
	local loc, offset = pathLocate(path, self.root.Position)
	if not loc then
		return
	end
	local wish = self.moveInput
	local mag = wish.Magnitude
	if mag > 0.1 then
		local along = (wish / mag):Dot(loc.tangent)
		if math.deg(math.acos(math.clamp(math.abs(along), 0, 1))) > N.ReleaseAngle then
			self.narrowReleasedAt = now -- 측면을 정면으로 향하고 누름: 보조 해제 (떨어질 수 있음)
			return
		end
		local speed = flat(self.velocity).Magnitude
		local L = math.clamp(speed * N.PursuitTime, N.PursuitMin, N.PursuitMax)
		local target = (along >= 0) and pathWalk(path, loc, L) or (loc.q - loc.tangent * L)
		local desired = Util.safeUnit(target - flat(self.root.Position))
		if desired.Magnitude > 0.5 then
			self.moveInput = desired * mag
		end
		if DebugDraw.Enabled then
			DebugDraw.Point(Vector3.new(target.X, self:GetFeetY() + 0.4, target.Z), DebugDraw.Colors.Info, Config.Debug.DrawDuration * 0.3, 0.45)
		end
	end
	self.narrowActive = true
	self.narrowLoc = { offset = offset, width = loc.width, right = loc.right, tangent = loc.tangent }
end

-- 가장자리 차단 (물리 계산 후): 곧 가장자리를 넘을 옞 이동은 막고, 이미 넘었으면 안쪽으로 되돌림
function Controller:_narrowEdgeGuard(dt: number, v: Vector3): Vector3
	local loc = self.narrowLoc
	if not (self.narrowActive and loc) then
		return v
	end
	local N = Config.Narrow
	local h = flat(v)
	local speed = h.Magnitude
	if speed < 0.2 then
		return v
	end
	local right = loc.right
	local lat = h:Dot(right)
	local limit = math.max(loc.width * 0.5 - N.EdgeMargin, 0.05)
	local newLat = lat
	local predicted = loc.offset + lat * N.EdgeLookTime
	if math.abs(predicted) > limit and lat * predicted > 0 then
		local side = (predicted > 0) and 1 or -1
		local allowed = (side * limit - loc.offset) / N.EdgeLookTime
		if side > 0 then
			newLat = math.min(lat, math.max(allowed, 0))
		else
			newLat = math.max(lat, math.min(allowed, 0))
		end
	end
	if math.abs(loc.offset) > limit then
		local back = math.min((math.abs(loc.offset) - limit) * N.EdgePush, N.MaxPull)
		newLat -= math.sign(loc.offset) * back
	end
	if math.abs(newLat - lat) < 1e-3 then
		return v
	end
	local forward = h - right * lat
	local nh = forward + right * newLat
	if forward.Magnitude > speed * 0.3 then
		nh = Util.safeUnit(nh) * speed -- 속도 크기 유지 (막힌 옞 성분은 진행 방향으로)
	end
	return Vector3.new(nh.X, v.Y, nh.Z)
end

------------------------------------------------------------------------------------
-- 충돌: 진행 방향 예측(스텝업 / 자동 볼트·맨틀) + Collide & Slide
------------------------------------------------------------------------------------
function Controller:_forwardProbe(dt: number, v: Vector3, now: number): Vector3
	if not self.bodyCollision then
		return v
	end
	local h = flat(v)
	local speed = h.Magnitude
	if speed < 4 then
		return v
	end
	local dir = h / speed
	local pos = self.root.Position
	local feetY = self:GetFeetY()
	local r = Config.Collision.CapsuleRadius
	local lead = math.max(Config.StepUp.LeadTime, Config.Scan.AutoLeadTime)
	local dist = r + 0.6 + speed * lead
	local debug = self:DrawTime(false)
	local cosWalk = Collision.cosMaxWalk()
	local capsuleHit = self.collision:SweepCapsule(pos, dir, dist, debug, self.capsuleUpper, self.capsuleLower)
	-- 캡슐 아래(발~허리) 낮은 턱은 무릎 높이 레이로 감지
	-- (레이/스위프 시작점이 지형 속이면 그 파트를 무시하고 뒤의 숨은 면을 맞히므로 결과를 버림)
	local kneeOrigin = Vector3.new(pos.X, feetY + 1.25, pos.Z)
	local kneeHit = nil
	if not self.collision:PointBlocked(kneeOrigin) then
		kneeHit = self.collision:Ray(kneeOrigin, dir * dist, debug)
	end
	local candidate, candidateDist = nil, math.huge
	if capsuleHit and capsuleHit.Normal.Y < cosWalk
		and not self.collision:CapsuleBlocked(pos, 0.98, nil, self.capsuleUpper, self.capsuleLower)
	then
		candidate, candidateDist = capsuleHit, capsuleHit.Distance
	end
	if kneeHit and kneeHit.Normal.Y < cosWalk and kneeHit.Distance - r < candidateDist then
		candidate, candidateDist = kneeHit, math.max(kneeHit.Distance - r, 0)
	end
	if not candidate then
		return v
	end
	local nFlat = Util.safeUnit(flat(candidate.Normal))
	local incidence = (nFlat.Magnitude > 0.5) and -dir:Dot(nFlat) or 1
	if incidence < 0.35 then
		return v -- 비스듬한 충돌은 미끄러지기로 충분
	end

	-- 1) 턱/계단 (지상): 거의 수직인 면만 턱으로 인정 (걸을 수 있는/급경사 면은 지면·벽으로 처리)
	local S = Config.StepUp
	if S.Enabled and self.grounded and candidate.Normal.Y < S.MaxFaceNormalY and candidate.Position.Y > feetY + 0.15 then
		local top, height = self.collision:FindStepTop(candidate.Position, dir, feetY, S.MaxHeight, debug)
		if top then
			-- 얇은 장애물은 볼트, 충분히 높은 두꺼운 턱은 맨틀 (판단은 Parkour)
			if height > 0.9 and self.parkour:TryAutoTraverse(dir, v, true, candidateDist + r + 0.6) then
				return self.parkour:StepTraverse(dt)
			end
			if height < S.HopMinHeight then
				return v -- 낮은 턱/계단: 캡슐이 그 위를 지나가고 지면 추종이 부드럽게 올려 줌
			end
			if candidateDist / speed > S.LeadTime then
				return v -- 아직 멀다: 충분히 가까워지면 들어 올림
			end
			local standRoot = Vector3.new(pos.X, top.Y + self:GetBaseStandHeight() + 0.05, pos.Z) + dir * math.min(candidateDist + 0.8, dist)
			if not self.collision:CapsuleBlocked(standRoot, 0.9, debug) then
				local rise = top.Y + self:GetStandHeight() - pos.Y
				if rise > 0.15 then
					local t = math.max(candidateDist / speed, 1 / 60)
					local vy = math.clamp(rise / t + self.gravity * t * 0.5, Config.StepUp.MinRiseSpeed, Config.StepUp.MaxRiseSpeed)
					return self:_stepUp(v, vy, now)
				end
			end
		end
	end

	-- 2) 정면 충돌 예정: 자동 볼트/맨틀
	if incidence > 0.55 then
		if self.parkour:TryAutoTraverse(dir, v, true, candidateDist + r + 0.6) then
			return self.parkour:StepTraverse(dt)
		end
		-- 3) 넘을 수 없는 정면 장애물(기둥/치케인): 부딪히기 전에 미리 옆으로 비켜감 (속도 유지)
		local C = Config.Collision
		if C.CornerNudge and C.EarlyAvoid and not (candidate.Instance == self.nudgeFailInstance and os.clock() < self.nudgeFailUntil) then
			local side = self.moveInput:Dot(dir:Cross(UP))
			local offset = self.collision:FindCornerNudge(pos, dir, candidateDist, debug, side, self.capsuleUpper, self.capsuleLower)
			if offset then
				local t = math.max(candidateDist / speed, dt * 2)
				local lateral = offset / t
				local maxLateral = speed * C.AvoidMaxLateral
				if lateral.Magnitude > maxLateral then
					lateral = lateral.Unit * maxLateral
				end
				local nh = Util.safeUnit(h + lateral) * speed
				return Vector3.new(nh.X, v.Y, nh.Z)
			end
			self.nudgeFailInstance = candidate.Instance
			self.nudgeFailUntil = os.clock() + 0.05
		end
	end
	return v
end

function Controller:_stepUp(v: Vector3, vy: number, now: number): Vector3
	if v.Y >= vy then
		return v
	end
	self.dbgStepUpAt = now
	self.dbgStepUpVy = vy
	self.lastJumpTime = now - 0.04 -- 짧게 지면 스낵 방지
	self.grounded = false
	if self.state == "Ground" or self.state == "Slide" then
		self.state = "Air"
	end
	self.landingGraceUntil = now + 0.3 -- 스텝 중/직후 감속 없음
	return Vector3.new(v.X, vy, v.Z)
end

-- 예측 Collide & Slide: 부딪히기 전에 벽면을 따라 미끄러지도록 속도를 돌린다.
-- 감속 = HeadOnLoss × (정면도)^LossExponent → 비스듬한 충돌은 거의 0, 정면 충돌만 크게
function Controller:_collideAndSlide(dt: number, v: Vector3): Vector3
	if not self.bodyCollision then
		return v
	end
	local C = Config.Collision
	local h = flat(v)
	local speed = h.Magnitude
	if speed < 3 then
		return v
	end
	local dir = h / speed
	local pos = self.root.Position
	local cosWalk = Collision.cosMaxWalk()
	local debug = self:DrawTime(false)
	for _ = 1, C.Iterations do
		local dist = speed * (C.Lookahead + dt) + C.Skin
		local hit = self.collision:SweepCapsule(pos, dir, dist, debug, self.capsuleUpper, self.capsuleLower)
		if not hit or hit.Normal.Y >= cosWalk then
			break
		end
		-- 위쪽 구만 걸리는 낮은 천장/틈: 몸을 낮춰 그대로 통과 (지면에 닿으면 슬라이드로 이어짐)
		if Config.Slide.SlideUnder and self.capsuleUpper > 0.05 then
			-- 공중이면 닿을 때까지 떨어지는 높이를 반영
			local drop = 0
			if not self.grounded then
				local tc = hit.Distance / speed
				drop = math.min(v.Y * tc - 0.5 * self.gravity * tc * tc, 0)
			end
			local duckOffset = self.grounded and 0 or -1
			if not self.collision:SweepCapsule(pos + UP * drop, dir, dist, nil, duckOffset, duckOffset) then
				self.duckUntil = os.clock() + 0.3
				self:_setCapsuleMode(self.grounded and "low" or "duck")
				break
			end
		end
		local nFlat = Util.safeUnit(flat(hit.Normal))
		if nFlat.Magnitude < 0.5 then
			break
		end
		local incidence = -dir:Dot(nFlat)
		if incidence <= 0.01 then
			break
		end
		-- 정면에 가까우면 먼저 모서리 비켜가기 시도 (속도 유지)
		if incidence > 0.6 and C.CornerNudge and not (hit.Instance == self.nudgeFailInstance and os.clock() < self.nudgeFailUntil) then
			local side = self.moveInput:Dot(dir:Cross(UP)) -- 플레이어가 누른 좌우 쪽을 우선
			local offset = self.collision:FindCornerNudge(pos, dir, hit.Distance, debug, side, self.capsuleUpper, self.capsuleLower)
			if not offset then
				-- 비켜갈 곳이 없는 벽: 잠시 재검사 생략 (연속 쿼리 방지)
				self.nudgeFailInstance = hit.Instance
				self.nudgeFailUntil = os.clock() + 0.05
			end
			if offset then
				local t = math.max(hit.Distance / speed, dt * 2)
				local lateral = offset / t
				if lateral.Magnitude > speed * 0.7 then
					lateral = lateral.Unit * speed * 0.7
				end
				h = Util.safeUnit(h + lateral) * speed
				return Vector3.new(h.X, v.Y, h.Z)
			end
		end
		local tangent = h - nFlat * h:Dot(nFlat)
		-- 감속 정면도: 플레이어가 벽을 따라가려는 경우(카메라/입력이 벽과 나란함)에는 입력 기준으로 완화
		-- → 모퉁이를 늦게 돌아도 벽을 타고 그대로 돌아 나감, 벽을 향해 누르고 있을 때만 크게 감속
		local lossIncidence = incidence
		local wishMag = self.moveInput.Magnitude
		if wishMag > 0.2 then
			lossIncidence = math.min(incidence, math.max(-(self.moveInput / wishMag):Dot(nFlat), 0))
		end
		-- 정면으로 향하고 있어도 충돌 직전 프레임까지는 감속하지 않음 (마지막 순간 방향 전환 허용)
		if lossIncidence > 0.6 and hit.Distance > speed * dt * 1.5 + C.Skin then
			break
		end
		local keep = 1 - C.HeadOnLoss * (lossIncidence ^ C.LossExponent)
		if tangent.Magnitude < 0.05 * speed then
			-- 완전 정면: 입력의 좌우 성분으로 미끄러질 방향을 고름
			local side = self.moveInput - nFlat * self.moveInput:Dot(nFlat)
			if side.Magnitude > 0.2 then
				tangent = side
			elseif hit.Normal.Y > 0.2 then
				h = Vector3.zero -- 걸을 수 없는 급경사를 정면으로 밀면 타고 오르지 않게 멈춤
				break
			else
				h = h * (1 - C.HeadOnLoss)
				break
			end
		end
		dir = tangent.Unit
		speed *= keep
		h = dir * speed
	end
	return Vector3.new(h.X, v.Y, h.Z)
end

------------------------------------------------------------------------------------
-- 회전 / 포즈 / 복제
------------------------------------------------------------------------------------
function Controller:_updateFacing(dt: number)
	if not Config.General.FaceCamera then
		return
	end
	local root = self.root
	local look = flat(Workspace.CurrentCamera.CFrame.LookVector)
	if look.Magnitude < 0.05 then
		return
	end
	look = look.Unit
	local targetYaw = math.atan2(-look.X, -look.Z)
	local _, currentYaw = root.CFrame:ToEulerAnglesYXZ()
	local yaw = currentYaw + Util.angleDelta(currentYaw, targetYaw) * (1 - math.exp(-Config.General.TurnSpeed * dt))
	root.CFrame = CFrame.new(root.Position) * CFrame.Angles(0, yaw, 0)
end

function Controller:_updatePoseAndReplication(now: number, hs: number)
	local st = self.state
	local pose = "None"
	if st == "Slide" then
		pose = "Slide"
	elseif st == "Traverse" then
		pose = (self.traverseKind == "vault") and "Vault" or "Mantle"
	elseif st == "WallRun" then
		pose = (self.wallSide == "R") and "WallRunR" or "WallRunL"
	elseif st == "Ability" and self.override and self.override.poseName then
		pose = self.override.poseName
	elseif self.crouching and self.grounded then
		pose = "Crouch"
	elseif st == "Ground" and self.grounded and self.narrowActive and self.narrowLoc then
		pose = "Balance"
	end
	local poseTarget = (pose == "Grapple" and self.override) and self.override:GetPoseTarget() or nil
	-- 애니메이션은 이동을 따라감: 매 프레임 이동 상태를 포즈 레이어에 전달
	local cam = Workspace.CurrentCamera
	self.poses:SetLocalContext({
		pose = pose,
		state = st,
		grounded = self.grounded,
		groundY = (self.grounded and self.ground) and self.ground.position.Y or nil,
		velocity = self.velocity,
		speed = hs,
		camLook = cam and cam.CFrame.LookVector or nil,
		grappleTarget = poseTarget,
		traverse = self.parkour:GetTraverseInfo(),
		wallNormal = self.wallNormal,
		narrow = pose == "Balance",
	})

	local replicated = pose
	if self.pulseState and now < self.pulseUntil then
		replicated = self.pulseState
	end
	if replicated ~= self.lastReplicated then
		self.lastReplicated = replicated
		self:_replicate("S", replicated)
	end
	if st ~= self.lastStateSignal then
		local old = self.lastStateSignal
		self.lastStateSignal = st
		self.StateChanged:Fire(st, old)
		self:DebugEvent("state " .. tostring(old) .. " -> " .. st)
	end
end

------------------------------------------------------------------------------------
-- 렌더 단계: 카메라 연출 / HUD / 효과 / 디버그 패널
------------------------------------------------------------------------------------
function Controller:_renderStep(dt: number)
	local alive = self:IsAlive()
	local v = alive and self.root.AssemblyLinearVelocity or Vector3.zero
	local hs = flat(v).Magnitude
	if self.activeModule then
		self.activeModule:Update(dt)
	end
	local aim = nil
	if alive and self.activeModule then
		aim = self.activeModule:GetAimState()
	end
	if os.clock() - self.lastAwardTime > Config.Momentum.ChainWindow then
		self.chain = 0
	end
	local info = {
		speed = hs,
		speed3 = v.Magnitude,
		velocity = v,
		state = self.state,
		crouching = self.crouching,
		sliding = self.state == "Slide",
		grounded = self.grounded,
		hipHeight = self.humanoid and self.humanoid.HipHeight or 0,
		alive = alive,
		freeCursor = self.input.freeCursor,
		abilityName = self.override and self.override.name or nil,
		wallNormal = self.wallNormal,
		traverseKind = self.traverseKind,
		module = self.activeModule and self.activeModule:GetHUDInfo() or nil,
		grappleAim = aim,
		chain = self.chain,
		runSpeed = Config.Move.RunSpeed,
		maxSpeed = Config.Momentum.MaxSpeed,
		drawEnabled = DebugDraw.Enabled,
	}
	if alive then
		local fovInfo = table.clone(info)
		fovInfo.speed = math.max(hs, v.Magnitude * 0.8)
		self.cameraFX:Update(dt, fovInfo)
	end
	self.effects:Update(dt, info)
	self.hud:Update(dt, info)
	self.debugPanel:Update(dt, info)
end

function Controller:Destroy()
	RunService:UnbindFromRenderStep(RENDER_STEP)
	RunService:UnbindFromRenderStep(RENDER_CAMERA)
	self:_restoreHumanoid()
	self:_cleanupCharacter()
	self.input:Destroy()
	self.poses:Destroy()
	self.cameraFX:Destroy()
	self.effects:Destroy()
	self.hud:Destroy()
	self.debugPanel:Destroy()
	self.localFolder:Destroy()
	singleton = nil
end

return Controller
