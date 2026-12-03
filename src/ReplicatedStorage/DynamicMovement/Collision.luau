--[[
	DynamicMovement / Collision (v2)
	· 지면 감지, 캡슐(구 2개) 스위프, 겹침 검사
	· 스텝업 윗면 찾기, 모서리 비켜가기
	· 파쿠르 스캔: 장애물 분석(높이/두께/착지점), 벽 찾기(월런/월점프), 낮은 틈, 좁은 발판
	모든 검사는 CanCollide 파트만 대상이며 플레이어 캐릭터는 제외합니다.
	debug 인자가 주어지고 DebugDraw가 켜져 있으면 판정 범위를 화면에 표시합니다.
]]

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local Root = script.Parent
local Config = require(Root.Config)
local Util = require(Root.Util)
local DebugDraw = require(Root.DebugDraw)

local Collision = {}
Collision.__index = Collision

local UP = Vector3.yAxis

function Collision.cosMaxWalk(): number
	return math.cos(math.rad(Config.Slope.MaxWalkAngle))
end

local function makeProbe(name: string, shape: Enum.PartType, parent: Instance)
	local p = Instance.new("Part")
	p.Name = name
	p.Shape = shape
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Transparency = 1
	p.Size = Vector3.one
	p.Parent = parent
	return p
end

function Collision.new(localFolder: Instance)
	local self = setmetatable({}, Collision)
	self.rayParams = RaycastParams.new()
	self.rayParams.FilterType = Enum.RaycastFilterType.Exclude
	self.rayParams.IgnoreWater = true
	self.rayParams.RespectCanCollide = true

	self.overlapParams = OverlapParams.new()
	self.overlapParams.FilterType = Enum.RaycastFilterType.Exclude
	self.overlapParams.RespectCanCollide = true
	self.overlapParams.MaxParts = 4

	self.boxProbe = makeProbe("DM_BoxProbe", Enum.PartType.Block, localFolder)
	self.ballProbe = makeProbe("DM_BallProbe", Enum.PartType.Ball, localFolder)

	self._base = { localFolder }
	self._lastRefresh = -math.huge
	self:_rebuild()
	return self
end

function Collision:SetBaseIgnore(list: { Instance })
	self._base = list
	self:_rebuild()
end

function Collision:_rebuild()
	local list = table.clone(self._base)
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr.Character then
			table.insert(list, plr.Character)
		end
	end
	self.rayParams.FilterDescendantsInstances = list
	self.overlapParams.FilterDescendantsInstances = list
end

function Collision:Refresh(now: number)
	if now - self._lastRefresh > 1 then
		self._lastRefresh = now
		self:_rebuild()
	end
end

-- 기본 쿼리 (디버그 표시 포함) ----------------------------------------------------
function Collision:Ray(origin: Vector3, direction: Vector3, debug: number?)
	local result = Workspace:Raycast(origin, direction, self.rayParams)
	if debug and DebugDraw.Enabled then
		DebugDraw.Ray(origin, direction, result, debug)
	end
	return result
end

function Collision:Sphere(origin: Vector3, radius: number, direction: Vector3, debug: number?)
	local result = Workspace:Spherecast(origin, radius, direction, self.rayParams)
	if debug and DebugDraw.Enabled then
		DebugDraw.Sweep(origin, radius, direction, result, debug)
	end
	return result
end

-- 구버전 호환 (갈고리 등)
function Collision:Raycast(origin: Vector3, direction: Vector3)
	return self:Ray(origin, direction)
end

function Collision:Spherecast(origin: Vector3, radius: number, direction: Vector3)
	return self:Sphere(origin, radius, direction)
end

-- 지면 탐색 -----------------------------------------------------------------------
function Collision:ProbeGround(rootPos: Vector3, maxDist: number)
	local ray = Workspace:Raycast(rootPos, Vector3.new(0, -maxDist, 0), self.rayParams)
	local r = Config.Collision.GroundProbeRadius
	local sphere = Workspace:Spherecast(rootPos, r, Vector3.new(0, -(maxDist - r), 0), self.rayParams)
	local cosWalk = Collision.cosMaxWalk()
	local hit = ray
	local edge = false
	if ray then
		if ray.Normal.Y < cosWalk and sphere and sphere.Normal.Y >= cosWalk then
			hit = sphere
		end
	elseif sphere then
		hit = sphere
		edge = true
	end
	if not hit then
		return nil
	end
	local normal = hit.Normal
	if hit == sphere and normal.Y < 0.97 then
		-- 구가 모서리에 걸린 경우 모서리 법선은 경사가 아니므로 평평한 바닥으로 취급
		local offset = Vector3.new(hit.Position.X - rootPos.X, 0, hit.Position.Z - rootPos.Z).Magnitude
		if offset > 0.15 then
			normal = UP
		end
	end
	return {
		position = hit.Position,
		normal = normal,
		height = rootPos.Y - hit.Position.Y,
		instance = hit.Instance,
		material = hit.Material,
		walkable = normal.Y >= cosWalk,
		edge = edge,
	}
