--[[
	DynamicMovement / Parkour
	상황 인식 파쿠르: 볼트 / 맨틀 / 월런 / 월점프.

	· 판정은 관대하게: 진행 방향 앞을 속도 비례 거리로 미리 스캔해, 붙기 전에 진입
	· 결과는 화려하게: 진입 속도로 탄도 궤적과 소요 시간을 계산
	  (빠르게 들어오면 더 빠르고 길게 넘어감). 수평 속도는 동작 내내 진입 속도 이상,
	  끝날 때 부스트를 얹어 튀어나감
	· 동작 중에는 캡슐 충돌을 꺼서 장애물 모서리에 걸리지 않음 (종료 후 겹치지 않을 때 복원)
	· 동작 중에도 카메라 방향으로 약간 조향 가능
]]

local Root = script.Parent
local Config = require(Root.Config)
local Util = require(Root.Util)
local DebugDraw = require(Root.DebugDraw)

local Parkour = {}
Parkour.__index = Parkour

local UP = Vector3.yAxis

local function hspeed(v: Vector3): number
	return Vector3.new(v.X, 0, v.Z).Magnitude
end

function Parkour.new(controller)
	return setmetatable({
		c = controller,
		traverse = nil,
		wallrun = nil,
		wallLocks = {},
		lastAutoScan = 0,
		lastWallScan = 0,
		wallRunEndedAt = -math.huge,
		lastWallJump = -math.huge,
	}, Parkour)
end

function Parkour:Reset()
	self.traverse = nil
	self.wallrun = nil
	table.clear(self.wallLocks)
end

-- 같은 벽 재부착 방지 -----------------------------------------------------------
function Parkour:_lockWall(instance: Instance?, normal: Vector3, duration: number)
	table.insert(self.wallLocks, { instance = instance, normal = normal, untilTime = os.clock() + duration })
end

function Parkour:_wallLocked(wall): boolean
	local now = os.clock()
	for i = #self.wallLocks, 1, -1 do
		local l = self.wallLocks[i]
		if now > l.untilTime then
			table.remove(self.wallLocks, i)
		elseif l.instance == wall.instance and l.normal:Dot(wall.normal) > 0.9 then
			return true
		end
	end
	return false
end

function Parkour:OnLanded()
	table.clear(self.wallLocks)
end

------------------------------------------------------------------------------------
-- 볼트 / 맨틀 (진입 속도 기반 궤적)
------------------------------------------------------------------------------------
function Parkour:StartTraverse(kind: string, ob, entryVel: Vector3)
	local c = self.c
	local pos = c.root.Position
	local dir = ob.dir
	-- 장애물과 너무 비스듬하면 넘는 방향을 장애물 안쪽으로 보정
	if dir:Dot(ob.into) < 0.5 then
		dir = Util.safeUnit(dir:Lerp(ob.into, 0.6))
	end
	local cfg = (kind == "vault") and Config.Vault or Config.Mantle
	local entry = hspeed(entryVel)
	local s0 = math.max(entry, cfg.MinSpeed)
	local bonus = c:Award(kind, cfg.Boost)
	local s1 = math.min(s0 + bonus, Config.Momentum.MaxSpeed)
	local sAvg = (s0 + s1) * 0.5
	local r = Config.Collision.CapsuleRadius
	local D = ob.distance / math.max(dir:Dot(ob.dir), 0.5)
	local y0 = pos.Y
	local vyNow = entryVel.Y
	local tr = {
		kind = kind,
		t = 0,
		dir = dir,
		s0 = s0,
		s1 = s1,
		entry = entry,
		x = 0,
		topY = ob.topY,
		lookAfter = 0.03,
		-- 손 IK용: 장애물 앞 모서리(윗면 높이)
		edge = (ob.frontPoint and ob.topY) and Vector3.new(ob.frontPoint.X, ob.topY, ob.frontPoint.Z) or nil,
	}

	if kind == "vault" then
		-- 장애물 앞면 ~ 뒷면 구간 내내 루트가 (윗면 + 여유) 이상이 되도록 탄도 계산
		local V = Config.Vault
		local yClear = ob.topY + V.Clearance
		local xa = math.max(D - r, 0.05)
		local xb = D + math.min(ob.depth, V.MaxDepth) + r
		local ta, tb = math.max(xa / sAvg, 0.03), math.max(xb / sAvg, 0.06)
		local g = V.Gravity
		local function need(t: number): number
			return (yClear - y0 + 0.5 * g * t * t) / t
		end
		tr.vy0 = math.min(math.max(need(ta), need(tb), vyNow * 0.6, 0), V.MaxRiseSpeed)
		tr.g = g
		tr.xEnd = xb
		tr.T = tb
	else
		-- 윗면 모서리에 도달하는 순간 정점(서 있는 높이)에 오도록 상승 속도/중력 계산
		local M = Config.Mantle
		local targetY = ob.topY + c:GetBaseStandHeight() + 0.05
		local dy = math.max(targetY - y0, 0.05)
		local xTop = D + r * 0.6
		local tTop = math.max(xTop / sAvg, M.MinRiseTime)
		local vy0 = 2 * dy / tTop
		local g = 2 * dy / (tTop * tTop)
		if vy0 > M.MaxRiseSpeed then
			vy0 = M.MaxRiseSpeed
			g = vy0 * vy0 / (2 * dy)
			tTop = 2 * dy / vy0
		end
		if vyNow > vy0 then
			vy0 = vyNow
			g = vy0 * vy0 / (2 * dy)
			tTop = 2 * dy / vy0
		end
		tr.vy0, tr.g, tr.targetY, tr.xEnd, tr.T = vy0, g, targetY, xTop, tTop
	end

	self.traverse = tr
	c:EnterTraverse(kind)
	if DebugDraw.Enabled then
		local prev = pos
		for i = 1, 14 do
			local t = tr.T * i / 14
			local p = pos + dir * (sAvg * t) + UP * (tr.vy0 * t - 0.5 * tr.g * t * t)
			DebugDraw.Line(prev, p, DebugDraw.Colors.Path, Config.Debug.DrawDuration, 0.12)
			prev = p
		end
	end
	c:DebugEvent(string.format("%s h=%.1f d=%.1f depth=%s v=%.0f->%.0f", kind, ob.height, ob.distance, tostring(ob.depth), s0, s1))
