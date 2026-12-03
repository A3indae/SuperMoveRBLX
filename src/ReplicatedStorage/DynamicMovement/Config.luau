--[[
	DynamicMovement / Config (v2)
	기본값 정의. 단위: studs, 초(s), 각도(도).

	★ 튜닝은 코드 대신 ReplicatedStorage.DynamicMovement.Tuning 의 속성(Properties 창)에서 하세요.
	  속성 이름 = "섹션_키" (예: Move_RunSpeed, Vault_Boost, Thruster_Cooldown)
	  플레이 중에도 클라이언트 쪽 Tuning 속성을 바꾸면 즉시 반영됩니다.
	  여기 값은 Tuning에 속성이 없을 때의 기본값입니다.

	원칙: "판정은 관대하게, 결과는 화려하게" / "모든 동작은 운동량을 유지하고 가능하면 가속"
]]

local Config = {}

Config.Version = "2.0.0"

-- 입력 ---------------------------------------------------------------------------
-- 핵심 조작은 이동키 + 점프(Space / 패드 A / 모바일 점프). 아래는 보조 키.
Config.Keybinds = {
	Slide = { Enum.KeyCode.LeftControl, Enum.KeyCode.C, Enum.KeyCode.ButtonB }, -- 선택: 수동 슬라이드
	Ability = { Enum.KeyCode.Q, Enum.KeyCode.ButtonL1 }, -- 장착한 기동 모듈
	CycleModule = { Enum.KeyCode.T, Enum.KeyCode.DPadUp }, -- 테스트용 모듈 전환
	FreeCursor = { Enum.KeyCode.LeftAlt }, -- 누르고 있는 동안 마우스 커서 해제
	ToggleDebugDraw = { Enum.KeyCode.F2 }, -- 판정 범위 시각화
	ToggleSpeedPanel = { Enum.KeyCode.F3 }, -- 속도 디버그 패널
}

Config.General = {
	FaceCamera = true, -- 캐릭터가 항상 카메라(조준) 방향을 바라봄
	TurnSpeed = 40, -- 몸 회전 반응 속도
	AllowTestModuleCycle = true, -- 테스트용 모듈 전환 키 허용 (실제 게임에서는 false)
	AllowClimbing = true, -- 기본 사다리/트러스 오르기
	Replicate = true, -- 상태(슬라이드/월런/갈고리 등)를 다른 플레이어에게 표시
}

-- 기본 이동 (질주 키 없음: 기본 이동 자체가 빠름) -------------------------------------
Config.Move = {
	RunSpeed = 52, -- 기본 최대 속도
	Accel = 260, -- 가속도 (studs/s²) → 약 0.2초에 최대 속도
	TurnRate = 900, -- 지상 선회 속도(도/초): 속도 크기는 유지한 채 방향만 회전
	ReverseAngle = 120, -- 이 각도 이상 반대 입력이면 브레이크 후 방향 전환 (모멘텀보다 입력 우선)
	BrakeDecel = 600, -- 반대 입력 시 제동 (가속과 상쇄되지 않음)
	ReverseFlipSpeed = 12, -- 제동 중 이 속도 아래면 즉시 방향 전환
	StopDecel = 240, -- 입력이 없을 때 감속 (경사면 포함, 경사 가속 없음)
	StandStillSpeed = 1.5, -- 입력이 없고 이보다 느리면 완전히 정지 (정지 마찰)
	StrafeFactor = 0.95, -- 옆으로 이동할 때 목표 속도 배율
	BackFactor = 0.8, -- 뒤로 이동할 때 목표 속도 배율
}

-- 공중 이동 --------------------------------------------------------------------
Config.Air = {
	Accel = 95, -- RunSpeed까지의 공중 가속
	TurnRate = 280, -- 공중 선회(도/초): 속도 유지한 채 카메라/입력 방향으로
	ReverseAngle = 130, -- 공중에서 이 각도 이상 반대 입력이면 제동
	ReverseBrake = 160,
	FallGravityMultiplier = 1.15, -- 하강 시 중력 배수
	MaxFallSpeed = 240,
}

