--[[
	DynamicMovement / Effects
	로컬 효과음 / 파티클 / 잔상. (다른 플레이어에게는 보이지 않음)
]]

local Debris = game:GetService("Debris")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local Root = script.Parent
local Config = require(Root.Config)
local Util = require(Root.Util)

local Effects = {}
Effects.__index = Effects

function Effects.new(localFolder: Instance)
	local self = setmetatable({}, Effects)
	self.folder = localFolder

	local soundFolder = SoundService:FindFirstChild("DM_Sounds")
	if soundFolder then
		soundFolder:Destroy()
	end
	soundFolder = Instance.new("Folder")
	soundFolder.Name = "DM_Sounds"
	soundFolder.Parent = SoundService
	self.soundFolder = soundFolder

	self.sounds = {}
	for name, def in pairs(Config.Sounds) do
		local s = Instance.new("Sound")
		s.Name = name
		s.SoundId = def.Id
		s.Volume = def.Volume or 0.5
		s.PlaybackSpeed = def.Pitch or 1
		s.Parent = soundFolder
		self.sounds[name] = s
	end

	-- 속도에 따라 커지는 바람 소리 / 슬라이드 마찰음 (루프)
	for _, loopName in ipairs({ "Wind", "Slide", "ThrustLoop" }) do
		local s = self.sounds[loopName]
		if s then
			s.Looped = true
			s.Volume = 0
			s:Play()
		end
	end
	self.windT = 0
	self.slideT = 0
	self.thrustT = 0
	self.thrusting = false
	self.remoteThrust = {}
	return self
end

-- 로켓 추진 화염 (등 뒤쪽 노즐 2개)
local function makeFlame(parent: Instance, position: Vector3): (Attachment, ParticleEmitter)
	local att = Instance.new("Attachment")
	att.Name = "DM_Nozzle"
	-- +Y축이 뒤쪽-아래를 향하도록 (EmissionDirection = Top)
	att.CFrame = CFrame.new(position) * CFrame.Angles(math.rad(110), 0, 0)
	att.Parent = parent
	local fire = Instance.new("ParticleEmitter")
	fire.Name = "DM_Flame"
	fire.Texture = "rbxasset://textures/particles/fire_main.dds"
	fire.EmissionDirection = Enum.NormalId.Top
	fire.Rate = 0
	fire.Lifetime = NumberRange.new(0.1, 0.2)
	fire.Speed = NumberRange.new(28, 42)
	fire.SpreadAngle = Vector2.new(10, 10)
	fire.Drag = 3
	fire.LightEmission = 1
	fire.LightInfluence = 0
	fire.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.9),
		NumberSequenceKeypoint.new(1, 0.1),
	})
	fire.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.05),
		NumberSequenceKeypoint.new(1, 1),
	})
	fire.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(170, 230, 255)),
		ColorSequenceKeypoint.new(0.25, Color3.fromRGB(255, 200, 90)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 70, 30)),
	})
	fire.Parent = att
	return att, fire
end

function Effects:SetThrust(active: boolean)
	self.thrusting = active
	if self.flames then
		for _, f in ipairs(self.flames) do
			f.Rate = active and 260 or 0
		end
	end
	if self.thrustLight then
		self.thrustLight.Enabled = active
	end
	if active and self.flames then
		for _, f in ipairs(self.flames) do
			f:Emit(12)
		end
	end
end

-- 원샷 효과음 (겹쳐 재생 가능하도록 복제)
function Effects:Play(name: string, volumeScale: number?, pitchScale: number?)
	local base = self.sounds[name]
	local def = Config.Sounds[name]
	if not base or not def then
		return
	end
	local s = base:Clone()
	s.Looped = false
	s.Volume = (def.Volume or 0.5) * (volumeScale or 1)
	s.PlaybackSpeed = (def.Pitch or 1) * (pitchScale or 1)
	s.Parent = self.soundFolder
	s:Play()
	Debris:AddItem(s, 4)
end

