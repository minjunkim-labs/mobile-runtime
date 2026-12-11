# #459 프로젝트 창 실행 중심 재구성 증거

기준: main 9d4d80c 위의 이 브랜치. Mac: macOS 27, Xcode 27.2, 이 Mac의 기존 Simulator `iPhone 17`(iOS 27.2).
GUI는 `.build/out/Products/Debug/Runstir`를 직접 실행하고 System Events(AX)로 눌렀다. 모든 대상 프로젝트는 scratch 폴더(`<scratch>`)에 만든 복사본이다. 사용자 프로젝트는 건드리지 않았다.
화면 캡처는 창 단위(`screencapture -l`)로만 했다. 경로의 scratch 앞부분과 UDID는 글에서 `<scratch>`·`<UDID>`로 바꿨다.

## 판단 함수 (CLI와 GUI가 공유)

`Sources/EnvironmentKit/ProjectReadiness.swift`의 `ProjectReadiness.judge(_:requiredInput:report:)`가 `PreparationResult`(계획)와 환경 확인 보고서에서 한 가지 판정을 낸다: `ready` / `needsChange` / `manual` / `needsSelection` / `needsAttention` / `failed`. 터미널 글을 읽지 않는다. 문장은 `GUIText.readiness`. 테스트: `Tests/EnvironmentKitTests/ProjectReadinessTests.swift`(5개).
CLI는 같은 `PreparationExecution` 계획을 `mobile setup --plan`으로 내므로 이 PR에서 CLI 글은 바꾸지 않았다.

## 완료 기준 1: 실행 기록과 계획 승인 기록

대상 A `FoodTruck`(Apple 샘플 Food Truck 복사본 + scratch에만 `mobile.yml`로 `ios.scheme: Food Truck`):

| 단계 | 본 것 |
|---|---|
| 폴더 열기 | 한 줄 `환경이 요구 사항과 맞습니다.` + 큰 `실행` 버튼, 초점은 `실행`(01-ready.png). 열기만으로 빌드·설치·부팅은 일어나지 않았다(열었을 때 Simulator는 모두 Shutdown) |
| `실행` 누름(기기 미선택) | `실행할 기기를 선택하세요.` + 세부 선택이 열리고 초점이 `기기` 목록으로 감 |
| 기기 `iPhone 17` 고르고 `실행` | 상태 `build: running`(02), 끝나자 `실행: 완료`, 종료 코드 0(05). `simctl listapps`에 `Food Truck`, 앱 화면 06-simulator-app.png |
| `종료` | `종료: 완료`, `app: stopped — … on <UDID>`, 앱 프로세스 사라짐(`launchctl list`에서 0줄) |
| 실행 중 `작업 취소` | `실행: 취소됨`, 종료 코드 130, `취소됨: operation cancelled`(08) |

대상 B `prebuilt`(Expo prebuild 복사본, Pods 없음): 한 줄 `환경이 요구 사항과 다릅니다. 변경 계획 13개…`(09, 수정 전 빌드). 그 뒤 변경 단계(align·install)만 세도록 고쳤지만, 고친 빌드의 이 문장은 GUI에서 다시 보지 않았다(`ProjectReadinessTests`만 돌렸다). 마지막 소스 수정(plan-id 문구·제목·접근성 이름·단계 개수) 뒤에는 GUI를 다시 돌리지 않았다. 이 폴더의 화면과 AX 덤프는 모두 그 전 빌드이고, 09·11에는 그 차이가 보인다. `실행` 비활성, 변경 계획 영역과 `계획 승인하고 준비`가 나타남(09). 승인 버튼을 눌렀다. 결과: `환경 준비: 직접 준비가 필요합니다`, `다음 단계: Inspect repository scripts. Explicitly trust this repository separately from plan approval.` — 승인과 저장소 신뢰가 분리돼 있어 신뢰 없이는 아무것도 바뀌지 않았고, 세부 선택이 열리며 초점이 `저장소 스크립트 실행 허용` 체크박스로 감. 눌러 본 뒤 `ios/Pods`는 만들어지지 않았다.
`없음: 승인한 계획의 실제 실행(npm ci, pod install --deployment)`: 저장소 신뢰를 켜면 저장소의 의존성 스크립트(제3자 install script)가 돈다. 이 Mac의 npm·CocoaPods 전역 캐시를 건드릴 수 있어 scratch 밖 변경이 없다고 보장하지 못해 신뢰를 켜지 않았다.

대상 C `FoodTruckNoConfig`(mobile.yml 없음, Scheme 4개): `직접 준비할 항목이 3개 있습니다. 마친 뒤 다시 확인하세요.`(11). 직접 준비 항목만 있어 `실행`은 비활성이 아니다(Scheme 선택을 Core의 `up`이 묻는다).

## 완료 기준 2: 작업별 취소·창 닫기·앱 종료

모두 새 화면에서 실행 중 작업(빌드·validate)이 있는 상태로 눌렀다.
- 작업 취소: 위 표. 다른 창의 작업은 없었다.
- 창 닫기 시트: 닫기 단추를 누르면 `이 창에서 작업이 진행 중입니다.`, 현재 상태 `validate: running`, 단추 `취소 후 닫기`/`작업 계속`(03-close-sheet.png). `작업 계속`: 창과 작업 유지. `취소 후 닫기`: 창이 닫힘.
- 앱 종료 시트: Cmd-Q → `1개 작업이 진행 중입니다.` 목록 `Runstir — FoodTruck — started: running`(04-quit-sheet.png). `작업 계속`: 앱 유지. `모두 취소 후 종료`: 앱이 종료됨(프로세스 없음).
- 시트는 `AppDelegate`(`windowShouldClose`·`applicationShouldTerminate`) 그대로다. 이 PR은 그쪽 코드를 바꾸지 않았다.

