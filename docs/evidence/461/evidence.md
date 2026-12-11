# #461 앱 파일 열기 새 디자인 증거

대상: `Sources/RunstirGUI/AppFileView.swift`를 새 틀과 토큰으로 옮긴 것. 기준 커밋은 `origin/main` 9d4d80c다.
기기 ID(UDID)는 `<UDID>`로 바꿨고, 스크린샷의 UDID는 회색 상자로 가렸다.

## 바뀐 것

- 화면을 `1. 파일 확인 → 2. 실행 기기 선택 → 3. 설치·실행` 세 패널로 나눴다(스펙 #452 story 47–48).
- 색·글꼴·간격은 `RunstirPalette`·`RunstirFont`·`RunstirMetrics`만 쓴다. 승인 버튼은 `RunstirPrimaryButtonStyle`이다.
- 상태는 색만으로 전하지 않는다. 아이콘과 글(확인됨, 선택 필요, 작업 상태: 완료 등)을 함께 쓴다.
- 기기 목록 한 줄의 글은 `GUIText.deviceChoice`로 옮겼고 `GUITextTests.deviceChoice`가 검사한다.
- 결과가 오면 해당 패널(승인·결과는 3번, 다시 확인은 1번)로 스크롤한다. 키보드 초점이 화면 밖에 있지 않게 하려는 것이다.
- 바꾸지 않은 것: 파일 신원 확인, 스냅샷, 기기 후보, 승인·교체·위험 확인, 취소, 창 닫기·종료 시트, `announce`/`announceAfterFocus`, `@FocusState` 순서(recheck, device, plan, risk, approve), 문장 원문. `RunstirApp.swift`·`ShellView.swift`는 건드리지 않았다.

## 기준 1. 실제 앱 파일 설치 기록

- 파일: `scripts/build-simulator-smoke-app.sh <scratch>`로 만든 `RunstirSmoke.app`(dev.runstir.simulator-smoke, 임시 폴더).
- 기기: 이미 있던 iOS 27.2 Simulator `iPhone 17`(꺼져 있었음). 새 기기는 만들지 않았다. 끝난 뒤 `simctl shutdown`으로 원래대로 꺼 두었다.
- Mac 잠금을 잡고 실행했다. GUI는 `.build/.../Runstir`를 직접 띄웠고 `osascript`(System Events)로 조작했다.
- 흐름: 앱 파일 열기 패널 → `new-1-file.png` → 기기 `iPhone 17` 선택(`new-2-device.png`) → `변경 계획 확인`(`new-3-plan.png`, 초점이 승인 버튼으로 이동) → 키보드 Space로 `승인하고 부팅·설치·실행 요청` → `new-4-result.png`.
- 결과(접근성 트리 `ax-tree-result.txt`): 작업 상태 완료, 기기 부팅 시작됨, 설치 상태 설치됨, 실행 요청 요청 전달됨, 앱 실행 상태 `실행 중: dev.runstir.simulator-smoke pid <n>`, 완료 단계 inspect, boot, install, launch.
- 기기 화면: `sim-launched.png`(앱이 첫 화면에 "Runstir simulator smoke"를 그림). 이 화면 확인은 사람이 본 스크린샷이며 Runstir가 판정한 값이 아니다.
- 같은 파일·같은 기기의 CLI 결과(`cli-result.txt`): `mobile app run <file> --platform ios --device <UDID> --plan --json` exit 0, 이어서 `--approve <plan-id> --non-interactive --json` exit 0, state `succeeded`, installation `installed`, launch `accepted`, running `running: ...`. GUI 설치 뒤에 돌렸으므로 CLI 계획은 `replacement: true`(데이터 보존 교체)였다. GUI와 CLI의 최종 필드가 같다.
- APK: `없음: .apk 설치는 실행하지 않았다.` 구현 때는 AVD 목록을 확인하지 않고 AVD가 없다고 보았다. 리뷰 때 확인하니 이 Mac에는 이미 있는 AVD가 있었다. 그 AVD로 설치를 시도하지 않았다.
- IPA: `없음: 서명된 Development/Ad Hoc ipa와 연결된 iOS 실기기가 없다.`

## 기준 2. 기존 계약의 동작 불변

- 기존 테스트: `python3 -I .baseline/baseline.py run test`로 전체 통과(아래 게이트). 기존 테스트를 고치거나 건너뛰지 않았다.
- GUI 로직(`execute`, 초점·안내·취소·승인 조건)은 한 줄도 바꾸지 않았다. 바뀐 것은 `body`를 패널로 나눈 배치, 기기 한 줄 글의 위치(GUIText로 이동, 같은 문장), 결과 뒤 스크롤(`reveal`)이다.
- 전후 비교(도달한 상태): 
  - 파일 확인 직후: 옛 `old-1-file.png`, 새 `new-1-file.png`. 같은 정보·같은 문장을 보인다.
  - 기기 선택 + 계획 확인: 옛 `old-3-plan.png`, 새 `new-3-plan.png`. 같은 승인 대상, plan-id, 승인 버튼 문구, 같은 경고. 새 화면은 승인 버튼과 결과가 한 패널에 있고 옛 화면은 승인 버튼 아래 안내 문장이 잘렸다(옛 화면의 스크롤 영역이 짧음).
  - 승인 후 결과: 옛 화면은 설치하지 않았다(같은 기기를 두 번 설치하지 않으려고 계획까지만 비교). 새 화면 `new-4-result.png`.
- 못 한 비교: 위험 확인 토글, 취소 버튼, 창 닫기·종료 시트의 새 화면 실행. `없음: 이 표본(처음 설치)에서는 그 상태에 닿지 않았고, 해당 코드는 바꾸지 않았다.`

## 접근성 트리 확인(VoiceOver 낭독 아님)

`AXUIElement`로 읽은 이름(`ax-tree-plan.txt`, `ax-tree-result.txt`). 요약:

- 제목(heading): `RunstirSmoke.app`, `1. 파일 확인`, `2. 실행 기기 선택`, `3. 설치·실행`, `작업 상태: <상태>`.
- 컨트롤: `파일 다시 확인`(도움말: 파일과 기기 후보를 다시 확인합니다. 설치하지 않습니다.), 팝업 `실행 기기`(값: 선택한 기기 줄), `변경 계획 확인`, `승인하고 부팅·설치·실행 요청`(도움말: plan-id만 승인합니다. 기존 앱 데이터를 지우지 않습니다.), `실행 상세`(펼침 삼각형).
- 상태 칩(`확인됨`, `선택 필요`, `선택됨`)은 글자로 읽힌다. 아이콘은 `Label`의 장식 아이콘이다.
- 알려진 한계: System Events가 읽은 접근성 이름이다. 실제 VoiceOver 낭독은 조정자가 나중에 한다.

## 키보드 초점 순서

방법: System Events로 Tab(key code 48)·Shift-Tab을 보내고 매번 `AXFocused`를 읽었다.

- 파일을 연 직후 초점: `실행 기기` 팝업(옛 화면도 같았다).
- 계획 확인 뒤 초점: `승인하고 부팅·설치·실행 요청`으로 이동(옛 화면과 같은 규칙, `nextFocus = .approve`).
- Tab 순서(기기 선택 뒤): `파일 다시 확인` → `실행 기기` → `변경 계획 확인` → `승인하고 … 요청` → (빈 칸 한 번, 창 가장자리 등 비컨트롤) → `파일 다시 확인`.
- Shift-Tab은 정확히 반대 순서다.
- 기기를 고르기 전에는 `변경 계획 확인`이 꺼져 있어 `파일 다시 확인` ↔ `실행 기기`만 오간다.
- 옛 화면의 순서는 `파일 다시 확인` → `실행 기기` → `변경 계획 확인`으로 같다. 옛 화면의 Tab을 직접 재현하지는 않았다(`없음`).

## 게이트

아래 명령을 이 worktree에서 실행했다.

- `python3 -I .baseline/baseline.py run check` : exit 0
- `python3 -I .baseline/baseline.py run build` : exit 0
- `python3 -I .baseline/baseline.py run test` : exit 0 (최종 결과는 PR 본문에 적음)

## 못 한 것

- 실제 VoiceOver 낭독(조정자가 함).
- APK·IPA 설치(위 `없음`).
- 창 크기 변경에 따른 줄바꿈 점검: 기본 창(1000×660)에서만 봤다.

## 리뷰 지적 수정 뒤 재확인 (P2 1~3)

고친 것:
- 파일 확인만 한 결과는 1번 패널에 `파일 확인 결과: <상태>`로만 보인다. 3번 패널은 계획·설치 결과가 있을 때만 `작업 상태`를 보인다.
- 오류 줄의 아이콘·문구를 `GUIText.outcome`(취소됨 / 입력 필요 / 실패)으로 나눈다. 아이콘과 문구가 함께 바뀐다.
- 스크롤 대상과 키보드 초점, VoiceOver 상태 초점이 같은 패널을 가리킨다.
- `RunstirApp.swift`의 `outcomeLabel`은 `GUIText.outcomeLabel`을 부르는 한 줄로 바꿨다.

실행 확인: check, build(경고를 오류로), test 모두 exit 0. `GUITextTests.outcomes`가 새로 통과했다.

GUI 재확인(수정판, Mac 잠금을 잡고 worktree의 새 빌드로 실행, 끝난 뒤 잠금·프로세스·클립보드 복원):
- 파일 확인 직후(`fix-1-file.png`, `ax-tree-fix-file.txt`): 1번 패널에 `파일 확인 결과: 완료`가 있고, 3번 패널 제목 아래에는 `작업 상태`가 없다. 키보드 초점은 `실행 기기` 팝업(2번 패널)이다.
- 오류 상태(`fix-2-error.png`, `ax-tree-fix-error.txt`): 정보 없는 `Broken.app`(Info.plist 없음). 1번 패널에 `파일 확인 결과: 실패`, 실패 아이콘·문구의 오류 줄, 다음 단계가 나온다. 3번 패널은 안내 문장뿐이다. 키보드 초점은 `파일 다시 확인`(같은 패널)이다.
- 취소됨·입력 필요 상태의 화면은 실행하지 못했다(`없음: 그 상태에 닿는 표본을 만들지 않음`). 분류와 문구는 `GUITextTests.outcomes`가 검사한다.
