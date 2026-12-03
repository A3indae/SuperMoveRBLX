--[[
	DynamicMovement / PoseController (v2)
	R6 절차적 애니메이션 — "애니메이션은 이동을 따라간다" (이동이 애니메이션을 기다리지 않음)
	관절은 Motor6D.C0에 포즈 회전을 곱해 구동합니다 (현재 엔진에서는 스크립트가 쓴 Motor6D.Transform이 무시됨).
	로컬 캐릭터는 기본 Animate를 꺼서 절차적 레이어가 전체를 구동(사다리/수영/앉기에서는 다시 켬),
	실제 애니메이션(Id 슬롯)은 Animator로 재생되고 C0 오프셋(기울기·IK)은 그 위에 더해집니다.

	레이어
	 1) 이동: 속도 비례 보폭·주기의 달리기, 가감속 기울기, 선회 뱅크, 옆/뒤 이동 시 하체 비틀기(상체·머리는 카메라),
	         공중 자세(상승 = 무릎 당김 / 하강 = 팔 벌려 균형), 착지 충격, 높은 곳 착지 구르기
	 2) 동작: 볼트 · 맨틀 · 월런 L/R · 월점프 킥 · 슬라이드 · 웅크리기 · 갈고리 · 추진 · 밸런스(좁은 길)
	         → 컨트롤러가 주는 진행도(0~1)로 구동. 원격 플레이어는 복제된 상태(DM_State)로 근사
	 3) 절차적 디테일(IK): 발 IK(경사·계단, 느릴 때), 볼트·맨틀 손 짚기(장애물 모서리), 월런 벽 쪽 손,
	         슬라이드 바닥 손, 갈고리 팔, 시선(머리가 카메라 방향)
	실제 애니메이션 교체: Config.Animation.Id_<이름> 에 애니메이션 ID를 넣으면 그 동작은 AnimationTrack으로 재생되고
	(절차적 포즈는 꺼짐) IK·기울기 같은 디테일 레이어는 계속 위에 적용됩니다.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Root = script.Parent
local Config = require(Root.Config)
local Util = require(Root.Util)

local PoseController = {}
PoseController.__index = PoseController

local rad, sin, cos, clamp, abs = math.rad, math.sin, math.cos, math.clamp, math.abs
local PI = math.pi
local UP = Vector3.yAxis
local DOWN = Vector3.new(0, -1, 0)
local IDENT = CFrame.identity
local REMOTE_RANGE = 300

local function R(x: number, y: number?, z: number?): CFrame
	return CFrame.Angles(rad(x), rad(y or 0), rad(z or 0))
end

local function smooth(x: number): number
	x = clamp(x, 0, 1)
	return x * x * (3 - 2 * x)
end

-- [a, b] 구간에서 0 → 1 → 0
local function bump(u: number, a: number, b: number): number
	if u <= a or u >= b then
		return 0
	end
	return sin((u - a) / (b - a) * PI)
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local MOTORS = {
	{ name = "RootJoint", parent = "HumanoidRootPart" },
	{ name = "Neck", parent = "Torso" },
	{ name = "Left Shoulder", parent = "Torso" },
	{ name = "Right Shoulder", parent = "Torso" },
	{ name = "Left Hip", parent = "Torso" },
	{ name = "Right Hip", parent = "Torso" },
}
local ARM = { L = "Left Shoulder", R = "Right Shoulder" }
local LEG = { L = "Left Hip", R = "Right Hip" }
local SHOULDER_PIVOT = { L = Vector3.new(-1.5, 0.5, 0), R = Vector3.new(1.5, 0.5, 0) }
local HIP_PIVOT = { L = Vector3.new(-0.5, -1, 0), R = Vector3.new(0.5, -1, 0) }

-- 동작 목록 (지속형 + 원샷형). 원샷형은 길이(초)
local ACTIONS = { "Crouch", "Slide", "Balance", "Vault", "Mantle", "WallRunL", "WallRunR", "Thrust", "Grapple", "Tuck", "Roll" }
local ONESHOT = { Tuck = 0.38, Roll = 0.42 }
local FAST_BLEND = { Vault = 40, Mantle = 40, Tuck = 60, Roll = 60, WallRunL = 26, WallRunR = 26, Slide = 24 }
-- 실제 애니메이션 슬롯 이름 (Config.Animation.Id_<이름>)
local TRACK_NAME = {
	Vault = "Vault", Mantle = "Mantle", WallRunL = "WallRunL", WallRunR = "WallRunR", Tuck = "WallJump",
	Slide = "Slide", Roll = "Roll", Grapple = "Grapple", Thrust = "Thrust", Balance = "Balance", Crouch = "Crouch",
}
local LOOPED = { WallRunL = true, WallRunR = true, Slide = true, Grapple = true, Thrust = true, Balance = true, Crouch = true, Run = true, Air = true }

------------------------------------------------------------------------------------
-- 동작 포즈 (Part0 = Torso/HRP 공간에서 관절 피벗 기준 회전)
--  X축 +각: 팔/다리를 앞으로 들기, RootJoint는 몸을 뒤로 젖힘, Neck은 위를 봄
--  Y축 +각: 왼쪽으로 돌림 / Z축 +각: (RootJoint) 왼쪽으로 기울임, (팔·다리) 오른쪽 바깥으로
------------------------------------------------------------------------------------
local POSE = {}

