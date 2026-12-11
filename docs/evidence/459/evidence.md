# #459 프로젝트 창 실행 중심 재구성 증거

기준: main 9d4d80c 위의 이 브랜치. Mac: macOS 27, Xcode 27.2, 이 Mac의 기존 Simulator `iPhone 17`(iOS 27.2).
GUI는 `.build/out/Products/Debug/Runstir`를 직접 실행하고 System Events(AX)로 눌렀다. 모든 대상 프로젝트는 scratch 폴더(`<scratch>`)에 만든 복사본이다. 사용자 프로젝트는 건드리지 않았다.
화면 캡처는 창 단위(`screencapture -l`)로만 했다. 경로의 scratch 앞부분과 UDID는 글에서 `<scratch>`·`<UDID>`로 바꿨다(`ax-r2-prebuilt-plan.txt`는 리뷰어가 나중에 바꿨다). 화면(PNG)에는 임시 경로(scratch, 05·03의 빌드 로그 `/var/folders/…`)가 그대로 보인다. 사용자 이름과 UDID는 들어 있지 않다.
빌드 구분: c34d3cb 커밋에 들어간 파일(01~13 화면, `ax-plan.txt`·`ax-ready-details-open.txt`·`ax-after-run.txt`, `tab-order-*.txt`, `gui-checks-FoodTruck.txt`)은 첫 수정 전 빌드의 기록이다. 14~17 화면과 `ax-r2-prebuilt-plan.txt`는 b59d261과 함께 넣은 빌드의 기록이다. 아래 「2차 리뷰 뒤 수정」의 변경은 GUI로 다시 보지 않았다.

## 판단 함수 (CLI와 GUI가 공유)

`Sources/EnvironmentKit/ProjectReadiness.swift`의 `ProjectReadiness.judge(_:requiredInput:report:)`가 `PreparationResult`(계획)와 환경 확인 보고서에서 한 가지 판정을 낸다: `ready` / `needsChange` / `manual` / `needsSelection` / `needsAttention` / `unchecked` / `failed`. `allowsRun`·`approvalSteps`·`alignSteps`가 `실행` 가능 여부와 승인 경로를 따로 정한다. 터미널 글을 읽지 않는다. 문장은 `GUIText.readiness`. 테스트: `Tests/EnvironmentKitTests/ProjectReadinessTests.swift`.
CLI는 같은 `PreparationExecution` 계획을 `mobile setup --plan`으로 내므로 이 PR에서 CLI 글은 바꾸지 않았다.

## 완료 기준 1: 실행 기록과 계획 승인 기록

대상 A `FoodTruck`(Apple 샘플 Food Truck 복사본 + scratch에만 `mobile.yml`로 `ios.scheme: Food Truck`):

| 단계 | 본 것 |
|---|---|
| 폴더 열기 | 첫 수정 전 빌드: 한 줄 `환경이 요구 사항과 맞습니다.` + 큰 `실행` 버튼(01-ready.png). 최종 빌드는 열 때 계획을 만들지 않아 `환경 확인은 마쳤습니다. 변경이 필요한지는 다시 확인을 눌러 계획을 확인하세요.`(`unchecked`)로 보이고, `다시 확인` 뒤 `환경이 요구 사항과 맞습니다.`(15). 열기만으로 빌드·설치·부팅은 일어나지 않았다(Simulator는 모두 Shutdown). 열 때도 환경 확인(`EnvironmentInspection.run`)은 돈다. Android는 doctor의 Gradle 모델 조회로 저장소의 `./gradlew --offline`을 저장소 신뢰 없이 돌린다. 이전 화면도 같았다 |
| `실행` 누름(기기 미선택) | `실행할 기기를 선택하세요.` + 세부 선택이 열리고 초점이 `기기` 목록으로 감 |
| 기기 `iPhone 17` 고르고 `실행` | 상태 `build: running`(02), 끝나자 `실행: 완료`, 종료 코드 0(05). `simctl listapps`에 `Food Truck`, 앱 화면 06-simulator-app.png |
| `종료` | `종료: 완료`, `app: stopped — … on <UDID>`, 앱 프로세스 사라짐(`launchctl list`에서 0줄) |
| 실행 중 `작업 취소` | `실행: 취소됨`, 종료 코드 130, `취소됨: operation cancelled`(08) |