-- 모멘텀 (기본 최대 속도 초과분) ------------------------------------------------------
Config.Momentum = {
	MaxSpeed = 140, -- 절대 최대 수평 속도
	DecayGround = 9, -- RunSpeed 초과분 감쇠 (studs/s², 지상)
	DecayAir = 3, -- RunSpeed 초과분 감쇠 (공중)
	ChainWindow = 1.8, -- 이 시간 안에 다음 파쿠르 동작을 하면 연계
	ChainStep = 0.25, -- 연계 1단계마다 동작 보너스 +25%
	ChainMax = 6,
	LandingGrace = 0.15, -- 착지 직후 감속하지 않는 시간
	BhopBoost = 2.5, -- 착지 직후 점프(버니합) 보너스 (연계 배율 없음)
	BhopMaxSpeed = 75, -- 이 속도부터는 버니합 보너스 없음 (평지 점프 연타 가속 상한)
	RollMinImpact = 70, -- 이 속도 이상으로 떨어지면 착지 구르기(낙하 속도 → 전진 속도)
	RollConvert = 0.25,
}

-- 점프 ----------------------------------------------------------------------------
Config.Jump = {
	Velocity = 52, -- 수직 속도 (약 6.9 studs 높이)
	CoyoteTime = 0.15, -- 발판을 벗어난 뒤에도 점프 가능한 시간
	BufferTime = 0.18, -- 착지/벽 접근 직전에 누른 점프를 기억하는 시간
	HoldToRepeat = true, -- 점프 키를 누르고 있으면 착지 즉시 재점프
}

-- 슬라이드 (자동: 내리막 / 낮은 틈 · 수동: Slide 키) ----------------------------------
Config.Slide = {
	AutoOnSlopes = true, -- 빠르게 내리막을 달리면 자동 슬라이드(가속)
	AutoSlopeAngle = 12,
	AutoMinSpeed = 30,
	AutoSlopeIntent = 0.3, -- 자동 경사 슬라이드는 입력이 내리막을 이만큼 향할 때만 (키를 떼면 멈춤)
	SlideUnder = true, -- 앞에 낮은 틈이 있으면 자동으로 슬라이드해 통과
	ManualBoost = 10, -- 수동 슬라이드 시작 부스트
	BoostCooldown = 1.2,
	GravityScale = 0.75, -- 경사면 중력 반영 (1 = 실제 중력. 높을수록 내리막에서 빨리 최고속에 도달)
	Friction = 6, -- RunSpeed 초과분에만 적용되는 감속 (studs/s²)
	Drag = 0.12, -- 초과분 비례 저항
	MinSpeedFactor = 0.9, -- 입력 중엔 RunSpeed의 이 비율 아래로 떨어지지 않음
	SteerRate = 150, -- 슬라이드 중 선회(도/초)
	MaxSpeed = 120, -- 슬라이드만으로 낼 수 있는 최고 속도 (그 위는 파쿠르 연계/모듈로)
	HipOffset = -1.45, -- 슬라이드 중 몸 높이
}

Config.Crouch = {
	HipOffset = -1.0,
}

-- 경사 ----------------------------------------------------------------------------
Config.Slope = {
	MaxWalkAngle = 52, -- 이보다 가파르면 걸을 수 없는 면
	RunGravity = 0.35, -- 달릴 때 경사 중력이 속도에 주는 영향 (내리막 가속 / 오르막 감속)
	UphillMinFactor = 0.75, -- 오르막에서도 RunSpeed의 이 비율은 유지
	SinkLift = 12, -- 급경사 고속 진입 시 몸이 면 아래로 처지는 만큼 밀어 올리는 강도 (1/s)
	LaunchSpeed = 16, -- 위로 솟으며 지면에서 이 속도로 멀어지면 공중으로 (킥커 램프). 능선 너머 내리막은 붙어서 달림
}

