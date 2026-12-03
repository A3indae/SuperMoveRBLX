# 애니메이션 계획 — 목록 · 무료 소스 · 교체 방법

대상: Roblox **R6** 캐릭터 · `ReplicatedStorage.DynamicMovement`

## 0. 현재 상태 (이번 작업 결과)

- **원인 확인**: 기존 절차적 포즈는 `Motor6D.Transform`에 값을 쓰는 방식이었는데, 현재 Roblox 엔진에서는 스크립트가 쓴 `Transform`이 화면에 반영되지 않았다. PreSimulation, Stepped, RenderStepped, Heartbeat 네 시점 모두 시험했고 다리 파트가 움직이지 않았다. 반면 `C0` 변경은 반영됐다. 그래서 이전에는 기본 애니메이션만 보였다.
- **수정**:
  - `PoseController`가 관절 `C0`에 포즈 회전을 곱해 구동한다. 원래 C0는 저장해 두고 복원한다.
  - 로컬 캐릭터는 기본 `Animate` 스크립트를 끈다. 사다리, 수영, 앉기처럼 컨트롤러가 손을 놓는 상태에서는 다시 켠다.
- **애니메이션은 이동을 따라간다**: 모든 포즈는 컨트롤러의 상태, 속도, 동작 진행도(0~1)로 구동된다. 이동 쪽에서 애니메이션이 끝나기를 기다리는 곳은 없다.

### 지금 들어가 있는 절차적 레이어
| 레이어 | 내용 |
|---|---|
| 이동 | 속도 비례 걸음 수(초당 `StepsMin + 속도×StepsPerSpeed`)·보폭, 속도/가감속 앞뒤 기울기, 선회 시 안쪽 뱅크, 옆·뒤 이동 시 하체 비틀기(상체·머리는 카메라 방향), 서 있을 때 숨쉬기, 공중 자세(상승 = 무릎 당김 / 하강 = 팔 벌려 균형), 착지 충격 웅크림, 높은 곳 착지 구르기 |
| 동작 | 볼트(손 짚고 옆으로 눕혀 다리 휘두르기), 맨틀(팔 뻗기 → 무릎 올리기 → 일어서기), 월런 L/R(벽 쪽 기울기 + 빠른 다리), 월점프 킥, 슬라이드, 웅크리기, 갈고리(줄 방향으로 끌려감), 추진(로켓 자세), 밸런스(좁은 길에서 팔 벌림) |
| 디테일(IK) | 발 IK(느릴 때 경사·계단에 발 맞춤 + 골반 내림), 볼트 왼손이 장애물 모서리 짚기, 맨틀 양손이 턱 잡기, 월런 벽 쪽 손이 벽 짚기, 슬라이드 왼손 바닥 짚기, 갈고리 왼팔이 줄 방향, 머리가 카메라(조준) 방향 보기 |

### 포즈 미리보기 (개발용)
플레이 중 캐릭터 루트를 `Anchored`로 고정하고, 캐릭터 모델 속성 `DM_PosePreview`에 아래 값을 넣는다. 빈 문자열을 넣으면 해제된다.
- `Run@52` (속도), `Air@30` / `Air@-40` (수직 속도)
- `Vault@0.45`, `Mantle@0.2`, `Tuck@0.15`, `Roll@0.5` (동작 진행도 0~1)
- `WallRunL`, `WallRunR`, `Slide`, `Crouch`, `Grapple`, `Thrust`, `Balance`

---

## 1. 필요한 애니메이션 목록

`Tuning/Animation`의 `Id_<슬롯>`에 애니메이션 ID를 넣으면 그 동작은 트랙으로 재생되고, 같은 동작의 절차적 포즈는 꺼진다. 기울기, IK, 시선 레이어는 트랙 위에 계속 더해진다.

| 슬롯 (`Id_…`) | 동작 | 루프 | 실제 길이(이 시스템 기준) | 핵심 키포즈 / 메모 |
|---|---|---|---|---|
| `Run` | 질주 | O | 걸음 주기 ≈ 4.5걸음/s @52 | 재생속도 = 이동속도 ÷ `RunAnimSpeed`(40). 상체 앞 기울기 작게 (기울기는 코드가 더함) |
| `Air` | 점프/낙하 | O | — | 상승·하강을 한 클립으로. 가능하면 팔 벌린 낙하 자세 |
| `Vault` | 스피드 볼트 | X | 0.15~0.35s (속도 비례) | 한 손 짚기 → 몸 옆으로 눕힘 → 다리 휘둘러 넘김 → 착지 준비 |
| `Mantle` | 턱 잡고 올라서기 | X | 0.1~0.4s | 팔 위로 → 끌어올리며 무릎 → 일어서기 |
| `WallRunL` / `WallRunR` | 월런 (벽이 왼쪽/오른쪽) | O | 최대 1.8s | 벽 쪽으로 15~20° 기울기, 벽 쪽 손은 IK가 벽을 짚음 |
| `WallJump` | 벽 차고 뛰기 | X | 0.38s | 다리로 벽을 차고 웅크렸다 펼침, 팔 위로 |
| `Slide` | 슬라이드 | O | — | 앞다리 펴고 뒷다리 접기, 상체 뒤로 |
| `Crouch` | 웅크려 이동 | O | — | 천장 아래 등 |
| `Roll` | 높은 곳 착지 구르기 | X | 0.42s | 앞구르기 1회 |
| `Grapple` | 갈고리 발사/끌려감 | O | — | 왼팔은 IK가 줄 방향으로 고정 |
| `Thrust` | 추진기(로켓) 비행 | O | 0.32s 분사 | 상체 앞으로, 다리 모아 뒤로 |
| `Balance` | 좁은 길 균형 | O | — | 팔 옆으로 벌리고 천천히 흔들기 |

