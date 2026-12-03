--[[
	DynamicMovement / DebugDraw
	판정 범위 시각화 (레이캐스트 / 구 스위프 / 스캔 영역). 기본 F2로 켜고 끕니다.
	색: 초록 = 빗나감(비어 있음), 빨강 = 맞음, 노랑 = 선택된 동작 경로, 파랑 = 보조 정보
]]

local RunService = game:GetService("RunService")

local DebugDraw = {}
DebugDraw.Enabled = false

DebugDraw.Colors = {
	Miss = Color3.fromRGB(80, 255, 120),
	Hit = Color3.fromRGB(255, 70, 70),
	Path = Color3.fromRGB(255, 220, 60),
	Info = Color3.fromRGB(90, 180, 255),
	Wall = Color3.fromRGB(255, 120, 255),
}

local folder: Folder? = nil
local pools = { Block = {}, Ball = {} }
local active = {}
local FAR = CFrame.new(0, -10000, 0)

function DebugDraw.Init(parent: Instance)
	if folder then
		return
	end
	folder = Instance.new("Folder")
	folder.Name = "DM_Debug"
	folder.Parent = parent
	RunService.Heartbeat:Connect(function()
		if #active == 0 then
			return
		end
		local now = os.clock()
		for i = #active, 1, -1 do
			local entry = active[i]
			if now >= entry.expire or not DebugDraw.Enabled then
				entry.part.Transparency = 1
				entry.part.CFrame = FAR
				table.insert(pools[entry.kind], entry.part)
				table.remove(active, i)
			end
		end
	end)
end

local function acquire(kind: string): BasePart
	local part = table.remove(pools[kind])
	if not part then
		part = Instance.new("Part")
		part.Name = "DebugShape"
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = false
		part.Material = Enum.Material.Neon
		part.Shape = (kind == "Ball") and Enum.PartType.Ball or Enum.PartType.Block
		part.Parent = folder
	end
	return part
end

local function track(part: BasePart, kind: string, duration: number?)
	table.insert(active, { part = part, kind = kind, expire = os.clock() + (duration or 0.03) })
end

function DebugDraw.Line(a: Vector3, b: Vector3, color: Color3, duration: number?, width: number?)
	if not (DebugDraw.Enabled and folder) then
		return
	end
	local length = (b - a).Magnitude
	if length < 1e-3 then
		return
	end
	local w = width or 0.07
	local part = acquire("Block")
	part.Size = Vector3.new(w, w, length)
	part.CFrame = CFrame.lookAt((a + b) * 0.5, b)
	part.Color = color
	part.Transparency = 0.2
	track(part, "Block", duration)
end

function DebugDraw.Sphere(center: Vector3, radius: number, color: Color3, duration: number?, transparency: number?)
	if not (DebugDraw.Enabled and folder) then
		return
	end
	local part = acquire("Ball")
	part.Size = Vector3.one * (radius * 2)
	part.CFrame = CFrame.new(center)
	part.Color = color
	part.Transparency = transparency or 0.75
	track(part, "Ball", duration)
end

function DebugDraw.Point(position: Vector3, color: Color3, duration: number?, size: number?)
	DebugDraw.Sphere(position, (size or 0.35) * 0.5, color, duration, 0.1)
end

function DebugDraw.Box(cf: CFrame, size: Vector3, color: Color3, duration: number?)
	if not (DebugDraw.Enabled and folder) then
		return
	end
	local part = acquire("Block")
	part.Size = size
	part.CFrame = cf
	part.Color = color
	part.Transparency = 0.82
	track(part, "Block", duration)
end

-- 레이 결과 그리기 도우미
function DebugDraw.Ray(origin: Vector3, direction: Vector3, result, duration: number?)
	if not DebugDraw.Enabled then
		return
	end
	if result then
		DebugDraw.Line(origin, result.Position, DebugDraw.Colors.Hit, duration)
		DebugDraw.Point(result.Position, DebugDraw.Colors.Hit, duration)
	else
		DebugDraw.Line(origin, origin + direction, DebugDraw.Colors.Miss, duration)
	end
end

function DebugDraw.Sweep(origin: Vector3, radius: number, direction: Vector3, result, duration: number?)
	if not DebugDraw.Enabled then
		return
	end
	local endPos
	if result then
		endPos = origin + direction.Unit * result.Distance
		DebugDraw.Sphere(endPos, radius, DebugDraw.Colors.Hit, duration)
		DebugDraw.Point(result.Position, DebugDraw.Colors.Hit, duration)
	else
		endPos = origin + direction
		DebugDraw.Sphere(endPos, radius, DebugDraw.Colors.Miss, duration, 0.88)
	end
	DebugDraw.Line(origin, endPos, result and DebugDraw.Colors.Hit or DebugDraw.Colors.Miss, duration, 0.05)
end

return DebugDraw