-- 충돌 (Collide & Slide) --------------------------------------------------------------
Config.Collision = {
	CapsuleRadius = 0.95, -- 몸통 캡슐(구 2개) 반지름
	CapsuleUpper = 1.0, -- 위쪽 구의 루트 기준 높이
	GroundProbeRadius = 0.6,
	GroundTolerance = 0.35,
	SnapDistance = 1.4, -- 이동 중 지면에 붙어 있는 거리 (내리막/작은 턱)
	SnapDownRate = 22, -- 지면에서 떠 있는 만큼 당겨 붙이는 강도 (1/s)
	MaxCorrectionSpeed = 30, -- 지면 붙이기/들어 올리기 보정의 최대 수직 속도 (프레임당 보정량 상한, 60fps에서 0.5 stud)
	Lookahead = 0.06, -- 예측 충돌 검사 시간(초) = 속도 × 이 값
	Skin = 0.25,
	HeadOnLoss = 0.85, -- 정면 충돌 시 잃는 속도 비율
	LossExponent = 4, -- 감속 = HeadOnLoss × (정면도)^LossExponent → 비스듬할수록 거의 0
	CornerNudge = true, -- 기둥/문틀 모서리에 걸리면 옆으로 비켜 통과
	CornerNudgeMax = 5.0, -- 비켜가기 최대 옆 이동량 (기둥/치케인 폭이 넓을수록 크게)
	EarlyAvoid = true, -- 전방 예측 거리에서 미리 비켜가기 시작 (부드러운 S자 회피)
	AvoidMaxLateral = 0.55, -- 미리 비켜갈 때 옆 속도 최대 (진행 속도 대비)
	Iterations = 3,
}

-- 자동 스텝업 (낮은 턱 / 계단) ----------------------------------------------------
Config.StepUp = {
	Enabled = true,
	MaxHeight = 3.2, -- 발 기준 이 높이까지 멈추지 않고 올라감
	HopMinHeight = 1.9, -- 이보다 낮은 턱/계단은 뛰지 않고 지면 추종으로 부드럽게 올라감 (캡슐이 그 위를 지남)
	MaxFaceNormalY = 0.3, -- 턱으로 인정하는 면의 최대 법선 Y (거의 수직인 면만). 그 이상 기울면 경사면/벽으로 처리
	LeadTime = 0.12, -- 부딪히기 이 시간 전부터만 들어 올리기 시작
	MinRiseSpeed = 14,
	MaxRiseSpeed = 40,
}

-- 상황 인식 스캔 (스페이스 / 자동 동작) ---------------------------------------------
Config.Scan = {
	BaseDistance = 3, -- 기본 스캔 거리
	LeadTime = 0.22, -- + 속도 × 이 시간 (빠를수록 멀리서 미리 판정)
	MaxDistance = 26,
	AutoLeadTime = 0.16, -- 자동 볼트/맨틀 판정 거리 = 속도 × 이 시간
	AutoMinSpeed = 14,
	ChainTraverse = true, -- 볼트/맨틀 중 다음 장애물이 앞에 나타나면 그 자리에서 이어서 넘기 (계단식 맨틀)
	TraverseLookTime = 0.1, -- 동작 중 전방 감시 거리 = 속도 × 이 시간
}

-- 볼트 (낮고 얇은 장애물 넘기) -------------------------------------------------------
Config.Vault = {
	Enabled = true,
	Auto = true, -- 달리다 부딪히기 직전이면 스페이스 없이도 볼트
	MaxHeight = 4.8, -- 발 기준 최대 높이
	MaxDepth = 5, -- 이보다 두꺼우면 '올라타기'로 처리
	MinDrop = 0.5, -- 장애물 너머가 윗면보다 이만큼 낮아야 볼트 (오르막/계단 앞 턱은 걸어 올라감)
	Clearance = 1.2, -- 장애물 위를 지날 때 루트 여유 높이
	MinSpeed = 42, -- 느리게 진입해도 볼트는 최소 이 속도로
	Boost = 7, -- 종료 부스트 (연계 보너스 적용)
	Gravity = 240, -- 볼트 궤도 중력 (클수록 낮고 빠른 호)
	MaxRiseSpeed = 85,
	SteerRate = 45, -- 동작 중 카메라 방향 조정(도/초)
}

-- 맨틀 (올라타기) -------------------------------------------------------------------
Config.Mantle = {
	Enabled = true,
	Auto = true, -- 달리다 정면으로 부딪히기 직전이면 스페이스 없이도 올라탐
	MaxHeight = 9, -- 지상에서 오를 수 있는 최대 높이 (발 기준)
	AutoMaxHeight = 6.5, -- 자동(스페이스 없이)으로 오르는 최대 높이
	AirMaxHeight = 8, -- 공중에서 잡을 수 있는 턱 최대 높이
	AirMinHeight = -1.5,
	MinSpeed = 32, -- 오른 뒤 최소 수평 속도
	Boost = 5,
	MaxRiseSpeed = 110,
	MinRiseTime = 0.12,
	AutoMinHeight = 2.0, -- 자동 맨틀 최소 높이 (이보다 낮은 두꺼운 턱은 그냥 걸어 올라감)
	FinishTolerance = 0.3, -- 목표 높이에 이만큼 가까워지면 종료 (나머지는 착지 처리가 마무리)
	SteerRate = 45,
}

