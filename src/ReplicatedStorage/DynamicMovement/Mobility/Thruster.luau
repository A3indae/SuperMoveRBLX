--[[
	DynamicMovement / Mobility / Thruster (추진기)
	공중에서 한 번 더 도약하되, '점프를 한 번 더'가 아니라 추진제로 밀어내는 로켓 가속.
	· 발동: 공중에서 스페이스(주변에 벽/턱 동작이 없을 때) 또는 Q (지상에서 Q면 떠오르며 점화)
	· 점화 순간 낙하를 멈추고, 연소 시간 동안 카메라 방향(+상향)으로 계속 가속
	· 연소 중 카메라를 돌리면 추력 방향도 따라감 (로켓 조종 느낌)
	· 쿨타임 5초 (점화 시점부터)
]]

local Root = script.Parent.Parent
local Config = require(Root.Config)
local Util = require(Root.Util)
local Base = require(script.Parent.MobilityBase)

local Thruster = setmetatable({}, { __index = Base })
Thruster.__index = Thruster

local UP = Vector3.yAxis

function Thruster.new(controller, config)
	local self = setmetatable(Base.new(controller, config, "Thruster"), Thruster)
	self.poseName = "Thrust"
	self.burning = false
	return self
end

function Thruster:_canUse(): boolean
	local c = self.controller
	return self.equipped and c:IsAlive() and self:IsReady() and not self.burning and c.state ~= "Traverse"
end

function Thruster:OnJumpPressedInAir(): boolean
	if not self:_canUse() then
		return false
	end
	local c = self.controller
	-- 착지 직전이면 버니합 점프를 우선
	if c:GetGroundDistance() < 1.2 and c:GetVelocity().Y < 0 then
		return false
	end
	self:_ignite(false)
	return true
end

function Thruster:OnAbilityPressed(): boolean
	if self:_canUse() then
		self:_ignite(self.controller.grounded)
		return true
	end
	if not self:IsReady() then
		self.controller:Toast(string.format("추진기 충전 중 %.1fs", self:GetCooldownRemaining()), Color3.fromRGB(200, 200, 210))
	end
	return false
end

-- 추력 방향: 카메라 시선 + 상향 바이어스 (너무 아래를 보면 수평으로 제한)
function Thruster:_thrustDir(): Vector3
	local look = workspace.CurrentCamera.CFrame.LookVector
	if look.Y < -0.35 then
		look = Util.safeUnit(Vector3.new(look.X, -0.35, look.Z))
	end
	return Util.safeUnit(look + UP * self.config.UpBias)
end

function Thruster:_ignite(fromGround: boolean)
	local c = self.controller
	local cfg = self.config
	local v = c:GetVelocity()
	self.entrySpeed = Vector3.new(v.X, 0, v.Z).Magnitude
	-- 점화: 낙하를 즉시 멈춤 (점프가 아니라 로켓이 받쳐주는 느낌)
	local lift = fromGround and cfg.GroundLift or cfg.IgnitionLift
	v = Vector3.new(v.X, math.max(v.Y, lift), v.Z)
	if fromGround then
		c:NotifyJumped()
	end
	c:SetVelocity(v)
	self.dir = self:_thrustDir()
	self.burning = true
	self.burnEnd = os.clock() + cfg.Duration
	self:StartCooldown()
	c:BeginOverride(self)
	c.effects:SetThrust(true)
	c.effects:Play("Thrust")
	c.effects:Ring(c:GetFeetPosition() + Vector3.new(0, 0.5, 0), Color3.fromRGB(255, 170, 80), 9)
	c.cameraFX:Impact(1.1)
end

function Thruster:PhysicsStep(dt: number, vel: Vector3): Vector3
	local c = self.controller
	local cfg = self.config
	if not self.burning or os.clock() >= self.burnEnd then
		self:_finish()
		return vel
	end
	-- 연소 중에도 카메라 방향으로 추력을 조종
	self.dir = Util.rotateTowards(self.dir, self:_thrustDir(), math.rad(cfg.SteerRate) * dt)
	local v = vel + self.dir * (cfg.Accel * dt) + UP * (c.gravity * cfg.GravityCancel * dt)
	local h = Vector3.new(v.X, 0, v.Z)
	local maxH = Config.Momentum.MaxSpeed + cfg.MaxSpeedBonus
	if h.Magnitude > maxH then
		h = h.Unit * maxH
	end
	return Vector3.new(h.X, v.Y, h.Z)
end

function Thruster:_finish()
	if not self.burning then
		return
	end
	self.burning = false
	local c = self.controller
	c.effects:SetThrust(false)
	c:EndOverride(self)
	local v = c:GetVelocity()
	c:LogAction("THRUST", self.entrySpeed or 0, Vector3.new(v.X, 0, v.Z).Magnitude)
end

function Thruster:OnJumpDuringOverride(): boolean
	return false
end

function Thruster:Cancel()
	if self.burning then
		self.burning = false
		local c = self.controller
		c.effects:SetThrust(false)
		c:EndOverride(self)
	end
end

function Thruster:IsActive(): boolean
	return self.burning
end

function Thruster:GetHUDInfo()
	local info = Base.GetHUDInfo(self)
	if info.cooldownRemaining <= 0 and not info.active then
		info.hint = "준비 · 공중 스페이스 / Q"
	end
	return info
end

return Thruster