function POSE.Crouch(rig, ctx)
	local swing = sin(rig.phase) * 16 * clamp(ctx.speed / 14, 0, 1) * rig.legDir
	return {
		RootJoint = CFrame.new(0, -0.15, 0) * R(-16, 0, 0),
		Neck = R(14, 0, 0),
		["Right Hip"] = R(72 + swing, 0, 0),
		["Left Hip"] = R(-38 + swing, 0, 0),
		["Right Shoulder"] = R(20, 0, 10),
		["Left Shoulder"] = R(20, 0, -10),
	}
end

-- 슬라이드: 앞다리 펴고 뒷다리 접고, 상체 뒤로 젖힘 (왼손은 IK로 바닥 짚기)
function POSE.Slide(rig, ctx)
	return {
		RootJoint = R(32, 0, -6),
		Neck = R(-24, 0, 4),
		["Right Hip"] = R(64, 0, 6),
		["Left Hip"] = R(12, 0, -24),
		["Right Shoulder"] = R(34, 0, 26),
		["Left Shoulder"] = R(-14, 0, -48),
	}
end

-- 밸런스(좁은 길): 팔을 옆으로 벌리고 천천히 흔들어 균형
function POSE.Balance(rig, ctx)
	local sway = sin(os.clock() * 2.4) * 9
	return {
		["Left Shoulder"] = R(10, 0, -74 + sway),
		["Right Shoulder"] = R(10, 0, 74 + sway),
	}
end

-- 볼트(스피드 볼트): 한 손 짚고 몸을 옆으로 눕혀 다리를 휘둘러 넘김 → 착지 준비
function POSE.Vault(rig, ctx, u)
	local k1 = smooth(u / 0.3)
	local k2 = smooth((u - 0.2) / 0.45)
	local k3 = smooth((u - 0.72) / 0.28)
	local tilt = -30 * k1 * (1 - k3)
	return {
		RootJoint = R(-14 + 12 * k3, 0, tilt),
		Neck = R(6, 0, 20 * k1 * (1 - k3)),
		["Right Hip"] = R(10 + 72 * k2 * (1 - k3 * 0.6), 0, 46 * k2 * (1 - k3)),
		["Left Hip"] = R(6 + 58 * k2 * (1 - k3 * 0.7), 0, 24 * k2 * (1 - k3)),
		["Right Shoulder"] = R(-10 + 30 * k3, 0, 70 * k1 * (1 - k3)),
		["Left Shoulder"] = R(60 * (1 - k3), 0, -10),
	}
end

-- 맨틀: 팔 뻗어 턱 잡기 → 끌어올리며 무릎 올리기 → 일어서기
function POSE.Mantle(rig, ctx, u)
	local reach = 1 - smooth((u - 0.25) / 0.35)
	local knee = bump(u, 0.25, 0.95)
	local stand = smooth((u - 0.75) / 0.25)
	local arm = 160 * reach + 40 * (1 - reach) * (1 - stand)
	return {
		RootJoint = R(-26 * (1 - stand), 0, 0),
		Neck = R(18 * (1 - stand), 0, 0),
		["Left Shoulder"] = R(arm, 0, -14),
		["Right Shoulder"] = R(arm, 0, 14),
		["Right Hip"] = R(20 + 85 * knee, 0, 4),
		["Left Hip"] = R(10 + 25 * knee, 0, -4),
	}
end

-- 월런: 벽 쪽으로 기울이고 빠르게 달림, 바깥 팔 크게 흔들기 (벽 쪽 손은 IK로 벽 짚기)
local function wallRun(sign: number)
	return function(rig, ctx)
		local s = sin(rig.phase)
		local A = 52
		return {
			RootJoint = R(-12, 0, 20 * sign),
			Neck = R(6, 0, -12 * sign),
			["Right Hip"] = R(28 + A * s, 0, -4 * sign),
			["Left Hip"] = R(28 - A * s, 0, -4 * sign),
			["Right Shoulder"] = R(-A * 0.8 * s, 0, 14),
			["Left Shoulder"] = R(A * 0.8 * s, 0, -14),
		}
	end
end
POSE.WallRunL = wallRun(1)
POSE.WallRunR = wallRun(-1)

-- 월점프 킥: 다리로 벽을 차고(펴기) 몸을 웅크렸다 펼침, 팔은 위로
function POSE.Tuck(rig, ctx, u)
	local kick = 1 - smooth(u / 0.35)
	local tuck = bump(u, 0.2, 1)
	return {
		RootJoint = R(-10 * tuck + 14 * kick, 0, 0),
		Neck = R(-8 * kick, 0, 0),
		["Right Hip"] = R(-30 * kick + 80 * tuck, 0, 8),
		["Left Hip"] = R(-10 * kick + 64 * tuck, 0, -8),
		["Right Shoulder"] = R(150 * kick + 40 * tuck, 0, 30),
		["Left Shoulder"] = R(150 * kick + 40 * tuck, 0, -30),
	}
end