대상 B `prebuilt`(Expo prebuild 복사본, Pods 없음). 아래 첫 단락(09·승인 기록)은 수정 전 빌드다: `변경 계획 13개` 한 줄, `실행` 비활성, 승인 버튼을 눌러 `환경 준비: 직접 준비가 필요합니다`/저장소 신뢰 필요로 멈췄고 `ios/Pods`는 만들어지지 않았다.
최종 빌드(14, ax-r2-prebuilt-plan.txt): 열면 계획 없이 환경 확인만 하고, `다시 확인` 뒤 `직접 준비할 항목이 11개 있습니다…`, `실행`은 켜져 있고(AX에 disabled 없음), `환경 준비 계획`과 `계획 승인하고 준비` 버튼이 보인다. plan-id `82418fec…`는 `mobile setup --plan --json`과 같다. 이 빌드에서는 승인 버튼을 다시 누르지 않았다.
`없음: 승인한 계획의 실제 실행(npm ci, pod install --deployment)`: 저장소 신뢰를 켜면 저장소의 의존성 스크립트(제3자 install script)가 돈다. 이 Mac의 npm·CocoaPods 전역 캐시를 건드릴 수 있어 scratch 밖 변경이 없다고 보장하지 못해 신뢰를 켜지 않았다.

대상 C `FoodTruckNoConfig`(mobile.yml 없음, Scheme 4개): `직접 준비할 항목이 3개 있습니다. 마친 뒤 다시 확인하세요.`(11). 직접 준비 항목만 있어 `실행`은 비활성이 아니다(수정 전 빌드 기록)(Scheme 선택을 Core의 `up`이 묻는다).

## 완료 기준 2: 작업별 취소·창 닫기·앱 종료

모두 새 화면에서 실행 중 작업(빌드·validate)이 있는 상태로 눌렀다.
- 작업 취소: 위 표. 다른 창의 작업은 없었다.
- 창 닫기 시트: 닫기 단추를 누르면 `이 창에서 작업이 진행 중입니다.`, 현재 상태 `validate: running`, 단추 `취소 후 닫기`/`작업 계속`(03-close-sheet.png). `작업 계속`: 창과 작업 유지. `취소 후 닫기`: 창이 닫힘.
- 앱 종료 시트: Cmd-Q → `1개 작업이 진행 중입니다.` 목록 `Runstir — FoodTruck — started: running`(04-quit-sheet.png). `작업 계속`: 앱 유지. `모두 취소 후 종료`: 앱이 종료됨(프로세스 없음).
- 시트는 `AppDelegate`(`windowShouldClose`·`applicationShouldTerminate`) 그대로다. 이 PR은 그쪽 코드를 바꾸지 않았다.

## 완료 기준 3: 키보드 초점과 접근성 이름

접근성 트리 확인(VoiceOver 낭독 아님): `ax-ready-details-open.txt`, `ax-plan.txt`, `ax-after-run.txt`. 이 절의 AX 덤프와 Tab 순서는 모두 수정 전 빌드 기록이다. 최종 빌드는 `ax-r2-prebuilt-plan.txt` 하나다.
- 수정 전 빌드에서 준비된 창 첫 초점: `실행`. 지금 코드는 열 때 계획을 만들지 않아(`unchecked`) 첫 초점이 `다시 확인`이고, `다시 확인` 뒤 준비됨이면 `실행`으로 간다(`ProjectView.inspect`). Tab 순서(tab-order-ready-window.txt): 종료 → 세부 선택 → 환경 확인 상세 → (창 탭) → 다시 확인 → 실행.
- 변경 계획 창 Tab 순서(tab-order-plan-window.txt): 다시 확인 → 종료 → 검사 근거 → 계획 승인하고 준비 → 세부 선택 → 앱 → 플랫폼 → … → 미리 준비한 의존성 사용 → 저장소 스크립트 실행 허용 → 빌드만 하기 → 환경 확인 상세 → 진행 기록.
- 이름: 버튼 `실행`·`종료`·`다시 확인`·`작업 취소`·`계획 승인하고 준비`, 한 줄은 heading(`project.readiness`), 목록 `앱`·`플랫폼`·`기기`·`Scheme`·`빌드 구성`, 체크박스 `저장소 스크립트 실행 허용`·`미리 준비한 의존성 사용`(`project.prepared-dependencies` 유지). 결과 상태 바뀜은 `announceAfterFocus`로 알린다.
- 이 빌드의 초기 AX 덤프에서 목록에 이름이 비어 있었고 상위 `project.details` 식별자가 하위 요소에 번졌다. 둘 다 고쳐서 다시 덤프했다(위 파일).
`없음: 실제 VoiceOver 낭독`. 코디네이터가 나중에 한다. 그래서 PR은 `Refs #459`.

## 완료 기준 4: CLI와 GUI의 같은 계획·결과