end

-- 겹침 검사 ----------------------------------------------------------------------
function Collision:BoxBlocked(cf: CFrame, size: Vector3): boolean
	local probe = self.boxProbe
	probe.Size = size
	probe.CFrame = cf
	return #Workspace:GetPartsInPart(probe, self.overlapParams) > 0
end

function Collision:BallBlocked(center: Vector3, radius: number): boolean
	local probe = self.ballProbe
	probe.Size = Vector3.one * (radius * 2)
	probe.CFrame = CFrame.new(center)
	return #Workspace:GetPartsInPart(probe, self.overlapParams) > 0
end

function Collision:PointBlocked(pos: Vector3): boolean
	return self:BallBlocked(pos, 0.15)
end

-- 캡슐(루트 높이의 구 + 위쪽 구)이 지형과 겹치는지
-- upper/lower: 위/아래 구의 루트 기준 높이 (생략하면 서 있는 캡슐: 0 / CapsuleUpper)
--   슬라이드·웅크리기 = 0 / 0, 공중에서 낮은 틈으로 더킹 = -1 / -1
function Collision:CapsuleBlocked(rootPos: Vector3, shrink: number?, debug: number?, upper: number?, lower: number?): boolean
	local C = Config.Collision
	local r = C.CapsuleRadius * (shrink or 0.92)
	local lo = lower or 0
	local up = upper or C.CapsuleUpper
	local blocked = self:BallBlocked(rootPos + UP * lo, r) or (up - lo > 0.05 and self:BallBlocked(rootPos + UP * up, r))
	if debug and DebugDraw.Enabled then
		local color = blocked and DebugDraw.Colors.Hit or DebugDraw.Colors.Info
		DebugDraw.Sphere(rootPos + UP * lo, r, color, debug, 0.8)
		DebugDraw.Sphere(rootPos + UP * up, r, color, debug, 0.8)
	end
	return blocked
end

-- 캡슐 스위프: 두 구 중 가장 가까운 충돌 (upper/lower는 CapsuleBlocked와 동일)
function Collision:SweepCapsule(rootPos: Vector3, dir: Vector3, dist: number, debug: number?, upper: number?, lower: number?)
	local C = Config.Collision
	local r = C.CapsuleRadius
	local lo = lower or 0
	local up = upper or C.CapsuleUpper
	local best = nil
	for _, oy in ipairs((up - lo > 0.05) and { lo, up } or { lo }) do
		local hit = self:Sphere(rootPos + UP * oy, r, dir * dist, debug)
		if hit and (not best or hit.Distance < best.Distance) then
			best = hit
		end
	end
	return best
end

-- 스텝업 -------------------------------------------------------------------------
-- 정면에서 맞은 면(hitPos) 너머 윗면이 발 기준 maxHeight 이하인지. 반환: 윗면 위치, 높이
function Collision:FindStepTop(hitPos: Vector3, dir: Vector3, feetY: number, maxHeight: number, debug: number?)
	local probe = hitPos + dir * 0.6
	local start = Vector3.new(probe.X, feetY + maxHeight + 0.6, probe.Z)
	if self:PointBlocked(start) then
		return nil
	end
	local down = self:Ray(start, Vector3.new(0, -(maxHeight + 1.0), 0), debug)
	if not down or down.Normal.Y < Collision.cosMaxWalk() then
		return nil
	end
	local height = down.Position.Y - feetY
	if height > maxHeight or height < 0.25 then
		return nil
	end
	return down.Position, height
end