-- 구르기(높은 곳 착지): 앞으로 한 바퀴
function POSE.Roll(rig, ctx, u)
	local spin = -360 * smooth(u)
	local tuck = bump(u, 0, 1)
	return {
		RootJoint = CFrame.new(0, -1.3 * tuck, 0) * R(spin, 0, 0),
		Neck = R(-30 * tuck, 0, 0),
		["Right Hip"] = R(95 * tuck, 0, 6),
		["Left Hip"] = R(95 * tuck, 0, -6),
		["Right Shoulder"] = R(70 * tuck, 0, 20),
		["Left Shoulder"] = R(70 * tuck, 0, -20),
	}
end

-- 추진(로켓): 상체 앞으로, 다리 모아 뒤로, 팔은 뒤로 (진동)
function POSE.Thrust(rig, ctx)
	local f = sin(os.clock() * 30) * 3
	return {
		RootJoint = R(-34, 0, 0),
		Neck = R(22, 0, 0),
		["Right Hip"] = R(-24 + f, 0, 5),
		["Left Hip"] = R(-16 - f, 0, -5),
		["Left Shoulder"] = R(-40, 0, -22),
		["Right Shoulder"] = R(-40, 0, 22),
	}
end

-- 갈고리: 줄 방향으로 끌려감, 다리는 뒤로 (왼팔은 IK로 줄을 잡음)
function POSE.Grapple(rig, ctx)
	return {
		RootJoint = R(-20, 0, 0),
		Neck = R(14, 0, 0),
		["Left Hip"] = R(28, 0, -6),
		["Right Hip"] = R(-8, 0, 6),
		["Right Shoulder"] = R(-30, 0, 30),
	}
end

------------------------------------------------------------------------------------
-- 이동 레이어
------------------------------------------------------------------------------------
local function locoGround(rig, ctx)
	local A = Config.Animation
	local speed = ctx.speed
	local amt = clamp(speed / 26, 0, 1)
	local s = sin(rig.phase) * rig.legDir
	local legA = (28 + 30 * clamp(speed / 80, 0, 1)) * amt * A.StrideScale
	local armA = legA * 0.8
	local lean = clamp(speed / 140, 0, 1) * 14 * A.LeanAmount
	local bob = abs(cos(rig.phase)) * 0.22 * amt
	return {
		RootJoint = CFrame.new(0, -bob, 0) * R(-lean, 0, 0),
		Neck = R(lean * 0.5, 0, 0),
		["Right Hip"] = R(legA * s + lean * 0.4, 0, 2),
		["Left Hip"] = R(-legA * s + lean * 0.4, 0, -2),
		["Right Shoulder"] = R(-armA * s + 6, 0, 6),
		["Left Shoulder"] = R(armA * s + 6, 0, -6),
	}
end

local function locoAir(rig, ctx)
	local vy = ctx.velocity.Y
	local rising = clamp(vy / 45, -1, 1)
	local tuck = clamp(rising, 0, 1)
	local fall = clamp(-rising, 0, 1)
	local spread = 30 * fall
	return {
		RootJoint = R(-10 * tuck + 6 * fall, 0, 0),
		Neck = R(-6 * fall + 4 * tuck, 0, 0),
		["Right Hip"] = R(48 * tuck + 6 - 10 * fall, 0, 4 + 8 * fall),
		["Left Hip"] = R(22 * tuck + 4 + 6 * fall, 0, -4 - 8 * fall),
		["Right Shoulder"] = R(24 * tuck + 30 * fall, 0, 18 + spread),
		["Left Shoulder"] = R(24 * tuck + 30 * fall, 0, -18 - spread),
	}
end

------------------------------------------------------------------------------------
-- IK
------------------------------------------------------------------------------------
-- 한 관절(어깨) IK: 팔의 아래 방향이 목표 지점을 향하도록 하는 Torso 공간 회전
local function aimArm(rig, side: string, target: Vector3): CFrame?
	local tl = rig.torso.CFrame:PointToObjectSpace(target) - SHOULDER_PIVOT[side]
	if tl.Magnitude < 0.3 then
		return nil
	end
	local d = tl.Unit
	local axis = DOWN:Cross(d)
	local angle = math.acos(clamp(DOWN:Dot(d), -1, 1))
	if axis.Magnitude < 1e-4 then
		return (angle > 1) and CFrame.Angles(PI, 0, 0) or IDENT
	end
	return CFrame.fromAxisAngle(axis.Unit, angle)
end

------------------------------------------------------------------------------------
-- 블렌딩 도우미: D(관절 회전) / W(덮어쓰기 가중치) / ADD(바깥쪽 가산 회전)
------------------------------------------------------------------------------------
local function blendPose(D, W, pose, weight: number, skipArms: boolean)
	if weight <= 0 then
		return
	end
	for joint, cf in pairs(pose) do
		if not (skipArms and (joint == "Left Shoulder" or joint == "Right Shoulder")) then
			local w0 = W[joint] or 0
			if w0 <= 0 then
				D[joint] = cf
				W[joint] = weight
			else
				D[joint] = D[joint]:Lerp(cf, weight)
				W[joint] = math.max(w0, weight)
			end
		end
	end
end