-- 충격파 원반 (이중 점프 등)
function Effects:Ring(position: Vector3, color: Color3, size: number?, up: Vector3?)
	local ring = Instance.new("Part")
	ring.Name = "DM_Ring"
	ring.Shape = Enum.PartType.Cylinder
	ring.Anchored = true
	ring.CanCollide = false
	ring.CanQuery = false
	ring.CanTouch = false
	ring.CastShadow = false
	ring.Material = Enum.Material.Neon
	ring.Color = color
	ring.Transparency = 0.3
	ring.Size = Vector3.new(0.12, 1.6, 1.6)
	local axis = up or Vector3.yAxis
	-- 실린더 축(X)을 axis 방향으로
	ring.CFrame = CFrame.lookAt(position, position + axis) * CFrame.Angles(0, math.rad(90), 0)
	ring.Parent = self.folder
	local s = size or 9
	TweenService:Create(ring, TweenInfo.new(0.32, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = Vector3.new(0.05, s, s),
		Transparency = 1,
	}):Play()
	Debris:AddItem(ring, 0.4)
end

-- 캐릭터에 발 먼지 / 잔상 부착
function Effects:AttachCharacter(character: Model, root: BasePart)
	self:DetachCharacter()
	self.root = root

	local feet = Instance.new("Attachment")
	feet.Name = "DM_Feet"
	feet.Position = Vector3.new(0, -2.8, 0)
	feet.Parent = root
	self.feet = feet

	local dust = Instance.new("ParticleEmitter")
	dust.Name = "DM_Dust"
	dust.Texture = "rbxasset://textures/particles/smoke_main.dds"
	dust.Rate = 0
	dust.Lifetime = NumberRange.new(0.3, 0.55)
	dust.Speed = NumberRange.new(3, 7)
	dust.SpreadAngle = Vector2.new(50, 50)
	dust.Drag = 5
	dust.EmissionDirection = Enum.NormalId.Top
	dust.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.5),
		NumberSequenceKeypoint.new(1, 2.4),
	})
	dust.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.55),
		NumberSequenceKeypoint.new(1, 1),
	})
	dust.Color = ColorSequence.new(Color3.fromRGB(205, 200, 190))
	dust.LightEmission = 0
	dust.Parent = feet
	self.dust = dust

	local a0 = Instance.new("Attachment")
	a0.Name = "DM_TrailTop"
	a0.Position = Vector3.new(0, 0.8, 0)
	a0.Parent = root
	local a1 = Instance.new("Attachment")
	a1.Name = "DM_TrailBottom"
	a1.Position = Vector3.new(0, -0.8, 0)
	a1.Parent = root
	local trail = Instance.new("Trail")
	trail.Name = "DM_SpeedTrail"
	trail.Attachment0 = a0
	trail.Attachment1 = a1
	trail.Lifetime = 0.18
	trail.MinLength = 0.05
	trail.FaceCamera = true
	trail.LightEmission = 0.6
	trail.Color = ColorSequence.new(Color3.fromRGB(190, 230, 255))
	trail.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.7),
		NumberSequenceKeypoint.new(1, 1),
	})
	trail.Enabled = false
	trail.Parent = root
	self.trail = trail
	self.trailParts = { a0, a1, trail }

	-- 추진기 노즐
	local torso = character:FindFirstChild("Torso")
	if torso then
		self.nozzles, self.flames = {}, {}
		for _, x in ipairs({ -0.45, 0.45 }) do
			local att, fire = makeFlame(torso, Vector3.new(x, -0.3, 0.55))
			table.insert(self.nozzles, att)
			table.insert(self.flames, fire)
		end
		local light = Instance.new("PointLight")
		light.Name = "DM_ThrustLight"
		light.Color = Color3.fromRGB(255, 170, 80)
		light.Range = 14
		light.Brightness = 3
		light.Enabled = false
		light.Parent = self.nozzles[1]
		self.thrustLight = light
	end
end

function Effects:DetachCharacter()
	if self.nozzles then
		for _, inst in ipairs(self.nozzles) do
			inst:Destroy()
		end
		self.nozzles, self.flames, self.thrustLight = nil, nil, nil
	end
	for _, inst in ipairs({ self.feet, self.dust }) do
		if inst then
			inst:Destroy()
		end
	end
	if self.trailParts then
		for _, inst in ipairs(self.trailParts) do
			inst:Destroy()
		end
	end
	self.feet, self.dust, self.trail, self.trailParts, self.root = nil, nil, nil, nil, nil
end

function Effects:Puff(count: number)
	if self.dust then
		self.dust:Emit(math.floor(count))
	end
end