-- 모서리 비켜가기: 장애물 직전 지점에서 옆으로 offset 만큼 비켜 있으면 지나갈 수 있는지
--  · 지금 위치 → 비켜간 지점(대각선) 경로가 비어 있고
--  · 그 지점에서 앞으로 더 가도(장애물 두께) 막히지 않아야 함
-- preferSign: 같은 거리면 먼저 시도할 쪽 (+1 오른쪽 / -1 왼쪽, 예: 플레이어 좌우 입력)
function Collision:FindCornerNudge(rootPos: Vector3, dir: Vector3, dist: number, debug: number?, preferSign: number?, upper: number?, lower: number?): Vector3?
	local right = Util.safeUnit(dir:Cross(UP))
	if right.Magnitude < 0.5 then
		return nil
	end
	local maxShift = Config.Collision.CornerNudgeMax
	local first = (preferSign and preferSign < 0) and -1 or 1
	local reach = math.max(dist - 0.2, 0)
	for _, frac in ipairs({ 0.15, 0.3, 0.45, 0.6, 0.8, 1 }) do
		for _, sign in ipairs({ first, -first }) do
			local offset = right * (maxShift * frac * sign)
			local target = rootPos + dir * reach + offset
			if not self:CapsuleBlocked(target, 0.9, nil, upper, lower) then
				local path = target - rootPos
				if not self:SweepCapsule(rootPos, path.Unit, path.Magnitude, nil, upper, lower)
					and not self:SweepCapsule(target, dir, 3.5, debug, upper, lower)
				then
					return offset
				end
			end
		end
	end
	return nil
end

-- 파쿠르 장애물 분석 ------------------------------------------------------------------
local SCAN_HEIGHTS = { 0.6, 1.5, 2.5, 3.5, 4.6, 6.0, 7.5, 9.0, 10.5 }

-- 진행 방향 dir 앞 distance 이내의 장애물을 분석한다.
-- 반환: nil(비어 있음) 또는 {
--   kind = "obstacle" | "wall"(너무 높음), distance(루트→면), height(발 기준), topY,
--   depth(진행 방향 두께, 두꺼우면 math.huge), landingY, standable, clearAbove, normal, into, dir }
function Collision:ScanObstacle(rootPos: Vector3, feetY: number, dir: Vector3, distance: number, maxHeight: number, debug: number?)
	dir = Util.safeUnit(Util.flat(dir))
	if dir.Magnitude < 0.5 then
		return nil
	end
	local cosWalk = Collision.cosMaxWalk()
	local front = nil
	for _, h in ipairs(SCAN_HEIGHTS) do
		if h <= maxHeight + 0.6 then
			local origin = Vector3.new(rootPos.X, feetY + h, rootPos.Z)
			-- 시작점이 지형 속이면 제외 (그 파트를 무시하고 뒤의 숨은 면을 장애물로 오인함)
			if not self:PointBlocked(origin) then
				local hit = self:Ray(origin, dir * distance, debug)
				if hit and hit.Normal.Y < cosWalk then
					if not front or hit.Distance < front.Distance - 0.3 then
						front = hit
					end
				end
			end
		end
	end
	if not front then
		return nil
	end
	local nFlat = Util.safeUnit(Util.flat(front.Normal))
	local into = (nFlat.Magnitude > 0.5) and -nFlat or dir
	local result = {
		kind = "wall",
		distance = front.Distance,
		normal = front.Normal,
		into = into,
		dir = dir,
		frontPoint = front.Position,
		instance = front.Instance,
		height = math.huge,
		depth = math.huge,
		standable = false,
		clearAbove = false,
	}

	-- 윗면
	local probe = front.Position + dir * 0.45
	local topStart = Vector3.new(probe.X, feetY + maxHeight + 1.0, probe.Z)
	if self:PointBlocked(topStart) then
		return result -- 허용 높이보다 높은 벽
	end
	local down = self:Ray(topStart, Vector3.new(0, -(maxHeight + 1.8), 0), debug)
	if not down or down.Normal.Y < cosWalk then
		return result
	end
	local topY = down.Position.Y
	result.topY = topY
	result.topPoint = down.Position
	result.height = topY - feetY

	-- 두께: 윗면이 진행 방향으로 얼마나 이어지는지
	local depth = 0.3
	local thick = true
	for _, k in ipairs({ 1.2, 2.4, 3.6, 4.8, 6.0 }) do
		local p = front.Position + dir * k
		local origin = Vector3.new(p.X, topY + 1.2, p.Z)
		local continues
		if self:PointBlocked(origin) then
			continues = true -- 윗면보다 더 높아짐 (오르막/계단): 이어지는 면
		else
			local d = self:Ray(origin, Vector3.new(0, -2.0, 0), debug)
			continues = d ~= nil and d.Position.Y > topY - 0.8 -- 같거나 더 높은 면이 이어짐
		end
		if continues then
			depth = k
		else
			thick = false
			break
		end
	end
	result.depth = thick and math.huge or depth

	-- 넘어간 뒤 착지 높이
	if not thick then
		local beyond = front.Position + dir * (depth + 1.6)
		local land = self:Ray(Vector3.new(beyond.X, topY + 1.0, beyond.Z), Vector3.new(0, -(topY - feetY) - 40, 0), debug)
		result.landingY = land and land.Position.Y or (feetY - 40)
	end

	-- 윗면에 설 공간 / 장애물 위로 지나갈 공간
	local standOffset = thick and 1.6 or math.max(depth * 0.5, 0.3)
	local standXZ = front.Position + dir * standOffset
	result.standable = not self:CapsuleBlocked(Vector3.new(standXZ.X, topY + 3.1, standXZ.Z), 0.9, debug)
	local overXZ = front.Position + dir * math.min(depth * 0.5, 1.5)
	result.clearAbove = not self:CapsuleBlocked(Vector3.new(overXZ.X, topY + Config.Vault.Clearance + 0.25, overXZ.Z), 0.8, debug)
	result.kind = "obstacle"
	if debug and DebugDraw.Enabled then
		DebugDraw.Point(down.Position, DebugDraw.Colors.Path, debug, 0.6)
	end
	return result