-- 월런 -----------------------------------------------------------------------------
Config.WallRun = {
	Enabled = true,
	Auto = true, -- 공중에서 벽 쪽으로 향하면 자동 시작 (스페이스로도 시작)
	MinSpeed = 20,
	DetectDistance = 3.4, -- 스페이스로 시작할 때 벽 감지 거리
	AutoDetectDistance = 2.4, -- 자동 시작 벽 감지 거리
	AutoIntoIntent = 0.12, -- 자동 시작에 필요한 '벽 쪽으로 향하는 정도' (카메라/이동 방향)
	MaxDuration = 1.8,
	GravityScale = 0.12, -- 시작 시 중력 배율
	EndGravityScale = 0.6, -- 끝날 때 중력 배율
	StartLift = 8,
	MaxStartLift = 14, -- 시작 시 수직 속도 상한 (대부분 수평으로 달리게)
	Speed = 62, -- 월런 목표 속도 (더 빠르면 유지)
	Accel = 50,
	Boost = 5, -- 시작 보너스
	WallDistance = 1.3,
	SameWallLock = 0.45, -- 같은 벽 재부착 금지 시간
	SteerRate = 90,
	CameraTilt = 12,
}

-- 월점프 --------------------------------------------------------------------------
Config.WallJump = {
	Enabled = true,
	DetectDistance = 3.4,
	Up = 50,
	Push = 28, -- 벽에서 밀어내는 속도
	Boost = 6,
	SteerLock = 0.25, -- 점프 직후 벽 쪽으로 다시 꺾이지 않는 시간
	Cooldown = 0.15,
}

-- 좁은 발판 보정 -------------------------------------------------------------------
Config.Narrow = {
	Enabled = true,
	MaxWidth = 5, -- 이보다 좁은 길에서 밸런스 모드
	ProbeRate = 30, -- 경로(중심선) 탐색 빈도 (회/초)
	MarchStep = 2.0, -- 앞쪽 단면 간격 (속도에 비례해 늘어남)
	MarchCount = 6, -- 앞쪽으로 추적할 단면 수 (꺾인 길도 따라감)
	ApproachSteps = 5, -- 넓은 바닥에서 입력 방향 앞의 좁은 길 입구를 찾는 단면 수 (접근 보조, 0 = 끔)
	PursuitTime = 0.12, -- 입력을 정렬할 목표점 = 중심선 위 (속도 × 이 시간) 앞
	PursuitMin = 2.5,
	PursuitMax = 7,
	ReleaseAngle = 60, -- 입력이 길 방향에서 이만큼 벗어나 측면을 향하면 보조 해제 (일부러 떨어질 수 있음)
	EdgeLookTime = 0.12, -- 이 시간 뒤 위치가 가장자리를 넘으면 옆 이동 차단
	EdgeMargin = 0.3, -- 가장자리 여유 (몸 중심 기준)
	EdgePush = 10, -- 한계를 넘었을 때 안쪽으로 되돌리는 세기 (1/s)
	MaxPull = 14, -- 되돌리는 옆 속도 최대
	AirHoldTime = 0.3, -- 공중에서도 이 시간 동안 경로 정렬 유지 (착지 보조)
}

-- 카메라 ---------------------------------------------------------------------------
Config.Camera = {
	ControlFOV = true,
	BaseFOV = 70,
	SpeedFOV = 22, -- 최고 속도에서 추가되는 FOV
	SpeedFOVStart = 30,
	SpeedFOVFull = 125,
	FOVResponse = 6,
	ImpactFOV = 7, -- 부스트 순간 FOV 펀치
	ImpactShake = 0.08,
	PunchDecay = 6,
	StrafeTilt = 2.0,
	SlideTilt = 4.5,
	WallRunTilt = 12,
	GrappleTilt = 6,
	TiltResponse = 9,
	LandingDip = 0.9,
	ShoulderLock = true, -- 3인칭 숄더 시점(마우스 중앙 고정)
	ShoulderOffset = Vector3.new(1.75, 0.35, 0),
	SpeedLines = true,
	SpeedLinesStart = 60,
	SpeedLinesFull = 120,
}

