--[[
	DynamicMovement / TuningSync
	Config의 값(숫자/불리언/문자열/Vector3/Color3)을 Tuning 폴더 안의 섹션별 Configuration 속성으로 노출합니다.
	· 구조: Tuning/<섹션>(Configuration) 의 속성 <키>   (예: Tuning/Move.RunSpeed, Tuning/Grapple.LockOnMaxAngle)
	  (한 인스턴스에 속성이 너무 많으면 플레이 모드 복제 시 잘려 나가므로 섹션별로 나눔)
	· Apply  : 속성 값으로 Config를 덮어쓰고, 이후 속성 변경을 즉시 반영(플레이 중 튜닝)
	· Generate: (편집 모드에서) 빠진 속성을 기본값으로 생성, 예전 평면 속성("섹션_키")은 섹션으로 옮김
]]

local TuningSync = {}

local SKIP_SECTIONS = {
	Keybinds = true,
	Sounds = true,
}
local SUPPORTED = {
	number = true,
	boolean = true,
	string = true,
	Vector3 = true,
	Color3 = true,
}

-- 섹션 이름 → Config 테이블 (기동 모듈은 Modules 아래 모듈 이름을 섹션으로)
local function sectionTables(Config)
	local sections = {}
	for section, tbl in pairs(Config) do
		if type(tbl) == "table" and not SKIP_SECTIONS[section] then
			if section == "Modules" then
				for moduleName, moduleConfig in pairs(tbl) do
					if type(moduleConfig) == "table" and moduleName ~= "Order" then
						sections[moduleName] = moduleConfig
					end
				end
			else
				sections[section] = tbl
			end
		end
	end
	return sections
end

local listeners = {}

-- 다른 모듈이 튜닝 변경을 받고 싶을 때 (예: 캐시된 값 갱신)
function TuningSync.OnChanged(fn)
	table.insert(listeners, fn)
end

local function applyValue(tbl, key: string, value, section: string)
	local current = tbl[key]
	if current ~= nil and typeof(value) == typeof(current) and SUPPORTED[typeof(value)] then
		tbl[key] = value
		for _, fn in ipairs(listeners) do
			task.spawn(fn, section .. "." .. key, value)
		end
		return true
	end
	return false
end

function TuningSync.Apply(Config, folder: Instance)
	local sections = sectionTables(Config)
	local function bind(child: Instance)
		local tbl = sections[child.Name]
		if not tbl then
			return
		end
		for key, value in pairs(child:GetAttributes()) do
			applyValue(tbl, key, value, child.Name)
		end
		child.AttributeChanged:Connect(function(key)
			applyValue(tbl, key, child:GetAttribute(key), child.Name)
		end)
	end
	for _, child in ipairs(folder:GetChildren()) do
		bind(child)
	end
	folder.ChildAdded:Connect(bind)
	-- 예전 형식(폴더에 직접 "섹션_키")도 계속 지원
	for name, value in pairs(folder:GetAttributes()) do
		local section, key = string.match(name, "^([^_]+)_(.+)$")
		local tbl = section and sections[section]
		if tbl then
			applyValue(tbl, key, value, section)
		end
	end
end

-- 편집 모드에서 호출: Config 기본값으로 섹션별 속성 생성 (overwrite=true면 기존 값도 초기화)
function TuningSync.Generate(Config, folder: Instance, overwrite: boolean?)
	local sections = sectionTables(Config)
	local created = 0
	-- 예전 평면 속성을 섹션으로 옮김
	local legacy = {}
	for name, value in pairs(folder:GetAttributes()) do
		local section, key = string.match(name, "^([^_]+)_(.+)$")
		if section and sections[section] then
			legacy[section] = legacy[section] or {}
			legacy[section][key] = value
		end
		folder:SetAttribute(name, nil)
	end
	local names = {}
	for section in pairs(sections) do
		table.insert(names, section)
	end
	table.sort(names)
	for _, section in ipairs(names) do
		local tbl = sections[section]
		local child = folder:FindFirstChild(section)
		if not child then
			child = Instance.new("Configuration")
			child.Name = section
			child.Parent = folder
		end
		local keys = {}
		for key, value in pairs(tbl) do
			if SUPPORTED[typeof(value)] then
				table.insert(keys, key)
			end
		end
		table.sort(keys)
		for _, key in ipairs(keys) do
			local value = tbl[key]
			local old = legacy[section] and legacy[section][key]
			if overwrite then
				child:SetAttribute(key, value)
				created += 1
			elseif child:GetAttribute(key) == nil then
				if old ~= nil and typeof(old) == typeof(value) then
					child:SetAttribute(key, old)
				else
					child:SetAttribute(key, value)
				end
				created += 1
			end
		end
		-- Config에서 사라진 키 정리
		for key in pairs(child:GetAttributes()) do
			if tbl[key] == nil or not SUPPORTED[typeof(tbl[key])] then
				child:SetAttribute(key, nil)
			end
		end
	end
	return created
end

return TuningSync