end

-- 벽 찾기 (월런 / 월점프): dirToWall 방향에 수직인 벽이 두 높이에서 모두 감지되어야 함
function Collision:FindWall(rootPos: Vector3, dirToWall: Vector3, distance: number, debug: number?)
	dirToWall = Util.safeUnit(Util.flat(dirToWall))
	if dirToWall.Magnitude < 0.5 then
		return nil
	end
	local hits = {}
	for _, oy in ipairs({ 0.1, 1.4 }) do
		local hit = self:Ray(rootPos + UP * oy, dirToWall * distance, debug)
		if not hit or math.abs(hit.Normal.Y) > 0.3 then
			return nil
		end
		table.insert(hits, hit)
	end
	local n = Util.safeUnit(Util.flat(hits[1].Normal + hits[2].Normal))
	if n.Magnitude < 0.5 or n:Dot(dirToWall) > -0.3 then
		return nil
	end
	if debug and DebugDraw.Enabled then
		DebugDraw.Line(hits[1].Position, hits[1].Position + n * 2, DebugDraw.Colors.Wall, debug, 0.12)
	end
	return {
		normal = n,
		point = hits[1].Position,
		distance = math.min(hits[1].Distance, hits[2].Distance),
		instance = hits[1].Instance,
	}
end

-- 낮은 틈 (슬라이드로 통과): 머리 높이는 막히고 허리 높이는 비어 있음
function Collision:FindLowGap(rootPos: Vector3, feetY: number, dir: Vector3, distance: number, debug: number?)
	local head = self:Ray(Vector3.new(rootPos.X, feetY + 4.4, rootPos.Z), dir * distance, debug)
	if not head or head.Normal.Y > 0.5 then
		return nil
	end
	local low = self:Ray(Vector3.new(rootPos.X, feetY + 1.3, rootPos.Z), dir * (head.Distance + 2.5), debug)
	if low then
		return nil
	end
	local p = head.Position + dir * 0.6
	local up = self:Ray(Vector3.new(p.X, feetY + 1.0, p.Z), Vector3.new(0, 4.5, 0), debug)
	local gap = up and (up.Position.Y - feetY) or 6
	if gap < 3.4 or gap > 5.2 then
		return nil
	end
	return { distance = head.Distance, gap = gap }
end

-- 좁은 발판: 진행 방향 기준 좌/우 가장자리까지 거리
local function edgeDistance(self, base: Vector3, right: Vector3, sign: number, feetY: number, maxHalf: number, debug: number?)
	local step = 0.55
	local d = 0
	while d < maxHalf do
		d += step
		local p = base + right * (sign * d)
		local hit = self:Ray(Vector3.new(p.X, feetY + 1.0, p.Z), Vector3.new(0, -2.3, 0), debug)
		if not hit or hit.Position.Y < feetY - 1.0 then
			return d - step * 0.5
		end
	end
	return nil
end