local function addOuter(ADD, joint: string, cf: CFrame)
	ADD[joint] = ADD[joint] and (cf * ADD[joint]) or cf
end

------------------------------------------------------------------------------------
-- 리그
------------------------------------------------------------------------------------
local function bindRig(character: Model, isLocal: boolean)
	local root = character:FindFirstChild("HumanoidRootPart")
	local torso = character:FindFirstChild("Torso")
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not (root and torso and humanoid) then
		return nil
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character, Workspace:FindFirstChild("DM_LocalFX") }
	params.RespectCanCollide = true
	local rig = {
		character = character,
		root = root,
		torso = torso,
		humanoid = humanoid,
		isLocal = isLocal,
		animator = humanoid:FindFirstChildOfClass("Animator"),
		motors = {},
		c0 = {},
		c0inv = {},
		baseC0 = {},
		lastWritten = {},
		weights = {},
		targets = {},
		oneshotStart = {},
		tracks = {},
		rayParams = params,
		phase = 0,
		legDir = 1,
		wLoco = 0,
		landK = 0,
		landAmt = 0,
		accS = 0,
		omegaS = 0,
		lastSpeed = 0,
		lastHeading = nil,
		hasTool = false,
		grappleTarget = nil,
		ctx = nil,
	}
	for _, info in ipairs(MOTORS) do
		local parent = character:FindFirstChild(info.parent)
		local motor = parent and parent:FindFirstChild(info.name)
		if motor and motor:IsA("Motor6D") then
			rig.motors[info.name] = motor
			rig.baseC0[info.name] = motor.C0
			local rot = motor.C0.Rotation
			rig.c0[info.name] = rot
			rig.c0inv[info.name] = rot:Inverse()
		end
	end
	for _, name in ipairs(ACTIONS) do
		rig.weights[name] = 0
		rig.targets[name] = 0
	end
	return rig
end

function PoseController.new()
	local self = setmetatable({}, PoseController)
	self.localRig = nil
	self.remote = {}
	self.remoteFX = nil -- 원격 갈고리 로프 렌더러 (외부에서 주입)
	self._conns = {}
	-- Animator는 프레임당 한 번(PreAnimation 직후) Transform을 쓰고, PreSimulation은 물리 서브스텝마다
	-- 여러 번 호출되므로, 애니메이션 직후 첫 PreSimulation에서만 포즈를 덮어씁니다.
	self.pending = false
	self.lastFrame = os.clock()
	table.insert(self._conns, RunService.PreAnimation:Connect(function()
		self.pending = true
	end))
	table.insert(self._conns, RunService.PreSimulation:Connect(function()
		if not self.pending then
			return
		end
		self.pending = false
		local now = os.clock()
		local dt = math.clamp(now - self.lastFrame, 1 / 480, 1 / 15)
		self.lastFrame = now
		self:_step(dt)
	end))
	return self
end

function PoseController:SetLocalCharacter(character: Model?)
	if self.localRig then
		self:_releaseRig(self.localRig)
	end
	self.localRig = character and bindRig(character, true) or nil
	if self.localRig then
		self:_setDefaultAnimate(self.localRig, false)
	end
end

-- 기본 Animate 켜기/끄기 (절차적 레이어가 전체를 구동할 때는 끔)
function PoseController:_setDefaultAnimate(rig, enabled: boolean)
	if not Config.Animation.Procedural then
		enabled = true
	end
	local animate = rig.character:FindFirstChild("Animate")
	if animate and animate:IsA("LocalScript") and animate.Enabled ~= enabled then
		animate.Enabled = enabled
	end
	if not enabled then
		local animator = rig.animator or rig.humanoid:FindFirstChildOfClass("Animator")
		if animator then
			for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
				local own = false
				for _, tr in pairs(rig.tracks) do
					if tr.track == track then
						own = true
					end
				end
				if not own then
					track:Stop(0.1)
				end
			end
		end
	end
	rig.defaultAnimate = enabled
end

-- 컨트롤러가 제어를 놓는 상태(사다리/수영/앉기/사망): 기본 애니메이션으로 돌려줌
function PoseController:SetPassive(passive: boolean)
	local rig = self.localRig
	if not rig or rig.passive == passive then
		return
	end
	rig.passive = passive
	if passive then
		self:_restoreC0(rig)
	end
	self:_setDefaultAnimate(rig, passive)
end

function PoseController:_restoreC0(rig)
	for name, motor in pairs(rig.motors) do
		if motor.Parent and rig.baseC0[name] then
			motor.C0 = rig.baseC0[name]
		end
		rig.lastWritten[name] = nil
	end
end

-- 컨트롤러가 매 프레임 넘겨주는 상태 (이동을 따라가는 애니메이션의 입력)
function PoseController:SetLocalContext(ctx)
	local rig = self.localRig
	if rig then
		rig.ctx = ctx
	end
end

-- 구버전 호환
function PoseController:SetLocalPose(state: string, grappleTarget: Vector3?, _walkAmount: number?)
	local rig = self.localRig
	if not rig then
		return
	end
	rig.ctx = rig.ctx or {}
	rig.ctx.pose = state
	rig.ctx.grappleTarget = grappleTarget
end