같은 폴더에 대해 `mobile setup --plan --json --project <dir>`(CLI)와 GUI가 보여 준 `plan-id`(아래 표는 수정 전 빌드 기록이다. 최종 빌드의 prebuilt 비교는 위의 `82418fec…`다):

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

## 리뷰 뒤 수정

1차(b72377b)의 "`up`이 정렬을 한다"는 근거는 틀렸다. 코드로 다시 확인한 사실: Node는 `node_modules`가 없거나 미완료이거나 작업공간일 때만 설치하고(`DependenciesStage.swift`), Pods는 `Manifest.lock`이 다를 때만 설치하며, Flutter는 `preparedDependencies`가 아니면 의존성 단계가 없다.
- 설계: `실행` 가능 여부와 계획 승인 경로를 나눴다. `ProjectReadiness.allowsRun`은 install 단계나 환경 확인 오류·알 수 없음이 있을 때만 꺼진다(그 밖에는 Core가 부족한 선택을 묻는다. 2차 리뷰에서 바뀜: 아래). `approvalSteps`는 align·install·직접 준비 어느 단계든 계획에 있으면 `환경 준비 계획` 영역과 `계획 승인하고 준비` 버튼을 보인다(저장소 신뢰는 별도). 오류가 있어도 계획에 단계가 있으면 승인 경로가 보인다. 신뢰 대기(`waiting-manual` + `--trust-repository`)는 `ready`가 아니라 선택 필요다. align이 남은 `ready`에는 `GUIText.alignmentNote(steps:)`가 사실대로 알린다.
- 테스트: 기존 `changeOrManual` 케이스(align을 `needsChange`로, 뒤에는 `ready`로 단언)는 새 규칙에 맞게 `alignOnly`·`install`·`alignWithError`·`manualAndTrust`로 나눠 다시 썼다. 신뢰 대기를 `ready`로 단언하던 줄은 틀려서 `needsSelection`으로 고쳤다. 단언: RN 준비됨(align만)→`allowsRun`+`approvalSteps`>0, install→실행 불가+승인 경로, align+오류→오류+승인 경로, 신뢰 대기→ready 아님, 보고서 nil→`unchecked`.
- 계획 제목과 준비 결과 제목의 접근성 초점 값을 `.plan`/`.preparation`으로 나눴다.
- GUI 재확인(Mac 잠금 후 최종 빌드): `prebuilt`은 위와 같다. `FoodTruck`은 열면 `unchecked`, `다시 확인` 뒤 ready(15). 기기를 고르고 `실행`→`작업 취소`는 `실행: 취소됨`(130). 창 닫기 시트(16)에서 `작업 계속`, 앱 종료 시트(17)에서 `모두 취소 후 종료`로 앱이 종료됨. 쓴 Simulator `iPhone 17`은 다시 Shutdown으로 돌렸다.
- `없음`: install 단계가 필요한 프로젝트와 align+오류 상태의 GUI 화면. 이 Mac에서 그런 프로젝트를 안전하게 만들 수 없어 단위 테스트로만 확인했다.

## 2차 리뷰 뒤 수정

리뷰어가 b59d261 위에서 고쳤다. GUI는 다시 실행하지 않았고 단위 테스트와 게이트만 돌렸다.
- `allowsRun`은 이제 install 단계(`needsChange`)에서만 꺼진다. `mobile up`의 validate는 자기가 이름 붙인 검사의 error만 거부하고 unknown은 건너뛴다(`ValidateStage.swift`, ADR-0004). GUI가 doctor 보고서 전체의 unknown·오류로 `실행`을 끄면 CLI보다 엄격한 GUI 전용 판정이 된다(계약 §3). 오류·확인 불가는 한 줄에 그대로 보이고(성공으로 보이지 않음), 거부는 `up`이 그 이유와 함께 한다. 이 수정으로 열 때(보고서만)와 `다시 확인` 뒤(계획이 manual이면 오류를 가림)의 `실행` 상태도 같아졌다. 테스트 `unknownDoesNotBlockRun`은 수정 전에 실패했다.
- `GUIText.alignmentNote`: 승인만으로는 정렬하지 않고 저장소 스크립트 실행 허용도 필요하다는 점, Node는 lock이 바뀌어도 `node_modules`가 있으면 다시 설치하지 않는다는 점을 코드대로 적었다.
- 결과가 없는 한 줄(`GUIText.readiness(nil)`)은 `환경 확인 결과가 아직 없습니다.`다. 첫 환경 확인이 실패하거나 취소돼도 "확인하는 중"으로 남지 않는다.