end

-- 애니메이션용 진행 정보
function Parkour:GetTraverseInfo()
	local tr = self.traverse
	if not tr then
		return nil
	end
	return { kind = tr.kind, u = math.clamp(tr.t / math.max(tr.T or 0.05, 0.05), 0, 1), edge = tr.edge, dir = tr.dir }
end

function Parkour:StepTraverse(dt: number): Vector3
	local c = self.c
	local tr = self.traverse
	if not tr then
		return c:GetVelocity()
	end
	tr.t += dt
	local cfg = (tr.kind == "vault") and Config.Vault or Config.Mantle
	-- 카메라(입력) 방향으로 약간 조향
	local intent = c:GetIntentDirection()
	if intent:Dot(tr.dir) > 0.2 then
		tr.dir = Util.rotateTowards(tr.dir, intent, math.rad(cfg.SteerRate) * dt)
	end
	local u = math.clamp(tr.t / math.max(tr.T, 0.05), 0, 1)
	local s = tr.s0 + (tr.s1 - tr.s0) * Util.smoothstep(u)

	-- 경로 앞 감시: 다음 장애물이 몸 높이에 나타나면 그 자리에서 이어서 넘는다
	if Config.Scan.ChainTraverse and tr.t >= tr.lookAfter then
		local v = self:_traverseLookAhead(tr, s, dt)
		if v then
			return v
		end
	end

	tr.x += s * dt
	local vy = tr.vy0 - tr.g * tr.t
	local done = false
	if tr.kind == "vault" then
		done = tr.x >= tr.xEnd
	else
		local y = c.root.Position.Y
		if y >= tr.targetY - cfg.FinishTolerance then
			vy = math.min(vy, 0)
			if tr.x >= tr.xEnd * 0.9 then
				done = true
			end
		elseif vy <= 0 then
			-- 정점이 목표보다 낮게 끝나면 남은 높이를 바로 보정
			vy = math.clamp((tr.targetY - y) * 30, 10, cfg.MaxRiseSpeed)
		end
	end
	if tr.t > tr.T + 0.4 then
		done = true
	end
	if done then
		return self:_finishTraverse(vy)
	end
	-- 물리 스텝 동안 엔진 중력이 적용되는 만큼 보정
	return tr.dir * s + UP * (vy + c.gravity * dt * 0.5)
end