-- 반환: { width, center(루트 기준 오른쪽(+) 오프셋), axis(발판 방향), right }
function Collision:ProbePlatform(rootPos: Vector3, feetY: number, dir: Vector3, debug: number?)
	local maxHalf = Config.Narrow.MaxWidth * 0.5 + 0.4
	local right = Util.safeUnit(dir:Cross(UP))
	local base = Vector3.new(rootPos.X, 0, rootPos.Z)
	local l0 = edgeDistance(self, base, right, -1, feetY, maxHalf, debug)
	if not l0 then
		return nil
	end
	local r0 = edgeDistance(self, base, right, 1, feetY, maxHalf, debug)
	if not r0 then
		return nil
	end
	local width = l0 + r0
	if width > Config.Narrow.MaxWidth then
		return nil
	end
	local center = (r0 - l0) * 0.5
	local axis = dir
	local ahead = base + dir * 3
	local l1 = edgeDistance(self, ahead, right, -1, feetY, maxHalf, debug)
	local r1 = l1 and edgeDistance(self, ahead, right, 1, feetY, maxHalf, debug)
	if l1 and r1 then
		local center1 = (r1 - l1) * 0.5
		axis = Util.safeUnit(dir * 3 + right * (center1 - center))
	end
	return { width = width, center = center, axis = axis, right = right }
end

-- 좁은 길 경로 추적 -----------------------------------------------------------------
-- base에서 right 방향으로 [-half, half] 를 step 간격으로 훑어, 발 높이 근처 바닥 구간 중
-- offset 0 에 가장 가까운 연속 구간을 찾는다. 반환: 중심 오프셋, 폭, 탐색 범위 끝까지 바닥인지(넓은 바닥)
local function crossSection(self, base: Vector3, right: Vector3, feetY: number, half: number, step: number)
	local n = math.floor(half / step + 0.5)
	local solid = {}
	for i = -n, n do
		local p = base + right * (i * step)
		local hit = Workspace:Raycast(Vector3.new(p.X, feetY + 1.0, p.Z), Vector3.new(0, -2.6, 0), self.rayParams)
		solid[i] = hit ~= nil and hit.Position.Y >= feetY - 1.3 and hit.Normal.Y >= 0.6
	end
	local seed = nil
	for k = 0, n do
		if solid[k] then
			seed = k
			break
		end
		if solid[-k] then
			seed = -k
			break
		end
	end
	if not seed then
		return nil
	end
	local lo, hi = seed, seed
	while lo - 1 >= -n and solid[lo - 1] do
		lo -= 1
	end
	while hi + 1 <= n and solid[hi + 1] do
		hi += 1
	end
	local left, rightEdge = (lo - 0.5) * step, (hi + 0.5) * step
	return (left + rightEdge) * 0.5, rightEdge - left, (lo == -n or hi == n)
end

