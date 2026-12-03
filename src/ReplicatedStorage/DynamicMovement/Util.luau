--[[
	DynamicMovement / Util
	벡터 수학과 Source 엔진식 가속/마찰 함수 모음.
]]

local Util = {}

function Util.flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

function Util.safeUnit(v: Vector3): Vector3
	local m = v.Magnitude
	if m < 1e-6 then
		return Vector3.zero
	end
	return v / m
end

-- 벡터를 평면(법선 n)에 투영
function Util.projectOnPlane(v: Vector3, n: Vector3): Vector3
	return v - n * v:Dot(n)
end

-- 프레임레이트와 무관한 부드러운 보간
function Util.damp(a: number, b: number, speed: number, dt: number): number
	return a + (b - a) * (1 - math.exp(-speed * dt))
end

function Util.dampVector(a: Vector3, b: Vector3, speed: number, dt: number): Vector3
	return a:Lerp(b, 1 - math.exp(-speed * dt))
end

function Util.clamp01(x: number): number
	return math.clamp(x, 0, 1)
end

function Util.smoothstep(x: number): number
	x = math.clamp(x, 0, 1)
	return x * x * (3 - 2 * x)
end

function Util.easeOutQuad(x: number): number
	x = math.clamp(x, 0, 1)
	return 1 - (1 - x) * (1 - x)
end

-- -pi~pi 범위로 각도 차이
function Util.angleDelta(a: number, b: number): number
	local d = (b - a) % (2 * math.pi)
	if d > math.pi then
		d -= 2 * math.pi
	end
	return d
end

-- 단위 벡터 from 을 to 쪽으로 최대 maxAngle(rad)만큼 회전
function Util.rotateTowards(from: Vector3, to: Vector3, maxAngle: number): Vector3
	local dot = math.clamp(from:Dot(to), -1, 1)
	local angle = math.acos(dot)
	if angle <= maxAngle or angle < 1e-4 then
		return to
	end
	local axis = from:Cross(to)
	if axis.Magnitude < 1e-6 then
		axis = Vector3.yAxis
	else
		axis = axis.Unit
	end
	return CFrame.fromAxisAngle(axis, maxAngle) * from
end

-- Source 엔진의 Accelerate: wishDir 방향 속도가 wishSpeed에 도달할 때까지만 가속
-- (현재 속도가 더 빠르면 감속하지 않음 → 관성 유지)
function Util.accelerate(vel: Vector3, wishDir: Vector3, wishSpeed: number, accel: number, dt: number, accelBase: number?): Vector3
	local current = vel:Dot(wishDir)
	local add = wishSpeed - current
	if add <= 0 then
		return vel
	end
	local accelSpeed = math.min(accel * dt * (accelBase or wishSpeed), add)
	return vel + wishDir * accelSpeed
end

-- Source 엔진의 Friction: 속도에 비례해 감속, stopSpeed 이하에서는 stopSpeed 기준으로 감속
function Util.applyFriction(vel: Vector3, friction: number, stopSpeed: number, dt: number): Vector3
	local speed = vel.Magnitude
	if speed < 1e-3 then
		return Vector3.zero
	end
	local control = math.max(speed, stopSpeed)
	local newSpeed = math.max(speed - control * friction * dt, 0)
	return vel * (newSpeed / speed)
end

-- 방향 벡터의 경사 sin 값(양수 = 오르막)
function Util.gradeOf(dirOnPlane: Vector3): number
	return dirOnPlane.Y
end

function Util.isFinite(v: Vector3): boolean
	return v.X == v.X and v.Y == v.Y and v.Z == v.Z
		and math.abs(v.X) < 1e6 and math.abs(v.Y) < 1e6 and math.abs(v.Z) < 1e6
end

-- 키코드 목록 포함 여부
function Util.keyIn(list: { Enum.KeyCode }, key: Enum.KeyCode): boolean
	for _, k in ipairs(list) do
		if k == key then
			return true
		end
	end
	return false
end

-- 간단한 시그널
local Signal = {}
Signal.__index = Signal

function Signal.new()
	return setmetatable({ _handlers = {} }, Signal)
end

function Signal:Connect(fn)
	local handlers = self._handlers
	table.insert(handlers, fn)
	return {
		Disconnect = function()
			local i = table.find(handlers, fn)
			if i then
				table.remove(handlers, i)
			end
		end,
	}
end

function Signal:Fire(...)
	for _, fn in ipairs(table.clone(self._handlers)) do
		task.spawn(fn, ...)
	end
end

Util.Signal = Signal

return Util