-- 원샷 동작 (월점프 킥 = "Tuck", 구르기 = "Roll")
function PoseController:Pulse(name: string)
	local rig = self.localRig
	if rig and rig.weights[name] then
		rig.oneshotStart[name] = os.clock()
		rig.weights[name] = 1
	end
end

-- 착지: 충격량에 따라 웅크림, 충분히 높으면 구르기
function PoseController:OnLand(impact: number)
	local rig = self.localRig
	if not rig then
		return
	end
	if impact > Config.Momentum.RollMinImpact and rig.lastSpeed > 18 then
		self:Pulse("Roll")
	elseif impact > 18 then
		rig.landK = 1
		rig.landAmt = clamp(impact / 80, 0.15, 1)
	end
end

function PoseController:_releaseRig(rig)
	self:_restoreC0(rig)
	if rig.isLocal and rig.character.Parent then
		local animate = rig.character:FindFirstChild("Animate")
		if animate and animate:IsA("LocalScript") then
			animate.Enabled = true
		end
	end
	for _, tr in pairs(rig.tracks) do
		pcall(function()
			tr.track:Stop(0)
			tr.track:Destroy()
		end)
	end
	rig.tracks = {}
end

------------------------------------------------------------------------------------
-- 실제 애니메이션 트랙 (ID가 설정된 동작만)
------------------------------------------------------------------------------------
function PoseController:_trackFor(rig, slot: string)
	local id = Config.Animation["Id_" .. slot]
	local tr = rig.tracks[slot]
	if type(id) ~= "string" or id == "" then
		if tr then
			pcall(function()
				tr.track:Stop(0.1)
			end)
			rig.tracks[slot] = nil
		end
		return nil
	end
	if tr and tr.id == id then
		return tr
	end
	if tr then
		pcall(function()
			tr.track:Stop(0)
			tr.track:Destroy()
		end)
	end
	local animator = rig.animator or rig.humanoid:FindFirstChildOfClass("Animator")
	rig.animator = animator
	if not animator then
		return nil
	end
	local anim = Instance.new("Animation")
	anim.AnimationId = id
	local ok, track = pcall(function()
		return animator:LoadAnimation(anim)
	end)
	if not ok or not track then
		return nil
	end
	track.Priority = Enum.AnimationPriority.Action
	track.Looped = LOOPED[slot] == true
	tr = { track = track, id = id }
	rig.tracks[slot] = tr
	return tr
end

-- 트랙 재생/정지. 재생 중이면 true (→ 그 동작의 절차적 포즈는 생략)
function PoseController:_driveTrack(rig, slot: string, want: boolean, speed: number?): boolean
	if not rig.isLocal then
		return false
	end
	local tr = self:_trackFor(rig, slot)
	if not tr then
		return false
	end
	local track = tr.track
	if want then
		if not track.IsPlaying then
			track:Play(0.08)
		end
		if speed then
			track:AdjustSpeed(speed)
		end
		return true
	elseif track.IsPlaying then
		track:Stop(0.12)
	end
	return false
end

------------------------------------------------------------------------------------
-- 원격 플레이어: 복제된 상태로 컨텍스트 근사
------------------------------------------------------------------------------------
function PoseController:_remoteContext(rig)
	local character = rig.character
	local state = character:GetAttribute("DM_State")
	local grapple = character:GetAttribute("DM_Grapple")
	local v = rig.root.AssemblyLinearVelocity
	local grounded = rig.humanoid.FloorMaterial ~= Enum.Material.Air
	if grounded and rig.wasGrounded == false and (rig.lastVy or 0) < -25 then
		local impact = -(rig.lastVy or 0)
		if impact > Config.Momentum.RollMinImpact and flat(v).Magnitude > 18 then
			rig.oneshotStart.Roll = os.clock()
			rig.weights.Roll = 1
		else
			rig.landK = 1
			rig.landAmt = clamp(impact / 80, 0.15, 1)
		end
	end
	rig.wasGrounded = grounded
	rig.lastVy = v.Y
	if state == "WallJump" and rig.lastRemoteState ~= "WallJump" then
		rig.oneshotStart.Tuck = os.clock()
		rig.weights.Tuck = 1
	end
	rig.lastRemoteState = state
	rig.grappleTarget = (typeof(grapple) == "Vector3") and grapple or nil
	return {
		pose = state or "None",
		grounded = grounded,
		velocity = v,
		speed = flat(v).Magnitude,
		grappleTarget = rig.grappleTarget,
	}
end