function Parkour:_finishTraverse(vy: number): Vector3
	local c = self.c
	local tr = self.traverse
	self.traverse = nil
	local v
	if tr.kind == "vault" then
		v = tr.dir * tr.s1 + UP * math.max(vy, -6)
	else
		v = tr.dir * tr.s1
	end
	c:ExitTraverse(tr.kind, v)
	c:LogAction(tr.kind == "vault" and "VAULT" or "MANTLE", tr.entry, tr.s1)
	c.cameraFX:Impact(tr.kind == "vault" and 1 or 0.7)
	c.effects:Play("Boost")
	return v
end

-- 동작 중에는 캡슐 충돌이 꺼져 있으므로 진행 경로 앞을 직접 확인한다.
--  · 더 높은 다음 장애물(계단, 연속 박스) → 그 자리에서 새 볼트/맨틀로 이어감 (연계 보너스 포함)
--  · 넘을 수 없는 벽에 곧 닿음 → 동작을 끝내고 일반 충돌 처리(미끄러짐/월런/월점프)에 맡김
function Parkour:_traverseLookAhead(tr, s: number, dt: number): Vector3?
	local c = self.c
	local r = Config.Collision.CapsuleRadius
	local pos = c.root.Position
	local debug = c:DrawTime(false)
	local hit = c.collision:SweepCapsule(pos, tr.dir, r + 0.4 + s * Config.Scan.TraverseLookTime, debug)
	if not hit or hit.Normal.Y >= math.cos(math.rad(Config.Slope.MaxWalkAngle)) then
		return nil
	end
	local vy = tr.vy0 - tr.g * tr.t
	local curVel = tr.dir * s + UP * vy
	local ob = c.collision:ScanObstacle(pos, c:GetFeetY(), tr.dir, hit.Distance + r + 0.8, Config.Mantle.AirMaxHeight, debug)
	if ob and ob.kind == "obstacle" then
		if tr.topY and ob.topY <= tr.topY + 0.4 then
			return nil -- 지금 넘고 있는 것과 같은 높이 (궤적이 이미 그 위를 지남)
		end
		local kind, entry = tr.kind, tr.entry
		if self:_chooseTraverse(ob, curVel, true, true) then
			c:LogAction(kind == "vault" and "VAULT" or "MANTLE", entry, s)
			return self:StepTraverse(dt)
		end
	end
	if hit.Distance <= s * dt * 2 + 0.3 then
		self.traverse = nil
		c:ExitTraverse(tr.kind, curVel)
		c:LogAction(tr.kind == "vault" and "VAULT" or "MANTLE", tr.entry, s)
		return curVel
	end
	return nil
end

function Parkour:CancelTraverse()
	if self.traverse then
		self.traverse = nil
		self.c:ExitTraverse("cancel", self.c:GetVelocity())
	end
end

-- 도착한 턱(예: 갈고리) 위로 올라타기
function Parkour:MantleOntoLedge(top: Vector3, into: Vector3, vel: Vector3)
	local c = self.c
	local pos = c.root.Position
	local face = Vector3.new(top.X, 0, top.Z) - into * 0.6
	local D = math.max((face - Vector3.new(pos.X, 0, pos.Z)):Dot(into), 0.2)
	self:StartTraverse("mantle", {
		kind = "obstacle",
		distance = D,
		into = into,
		dir = into,
		topY = top.Y,
		height = top.Y - c:GetFeetY(),
		depth = math.huge,
		standable = true,
		clearAbove = true,
	}, vel)
end

------------------------------------------------------------------------------------
-- 상황 판단
------------------------------------------------------------------------------------
function Parkour:_chooseTraverse(ob, vel: Vector3, auto: boolean, inAir: boolean?): boolean
	local V, M = Config.Vault, Config.Mantle
	local h = ob.height
	if h < (inAir and -1 or 0.9) then
		return false
	end
	-- 볼트는 너머가 다시 낮아질 때만 (너머가 오르막/더 높은 면이면 턱/계단으로 보고 걸어 올라감)
	local dropsAfter = ob.landingY ~= nil and ob.landingY <= ob.topY - V.MinDrop
	if V.Enabled and (not auto or V.Auto) and h <= V.MaxHeight and ob.depth <= V.MaxDepth and ob.clearAbove and dropsAfter then
		self:StartTraverse("vault", ob, vel)
		return true
	end
	local maxH = inAir and M.AirMaxHeight or M.MaxHeight
	if auto then
		maxH = math.min(maxH, M.AutoMaxHeight) -- 스페이스 없이 자동으로는 너무 높은 곳까지 오르지 않음
	end
	if M.Enabled and (not auto or M.Auto) and h <= maxH and ob.standable and (not auto or inAir or h >= M.AutoMinHeight) then
		self:StartTraverse("mantle", ob, vel)
		return true
	end
	return false