-- HUD / 디버그 -------------------------------------------------------------------
Config.HUD = {
	Enabled = true,
	Crosshair = true,
	Speedometer = true,
}

Config.Debug = {
	DrawScans = false, -- 판정 범위 시각화 (F2)
	SpeedPanel = true, -- 속도 디버그 패널 (F3)
	Events = false, -- Player 속성 DM_Debug에 최근 이벤트 기록
	DrawDuration = 0.5, -- 이벤트성 스캔 표시 시간
}

-- 효과음 (rbxasset 기본 사운드. 에셋 ID로 교체 가능) ---------------------------------
Config.Sounds = {
	Wind = { Id = "rbxasset://sounds/action_falling.ogg", Volume = 0.55 },
	Jump = { Id = "rbxasset://sounds/action_jump.mp3", Volume = 0.35, Pitch = 1.05 },
	Land = { Id = "rbxasset://sounds/action_jump_land.mp3", Volume = 0.45 },
	Slide = { Id = "rbxasset://sounds/action_swim.mp3", Volume = 0.35, Pitch = 0.55 },
	Vault = { Id = "rbxasset://sounds/action_get_up.mp3", Volume = 0.4, Pitch = 1.35 },
	Mantle = { Id = "rbxasset://sounds/action_get_up.mp3", Volume = 0.45, Pitch = 1.15 },
	WallRun = { Id = "rbxasset://sounds/action_swim.mp3", Volume = 0.3, Pitch = 1.3 },
	WallJump = { Id = "rbxasset://sounds/action_jump.mp3", Volume = 0.5, Pitch = 1.25 },
	Boost = { Id = "rbxasset://sounds/impact_explosion_03.mp3", Volume = 0.1, Pitch = 2.6 },
	Thrust = { Id = "rbxasset://sounds/impact_explosion_03.mp3", Volume = 0.28, Pitch = 0.8 },
	ThrustLoop = { Id = "rbxasset://sounds/action_falling.ogg", Volume = 0.6, Pitch = 1.8 },
	GrappleFire = { Id = "rbxasset://sounds/volume_slider.ogg", Volume = 0.7, Pitch = 0.6 },
	GrappleHit = { Id = "rbxasset://sounds/impact_explosion_03.mp3", Volume = 0.18, Pitch = 3.2 },
	GrappleMiss = { Id = "rbxasset://sounds/volume_slider.ogg", Volume = 0.5, Pitch = 0.4 },
	ModuleSwitch = { Id = "rbxasset://sounds/volume_slider.ogg", Volume = 0.5, Pitch = 1.3 },
}