-- 매 프레임: 속도/상태에 따라 루프 사운드와 파티클 갱신
function Effects:Update(dt: number, info)
	local speed = info.speed
	-- 바람
	local windTarget = Util.smoothstep((speed - 30) / 75)
	if info.state == "Ground" and not info.sliding then
		windTarget *= 0.5
	end
	self.windT = Util.damp(self.windT, windTarget, 4, dt)
	local wind = self.sounds.Wind
	if wind then
		wind.Volume = Config.Sounds.Wind.Volume * self.windT
		wind.PlaybackSpeed = 0.85 + 0.5 * self.windT
	end
	-- 슬라이드 마찰음
	local slideTarget = info.sliding and info.grounded and math.clamp(speed / 40, 0.25, 1) or 0
	self.slideT = Util.damp(self.slideT, slideTarget, 12, dt)
	local slide = self.sounds.Slide
	if slide then
		slide.Volume = Config.Sounds.Slide.Volume * self.slideT
		slide.PlaybackSpeed = Config.Sounds.Slide.Pitch * (0.85 + 0.35 * math.clamp(speed / 60, 0, 1))
	end
	-- 발 먼지
	if self.feet then
		self.feet.Position = Vector3.new(0, -(3 + info.hipHeight) + 0.15, 0)
	end
	if self.dust then
		self.dust.Rate = (info.sliding and info.grounded) and math.clamp(speed * 0.9, 8, 60) or 0
	end
	-- 고속 잔상
	if self.trail then
		self.trail.Enabled = speed > 68
	end
	-- 추진 소리
	self.thrustT = Util.damp(self.thrustT, self.thrusting and 1 or 0, self.thrusting and 30 or 8, dt)
	local tl = self.sounds.ThrustLoop
	if tl then
		tl.Volume = Config.Sounds.ThrustLoop.Volume * self.thrustT
	end
end

-- 다른 플레이어 표시: 갈고리 줄 + 추진 화염 (서버가 복제한 속성 기준)
function Effects:UpdateRemote(character: Model, state: string?, target: Vector3?)
	self:UpdateRemoteRope(character, target)
	local entry = self.remoteThrust[character]
	local active = (state == "Thrust") and character.Parent ~= nil
	if active and not entry then
		local torso = character:FindFirstChild("Torso")
		if torso then
			local att, fire = makeFlame(torso, Vector3.new(0, -0.3, 0.55))
			fire.Rate = 220
			self.remoteThrust[character] = att
		end
	elseif not active and entry then
		entry:Destroy()
		self.remoteThrust[character] = nil
	end
end

-- 다른 플레이어의 갈고리 줄 표시 (서버가 복제한 DM_Grapple 속성 기준)
function Effects:UpdateRemoteRope(character: Model, target: Vector3?)
	self.remoteRopes = self.remoteRopes or {}
	local entry = self.remoteRopes[character]
	if not target or not character.Parent then
		if entry then
			entry.anchor:Destroy()
			self.remoteRopes[character] = nil
		end
		return
	end
	if not entry then
		local arm = character:FindFirstChild("Left Arm")
		local hand = arm and arm:FindFirstChild("LeftGripAttachment")
		if not hand then
			return
		end
		local anchor = Instance.new("Part")
		anchor.Name = "DM_RemoteHook"
		anchor.Size = Vector3.new(0.45, 0.45, 0.45)
		anchor.Material = Enum.Material.Neon
		anchor.Color = Color3.fromRGB(255, 190, 120)
		anchor.Anchored = true
		anchor.CanCollide = false
		anchor.CanQuery = false
		anchor.CanTouch = false
		anchor.CastShadow = false
		anchor.Parent = self.folder
		local att = Instance.new("Attachment")
		att.Parent = anchor
		local beam = Instance.new("Beam")
		beam.Attachment0 = hand
		beam.Attachment1 = att
		beam.Width0 = 0.14
		beam.Width1 = 0.1
		beam.FaceCamera = true
		beam.LightEmission = 0.5
		beam.Color = ColorSequence.new(Color3.fromRGB(255, 190, 120))
		beam.Parent = anchor
		entry = { anchor = anchor }
		self.remoteRopes[character] = entry
	end
	entry.anchor.CFrame = CFrame.new(target)
end

function Effects:Destroy()
	self:DetachCharacter()
	if self.remoteRopes then
		for _, entry in pairs(self.remoteRopes) do
			entry.anchor:Destroy()
		end
	end
	if self.soundFolder then
		self.soundFolder:Destroy()
	end
end

return Effects