end

-- 지상에서 스페이스: 앞 장애물에 맞는 동작 (없으면 false → 일반 점프)
function Parkour:TryGroundAction(vel: Vector3): boolean
	local c = self.c
	local S = Config.Scan
	local dist = math.min(S.BaseDistance + hspeed(vel) * S.LeadTime, S.MaxDistance)
	local ob = c.collision:ScanObstacle(c.root.Position, c:GetFeetY(), c:GetIntentDirection(), dist, Config.Mantle.MaxHeight, c:DrawTime(true))
	if ob and ob.kind == "obstacle" then
		return self:_chooseTraverse(ob, vel, false, false)
	end
	return false
end

-- 공중에서 스페이스: 턱 잡기 → 월런(옆 벽) → 월점프(앞 벽)
function Parkour:TryAirAction(vel: Vector3): string?
	local c = self.c
	local intent = c:GetIntentDirection()
	local hs = hspeed(vel)
	local debug = c:DrawTime(true)
	if Config.Mantle.Enabled then
		local ob = c.collision:ScanObstacle(c.root.Position, c:GetFeetY(), intent, 2.8 + hs * 0.14, Config.Mantle.AirMaxHeight, debug)
		if ob and ob.kind == "obstacle" and self:_chooseTraverse(ob, vel, false, true) then
			return "mantle"
		end
	end
	if self:TryStartWallRun(vel, true) then
		return "wallrun"
	end
	if Config.WallJump.Enabled and os.clock() - self.lastWallJump > Config.WallJump.Cooldown then
		local wall = c.collision:FindWall(c.root.Position, intent, Config.WallJump.DetectDistance, debug)
		if not wall and hs > 3 then
			wall = c.collision:FindWall(c.root.Position, Vector3.new(vel.X, 0, vel.Z) / hs, Config.WallJump.DetectDistance, debug)
		end
		if wall and not self:_wallLocked(wall) then
			c:SetVelocity(self:_wallJump(wall.normal, vel, nil, wall.instance))
			return "walljump"
		end
	end
	return nil
end

-- 달리다 정면 충돌 직전: 스페이스 없이 자동 볼트/맨틀
-- minDist: 호출측(캡슐 스위프)이 이미 감지한 장애물까지는 반드시 스캔하도록 (스위프가 레이보다 반지름만큼 멀리 봄)
function Parkour:TryAutoTraverse(dir: Vector3, vel: Vector3, force: boolean?, minDist: number?): boolean
	local c = self.c
	local hs = hspeed(vel)
	if hs < Config.Scan.AutoMinSpeed then
		return false
	end
	local now = os.clock()
	if not force and now - self.lastAutoScan < 0.05 then
		return false
	end
	self.lastAutoScan = now
	local dist = math.max(Config.Collision.CapsuleRadius + 0.8 + hs * Config.Scan.AutoLeadTime, minDist or 0)
	local ob = c.collision:ScanObstacle(c.root.Position, c:GetFeetY(), dir, dist, Config.Mantle.AutoMaxHeight, c:DrawTime(false))
	if ob and ob.kind == "obstacle" then
		return self:_chooseTraverse(ob, vel, true, not c.grounded)
	end
	return false
end