-- 기동 모듈 (한 번에 하나만 장착. 서버가 Player 속성 "MobilityModule"로 결정) --------------
Config.Modules = {
	Default = "Thruster",
	Order = { "Thruster", "Grapple" },

	Thruster = {
		DisplayName = "추진기",
		Cooldown = 5,
		Duration = 0.32, -- 연소 시간
		Accel = 185, -- 연소 중 추력 (studs/s²)
		IgnitionLift = 22, -- 점화 순간 낙하를 멈추는 최소 상승 속도
		UpBias = 0.45, -- 추력 방향의 상향 성분 (카메라 방향 + 위)
		GravityCancel = 0.65, -- 연소 중 상쇄되는 중력 비율
		SteerRate = 160, -- 연소 중 카메라로 추력 방향 조정(도/초)
		MaxSpeedBonus = 20, -- 연소 중 허용되는 최대 속도 추가분
		GroundLift = 30, -- 지상에서 Q로 점화할 때 띄우는 속도
	},

	Grapple = {
		DisplayName = "갈고리",
		Cooldown = 2, -- 부착했을 때 (해제 시점부터)
		MissCooldown = 1, -- 빗맞았을 때
		Range = 160,
		HookSpeed = 680,
		AimAssistRadius = 2.4,
		PullAccel = 280,
		InitialYank = 34,
		MaxPullSpeed = 125,
		MaxSpeed = 150,
		GravityCancel = 0.7,
		TangentDamping = 0.9,
		SteerAccel = 45,
		MinGroundLift = 20,
		MaxDuration = 1.8,
		DetachDistance = 5.5,
		JumpOffBoost = 26,
		ReleaseBoost = 4, -- 해제 시 연계 보너스
		ObstructionGrace = 0.12,
		StuckTime = 0.35,
		LedgeAssistHeight = 12,
		HoldToPull = false,
		GrappleCharacters = false,
		-- 자동 락온 (조준점 주변의 유효한 갈고리 지점을 찾아 고정)
		LockOn = true,
		LockOnTag = "GrapplePoint", -- 이 태그가 붙은 파트/어태치먼트는 우선 후보 (레벨 디자이너 배치)
		LockOnMaxAngle = 18, -- 조준점(화면 중앙)에서 이 각도 안의 지점만 후보
		LockOnMinDistance = 6,
		LockOnIdealDistance = 55, -- 이 거리 근처를 선호
		LockOnScanRate = 15, -- 후보 탐색 빈도 (회/초)
		LockOnSticky = 0.12, -- 현재 대상 유지 보너스 (클수록 덜 바뀜)
		LockOnSwitchTime = 0.12, -- 더 좋은 후보가 이 시간 이상 유지돼야 대상 변경
		LockOnWeightAim = 0.55, -- 점수 가중치: 조준점과의 각도
		LockOnWeightDistance = 0.15, -- 적당한 거리
		LockOnWeightHeight = 0.12, -- 위쪽 지점
		LockOnWeightMove = 0.1, -- 진행 방향 쪽
		LockOnWeightFacing = 0.08, -- 플레이어를 향한 면
		LockOnTaggedBonus = 0.3, -- 배치된 갈고리 지점 보너스
	},
}

-- 애니메이션 (절차적 레이어 + 실제 애니메이션 교체 슬롯) ---------------------------------------
Config.Animation = {
	Procedural = true, -- 절차적 애니메이션 레이어 사용
	BlendSpeed = 16, -- 동작 포즈 전환 속도 (빠른 동작은 더 빠르게 고정)
	StrideScale = 1, -- 달리기 다리 흔들기 크기
	StepsMin = 1.8, -- 초당 걸음 수 = StepsMin + 속도 × StepsPerSpeed (최대 StepsMax): 빠를수록 보폭도 커짐
	StepsPerSpeed = 0.055,
	StepsMax = 5.2,
	LeanAmount = 1, -- 속도/가감속 기울기 배율
	BankAmount = 1, -- 선회 시 안쪽으로 기울이기 배율
	TwistAmount = 1, -- 옆/뒤 이동 시 하체 비틀기 배율 (상체·머리는 카메라 방향)
	LookAtAmount = 1, -- 머리가 카메라(조준) 방향을 봄
	LandingDip = 1, -- 착지 충격 웅크림 배율
	FootIK = true, -- 경사/계단에서 발 맞추기 (느릴 때)
	HandIK = true, -- 볼트·맨틀 모서리 / 월런 벽 / 슬라이드 바닥 / 갈고리 줄 손 IK
	RunAnimSpeed = 40, -- 실제 달리기 애니메이션(Id_Run)이 1배속일 때의 이동 속도
	-- 실제 애니메이션 교체 슬롯: 애니메이션 ID(예: "rbxassetid://1234567890")를 넣으면 그 동작은 트랙으로 재생
	Id_Run = "",
	Id_Air = "",
	Id_Vault = "",
	Id_Mantle = "",
	Id_WallRunL = "",
	Id_WallRunR = "",
	Id_WallJump = "",
	Id_Slide = "",
	Id_Crouch = "",
	Id_Roll = "",
	Id_Grapple = "",
	Id_Thrust = "",
	Id_Balance = "",
}

-- Tuning(Configuration) 인스턴스의 속성으로 기본값 덮어쓰기 + 실시간 반영
local tuningFolder = script.Parent:FindFirstChild("Tuning")
local tuningSync = script.Parent:FindFirstChild("TuningSync")
if tuningFolder and tuningSync then
	require(tuningSync).Apply(Config, tuningFolder)
end

return Config