-- 발밑부터 진행 방향 앞으로 길의 단면을 연속으로 조사해 중심선(점 목록)을 만든다.
-- 단면마다 방향을 갱신하므로 꺾인 길(대각선 빔)도 따라간다. 넓은 바닥이면 nil.
-- 반환: { points = { {pos, width, dir}... } }
function Collision:ProbeNarrowPath(rootPos: Vector3, feetY: number, dir: Vector3, maxWidth: number, speed: number, debug: number?)
	dir = Util.safeUnit(Util.flat(dir))
	if dir.Magnitude < 0.5 then
		return nil
	end
	local N = Config.Narrow
	local right = Util.safeUnit(dir:Cross(UP))
	local base = Vector3.new(rootPos.X, 0, rootPos.Z)
	-- 빠른 배제: 몸 좌우 바깥에도 바닥이 있으면 넓은 바닥
	local probe = maxWidth * 0.5 + 0.2
	local sideHits = 0
	for _, s in ipairs({ -1, 1 }) do
		local p = base + right * (probe * s)
		local hit = Workspace:Raycast(Vector3.new(p.X, feetY + 1.0, p.Z), Vector3.new(0, -2.6, 0), self.rayParams)
		if hit and hit.Position.Y >= feetY - 1.3 then
			sideHits += 1
		end
	end
	local half = maxWidth * 0.5 + 1.2
	local step = 0.4
	local stepLen = N.MarchStep * (1 + speed / 60)
	local cur, curDir = base, dir
	local approach = false
	local w0 = 99
	if sideHits == 2 then
		approach = true
	else
		local off0, width0, open0 = crossSection(self, base, right, feetY, half, step)
		if not off0 or open0 or width0 > maxWidth then
			approach = true
		else
			cur = base + right * off0
			w0 = width0
		end
	end
	-- 넓은 바닥 위(approach): 입력 방향 앞에 좁은 길 입구가 있으면 미리 그 중심선으로 안내 (접근 보조)
	local points = { { pos = cur, width = w0, dir = dir } }
	local narrowFound = not approach
	local approachSteps = 0
	for _ = 1, N.MarchCount + (approach and N.ApproachSteps or 0) do
		local nextBase = cur + curDir * stepLen
		local rgt = Util.safeUnit(curDir:Cross(UP))
		if not narrowFound then
			-- 아직 넓은 바닥이면 양옆 2점만 확인 (비용 절약)
			local both = 0
			for _, s in ipairs({ -1, 1 }) do
				local p = nextBase + rgt * (probe * s)
				local hit = Workspace:Raycast(Vector3.new(p.X, feetY + 1.0, p.Z), Vector3.new(0, -2.6, 0), self.rayParams)
				if hit and hit.Position.Y >= feetY - 1.3 then
					both += 1
				end
			end
			if both == 2 then
				approachSteps += 1
				if approachSteps > N.ApproachSteps then
					break
				end
				cur = nextBase
				continue
			end
		end
		local off, w, open = crossSection(self, nextBase, rgt, feetY, half, step)
		if not off then
			break -- 길이 끝남 (틈/낭떠러지)
		end
		if open or w > maxWidth * 1.5 then
			if narrowFound then
				break -- 길이 다시 넓어짐
			end
			approachSteps += 1
			if approachSteps > N.ApproachSteps then
				break
			end
			cur = nextBase -- 아직 넓은 바닥: 입력 방향으로 계속 탐색
		else
			narrowFound = true
			local center = nextBase + rgt * off
			if #points > 1 or not approach then
				curDir = Util.safeUnit(curDir:Lerp(Util.safeUnit(center - cur), 0.7))
			end
			cur = center
			table.insert(points, { pos = center, width = w, dir = curDir })
		end
	end
	if not narrowFound or #points < 1 then
		return nil
	end
	if approach and #points < 2 then
		return nil
	end
	if debug and DebugDraw.Enabled then
		local prev = nil
		for _, pt in ipairs(points) do
			local c = Vector3.new(pt.pos.X, feetY + 0.2, pt.pos.Z)
			local r = Util.safeUnit(pt.dir:Cross(UP)) * (pt.width * 0.5)
			DebugDraw.Point(c, DebugDraw.Colors.Path, debug, 0.35)
			DebugDraw.Point(c + r, DebugDraw.Colors.Hit, debug, 0.25)
			DebugDraw.Point(c - r, DebugDraw.Colors.Hit, debug, 0.25)
			if prev then
				DebugDraw.Line(prev, c, DebugDraw.Colors.Path, debug, 0.08)
			end
			prev = c
		end
	end
	return { points = points, approach = approach }
end

-- 천장 확인: HipHeight를 currentHip → targetHip 으로 올려도 머리가 닿지 않는지
function Collision:CanStand(rootCF: CFrame, currentHip: number, targetHip: number): boolean
	local rise = targetHip - currentHip
	if rise <= 0.02 then
		return true
	end
	local pos = rootCF.Position
	local bottom = pos.Y + 1.1
	local top = pos.Y + 2 + rise + 0.1
	local center = Vector3.new(pos.X, (top + bottom) / 2, pos.Z)
	return not self:BoxBlocked(CFrame.new(center) * rootCF.Rotation, Vector3.new(1.7, top - bottom, 0.9))
end

-- 벽 위 턱 (갈고리 턱 보조용)
function Collision:FindLedgeAbove(anchor: Vector3, wallNormal: Vector3, maxAbove: number)
	if math.abs(wallNormal.Y) > 0.6 then
		return nil
	end
	local nFlat = Util.safeUnit(Util.flat(wallNormal))
	if nFlat.Magnitude < 0.5 then
		return nil
	end
	local into = -nFlat
	local probeXZ = anchor + into * 0.6
	local start = Vector3.new(probeXZ.X, anchor.Y + maxAbove + 0.5, probeXZ.Z)
	if self:PointBlocked(start) then
		return nil
	end
	local down = self:Ray(start, Vector3.new(0, -(maxAbove + 1.0), 0))
	if not down or down.Normal.Y < Collision.cosMaxWalk() or down.Position.Y < anchor.Y - 0.5 then
		return nil
	end
	local standPos = down.Position + into * 0.8 + Vector3.new(0, 3.1, 0)
	if self:CapsuleBlocked(standPos, 0.9) then
		return nil
	end
	return { top = down.Position, into = into, wallNormal = nFlat }
end

return Collision