------------------------------------------------------------------------------------
-- 월런
------------------------------------------------------------------------------------
function Parkour:TryStartWallRun(vel: Vector3, fromSpace: boolean): boolean
	local W = Config.WallRun
	if not W.Enabled then
		return false
	end
	local c = self.c
	local h = Vector3.new(vel.X, 0, vel.Z)
	local hs = h.Magnitude
	if not fromSpace and hs < W.MinSpeed then
		return false
	end
	local ref = (hs > 3) and (h / hs) or c:GetIntentDirection()
	local right = Util.safeUnit(ref:Cross(UP))
	local debug = c:DrawTime(fromSpace)
	local pos = c.root.Position
	local intent = c:GetIntentDirection()
	local detect = fromSpace and W.DetectDistance or W.AutoDetectDistance
	local best = nil
	for _, dirToWall in ipairs({ right, -right, Util.safeUnit(ref + right), Util.safeUnit(ref - right) }) do
		local wall = c.collision:FindWall(pos, dirToWall, detect, debug)
		if wall and not self:_wallLocked(wall) then
			local along = 1 - math.abs(ref:Dot(wall.normal))
			local ok = along > 0.3
			if ok and not fromSpace then
				-- 자동 월런은 벽 쪽으로 향할 때만 (좁은 복도에서 원치 않는 월런 방지)
				ok = intent:Dot(-wall.normal) > W.AutoIntoIntent
			end
			if ok and (not best or wall.distance < best.distance) then
				best = wall
			end
		end
	end
	if not best then
		return false
	end
	self:StartWallRun(best, vel)
	return true
end

function Parkour:TryAutoWallRun(vel: Vector3): boolean
	local W = Config.WallRun
	if not (W.Enabled and W.Auto) then
		return false
	end
	local now = os.clock()
	if now - self.lastWallScan < 1 / 30 or now - self.wallRunEndedAt < 0.2 then
		return false
	end
	self.lastWallScan = now
	if self.c:GetMoveInput().Magnitude < 0.3 or vel.Y < -45 then
		return false
	end
	return self:TryStartWallRun(vel, false)
end

function Parkour:StartWallRun(wall, vel: Vector3)
	local c = self.c
	local W = Config.WallRun
	local n = wall.normal
	local h = Vector3.new(vel.X, 0, vel.Z)
	local along = Util.safeUnit(h - n * h:Dot(n))
	if along.Magnitude < 0.5 then
		local intent = c:GetIntentDirection()
		along = Util.safeUnit(intent - n * intent:Dot(n))
		if along.Magnitude < 0.5 then
			along = Util.safeUnit(n:Cross(UP))
		end
	end
	local entry = h.Magnitude
	local bonus = c:Award("wallrun", W.Boost)
	local speed = math.min(math.max(entry, Config.Move.RunSpeed * 0.9) + bonus, Config.Momentum.MaxSpeed)
	-- 시작 상승은 살짝만 (대부분 수평으로 달리도록)
	local vy = math.clamp(vel.Y * 0.25 + W.StartLift, -4, W.MaxStartLift)
	-- 진행 방향 기준 벽이 오른쪽이면 "R"
	local runRight = along:Cross(UP)
	local side = (n:Dot(runRight) < 0) and "R" or "L"
	self.wallrun = {
		normal = n,
		along = along,
		speed = speed,
		vy = vy,
		t = 0,
		lost = 0,
		distance = wall.distance,
		instance = wall.instance,
		side = side,
		entry = entry,
	}
	c:EnterWallRun(side, n)
	c.effects:Play("WallRun")
	c.cameraFX:Impact(0.45)
	c:LogAction("WALLRUN", entry, speed)
end

function Parkour:GetWallNormal(): Vector3?
	return self.wallrun and self.wallrun.normal or nil
end

