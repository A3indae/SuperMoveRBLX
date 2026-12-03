--[[
	DynamicMovementServer
	· 장착 기동 모듈 관리: Player 속성 "MobilityModule" (클라이언트가 이 값을 따라 장착)
	  → 로드아웃/상점 등에서 player:SetAttribute("MobilityModule", "Grapple") 처럼 설정하면 됩니다.
	· 다른 플레이어에게 보여줄 표시용 상태 중계: 캐릭터 속성 DM_State / DM_Grapple
	이동 자체는 클라이언트 권한(네트워크 소유권)으로 동작합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Root = ReplicatedStorage:WaitForChild("DynamicMovement")
local Config = require(Root:WaitForChild("Config"))
local remote = Root:WaitForChild("Remote")

local VALID_STATES = {
	None = true,
	Slide = true,
	Crouch = true,
	Vault = true,
	Mantle = true,
	WallRunL = true,
	WallRunR = true,
	WallJump = true,
	Thrust = true,
	Grapple = true,
	Balance = true,
	Roll = true,
}

-- 캐릭터 몸통용 충돌 그룹 (클라이언트가 몸통을 이 그룹으로 넣고 둥근 캡슐로 충돌)
local PhysicsService = game:GetService("PhysicsService")
if not PhysicsService:IsCollisionGroupRegistered("DM_Ghost") then
	PhysicsService:RegisterCollisionGroup("DM_Ghost")
end
for _, group in ipairs(PhysicsService:GetRegisteredCollisionGroups()) do
	PhysicsService:CollisionGroupSetCollidable("DM_Ghost", group.name, false)
end
local VALID_MODULES = {}
for _, name in ipairs(Config.Modules.Order) do
	VALID_MODULES[name] = true
end

-- 플레이어별 메시지 제한 (토큰 버킷)
local RATE = 40
local buckets = {}

local function allow(player: Player): boolean
	local now = os.clock()
	local b = buckets[player]
	if not b then
		b = { tokens = RATE, t = now }
		buckets[player] = b
	end
	b.tokens = math.min(RATE, b.tokens + (now - b.t) * RATE)
	b.t = now
	if b.tokens < 1 then
		return false
	end
	b.tokens -= 1
	return true
end

local function isFiniteVector(v): boolean
	return typeof(v) == "Vector3" and v.X == v.X and v.Y == v.Y and v.Z == v.Z and v.Magnitude < 1e6
end

remote.OnServerEvent:Connect(function(player: Player, kind, value)
	if not allow(player) then
		return
	end
	local character = player.Character
	if kind == "S" then
		if character and type(value) == "string" and VALID_STATES[value] then
			character:SetAttribute("DM_State", value)
		end
	elseif kind == "G" then
		if not character then
			return
		end
		if value == false then
			character:SetAttribute("DM_Grapple", nil)
		elseif isFiniteVector(value) then
			local root = character:FindFirstChild("HumanoidRootPart")
			local grappleConfig = Config.Modules.Grapple
			local range = (grappleConfig and grappleConfig.Range or 150) + 40
			if root and (root.Position - value).Magnitude <= range then
				character:SetAttribute("DM_Grapple", value)
			end
		end
	elseif kind == "M" then
		-- 테스트용 모듈 전환 요청 (실제 게임에서는 Tuning 속성 General_AllowTestModuleCycle = false 로 끄고 서버에서 지정)
		if Config.General.AllowTestModuleCycle and type(value) == "string" and VALID_MODULES[value] then
			player:SetAttribute("MobilityModule", value)
		end
	end
end)

local function onPlayer(player: Player)
	if player:GetAttribute("MobilityModule") == nil then
		player:SetAttribute("MobilityModule", Config.Modules.Default)
	end
end

Players.PlayerAdded:Connect(onPlayer)
for _, player in ipairs(Players:GetPlayers()) do
	onPlayer(player)
end
Players.PlayerRemoving:Connect(function(player)
	buckets[player] = nil
end)
