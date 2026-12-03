# 이동 UX 조사 — "의도대로, 스마트하게 움직이기"

목표: 상황 인식형 이동에서 **보조가 조작을 빼앗지 않으면서** 실패(추락, 걸림)만 막는 설계를 찾는다.
핵심 원칙(이번 작업에서 확정): **보조는 유저 의도를 돕기만 하고, 절대 이기지 않는다.** 우선순위는 *명시적 입력 > 모멘텀 유지 > 자동 보조*.

> 표기: **[출처]** 는 아래 링크 문서에 나온 내용이고, **[분석]** 은 그 내용을 우리 시스템에 맞춰 해석·적용한 것이다.

---

## 1. 게임별 조사

### 1.1 Marvel's Spider-Man (Insomniac) — 스윙·조준 보조
- **[출처]** 스윙 지점은 플레이어가 *가려는 방향*, *조종 중인 방향*, *주변 건물 형태*를 함께 계산해 고른다 (게임 디렉터 Ryan Smith, [The Ringer](https://www.theringer.com/2018/9/24/17895602/marvels-spider-man-swing-success)).
- **[출처]** 도시 건축물에는 웹이 붙을 수 있는 위치가 태그되어 있다. 스윙 중에 시스템이 모멘텀을 유지하는 스윙 지점을 찾는다 ([PlayStation Blog 인터뷰](https://blog.playstation.com/2018/09/06/insomniac-interview-the-tech-behind-marvels-spider-man)).
- **[출처]** 초기 설계는 건물 모서리 같은 앵커 배치에서 출발했다. 이후 모든 표면으로 확장됐다 ([GDC 2019 관련 기사](https://www.gamedeveloper.com/design/enjoy-deep-dives-into-two-classic-i-spider-man-i-games-one-old-one-new-at-gdc-2019-)).
  - 원본 강연: Doug Sheahan "Concrete Jungle Gym" ([GDC Vault](https://gdcvault.com/play/1026422/Concrete-Jungle-Gym-Building-Traversal)).
- **[출처]** Point Launch: L2를 누르면 슬로모션 상태에서 조준할 수 있고, 표시된 지점으로 바로 날아간다 ([Game Informer](https://www.gameinformer.com/b/features/archive/2018/04/04/exclusive-hands-on-impressions-of-spider-man.aspx)). 바라보는 곳을 기준으로 퍼치 지점에 붙는다 ([Push Square](https://pushsquare.com/news/2018/08/hands_on_how_good_is_spider-man_ps4s_swinging_gameplay)).
- **[출처]** "스파이더맨이 절대 느려지거나 멈추지 않게"가 목표였다. 스윙 감각을 맞추는 데 3년이 걸렸다 ([GamesRadar](https://www.gamesradar.com/it-took-three-whole-years-for-insomniac-to-get-marvels-spider-mans-web-swinging-just-right)).
- **[출처]** 후속작은 스윙 보조 강도를 옵션으로 제공한다 ([Gameranx](https://gameranx.com/updates/id/477544/article/marvels-spider-man-2-has-a-web-swing-assist-feature/)).
  - 후속작 강연: "Higher, Faster, Farther" ([GDC 2024](https://gdcvault.com/play/1034327/Higher-Faster-Farther-Evolving-Traversal)).
- **[분석]**
  1. 플레이어는 "어디에 붙일지"가 아니라 "어디로 가고 싶은지"만 표현한다. 정확한 지점 선택은 시스템이 맡는다.
  2. 후보는 레벨 데이터(태그)와 실제 지형을 함께 쓴다.
  3. 점수에는 진행 방향(모멘텀)이 들어간다.
  4. 정밀하게 고르고 싶을 때만 명시적 조준 모드를 쓴다.
  5. 보조 강도는 사용자 선택으로 둔다.

### 1.2 Mirror's Edge / Catalyst — 버튼 하나의 의도 신호
- **[출처]** Catalyst는 점프 대신 "Up / Down" 상황 버튼을 쓴다. 버튼 입력 자체를 플레이어의 *의도 신호*로 본다 ([EA: Movement in Mirror's Edge Catalyst](https://www.ea.com/news/movement-in-mirrors-edge-catalyst-the-basics)).
- **[출처]** 원작은 위·아래 두 버튼과 타이밍만으로 조작한다. 실력은 관찰, 예측, 타이밍에서 나오고, Runner Vision이 경로를 보여준다 ([Game Developer 칼럼](https://gamedeveloper.com/design/persuasive-games-windows-and-mirror-s-edge)).
- **[분석]**
  1. 상황 버튼(우리: 스페이스)은 *무엇을 할지*를 시스템이 고르게 하고, *언제 할지*는 플레이어에게 남긴다.
  2. 경로가 보여야 의도를 세울 수 있다. 보조가 무엇을 하려는지 미리 보여 주면 "빼앗긴" 느낌이 줄어든다.

### 1.3 Assassin's Creed Unity — "올라가기 / 내려가기" 의도 분리
- **[출처]** Unity는 파쿠르, 잠입, 이동을 처음부터 다시 만들었다 ([GameSpot](https://www.gamespot.com/articles/assassins-creed-unity-completely-rebuilds-the-seri/1100-6421616/)). 파쿠르 모드에서 A를 누르면 위로, B를 누르면 아래로 간다 ([PC Gamer](https://pcgamer.com/assassins-creed-unity-e3-hands-on-ubisoft-rewrites-the-basics-of-the-series)).
- **[출처]** 이 분리는 높은 곳에서 원치 않게 뛰어내려 죽는 오래된 문제를 해결했다는 평가를 받았다 ([Kotaku](https://kotaku.com/assassins-creed-unity-is-bringing-back-the-series-great-1596479794)).
- **[분석]** 자동 파쿠르가 내리는 "가장 그럴듯한 해석"이 틀리는 대표적인 경우는 *가장자리에서 떨어지기 / 머무르기*다. 이 상황은 입력 하나로 의도를 분명히 받는 편이 낫다.

### 1.4 Dying Light 1·2 — 자동 판정과 "보조가 이길 때"의 반발
- **[출처]** 초기에는 손으로 잡을 수 있는 "훅"을 직접 배치했다. 맵 일부에서만 5만 개가 넘어갔고, 레벨 변경에 버티지 못해 동적 판정(Natural Movement)으로 바꿨다 ([TechRadar](https://techradar.com/features/dying-light-2s-head-programmer-replaced-50000-ledges-with-a-magical-one), [Game Developer 딥다이브](https://www.gamedeveloper.com/design/game-design-deep-dive-i-dying-light-i-s-natural-movement-system)).
- **[출처]** DL2는 1.11 패치에서 "Assisted / Physical" 파쿠르 설정을 추가했다 ([업데이트 노트](https://outpost.dyinglightgame.com/news/update-1-11)). 자동 턱 잡기와 가장자리 낙하 보조가 언급된다 ([Can I Play That](https://caniplaythat.com/2022/02/04/dying-light-2-stay-human-to-receive-accessibility-improvements/)).
- **[출처]** 비평: 게임이 플레이어 실수로 판단하면 점프를 *인위적으로 늘리고 특정 장애물로 끌어다 착지시키는* 것이 DL2 파쿠르의 가장 큰 결점으로 지적됐다 ([NME](https://www.nme.com/features/how-dying-light-2s-parkour-stumbles-into-mediocrity-3282597)).
- **[분석]** 보조가 플레이어가 고른 궤적을 *바꾸면* 즉시 "조작을 빼앗김"으로 느껴진다. 보조는 *실패만 막고*(가장자리, 턱 잡기) 궤적 자체는 존중해야 한다. 강도는 프리셋으로 고르게 한다.

### 1.5 Titanfall 2 — 빠른 이동과 학습성
- **[출처]** 1편에서 벽 위쪽에서 시작한 월런이 포물선 때문에 벽을 넘어 떨어지는 문제가 있었고, 이를 고쳤다. 해결은 레벨 디자인(캠페인 초반 강제 월런 구간 등)에서 했다 ([Game Developer 인터뷰](https://www.gamedeveloper.com/design/designer-interview-getting-i-titanfall-i-s-controls-just-right)).
- **[출처]** 테스트 피드백 후 공중 속도와 월런 속도를 더 빠르게 조정했다 ([GamingBolt](https://gamingbolt.com/titanfall-2-dev-to-increase-wallrunning-speed-reintroduce-titan-timer)).
- **[분석]** 빠른 이동에서는 "판정"보다 "궤적이 예측 가능한지"가 중요하다. 지형과 보조가 같은 규칙으로 움직여야 플레이어가 익힐 수 있다.

### 1.6 Celeste — 보이지 않는 관용(Forgiveness)
- **[출처]** 코요테 타임(발판을 벗어난 직후에도 점프), 점프 버퍼(착지 직전 입력을 착지 프레임에 실행), 머리 모서리 보정(천장 모서리에 걸리면 옆으로 밀어줌) 등을 쓴다. 플레이어는 이것들을 *느끼지 못하지만* 게임이 "친절하다"고 느낀다 ([Maddy Thorson, Celeste & Forgiveness](https://maddymakesgames.com/articles/celeste_and_forgiveness/index.html)).
- **[분석]** 좋은 보조는 시간·공간적으로 *아주 작은* 범위에서 플레이어의 *의도한 결과*를 만들어 준다. 범위가 커져 결과를 바꾸기 시작하면 Dying Light 2 같은 반발이 나온다.

---

## 2. "보조가 조작을 빼앗는다" 피하는 설계 원칙

1. **입력이 항상 이긴다.** 반대 방향 입력, 키 떼기, 측면을 정면으로 향하는 입력은 그 프레임에 바로 반영한다. 보조는 그 입력을 거스르지 않는다.
2. **보조는 결과가 아니라 실패를 막는다.** 추락, 걸림, 벽 정면 충돌만 막는다. 플레이어가 고른 방향, 높이, 궤적은 바꾸지 않는다.
3. **의도는 범위로 판정한다.** 입력 방향이 보조 대상과 일정 각도 안일 때만 보조한다. 그 밖이면 즉시 해제한다.
   - 예: 좁은 길 60°, 월런 자동 시작은 벽 쪽으로 향할 때만.
4. **입력을 다듬되 속도는 건드리지 않는다.** 방향 정렬은 *입력 벡터*에 적용하고, 속도 크기는 유지한다.
5. **보이는 보조.** 시스템이 고른 대상(락온 지점, 넘을 모서리)을 화면에 보여 준다. 플레이어는 결과를 미리 알고 그 위에서 판단한다.
6. **시간·공간 범위를 작게.** 코요테/버퍼(0.15~0.18s), 가장자리 차단(0.12s 앞), 모서리 비켜가기(최대 5stud)처럼 짧고 작게 둔다.
7. **이력(스티키)과 지연(디바운스).** 자동 대상 선택은 현재 대상에 유지 보너스를 주고, 바꿀 때는 짧은 확인 시간을 둔다. 프레임마다 튀면 보조가 "제멋대로"로 보인다.
8. **명시적 의도 입력을 하나 남긴다.** 자동 해석이 틀리기 쉬운 순간(가장자리에서 내려가기, 정밀 조준)은 버튼 하나로 의도를 분명히 받는다. (AC Unity의 위/아래, Spider-Man의 L2 조준)
9. **강도는 사용자가 고른다.** 보조 전체 세기를 한 값(또는 Assisted/Physical 프리셋)으로 조절할 수 있게 한다.
10. **같은 규칙, 예측 가능한 결과.** 보조는 지형과 상관없이 같은 규칙으로 동작해야 익힐 수 있다. 예외 처리(특정 장애물로 끌어당기기)는 피한다.

---

## 3. 갈고리 자동 락온 — Spider-Man 조사를 반영한 설계 (구현 완료)

| 요소 | 구현 |
|---|---|
| 후보 | ① 레벨 디자이너가 배치한 `GrapplePoint` 태그 지점 (보너스 +0.3) ② 조준점 주변 부채꼴 레이 41개(0°·2.5°·6°·11°·17°)가 맞힌 실제 표면 |
| 점수 | 조준점과의 각도 0.55 · 적당한 거리(55stud) 0.15 · 높이(위쪽 선호) 0.12 · **진행 방향**(가려는 쪽) 0.1 · 면의 방향 0.08 |
| 시야 | 점수 상위 4개만 손→지점 레이로 줄이 닿는지 확인 |
| 스티키 | 현재 대상 유지 보너스 0.12, 더 좋은 후보가 0.12초 이상 유지돼야 교체 |
| UI | 화면 링 마커(부드럽게 이동, 획득 시 펄스), 거리 표시, 턱이 있으면 ▲·초록, 쿨타임이면 회색 + 남은 시간 |
| 발사 | 락온이 있으면 그 지점, 없으면 기존처럼 화면 중앙 조준 |

검증 결과:
- 조준점이 타워 옆 허공(약 6stud 빗나감)을 가리켜도 타워 측면을 락온했다. 발사하면 부착까지 됐다. 예전에는 빗맞음으로 1초 쿨타임이 걸렸다.
- 카메라를 18° 돌리는 동안 대상이 바뀌지 않았다.

튜닝 값: `Tuning/Grapple`의 `LockOn*` (14개)

---

## 4. 우리 시스템 적용 현황과 개선안

### 4.1 이번 작업에서 적용한 것
| 원칙 | 적용 |
|---|---|
| 입력이 이긴다 | 반대 방향 입력 시 가속 없이 강한 제동(600) 후 12 이하에서 즉시 전환 (오르막에서 0.07초에 반전) · 오르막 최소 속도와 경사 가속은 입력과 진행 방향이 같을 때만 · 키를 떼면 정지 마찰(경사면에서도 섬) · 자동 경사 슬라이드는 내리막 입력이 있을 때만 |
| 실패만 막는다 | 좁은 길: 가장자리를 넘을 옆 이동만 0.12초 앞에서 차단 (속도 유지) · 경사 경계 오판정(가짜 맨틀/스텝업) 제거 · 수직 보정은 초당 30stud 상한 |
| 의도 범위 | 좁은 길 보조는 입력이 길 방향 60° 안일 때만, 측면을 정면으로 누르면 해제해 떨어질 수 있다 · 자동 월런은 벽 쪽으로 향할 때만 · 벽 충돌 감속은 플레이어 입력 방향 기준(벽을 따라 돌면 감속 없음) |
| 입력을 다듬기 | 좁은 길: 입력을 중심선 위 목표점으로 재정렬 (pure pursuit) · 넓은 바닥에서 좁은 길 입구로 접근 안내 |
| 보이는 보조 / 스티키 | 갈고리 락온 마커 + 유지 보너스 + 교체 지연 |

### 4.2 다음 개선안 (우선순위 순)
1. **보조 강도 마스터 값** (`Assist.Level` 0~1 또는 Assisted/Physical 프리셋): 좁은 길, 모서리 비켜가기, 자동 볼트/맨틀/월런, 락온 각도를 한 번에 조절. (DL2·Spider-Man 2 사례)
2. **"내려가기" 의도 입력**: 슬라이드 키를 가장자리에서 누르고 있으면 밸런스 모드와 자동 맨틀을 끄고 그대로 떨어지기, 또는 매달리기. (AC Unity의 Parkour Down)
3. **보조 미리보기**: 자동 볼트/맨틀이 잡은 모서리를 아주 짧게 하이라이트. (Runner Vision 축소판)
4. **보조 개입 로그**: 보조가 입력 방향을 일정 각도 이상 바꾼 프레임을 디버그 패널에 기록해 "보조가 이긴" 순간을 찾는다.
5. **락온 정밀 모드**: 갈고리 키를 길게 누르면 짧은 슬로모션 + 락온 각도 축소. (Spider-Man L2 Point Launch)
6. **머리 모서리 보정**: 점프 중 천장 모서리에 머리가 걸리면 옆으로 살짝 밀기 (Celeste). 지금은 지상 충돌에만 비켜가기가 있다.
7. **스윙(향후)**: 스윙 지점을 진행 방향과 조향 방향, 건물 형태로 점수화한다. 지금의 락온 점수 함수를 그대로 확장할 수 있다.
8. **레벨 디자인 가이드**: 좁은 길 폭(1.6~5), 월런 벽 길이, 볼트 높이·두께, 갈고리 태그 지점 배치 규칙을 문서로 정리 (Titanfall의 레벨 디자인 해결 사례).

---

## 5. 출처
- The Ringer — [Marvel's Spider-Man swing success](https://www.theringer.com/2018/9/24/17895602/marvels-spider-man-swing-success)
- PlayStation Blog — [Insomniac Interview: The Tech Behind Marvel's Spider-Man](https://blog.playstation.com/2018/09/06/insomniac-interview-the-tech-behind-marvels-spider-man)
- GDC Vault — [Concrete Jungle Gym: Building Traversal in Marvel's Spider-Man](https://gdcvault.com/play/1026422/Concrete-Jungle-Gym-Building-Traversal) · [Higher, Faster, Farther](https://gdcvault.com/play/1034327/Higher-Faster-Farther-Evolving-Traversal)
- Game Developer — [GDC 2019 Spider-Man deep dives](https://www.gamedeveloper.com/design/enjoy-deep-dives-into-two-classic-i-spider-man-i-games-one-old-one-new-at-gdc-2019-)
- Game Informer — [Spider-Man hands-on](https://www.gameinformer.com/b/features/archive/2018/04/04/exclusive-hands-on-impressions-of-spider-man.aspx) · Push Square — [hands-on](https://pushsquare.com/news/2018/08/hands_on_how_good_is_spider-man_ps4s_swinging_gameplay) · GamesRadar — [three years](https://www.gamesradar.com/it-took-three-whole-years-for-insomniac-to-get-marvels-spider-mans-web-swinging-just-right) · Gameranx — [SM2 web swing assist](https://gameranx.com/updates/id/477544/article/marvels-spider-man-2-has-a-web-swing-assist-feature/)
- EA — [Movement in Mirror's Edge Catalyst: The Basics](https://www.ea.com/news/movement-in-mirrors-edge-catalyst-the-basics) · Game Developer — [Persuasive Games: Windows and Mirror's Edge](https://gamedeveloper.com/design/persuasive-games-windows-and-mirror-s-edge)
- GameSpot — [AC Unity rebuilds parkour](https://www.gamespot.com/articles/assassins-creed-unity-completely-rebuilds-the-seri/1100-6421616/) · PC Gamer — [AC Unity E3 hands-on](https://pcgamer.com/assassins-creed-unity-e3-hands-on-ubisoft-rewrites-the-basics-of-the-series) · Kotaku — [AC Unity](https://kotaku.com/assassins-creed-unity-is-bringing-back-the-series-great-1596479794)
- TechRadar — [Dying Light 2 ledges](https://techradar.com/features/dying-light-2s-head-programmer-replaced-50000-ledges-with-a-magical-one) · Game Developer — [Dying Light Natural Movement deep dive](https://www.gamedeveloper.com/design/game-design-deep-dive-i-dying-light-i-s-natural-movement-system) · Dying Light — [Update 1.11](https://outpost.dyinglightgame.com/news/update-1-11) · Can I Play That — [DL2 accessibility](https://caniplaythat.com/2022/02/04/dying-light-2-stay-human-to-receive-accessibility-improvements/) · NME — [DL2 parkour critique](https://www.nme.com/features/how-dying-light-2s-parkour-stumbles-into-mediocrity-3282597)
- Game Developer — [Getting Titanfall's controls just right](https://www.gamedeveloper.com/design/designer-interview-getting-i-titanfall-i-s-controls-just-right) · GamingBolt — [Titanfall 2 wallrun speed](https://gamingbolt.com/titanfall-2-dev-to-increase-wallrunning-speed-reintroduce-titan-timer)
- Maddy Thorson — [Celeste & Forgiveness](https://maddymakesgames.com/articles/celeste_and_forgiveness/index.html)