## 완료 기준 3: 키보드 초점과 접근성 이름

접근성 트리 확인(VoiceOver 낭독 아님): `ax-ready-details-open.txt`, `ax-plan.txt`, `ax-after-run.txt`.
- 준비된 창 첫 초점: `실행`. Tab 순서(tab-order-ready-window.txt): 종료 → 세부 선택 → 환경 확인 상세 → (창 탭) → 다시 확인 → 실행.
- 변경 계획 창 Tab 순서(tab-order-plan-window.txt): 다시 확인 → 종료 → 검사 근거 → 계획 승인하고 준비 → 세부 선택 → 앱 → 플랫폼 → … → 미리 준비한 의존성 사용 → 저장소 스크립트 실행 허용 → 빌드만 하기 → 환경 확인 상세 → 진행 기록.
- 이름: 버튼 `실행`·`종료`·`다시 확인`·`작업 취소`·`계획 승인하고 준비`, 한 줄은 heading(`project.readiness`), 목록 `앱`·`플랫폼`·`기기`·`Scheme`·`빌드 구성`, 체크박스 `저장소 스크립트 실행 허용`·`미리 준비한 의존성 사용`(`project.prepared-dependencies` 유지). 결과 상태 바뀜은 `announceAfterFocus`로 알린다.
- 이 빌드의 초기 AX 덤프에서 목록에 이름이 비어 있었고 상위 `project.details` 식별자가 하위 요소에 번졌다. 둘 다 고쳐서 다시 덤프했다(위 파일).
`없음: 실제 VoiceOver 낭독`. 코디네이터가 나중에 한다. 그래서 PR은 `Refs #459`.

## 완료 기준 4: CLI와 GUI의 같은 계획·결과

같은 폴더에 대해 `mobile setup --plan --json --project <dir>`(CLI)와 GUI가 보여 준 `plan-id`:

| 프로젝트 | CLI plan-id(앞 8자리) | GUI plan-id(앞 8자리) | 단계 수·종류 |
|---|---|---|---|
| prebuilt | b4305cf2 | b4305cf2 | 13, align 2 + provider 11 |
| FoodTruckNoConfig | 9812ae7a | 9812ae7a | 3, provider 3 |
| FoodTruck | (단계 0) | `환경이 요구 사항과 맞습니다.`(단계 0) | 0 |

- `mobile doctor --json`(FoodTruck): 점검 13개 모두 `pass`, id·순서가 GUI `환경 확인 상세`와 같다(gui-checks-FoodTruck.txt).
- `mobile up --json --non-interactive --device <UDID>`(같은 scheme·기기): `succeeded`, 완료 단계 `validate, device, build, install, launch`, scheme `Food Truck`·`Debug`. GUI `실행: 완료`(종료 코드 0)와 같다. `mobile down --json`도 `succeeded`.
- 한계: GUI 화면은 완료 단계 목록을 따로 보이지 않는다(진행 기록에는 있음). 비교한 것은 상태와 종료 코드다.

## 게이트

`python3 -I .baseline/baseline.py run check|test|build` 결과는 PR 본문에 적었다.

## 리뷰 뒤 수정 (P1·P2)

- P1: `mobile up`의 `DependenciesStage`가 `node_modules`·Pods를 잠금 파일대로 스스로 맞춘다(`Sources/Core/Up/DependenciesStage.swift`). 그래서 `align` 단계는 환경 불일치가 아니라 실행 때 하는 일상 단계다. `ProjectReadiness.judge`는 호스트 도구 `install` 단계만 `needsChange`로 세고, align만 남은 계획은 `ready`로 본다(화면에는 `GUIText.alignmentNote`를 따로 보인다). 직접 준비할 단계(align·install 아닌 것)가 있으면 `manual`이다. 테스트: 준비된 RN 모양(align 2개)·신뢰 대기(align 1개)는 `ready`, install 섞인 계획은 `needsChange(steps: 1)`.
- 보안 P2: 폴더를 열 때와 선택을 바꿀 때는 읽기 전용 환경 확인만 돌고 계획 확인(planOnly)은 돌지 않는다. `다시 확인`과 승인 뒤 재확인에서만 계획을 만든다. 계획 전에는 `환경 확인은 마쳤습니다. 변경이 필요한지는 다시 확인을 눌러 계획을 확인하세요.`로 보인다(`ProjectReadiness.unchecked`).
- 쉬운 P2: 보고서가 없으면 빈 계획도 `ready`가 아니다(`unchecked`). `failed`는 `GUIText.state`의 사람이 읽는 말을 쓴다. 계획 검사 이벤트를 진행 상태에 넣지 않아 종료 시트에 `started: running`이 나오지 않는다. 준비 결과 제목에 `accessibilityFocused(.preparation)`를 다시 달았다.
- 수정 뒤 GUI 재확인: 없음(화면 잠금). 단위 테스트(`ProjectReadinessTests`)와 게이트(check/test/build 종료 코드 0, 경고 0)로만 확인했다.