------------------------------------------------------------------------------------
-- 한 리그 적용
------------------------------------------------------------------------------------
function PoseController:_applyRig(rig, dt: number)
	local A = Config.Animation
	local humanoid = rig.humanoid
	if humanoid.Health <= 0 or not A.Procedural or rig.passive then
		return
	end
	if rig.isLocal and rig.defaultAnimate ~= false then
		self:_setDefaultAnimate(rig, false)
	end
	local ctx = rig.isLocal and rig.ctx or self:_remoteContext(rig)
	-- 개발용 포즈 미리보기: 캐릭터 속성 DM_PosePreview = "Vault@0.5" / "Run@52" / "Air@-30" / "WallRunL" ...
	-- (루트를 Anchored로 고정하고 확인. 빈 문자열이면 해제)
	local previewU = nil
	local preview = rig.isLocal and rig.character:GetAttribute("DM_PosePreview") or nil
	if type(preview) == "string" and preview ~= "" then
		local name, arg = string.match(preview, "^(%a+)@?([%d%.%-]*)$")
		local num = tonumber(arg or "")
		local look = flat(rig.root.CFrame.LookVector)
		local rightV = rig.root.CFrame.RightVector
		if name == "Run" then
			ctx = { pose = "None", grounded = true, velocity = look * (num or 52), speed = num or 52 }
		elseif name == "Air" then
			ctx = { pose = "None", grounded = false, velocity = look * 40 + UP * (num or 0), speed = 40 }
		elseif name then
			previewU = num or 0.5
			ctx = {
				pose = name,
				grounded = true,
				velocity = look * 30,
				speed = 30,
				narrow = name == "Balance",
				wallNormal = (name == "WallRunL") and rightV or ((name == "WallRunR") and -rightV or nil),
				grappleTarget = (name == "Grapple") and (rig.root.Position + look * 18 + UP * 16) or nil,
				traverse = (name == "Vault" or name == "Mantle") and {
					kind = string.lower(name),
					u = previewU,
					dir = look,
					edge = rig.root.Position + look * 1.6 + Vector3.new(0, (name == "Vault") and -1.2 or 1.2, 0),
				} or nil,
			}
		end
	end
	if not ctx or not ctx.velocity then
		return
	end
	rig.hasTool = rig.character:FindFirstChildOfClass("Tool") ~= nil
	local now = os.clock()
	local v = ctx.velocity
	local hv = flat(v)
	local speed = ctx.speed or hv.Magnitude
	local pose = ctx.pose or "None"

	-- 가속도/선회 각속도 (기울기·뱅크용, 부드럽게)
	local acc = (speed - rig.lastSpeed) / dt
	rig.lastSpeed = speed
	rig.accS = Util.damp(rig.accS, clamp(acc, -600, 600), 8, dt)
	local heading = (hv.Magnitude > 3) and math.atan2(-hv.X, -hv.Z) or rig.lastHeading
	local omega = 0
	if heading and rig.lastHeading then
		omega = Util.angleDelta(rig.lastHeading, heading) / dt
	end
	rig.lastHeading = heading
	rig.omegaS = Util.damp(rig.omegaS, clamp(omega, -12, 12), 10, dt)

	-- 하체 방향 (옆/뒤 이동): 진행 방향과 몸 정면의 각도
	local facing = flat(rig.root.CFrame.LookVector)
	local twist = 0
	rig.legDir = 1
	if hv.Magnitude > 6 and facing.Magnitude > 0.5 and ctx.grounded then
		facing = facing.Unit
		local m = hv.Unit
		local ang = math.deg(math.atan2(facing:Cross(m).Y, facing:Dot(m))) -- + = 왼쪽
		if abs(ang) > 115 then
			rig.legDir = -1 -- 뒤로 달리기
			twist = clamp((ang > 0) and (ang - 180) or (ang + 180), -35, 35)
		else
			twist = clamp(ang, -60, 60)
		end
	end

	-- 걸음 주기: 초당 걸음 수 = StepsMin + 속도 × StepsPerSpeed (보폭은 속도에 따라 커짐)
	local cadenceSpeed = speed
	if pose == "WallRunL" or pose == "WallRunR" then
		cadenceSpeed = math.max(speed, 40)
	end
	if cadenceSpeed > 1 then
		local steps = clamp(A.StepsMin + cadenceSpeed * A.StepsPerSpeed, A.StepsMin, A.StepsMax)
		rig.phase += dt * PI * steps
	end

	-- 동작 가중치
	for _, name in ipairs(ACTIONS) do
		local target
		if ONESHOT[name] then
			local st = rig.oneshotStart[name]
			target = (st and now - st < ONESHOT[name]) and 1 or 0
			if target == 0 then
				rig.oneshotStart[name] = nil
			end
		elseif name == "Balance" then
			target = (ctx.narrow or pose == "Balance") and 1 or 0
		else
			target = (pose == name) and 1 or 0
		end
		if previewU then
			target = (name == pose) and 1 or 0
		end
		rig.targets[name] = target
		local rate = FAST_BLEND[name] or A.BlendSpeed
		local w = Util.damp(rig.weights[name], target, (target > rig.weights[name]) and rate or rate * 0.8, dt)
		if w < 0.003 and target == 0 then
			w = 0
		end
		if previewU then
			w = target
		end
		rig.weights[name] = w
	end

	local D, W, ADD = {}, {}, {}
	local skipArms = rig.hasTool

	-- 1) 이동 레이어 (서 있을 때는 숨쉬기 대기 자세)
	local moving = speed > 1.5 or not ctx.grounded
	rig.wLoco = Util.damp(rig.wLoco, moving and 1 or 0, 12, dt)
	if rig.isLocal or not rig.remoteAnimated then
		local breath = sin(now * 2.1) * 2.5
		blendPose(D, W, {
			Neck = R(breath * 0.4, 0, 0),
			["Right Shoulder"] = R(breath * 0.5, 0, 4 + breath * 0.3),
			["Left Shoulder"] = R(breath * 0.5, 0, -4 - breath * 0.3),
			["Right Hip"] = R(0, 0, 1.5),
			["Left Hip"] = R(0, 0, -1.5),
		}, 1 - rig.wLoco, skipArms)
	end
	if rig.wLoco > 0.01 then
		local slot = ctx.grounded and "Run" or "Air"
		local trackOn = self:_driveTrack(rig, slot, true, ctx.grounded and math.max(speed / (A.RunAnimSpeed or 40), 0.2) or nil)
		self:_driveTrack(rig, ctx.grounded and "Air" or "Run", false)
		if not trackOn then
			local loco = ctx.grounded and locoGround(rig, ctx) or locoAir(rig, ctx)
			blendPose(D, W, loco, rig.wLoco, skipArms)
		end
	else
		self:_driveTrack(rig, "Run", false)
		self:_driveTrack(rig, "Air", false)
	end

	-- 2) 동작 레이어
	local trav = ctx.traverse
	for _, name in ipairs(ACTIONS) do
		local w = rig.weights[name]
		local slot = TRACK_NAME[name]
		local want = rig.targets[name] > 0.5
		local trackOn = slot and self:_driveTrack(rig, slot, want) or false
		if w > 0 and not trackOn then
			local u = 0
			if previewU then
				u = previewU
			elseif ONESHOT[name] then
				local st = rig.oneshotStart[name]
				u = st and clamp((now - st) / ONESHOT[name], 0, 1) or 1
			elseif (name == "Vault" or name == "Mantle") then
				u = trav and trav.u or clamp((now - (rig.actionStart or now)) / 0.25, 0, 1)
			end
			local p = POSE[name](rig, ctx, u)
			blendPose(D, W, p, w, skipArms)
		end
	end
	if pose ~= rig.lastPose then
		rig.actionStart = now
		rig.lastPose = pose
	end

	-- 3) IK (손 짚기 / 줄 잡기 / 발)
	if A.HandIK and not skipArms then
		local torsoCF = rig.torso.CFrame
		local right = Util.safeUnit(torsoCF.RightVector)
		-- 갈고리: 왼팔이 갈고리(줄) 방향
		local gw = rig.weights.Grapple
		if gw > 0 and ctx.grappleTarget then
			local ik = aimArm(rig, "L", ctx.grappleTarget)
			if ik then
				blendPose(D, W, { ["Left Shoulder"] = ik }, gw, false)
			end
		end
		-- 볼트: 왼손이 장애물 모서리를 짚음 / 맨틀: 양손이 턱을 잡음
		if trav and trav.edge then
			local tright = Util.safeUnit(trav.dir:Cross(UP))
			if trav.kind == "vault" then
				local k = bump(trav.u, 0.0, 0.6) * rig.weights.Vault
				local ik = aimArm(rig, "L", trav.edge - tright * 0.4)
				if ik and k > 0 then
					blendPose(D, W, { ["Left Shoulder"] = ik }, k, false)
				end
			else
				local k = (1 - smooth((trav.u - 0.55) / 0.3)) * rig.weights.Mantle
				for side, sgn in pairs({ L = -1, R = 1 }) do
					local ik = aimArm(rig, side, trav.edge + tright * (0.9 * sgn) + UP * 0.2)
					if ik and k > 0 then
						blendPose(D, W, { [ARM[side]] = ik }, k, false)
					end
				end
			end
		end
		-- 월런: 벽 쪽 손이 앞쪽 벽면을 짚음
		local wallSide = (rig.weights.WallRunL > 0.05) and "L" or ((rig.weights.WallRunR > 0.05) and "R" or nil)
		if wallSide and ctx.wallNormal and hv.Magnitude > 1 then
			local ww = rig.weights["WallRun" .. wallSide] * (0.7 + 0.3 * sin(rig.phase * 0.5))
			local p = rig.root.Position - ctx.wallNormal * 1.35 + hv.Unit * 1.4 + UP * 0.9
			local ik = aimArm(rig, wallSide, p)
			if ik then
				blendPose(D, W, { [ARM[wallSide]] = ik }, ww, false)
			end
		end
		-- 슬라이드: 왼손이 옆 바닥을 짚음
		local sw = rig.weights.Slide
		if sw > 0.05 and hv.Magnitude > 1 then
			local p = rig.root.Position - right * 1.6 - hv.Unit * 0.6 + DOWN * 2.2
			local ik = aimArm(rig, "L", p)
			if ik then
				blendPose(D, W, { ["Left Shoulder"] = ik }, sw * 0.8, false)
			end
		end
	end
	-- 발 IK: 경사/계단에서 (느리게 움직이거나 서 있을 때) 발을 지면에 맞춤
	if A.FootIK and ctx.grounded and speed < 10 and ctx.groundY then
		local torsoCF = rig.torso.CFrame
		local heights = {}
		for side, pivot in pairs(HIP_PIVOT) do
			local foot = torsoCF:PointToWorldSpace(pivot + Vector3.new(0, -2, 0))
			local hit = Workspace:Raycast(foot + Vector3.new(0, 2.6, 0), Vector3.new(0, -4.8, 0), rig.rayParams)
			heights[side] = hit and (hit.Position.Y - ctx.groundY) or 0
		end
		local drop = clamp(-math.min(heights.L, heights.R), 0, 1.2)
		local fw = 1 - clamp((speed - 6) / 4, 0, 1)
		if drop > 0.02 then
			addOuter(ADD, "RootJoint", CFrame.new(0, -drop * fw, 0))
		end
		for side, hgt in pairs(heights) do
			local rise = clamp(hgt + drop, 0, 1.6)
			if rise > 0.05 then
				local ang = math.deg(math.acos(clamp((2 - rise) / 2, -1, 1)))
				blendPose(D, W, { [LEG[side]] = R(ang, 0, 0) }, fw * 0.9, false)
			end
		end
	end

	-- 4) 가산 레이어: 가감속 기울기, 선회 뱅크, 하체 비틀기, 착지 충격
	if ctx.grounded or pose == "WallRunL" or pose == "WallRunR" then
		local leanAcc = clamp(rig.accS / 260 * 12, -14, 14) * A.LeanAmount
		local aLat = rig.omegaS * speed
		local bank = clamp(math.deg(math.atan(aLat / 196)) * 0.8, -25, 25) * A.BankAmount
		if pose == "WallRunL" or pose == "WallRunR" then
			bank = 0
		end
		addOuter(ADD, "RootJoint", R(-leanAcc, twist * A.TwistAmount, bank))
		if twist ~= 0 then
			addOuter(ADD, "Neck", R(0, -twist * 0.85 * A.TwistAmount, 0))
		end
	end
	if rig.landK > 0 then
		local k = rig.landK * rig.landAmt * A.LandingDip
		addOuter(ADD, "RootJoint", CFrame.new(0, -0.9 * k, 0) * R(-18 * k, 0, 0))
		blendPose(D, W, { ["Left Hip"] = R(40 * k, 0, -4), ["Right Hip"] = R(48 * k, 0, 4) }, math.min(k * 1.5, 1), false)
		rig.landK = math.max(rig.landK - dt / 0.28, 0)
	end
	-- 시선: 머리가 카메라 방향을 봄
	if ctx.camLook and A.LookAtAmount > 0 then
		local lookL = rig.torso.CFrame:VectorToObjectSpace(ctx.camLook)
		local yaw = math.deg(math.atan2(-lookL.X, -lookL.Z))
		local pitch = math.deg(math.asin(clamp(lookL.Y, -1, 1)))
		addOuter(ADD, "Neck", R(clamp(pitch, -40, 40) * 0.7 * A.LookAtAmount, clamp(yaw, -70, 70) * 0.6 * A.LookAtAmount, 0))
	end

	-- 도구를 들고 있으면 오른팔은 앞으로 (R6 기본 들기 자세), 무기 시스템이 따로 구동하면 그것이 우선
	if rig.hasTool and (W["Right Shoulder"] or 0) <= 0 then
		D["Right Shoulder"] = R(90, 0, 0)
		W["Right Shoulder"] = 1
	end

	-- 5) 적용: C0 = 원래 C0 × (포즈 회전) → 애니메이션 트랙(있다면)은 그 뒤에 곱해짐
	for name, motor in pairs(rig.motors) do
		local T = IDENT
		local w = W[name] or 0
		if w > 0 and D[name] then
			T = IDENT:Lerp(rig.c0inv[name] * D[name] * rig.c0[name], math.min(w, 1))
		end
		local add = ADD[name]
		if add then
			T = (rig.c0inv[name] * add * rig.c0[name]) * T
		end
		local c0 = rig.baseC0[name] * T
		if rig.lastWritten[name] ~= c0 and motor.Parent then
			motor.C0 = c0
			rig.lastWritten[name] = c0
		end
	end
