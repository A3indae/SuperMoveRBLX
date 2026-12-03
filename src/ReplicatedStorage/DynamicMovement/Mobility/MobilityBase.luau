--[[
	DynamicMovement / Mobility / MobilityBase
	기동 모듈 공통 베이스 (쿨타임 관리 + 기본 콜백).

	새 모듈 만들기:
		local Base = require(script.Parent.MobilityBase)
		local Dash = setmetatable({}, { __index = Base })
		Dash.__index = Dash
		function Dash.new(controller, config)
			return setmetatable(Base.new(controller, config, "Dash"), Dash)
		end
		function Dash:OnAbilityPressed() ... end
		return Dash
	→ Mobility 폴더에 넣고 Config.Modules.Order / Config.Modules.Dash 에 등록하면 됩니다.

	컨트롤러가 호출하는 콜백:
		OnEquip / OnUnequip / OnCharacterReset / Cancel(reason)
		OnAbilityPressed / OnAbilityReleased / OnCrouchPressed
		OnJumpPressedInAir() -> boolean   (true면 점프 입력 소비)
		OnJumpDuringOverride() -> boolean (BeginOverride 중 점프)
		OnLanded(impact)
		Update(dt)                        (매 렌더 프레임)
		PhysicsStep(dt, velocity) -> velocity (BeginOverride 중 물리 담당)
]]

local Base = {}
Base.__index = Base

function Base.new(controller, config, name: string)
	local self = setmetatable({}, Base)
	self.controller = controller
	self.config = config
	self.name = name
	self.displayName = config.DisplayName or name
	self.cooldownEnd = 0
	self.cooldownTotal = config.Cooldown or 0
	self.equipped = false
	self.poseName = nil
	return self
end

function Base:StartCooldown(seconds: number?)
	local s = seconds or self.config.Cooldown or 0
	self.cooldownTotal = s
	self.cooldownEnd = os.clock() + s
end

function Base:GetCooldownRemaining(): number
	return math.max(0, self.cooldownEnd - os.clock())
end

function Base:IsReady(): boolean
	return self:GetCooldownRemaining() <= 0
end

function Base:IsActive(): boolean
	return false
end

function Base:OnEquip()
	self.equipped = true
end

function Base:OnUnequip()
	self.equipped = false
	self:Cancel("unequip")
end

function Base:OnCharacterReset()
	self:Cancel("reset")
end

function Base:Cancel(_reason: string?) end
function Base:OnAbilityPressed(): boolean
	return false
end
function Base:OnAbilityReleased() end
function Base:OnCrouchPressed() end
function Base:OnJumpPressedInAir(): boolean
	return false
end
function Base:OnJumpDuringOverride(): boolean
	return false
end
function Base:OnLanded(_impact: number) end
function Base:Update(_dt: number) end
function Base:PhysicsStep(_dt: number, velocity: Vector3): Vector3
	return velocity
end
function Base:GetPoseTarget(): Vector3?
	return nil
end

-- 조준선 표시용 (nil = 표시 안 함, true/false = 조준 가능 여부)
function Base:GetAimState(): boolean?
	return nil
end

function Base:GetHUDInfo()
	return {
		name = self.name,
		displayName = self.displayName,
		cooldownRemaining = self:GetCooldownRemaining(),
		cooldownTotal = self.cooldownTotal,
		active = self:IsActive(),
		hint = self.hint,
	}
end

return Base