function Parkour:StepWallRun(dt: number): Vector3
	local c = self.c
	local wr = self.wallrun
	local W = Config.WallRun
	if not wr then
		return c:GetVelocity()
	end
	wr.t += dt
	if wr.t > W.MaxDuration then
		return self:EndWallRun("time", 4)
	end
	local pos = c.root.Position
	local wall = c.collision:FindWall(pos, -wr.normal, W.DetectDistance + 1.3, c:DrawTime(false))
	if wall then
		wr.lost = 0
		wr.normal = wall.normal
		wr.distance = wall.distance
		wr.instance = wall.instance
	else
		wr.lost += dt
		if wr.lost > 0.07 then
			return self:EndWallRun("lost", 0) -- 벽이 끝남: 관성 그대로 날아감
		end
	end
	local n = wr.normal
	local along = Util.safeUnit(wr.along - n * wr.along:Dot(n))
	local intent = c:GetIntentDirection()
	if intent:Dot(n) > 0.8 and wr.t > 0.15 then
		return self:EndWallRun("away", 8) -- 카메라/입력을 벽 반대로 크게 돌림
	end
	local intentAlong = intent - n * intent:Dot(n)
	if intentAlong.Magnitude > 0.25 and intentAlong.Unit:Dot(along) > -0.3 then
		along = Util.rotateTowards(along, intentAlong.Unit, math.rad(W.SteerRate) * dt)
	end
	wr.along = along
	-- 진행 경로 앞 장애물: 넘을 수 있으면 바로 넘고, 아니면 월런을 끝내 일반 회피/충돌 처리에 맡김
	local r = Config.Collision.CapsuleRadius
	local ahead = c.collision:SweepCapsule(pos, along, r + 0.4 + wr.speed * 0.12, c:DrawTime(false))
	if ahead and ahead.Normal.Y < math.cos(math.rad(Config.Slope.MaxWalkAngle)) and math.abs(ahead.Normal:Dot(n)) < 0.7 then
		local v = self:EndWallRun("blocked", 4)
		if self:TryAutoTraverse(along, v, true, ahead.Distance + r + 0.6) then
			return self:StepTraverse(dt)
		end
		return v
	end
	if wr.speed < W.Speed then
		wr.speed = math.min(wr.speed + W.Accel * dt, W.Speed)
	elseif wr.speed > Config.Move.RunSpeed then
		wr.speed = math.max(wr.speed - Config.Momentum.DecayAir * dt, Config.Move.RunSpeed)
	end
	local frac = math.clamp(wr.t / W.MaxDuration, 0, 1)
	local gScale = W.GravityScale + (W.EndGravityScale - W.GravityScale) * frac * frac
	wr.vy -= c.gravity * gScale * dt
	local stick = math.clamp(((wr.distance or W.WallDistance) - W.WallDistance) * 10, -8, 8)
	return along * wr.speed - n * stick + UP * (wr.vy + c.gravity * dt * 0.5)
end

function Parkour:EndWallRun(reason: string, push: number?): Vector3
	local c = self.c
	local wr = self.wallrun
	if not wr then
		return c:GetVelocity()
	end
	self.wallrun = nil
	self:_lockWall(wr.instance, wr.normal, Config.WallRun.SameWallLock)
	self.wallRunEndedAt = os.clock()
	local v = wr.along * wr.speed + UP * wr.vy + wr.normal * (push or 0)
	c:ExitWallRun(reason)
	return v
end

------------------------------------------------------------------------------------
-- 월점프
------------------------------------------------------------------------------------
function Parkour:WallJumpFromRun(): Vector3
	local wr = self.wallrun
	if not wr then
		return self.c:GetVelocity()
	end
	local vel = wr.along * wr.speed + UP * wr.vy
	self.wallrun = nil
	self.wallRunEndedAt = os.clock()
	self.c:ExitWallRun("jump")
	return self:_wallJump(wr.normal, vel, wr.along, wr.instance)
end

function Parkour:_wallJump(n: Vector3, vel: Vector3, along: Vector3?, instance: Instance?): Vector3
	local c = self.c
	local WJ = Config.WallJump
	local run = Config.Move.RunSpeed
	local h = Vector3.new(vel.X, 0, vel.Z)
	local newH
	if along then
		-- 월런 중: 진행 방향 속도는 유지하고 벽 바깥으로 튀어나감
		newH = along * math.max(h.Magnitude, run) + n * WJ.Push
	else
		-- 앞 벽: 반사(속도 크기 유지) + 밀어내기
		local into = h:Dot(n)
		local reflected = (into < 0) and (h - n * (2 * into)) or h
		newH = reflected + n * (WJ.Push * 0.6)
		if newH.Magnitude < run * 0.8 then
			newH = Util.safeUnit(newH) * (run * 0.8)
		end
	end
	local entry = h.Magnitude
	local bonus = c:Award("walljump", WJ.Boost)
	local speed = math.min(newH.Magnitude + bonus, Config.Momentum.MaxSpeed)
	newH = Util.safeUnit(newH) * speed
	local vy = math.max(vel.Y * 0.3, 0) + WJ.Up
	self:_lockWall(instance, n, Config.WallRun.SameWallLock)
	self.lastWallJump = os.clock()
	c:NotifyJumped()
	c:SetAirSteerLock(n, WJ.SteerLock)
	c.effects:Play("WallJump")
	c.effects:Ring(c.root.Position - n * 1.0, Color3.fromRGB(255, 200, 120), 6, n)
	c.cameraFX:Impact(0.9)
	c.poses:Pulse("Tuck")
	c:PulseState("WallJump", 0.3)
	c:LogAction("WALLJUMP", entry, speed)
	return newH + UP * vy
end

return Parkour
