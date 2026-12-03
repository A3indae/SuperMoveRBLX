--[[
	DynamicMovement / Mobility / Grapple
	갈고리를 벽에 부착해 강하게 끌려가며 가속합니다.
	기본 쿨타임 2초(갈고리 해제 시점부터), 벽을 빗맞으면 1초.

	조작
		Q           : 발사 (화면 중앙 조준) / 부착 중 다시 누르면 해제
		점프(부착 중) : 위로 튀어오르며 해제 (관성 유지 → 슬링샷)
		웅크리기   : 즉시 해제
	자동 처리
		줄이 지형에 가려지거나, 막혀 멈추거나, 최대 시간이 지나면 관성을 유지한 채 해제
		벽 턱 근처에 도착하면 자동으로 올라서기(맨틀)
	자동 락온 (LockOn)
		조준점 주변을 부채꼴 레이로 훑어 실제 표면 후보 + "GrapplePoint" 태그 지점을 모으고,
		조준점과의 각도 · 거리 · 높이 · 진행 방향 · 면의 방향으로 점수를 매겨 시야가 확보된 최고 점수 지점에 락온.
		현재 대상에는 유지 보너스(스티키)를 주고, 더 좋은 후보가 일정 시간 유지돼야 교체 → 프레임마다 튀지 않음.
		화면에 락온 마커(거리, 턱 여부 ▲, 쿨타임) 표시. 대상이 없으면 기존처럼 화면 중앙 조준.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local Root = script.Parent.Parent
local Config = require(Root.Config)
local Util = require(Root.Util)
local Base = require(script.Parent.MobilityBase)

local Grapple = setmetatable({}, { __index = Base })
Grapple.__index = Grapple

local ROPE_COLOR = Color3.fromRGB(120, 220, 255)
local LEDGE_COLOR = Color3.fromRGB(120, 255, 160)
local COOLDOWN_COLOR = Color3.fromRGB(150, 150, 160)

-- 락온 탐색 부채꼴: 조준점 기준 { 각도(도), 레이 수 } → 카메라 공간 오프셋(tan)
local FAN_RINGS = { { 0, 1 }, { 2.5, 8 }, { 6, 8 }, { 11, 12 }, { 17, 12 } }
local FAN = {}
for _, ring in ipairs(FAN_RINGS) do
	local ang, count = ring[1], ring[2]
	for i = 1, count do
		local a = (i - 1) / count * math.pi * 2 + ang * 0.37
		table.insert(FAN, Vector2.new(math.cos(a), math.sin(a)) * math.tan(math.rad(ang)))
	end
end

function Grapple.new(controller, config)
	local self = setmetatable(Base.new(controller, config, "Grapple"), Grapple)
	self.phase = "Idle" -- Idle | Firing | Attached | Retract
	self.poseName = "Grapple"
	self.phaseT = 0
	self.aimCache = false
	self.aimCheckAt = 0
	return self
end

-- 시각 효과 ---------------------------------------------------------------------
function Grapple:_ensureVisual()
	if self.hook and self.hook.Parent then
		return
	end
	local c = self.controller
	local hook = Instance.new("Part")
	hook.Name = "DM_GrappleHook"
	hook.Size = Vector3.new(0.45, 0.45, 0.9)
	hook.Material = Enum.Material.Neon
	hook.Color = ROPE_COLOR
	hook.Anchored = true
	hook.CanCollide = false
	hook.CanQuery = false
	hook.CanTouch = false
	hook.CastShadow = false
	hook.Transparency = 1
	hook.Parent = c.localFolder
	local att = Instance.new("Attachment")
	att.Name = "RopeEnd"
	att.Parent = hook
	local beam = Instance.new("Beam")
	beam.Name = "Rope"
	beam.Attachment1 = att
	beam.Width0 = 0.14
	beam.Width1 = 0.1
	beam.Color = ColorSequence.new(ROPE_COLOR)
	beam.LightEmission = 0.6
	beam.Segments = 16
	beam.FaceCamera = true
	beam.Transparency = NumberSequence.new(0.1)
	beam.Enabled = false
	beam.Parent = hook
	self.hook, self.beam = hook, beam
end

function Grapple:_handAttachment(): Attachment?
	local ch = self.controller.character
	local arm = ch and ch:FindFirstChild("Left Arm")
	return arm and arm:FindFirstChild("LeftGripAttachment") or nil
end

function Grapple:_handPos(): Vector3
	local att = self:_handAttachment()
	if att then
		return att.WorldPosition
	end
	local root = self.controller.root
	return root and root.Position or Vector3.zero
end

function Grapple:_hide()
	self.phase = "Idle"
	if self.hook then
		self.hook.Transparency = 1
		self.beam.Enabled = false
	end
end

function Grapple:_startRetract()
	self.phase = "Retract"
	self.phaseT = 0
	self.retractFrom = self.hook and self.hook.Position or self:_handPos()
end

-- 조준 ------------------------------------------------------------------------
function Grapple:_valid(hit): boolean
	local inst = hit.Instance
	if not inst or inst:GetAttribute("NoGrapple") then
		return false
	end
	if not self.config.GrappleCharacters then
		local model = inst:FindFirstAncestorOfClass("Model")
		if model and model:FindFirstChildOfClass("Humanoid") then
			return false
		end
	end
	return true
end

function Grapple:_aim()
	local c = self.controller
	local cam = workspace.CurrentCamera
	if not (cam and c.root) then
		return nil
	end
	local cf = cam.CFrame
	local dir = cf.LookVector
	local rootPos = c.root.Position
	-- 카메라와 캐릭터 사이의 물체는 무시 (3인칭에서 뒤쪽 물체에 걸리는 것 방지)
	local skip = math.max((rootPos - cf.Position):Dot(dir) - 1.5, 0)
	local origin = cf.Position + dir * skip
	local range = self.config.Range
	local hit = c.collision:Raycast(origin, dir * (range + 2))
	if not (hit and self:_valid(hit)) then
		-- 조준 보정: 살짝 빗나간 경우 구체 캐스트로 재시도
		hit = c.collision:Spherecast(origin, self.config.AimAssistRadius, dir * (range + 2))
		if hit and not self:_valid(hit) then
			hit = nil
		end
	end
	if hit and (hit.Position - rootPos).Magnitude <= range + 1 then
		return hit
	end
	return nil
end

-- 락온 -----------------------------------------------------------------------
function Grapple:_lockPos(lock): Vector3?
	if not lock then
		return nil
	end
	if lock.part then
		if not lock.part.Parent then
			return nil
		end
		return lock.part.CFrame:PointToWorldSpace(lock.offset)
	end
	return lock.pos
end

-- 줄이 닿는지 (손 → 지점 사이가 비어 있거나 그 지점의 파트에 맞음)
function Grapple:_lineOfSight(pos: Vector3, part: Instance?): boolean
	local from = self:_handPos()
	local d = pos - from
	if d.Magnitude < 1 then
		return true
	end
	local hit = Workspace:Raycast(from, d, self.controller.collision.rayParams)
	return hit == nil or hit.Instance == part or (hit.Position - pos).Magnitude < 1.5
end

function Grapple:_scoreCandidate(pos: Vector3, cand, cf: CFrame, rootPos: Vector3, vel: Vector3): number?
	local cfg = self.config
	local toCam = pos - cf.Position
	if toCam.Magnitude < 1e-3 then
		return nil
	end
	local ang = math.deg(math.acos(math.clamp(toCam.Unit:Dot(cf.LookVector), -1, 1)))
	if ang > cfg.LockOnMaxAngle then
		return nil
	end
	local rel = pos - rootPos
	local dist = rel.Magnitude
	if dist > cfg.Range or dist < cfg.LockOnMinDistance then
		return nil
	end
	local sAim = 1 - ang / cfg.LockOnMaxAngle -- 화면 조준점에 가까울수록
	local sDist = 1 - math.clamp(math.abs(dist - cfg.LockOnIdealDistance) / cfg.Range, 0, 1) -- 적당한 거리
	local sHeight = math.clamp(rel.Y / 30, -0.5, 1) -- 위쪽 지점(끌어올리기/스윙에 유리)
	local hv = Vector3.new(vel.X, 0, vel.Z)
	local relFlat = Vector3.new(rel.X, 0, rel.Z)
	local sMove = 0 -- 가려는 방향(진행 방향) 쪽
	if hv.Magnitude > 10 and relFlat.Magnitude > 1 then
		sMove = hv.Unit:Dot(relFlat.Unit)
	end
	local sFace = 0.5 -- 플레이어를 향한 면
	if cand.normal then
		sFace = math.clamp(cand.normal:Dot(-rel.Unit), 0, 1)
	end
	return cfg.LockOnWeightAim * sAim
		+ cfg.LockOnWeightDistance * sDist
		+ cfg.LockOnWeightHeight * sHeight
		+ cfg.LockOnWeightMove * sMove
		+ cfg.LockOnWeightFacing * sFace
		+ (cand.tagged and cfg.LockOnTaggedBonus or 0)
end

function Grapple:_setLock(cand, now: number)
	local part = cand.part
	local lock = {
		part = part,
		offset = part and part.CFrame:PointToObjectSpace(cand.pos) or nil,
		pos = cand.pos,
		normal = cand.normal,
		tagged = cand.tagged,
		acquiredAt = now,
		losAt = now,
	}
	-- 표시용: 부착하면 위로 올라서는 턱이 있는지
	if cand.normal and math.abs(cand.normal.Y) < 0.6 then
		lock.ledge = self.controller.collision:FindLedgeAbove(cand.pos, cand.normal, self.config.LedgeAssistHeight) ~= nil
	end
	self.lock = lock
	self.pending = nil
	self.markerPulse = 1
end

function Grapple:_scanLockOn(cam: Camera, now: number)
	local c = self.controller
	local cfg = self.config
	local cf = cam.CFrame
	local look = cf.LookVector
	local rootPos = c.root.Position
	local range = cfg.Range
	local skip = math.max((rootPos - cf.Position):Dot(look) - 1.5, 0)
	local params = c.collision.rayParams
	local cands = {}
	-- 1) 레벨에 배치한 갈고리 지점 (태그)
	for _, inst in ipairs(CollectionService:GetTagged(cfg.LockOnTag)) do
		local pos, part
		if inst:IsA("Attachment") then
			pos, part = inst.WorldPosition, inst.Parent
		elseif inst:IsA("BasePart") then
			pos, part = inst.Position, inst
		end
		if pos and part and part:IsA("BasePart") and (pos - rootPos).Magnitude <= range then
			table.insert(cands, { pos = pos, part = part, tagged = true })
		end
	end
	-- 2) 조준점 주변 부채꼴 레이 (실제 표면 후보)
	for _, o in ipairs(FAN) do
		local dir = (look + cf.RightVector * o.X + cf.UpVector * o.Y).Unit
		local hit = Workspace:Raycast(cf.Position + dir * skip, dir * (range + 6), params)
		if hit and self:_valid(hit) and (hit.Position - rootPos).Magnitude <= range then
			table.insert(cands, { pos = hit.Position, part = hit.Instance, normal = hit.Normal })
		end
	end
	local vel = c:GetVelocity()
	local scored = {}
	for _, cand in ipairs(cands) do
		local s = self:_scoreCandidate(cand.pos, cand, cf, rootPos, vel)
		if s then
			table.insert(scored, { cand = cand, score = s })
		end
	end
	table.sort(scored, function(a, b)
		return a.score > b.score
	end)
	-- 줄이 닿는지는 상위 몇 개만 검사
	local best = nil
	for i = 1, math.min(#scored, 4) do
		if self:_lineOfSight(scored[i].cand.pos, scored[i].cand.part) then
			best = scored[i]
			break
		end
	end
	-- 현재 대상 재평가 (스티키: 유지 보너스)
	local cur = self.lock
	local curPos = self:_lockPos(cur)
	local curScore = nil
	if cur and curPos then
		local s = self:_scoreCandidate(curPos, cur, cf, rootPos, vel)
		if s then
			if now - cur.losAt > 0.1 then
				if self:_lineOfSight(curPos, cur.part) then
					cur.losAt = now
				else
					s = nil
				end
			end
		end
		if s then
			curScore = s + cfg.LockOnSticky
		end
	end
	if curScore then
		if best and best.score > curScore and (best.cand.pos - curPos).Magnitude > 2 then
			if not self.pending or (self.pending.pos - best.cand.pos).Magnitude > 3 then
				self.pending = { pos = best.cand.pos, since = now }
			end
			if now - self.pending.since >= cfg.LockOnSwitchTime then
				self:_setLock(best.cand, now)
			end
		else
			self.pending = nil
		end
	elseif best then
		self:_setLock(best.cand, now)
	else
		self.lock = nil
		self.pending = nil
	end
end

function Grapple:_ensureMarker()
	if self.marker and self.marker.Parent and self.markerGui.Parent then
		return
	end
	local player = Players.LocalPlayer
	local gui = Instance.new("ScreenGui")
	gui.Name = "DM_GrappleLock"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 5
	local m = Instance.new("Frame")
	m.Name = "Marker"
	m.AnchorPoint = Vector2.new(0.5, 0.5)
	m.Size = UDim2.fromOffset(30, 30)
	m.BackgroundTransparency = 1
	m.Visible = false
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(1, 0)
	corner.Parent = m
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 2.5
	stroke.Color = ROPE_COLOR
	stroke.Parent = m
	local dot = Instance.new("Frame")
	dot.AnchorPoint = Vector2.new(0.5, 0.5)
	dot.Position = UDim2.fromScale(0.5, 0.5)
	dot.Size = UDim2.fromOffset(6, 6)
	dot.BackgroundColor3 = ROPE_COLOR
	dot.BorderSizePixel = 0
	local dotCorner = Instance.new("UICorner")
	dotCorner.CornerRadius = UDim.new(1, 0)
	dotCorner.Parent = dot
	dot.Parent = m
	local label = Instance.new("TextLabel")
	label.Name = "Info"
	label.AnchorPoint = Vector2.new(0.5, 0)
	label.Position = UDim2.new(0.5, 0, 1, 4)
	label.Size = UDim2.fromOffset(140, 16)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBold
	label.TextSize = 13
	label.TextColor3 = Color3.new(1, 1, 1)
	label.TextStrokeTransparency = 0.4
	label.Parent = m
	m.Parent = gui
	gui.Parent = player:WaitForChild("PlayerGui")
	self.marker, self.markerGui, self.markerStroke, self.markerDot, self.markerLabel = m, gui, stroke, dot, label
end

function Grapple:_showMarker(visible: boolean)
	if self.marker then
		self.marker.Visible = visible
	end
	if not visible then
		self.markerScreen = nil
	end
end

function Grapple:_drawMarker(cam: Camera, dt: number)
	local lock = self.lock
	local pos = self:_lockPos(lock)
	if not pos then
		self:_showMarker(false)
		return
	end
	self:_ensureMarker()
	local sp, onScreen = cam:WorldToViewportPoint(pos)
	if not onScreen or sp.Z <= 0 then
		self:_showMarker(false)
		return
	end
	local target = Vector2.new(sp.X, sp.Y)
	local cur = self.markerScreen or target
	cur = cur:Lerp(target, 1 - math.exp(-30 * dt)) -- 대상이 바뀌면 부드럽게 미끄러져 이동
	self.markerScreen = cur
	local m = self.marker
	m.Visible = true
	m.Position = UDim2.fromOffset(cur.X, cur.Y)
	self.markerPulse = math.max((self.markerPulse or 0) - dt * 6, 0)
	local size = 30 + 26 * self.markerPulse
	m.Size = UDim2.fromOffset(size, size)
	local ready = self:IsReady()
	local color = (not ready) and COOLDOWN_COLOR or (lock.ledge and LEDGE_COLOR or ROPE_COLOR)
	self.markerStroke.Color = color
	self.markerDot.BackgroundColor3 = color
	local dist = (pos - self.controller.root.Position).Magnitude
	local text = string.format("%s%.0f", lock.ledge and "▲ " or "", dist)
	if not ready then
		text ..= string.format("  %.1fs", self:GetCooldownRemaining())
	end
	self.markerLabel.Text = text
end

function Grapple:_updateLockOn(dt: number)
	local cfg = self.config
	local c = self.controller
	local cam = Workspace.CurrentCamera
	if not (cfg.LockOn and self.equipped and cam and c.root and c:IsAlive())
		or self.phase == "Attached" or self.phase == "Firing"
	then
		self:_showMarker(false)
		if not (cfg.LockOn and self.equipped) then
			self.lock = nil
		end
		return
	end
	local now = os.clock()
	if now >= (self.nextScan or 0) then
		self.nextScan = now + 1 / math.max(cfg.LockOnScanRate, 1)
		self:_scanLockOn(cam, now)
	end
	self:_drawMarker(cam, dt)
end

function Grapple:_targetPos(): Vector3?
	local t = self.target
	if not t then
		return nil
	end
	if t.part then
		if not t.part.Parent then
			return nil
		end
		return t.part.CFrame:PointToWorldSpace(t.offset)
	end
	return t.pos
end

-- 당겨갈 목표 지점: 벽 위에 턱(옥상)이 있으면 턱 바로 바깥, 서 있는 높이로
function Grapple:_pullTarget(anchor: Vector3): Vector3
	local ledge = self.ledge
	if ledge then
		return ledge.top - ledge.into * 1.1 + Vector3.new(0, 3.4, 0)
	end
	return anchor
end

-- 입력 ------------------------------------------------------------------------
function Grapple:OnAbilityPressed(): boolean
	local c = self.controller
	if self.phase == "Attached" or self.phase == "Firing" then
		self:_release("manual")
		return true
	end
	if not c:IsAlive() or c.state == "Mantle" then
		return false
	end
	if not self:IsReady() then
		c:Toast(string.format("갈고리 쿨타임 %.1fs", self:GetCooldownRemaining()), Color3.fromRGB(200, 200, 210))
		return false
	end
	self:_ensureVisual()

	-- 락온 대상이 있으면 그곳으로, 없으면 화면 중앙 조준
	local hit = nil
	local lockPos = self.config.LockOn and self:_lockPos(self.lock) or nil
	if lockPos then
		local lock = self.lock
		hit = {
			Instance = lock.part,
			Position = lockPos,
			Normal = lock.normal or Util.safeUnit(self:_handPos() - lockPos),
		}
	else
		hit = self:_aim()
	end
	local hand = self:_handPos()
	if hit then
		local part = hit.Instance
		self.target = {
			part = part,
			offset = part.CFrame:PointToObjectSpace(hit.Position),
			normal = hit.Normal,
			pos = hit.Position,
			hit = true,
		}
		self.travel = math.max((hit.Position - hand).Magnitude / self.config.HookSpeed, 0.04)
	else
		local dir = workspace.CurrentCamera.CFrame.LookVector
		self.target = { pos = c.root.Position + dir * self.config.Range, hit = false }
		self.travel = self.config.Range / self.config.HookSpeed
		self:StartCooldown(self.config.MissCooldown) -- 빗맞음: 1초 쿨타임
		c:Toast("갈고리 빗나감", Color3.fromRGB(255, 150, 150))
		c.effects:Play("GrappleMiss")
	end
	c:DebugEvent("grapple fire " .. (hit and ("hit " .. hit.Instance.Name) or "miss"))
	self.phase = "Firing"
	self.phaseT = 0
	self.beam.Attachment0 = self:_handAttachment()
	self.beam.Enabled = self.beam.Attachment0 ~= nil
	self.hook.Transparency = 0
	self.hook.CFrame = CFrame.new(hand)
	c.effects:Play("GrappleFire")
	c:ReplicateGrapple(self.target.pos)
	return true
end

function Grapple:OnAbilityReleased()
	if self.config.HoldToPull and (self.phase == "Attached" or self.phase == "Firing") then
		self:_release("released")
	end
end

function Grapple:OnCrouchPressed()
	if self.phase == "Attached" then
		self:_release("crouch")
	end
end

function Grapple:OnJumpDuringOverride(): boolean
	if self.phase ~= "Attached" then
		return false
	end
	local c = self.controller
	local v = c:GetVelocity()
	self:_release("jump")
	c:SetVelocity(self:_releaseBoost(Vector3.new(v.X, math.max(v.Y, 0) + self.config.JumpOffBoost, v.Z)))
	c:NotifyJumped()
	c.effects:Play("Jump", 1.1, 1.15)
	return true
end

-- 부착 / 해제 ---------------------------------------------------------------
function Grapple:_attach()
	local c = self.controller
	local anchor = self:_targetPos()
	if not anchor or not c:IsAlive() or c.state == "Mantle" or c.passive then
		self:_startRetract()
		c:ReplicateGrapple(nil)
		return
	end
	self.phase = "Attached"
	self.phaseT = 0
	self.attachTime = os.clock()
	self.obstructed = 0
	self.stuck = 0
	local rootPos = c.root.Position
	-- 벽 위쪽에 올라설 턱이 있으면 그곳까지 끌어올려 자동으로 올라서게 함
	self.ledge = nil
	if self.target.normal then
		self.ledge = c.collision:FindLedgeAbove(anchor, self.target.normal, self.config.LedgeAssistHeight)
	end
	local pullTarget = self:_pullTarget(anchor)
	self.ropeLength = (pullTarget - rootPos).Magnitude

	c:BeginOverride(self)
	c:DebugEvent("grapple attach" .. (self.ledge and " (ledge)" or ""))
	local v = c:GetVelocity()
	self.attachSpeed = Vector3.new(v.X, 0, v.Z).Magnitude
	local d = Util.safeUnit(pullTarget - rootPos)
	v += d * self.config.InitialYank
	if c:GetGroundDistance() < 0.8 then
		-- 지면에서 시작하면 살짝 띄워 끌려가는 동안 바닥에 긁히지 않게
		v = Vector3.new(v.X, math.max(v.Y, self.config.MinGroundLift), v.Z)
	end
	c:SetVelocity(v)
	c.effects:Play("GrappleHit")
	c.cameraFX:Punch(9)
	c.cameraFX:Shake(0.06)
	c:ReplicateGrapple(anchor)
end

function Grapple:_release(_reason: string)
	local c = self.controller
	local wasAttached = self.phase == "Attached"
	local wasFiring = self.phase == "Firing"
	if not (wasAttached or wasFiring) then
		return
	end
	c:DebugEvent("grapple release: " .. tostring(_reason))
	if wasAttached then
		c:EndOverride(self)
		self:StartCooldown(self.config.Cooldown) -- 해제 시점부터 2초
	elseif self.target and self.target.hit then
		-- 날아가는 도중 취소하면 빗맞음과 동일하게 처리
		self:StartCooldown(self.config.MissCooldown)
	end
	self:_startRetract()
	c:ReplicateGrapple(nil)
end

function Grapple:Cancel(reason: string?)
	if self.phase == "Attached" or self.phase == "Firing" then
		self:_release("cancel:" .. tostring(reason))
	end
	self:_hide()
end

function Grapple:OnUnequip()
	Base.OnUnequip(self)
	self:_hide()
	self.lock = nil
	self:_showMarker(false)
end

function Grapple:IsActive(): boolean
	return self.phase == "Attached" or self.phase == "Firing"
end

function Grapple:GetPoseTarget(): Vector3?
	if self.phase == "Attached" or self.phase == "Firing" then
		return self.hook and self.hook.Position or self:_targetPos()
	end
	return nil
end

function Grapple:GetAimState(): boolean?
	if not self.equipped then
		return nil
	end
	if self:IsActive() then
		return true
	end
	if self.config.LockOn then
		return self.lock ~= nil and self:IsReady()
	end
	local now = os.clock()
	if now >= self.aimCheckAt then
		self.aimCheckAt = now + 0.05
		self.aimCache = self:_aim() ~= nil
	end
	return self.aimCache and self:IsReady()
end

function Grapple:GetHUDInfo()
	local info = Base.GetHUDInfo(self)
	if self.phase == "Firing" then
		info.active = true
	end
	if info.cooldownRemaining <= 0 and not info.active then
		info.hint = "준비 · 조준 후 발사"
	end
	return info
end

-- 매 렌더 프레임: 갈고리 비행 / 줄 표시 ---------------------------------------------
function Grapple:Update(dt: number)
	self:_updateLockOn(dt)
	if self.phase == "Idle" or not self.hook then
		return
	end
	local c = self.controller
	if not c:IsAlive() then
		self:Cancel("dead")
		return
	end
	self.phaseT += dt
	local hand = self:_handPos()

	if self.phase == "Firing" then
		local t = math.clamp(self.phaseT / self.travel, 0, 1)
		local dest = self:_targetPos() or self.target.pos
		local pos = hand:Lerp(dest, t)
		local look = Util.safeUnit(dest - hand)
		if look.Magnitude > 0.5 then
			self.hook.CFrame = CFrame.lookAt(pos, pos + look)
		else
			self.hook.CFrame = CFrame.new(pos)
		end
		-- 날아가는 동안 줄이 출렁이도록
		local wobble = math.sin(os.clock() * 45) * (1 - t) * 1.8
		self.beam.CurveSize0 = wobble
		self.beam.CurveSize1 = -wobble * 0.6
		if t >= 1 then
			if self.target.hit and self:_targetPos() then
				self:_attach()
			else
				self:_startRetract()
				c:ReplicateGrapple(nil)
			end
		end
	elseif self.phase == "Attached" then
		local anchor = self:_targetPos()
		if anchor then
			local look = Util.safeUnit(anchor - hand)
			self.hook.CFrame = look.Magnitude > 0.5 and CFrame.lookAt(anchor, anchor + look) or CFrame.new(anchor)
		end
		self.beam.CurveSize0 = 0
		self.beam.CurveSize1 = 0
	elseif self.phase == "Retract" then
		local t = math.clamp(self.phaseT / 0.14, 0, 1)
		self.hook.CFrame = CFrame.new(self.retractFrom:Lerp(hand, t))
		self.beam.CurveSize0 = math.sin(os.clock() * 50) * 0.8
		if t >= 1 then
			self:_hide()
		end
	end
end

-- 부착 중 물리 (컨트롤러가 BeginOverride 후 매 물리 프레임 호출) --------------------
function Grapple:PhysicsStep(dt: number, vel: Vector3): Vector3
	local c = self.controller
	local cfg = self.config
	if self.phase ~= "Attached" then
		c:EndOverride(self)
		return vel
	end
	local anchor = self:_targetPos()
	if not anchor then
		self:_release("lost")
		return vel
	end
	local pos = c.root.Position
	local toA = self:_pullTarget(anchor) - pos
	local dist = toA.Magnitude
	if dist < 1e-3 then
		self:_release("arrive")
		return vel
	end
	local d = toA / dist
	local now = os.clock()

	-- 도착
	local ledge = self.ledge
	if ledge then
		-- 턱 높이에 닿으면 맨틀로 올라섬
		local feetY = c:GetFeetY()
		local toEdge = Util.flat(ledge.top - pos):Dot(ledge.into)
		if (feetY >= ledge.top.Y - 2.2 and toEdge < 3.2) or dist <= 2.5 then
			self:_release("ledge")
			c:StartLedgeMantle(ledge.top, ledge.into, vel)
			return c:GetVelocity()
		end
	elseif dist <= cfg.DetachDistance then
		return self:_arrive(vel)
	end
	-- 시간 초과
	if now - self.attachTime > cfg.MaxDuration then
		self:_release("timeout")
		return self:_releaseBoost(vel)
	end
	-- 줄이 지형에 가려짐 (잠깐은 버티고, 계속되면 해제)
	local rope = anchor - pos
	local block = rope.Magnitude > 1.5 and c.collision:Raycast(pos, rope - rope.Unit * 1.0) or nil
	if block and block.Instance ~= self.target.part then
		self.obstructed += dt
		if self.obstructed > cfg.ObstructionGrace then
			self:_release("blocked")
			return vel
		end
	else
		self.obstructed = 0
	end
	-- 막혀서 멈춤
	if vel.Magnitude < 4 and now - self.attachTime > 0.15 then
		self.stuck += dt
		if self.stuck > cfg.StuckTime then
			self:_release("stuck")
			return vel
		end
	else
		self.stuck = 0
	end

	local v = vel + d * (cfg.PullAccel * dt)
	v += Vector3.new(0, c.gravity * cfg.GravityCancel * dt, 0)
	local radial = v:Dot(d)
	local tangent = (v - d * radial) * math.exp(-cfg.TangentDamping * dt)
	local wish = c:GetMoveInput()
	if wish.Magnitude > 0.1 then
		local steer = Util.safeUnit(wish - d * wish:Dot(d))
		tangent += steer * (cfg.SteerAccel * dt)
	end
	if radial > cfg.MaxPullSpeed then
		radial = cfg.MaxPullSpeed
	end
	-- 줄은 늘어나지 않음 (멀어지는 속도 제거 → 스윙)
	if dist > self.ropeLength and radial < 0 then
		radial = 0
	end
	self.ropeLength = math.min(self.ropeLength, dist + 0.25)
	v = d * radial + tangent
	if v.Magnitude > cfg.MaxSpeed then
		v = v.Unit * cfg.MaxSpeed
	end
	return v
end

-- 해제 시 연계 보너스 (수평 진행 방향으로)
function Grapple:_releaseBoost(vel: Vector3): Vector3
	local c = self.controller
	local h = Vector3.new(vel.X, 0, vel.Z)
	if h.Magnitude < 1 then
		return vel
	end
	local before = h.Magnitude
	local bonus = c:Award("grapple", self.config.ReleaseBoost or 0)
	local after = math.min(before + bonus, Config.Momentum.MaxSpeed + 15)
	c:LogAction("GRAPPLE", self.attachSpeed or before, after)
	h = h.Unit * after
	return Vector3.new(h.X, vel.Y, h.Z)
end

function Grapple:_arrive(vel: Vector3): Vector3
	local c = self.controller
	local n = self.target.normal or Vector3.yAxis
	local v = vel
	if math.abs(n.Y) < 0.6 then
		-- 벽에 꽂힌 경우: 위에 올라설 턱이 있으면 자동 맨틀
		local anchor = self:_targetPos() or c.root.Position
		local ledge = c.collision:FindLedgeAbove(anchor, n, self.config.LedgeAssistHeight)
		if ledge then
			self:_release("ledge")
			c:StartLedgeMantle(ledge.top, ledge.into, vel)
			return c:GetVelocity()
		end
		-- 턱이 없으면 벽 쪽 속도만 없애고 위로 튕겨 올림 (이후 스페이스로 월점프 가능)
		local nf = Util.safeUnit(Util.flat(n))
		local intoSpeed = -v:Dot(nf)
		if intoSpeed > 0 then
			v += nf * intoSpeed
		end
		v = Vector3.new(v.X, math.max(v.Y, 18), v.Z)
	end
	self:_release("arrive")
	return self:_releaseBoost(v)
end

return Grapple
