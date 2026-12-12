# #457 기기 홈 화면: 목록 — 증거

Refs #457. 이 Mac(macOS, 실제 Simulator 13대 + Android AVD 4개)에서 확인했습니다.

## 1. 실제 기기 목록 화면
- `devices-home.png`: `.build/debug/Runstir`를 직접 띄워 찍은 화면. "기기 17대", iOS 시뮬레이터 구역, 행마다 이름·OS·모델·실행 상태(아이콘+글자)·출처·사용 프로젝트, 우상단 "새로고침". (이 PNG는 키보드 수정 전 빌드에서 찍었고 레이아웃은 같습니다.)
- 접근성 트리 확인(VoiceOver 낭독 아님)으로 행 이름이 한 문장임을 확인:
  `iOS 시뮬레이터 iPhone 18 Pro, iOS 27.2 · iPhone 18 Pro, 실행 중, 외부 기기, 사용 중: prebuild (실행), 앱 <app-id>`
  Android 행은 끝에 `, 폴더 <path>`가 붙습니다.

## 2. CLI와 GUI 비교
- 입력: 같은 Mac, 같은 사용자 상태. `.build/debug/mobile devices --json`(종료 코드 0, state `devices`, 17대)와 GUI 접근성 트리를 몇 초 간격으로 읽음.
- 결과: 17 대 17, 항목별(이름·OS·모델·상태·출처·사용·AVD 폴더) 모두 일치. `cli-gui-compare.txt` 참고(UDID `<UDID>`, 경로 `<path>`로 가림).
- 몇 초 뒤 한 번 더 읽어도 17대였고 CLI 두 번의 결과가 같았습니다. 읽는 사이에 기기 상태는 바뀌지 않았습니다(iPhone 18 Pro 실행 중·사용 중, iPhone 17 사용 중: 다른 작업이 쓰는 기기이며 건드리지 않음).
- 비교 스크립트는 GUIText 규칙을 그대로 옮긴 것이라, 문구 규칙 자체는 `GUITextTests`가 따로 검증합니다.

## 3. 키보드 포커스·접근성 이름
- 접근성 트리 확인(VoiceOver 낭독 아님), 시작 포커스 = 사이드바 "기기". Tab: 프로젝트 → 앱 파일 → 첫 기기 행 → 다음 행. 위/아래 화살표는 행 사이를 이동합니다. 첫 행에서 Up은 새로고침, 새로고침에서 Down은 첫 행입니다. Cmd-R은 새로고침입니다.
- 새로고침 버튼은 Full Keyboard Access가 꺼져 있으면 Tab에서 건너뜁니다(Up/Cmd-R로 갈 수 있음).
- 마지막 수정(포커스 링, 포커스 행으로 스크롤)은 코드로 반영했으나 화면으로 확인하지 못했습니다: 마지막 확인을 하려는 시점에 Mac이 잠금 화면이었습니다. 없음: 포커스 링·스크롤의 화면 확인(Mac 잠금 화면, 암호 입력은 하지 않음).
- 없음: 실제 VoiceOver 낭독은 조율 세션이 이어서 확인

## 빈 목록·읽기 실패·일부만 읽힘
- 이 Mac은 17대라 이 세 상태는 화면으로 만들지 못했습니다(기기 생성·삭제 금지). 없음: 화면 기록. `GUITextTests`가 empty(다음 단계 안내), unavailable("기기가 없는 것이 아닙니다"), partial(빠졌을 수 있음 안내)의 문구를 검증합니다.

## 게이트(최종 코드, 경고 0)
- `run check` 종료 0, `run build` 종료 0(경고 0), `run test` 종료 0(Core·EnvironmentKit 등 전부 통과).