end

------------------------------------------------------------------------------------
function PoseController:_step(dt: number)
	local localPlayer = Players.LocalPlayer
	local lr = self.localRig
	if lr and lr.character.Parent then
		self:_applyRig(lr, dt)
	end
	local camPos = Workspace.CurrentCamera and Workspace.CurrentCamera.CFrame.Position or Vector3.zero
	local seen = {}
	for _, plr in ipairs(Players:GetPlayers()) do
		local character = plr.Character
		if plr ~= localPlayer and character and character.Parent then
			seen[character] = true
			local rig = self.remote[character]
			if rig == nil then
				rig = bindRig(character, false)
				self.remote[character] = rig or false
			end
			if rig then
				if (rig.root.Position - camPos).Magnitude < REMOTE_RANGE then
					self:_applyRig(rig, dt)
				end
				if self.remoteFX then
					self.remoteFX(character, rig.lastRemoteState, rig.grappleTarget)
				end
			end
		end
	end
	for character, rig in pairs(self.remote) do
		if not seen[character] then
			self.remote[character] = nil
			if self.remoteFX then
				self.remoteFX(character, nil, nil)
			end
		end
	end
end

function PoseController:Destroy()
	for _, c in ipairs(self._conns) do
		c:Disconnect()
	end
	if self.localRig then
		self:_releaseRig(self.localRig)
	end
end

return PoseController