추가로 있으면 좋은 클립: `Idle`(대기), `Land`(일반 착지), `HardLand`(큰 착지), `JumpStart`(도약), `LedgeHang`(매달리기, 향후 기능), `ClimbUp`(매달린 상태에서 올라가기).

> 원샷 클립은 지금 원래 길이로 재생된다. 동작 길이에 맞춘 속도 자동 조절은 `Run`만 적용되어 있다. 원샷 클립은 위 표의 길이에 맞춰 만들거나, 원하면 자동 속도 조절을 추가하면 된다.

---

## 2. 무료로 구할 수 있는 소스 (조사 결과)

### 추천 1 — 직접 만들기: Roblox 기본 Animation Editor (무료)
- R6는 관절이 6개(목, 어깨 둘, 고관절 둘, 루트)뿐이라 위 12개 클립을 손 키프레임으로 만드는 일이 현실적이다.
- `DM_PosePreview`로 지금의 절차적 포즈를 진행도별로 띄워 두고, 키프레임 레퍼런스로 따라 만들면 빠르다.
- 결과물이 곧바로 R6 리그용이라 변환 문제가 없다.

### 추천 2 — Mixamo (Adobe, 무료 계정) → Blender → R6 리타깃
- 모캡 품질의 달리기, 점프, 구르기, 착지, 등반 계열 모션이 많다. 다만 볼트 종류는 적다는 사용자 의견이 있다 ([Adobe 커뮤니티](https://community.adobe.com/t5/mixamo-discussions/suggestion-adding-more-vault-animations/td-p/13783264)).
- **주의**: Mixamo 모션은 자체 스켈레톤에 맞춰져 있어 Roblox R6에 그대로 들어가지 않는다 ([DevForum](https://devforum.roblox.com/t/mixamo-animations-are-not-loading-in-roblox-studio/3465194), [DevForum](https://devforum.roblox.com/t/how-can-i-use-mixamo-animations-on-r6-rigs/1315821)).
- 가장 많이 쓰이는 경로:
  1. 커뮤니티 플러그인 "Blender rig exporter/animation importer"로 Roblox 리그를 Blender에 가져온다 ([DevForum 스레드](https://devforum.roblox.com/t/34729)).
  2. Mixamo FBX의 모션을 그 리그에 매핑한다.
  3. 다시 Roblox로 가져온다.
- 180° 뒤집힘, 본 이름 불일치, 최신 Blender 호환 문제가 보고되어 있으니 스레드 후반부를 확인할 것 ([page 65](https://devforum.roblox.com/t/blender-rig-exporteranimation-importer/34729?page=65), [/112](https://devforum.roblox.com/t/blender-rig-exporter-animation-importer/34729/112)).
- R6에는 팔꿈치와 무릎이 없어서 모캡의 세밀한 움직임은 상당 부분 사라진다. 그래도 리듬과 타이밍 참고용으로는 좋다.

### 참고 — 유료 저가 팩 (무료 아님)
조사 중 R6 파쿠르/이동 팩을 찾았지만 모두 유료(약 $4.99)이고 BuiltByBit(제3자 마켓)에 올라와 있다. 라이선스와 R6 호환 여부를 직접 확인할 것.
- [Advanced R6 Tactical Movement Pack](https://builtbybit.com/resources/advanced-r6-tactical-movement-pack.107733/) — R6, 월런·점프 포함
- [35+ R6 General Movement Animations Pack](https://builtbybit.com/resources/35-r6-general-movement-animations-pack.114443/) — 등반·볼트·구르기·대시
- [Dynamic Parkour Animations Pack v2.0](https://builtbybit.com/resources/dynamic-parkour-animations-pack.99591/reviews) — R6/R15 여부 확인 필요

Roblox Creator Store(툴박스 → 애니메이션)에도 무료 애니메이션이 있지만, 조사 범위에서는 R6 파쿠르 전용 무료 팩을 확인하지 못했다.

---

## 3. 교체 방법

1. 애니메이션을 R6 리그로 만들고 Roblox에 업로드한다.
   - **게임 소유자(본인 계정 또는 그룹) 소유여야 그 게임에서 재생된다.**
2. `ReplicatedStorage.DynamicMovement.Tuning/Animation`에서 `Id_Vault` 같은 속성에 `rbxassetid://숫자`를 입력한다. 플레이 중에도 바로 반영된다.
3. 해당 동작은 트랙으로 재생된다. 기울기, 뱅크, 시선, 손·발 IK는 그 위에 계속 더해진다.
4. 문제가 있으면 비워 두면 절차적 포즈로 돌아간다.

## 4. 튜닝 값 (`Tuning/Animation`)
`Procedural`, `BlendSpeed`, `StrideScale`, `StepsMin`, `StepsPerSpeed`, `StepsMax`, `LeanAmount`, `BankAmount`, `TwistAmount`, `LookAtAmount`, `LandingDip`, `FootIK`, `HandIK`, `RunAnimSpeed`, `Id_*`(13개 슬롯)
