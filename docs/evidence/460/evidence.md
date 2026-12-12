# #460 실패 화면 증거

범위: 프로젝트 실행·확인이 실패하거나 직접 준비를 기다릴 때, 한 화면에 실패한 단계·원인·다음 단계·로그 위치를 보여 줍니다. 판단은 `EnvironmentKit`의 `FailureSummary`가 하고, CLI와 GUI가 같은 필드(`failedStageID`, `failedStep`, 빌드·Metro 로그 경로)를 씁니다. GUI는 CLI 글자를 읽지 않습니다.

이 문서의 경로는 모두 임시 사본입니다. 사용자 홈 경로, 기기 UDID, 사용자 이름은 넣지 않았습니다. 화면의 `/tmp/.../scratchpad/ev/<이름>`은 이 검증을 위해 만든 사본 폴더이고, `/var/folders/.../build.log`는 실제 빌드 로그 위치입니다.

## 실행 확인

| 항목 | 값 |
| --- | --- |
| 빌드한 것 | 이 브랜치의 `.build/debug` (`Runstir`, `mobile`) |
| 화면 조작 | `osascript`/System Events, 창 캡처는 `screencapture` (Computer Use 없음) |
| 화면 확인 도구 | 접근성 트리 확인(VoiceOver 낭독 아님) |
| macOS 잠금 | `mac.lock`을 잡고 진행했고, 앱을 종료한 뒤 해제했습니다 |

### 1. 실제 빌드 실패 (`build` 단계)

사본: Apple Food Truck 샘플에 `let brokenOnPurpose: Int = "not an integer"` 한 줄을 넣은 폴더(`FoodTruckBroken`).

CLI (`mobile build --platform ios --json`): 종료 코드 1.

- 단계: `validate` pass, `build` failed
- error: `the build failed — …/App/App.swift:11:28: error: cannot convert value of type 'String' to specified type 'Int'`
- remediation: `The whole build log is at …/build.log`
- `result.buildLog`: 있음. 이 값은 이번 변경 전에는 iOS 빌드가 실패하면 비어 있었습니다(`BuildStage`가 빌드가 끝난 뒤에야 넣었습니다).

GUI (`세부 선택` → `빌드만 하기`): [03-build-failed.png](03-build-failed.png), [04-build-failed-lower.png](04-build-failed-lower.png)

- 제목 `빌드: 실패`, 종류 `실패`(빨간 X 아이콘과 글자)
- 실패한 단계 `빌드 (build)`, 원인에 컴파일러 메시지
- 다음 단계에 로그 위치와 `xcodebuild` 명령
- 진행 상황 `완료한 단계: validate`
- 로그 위치 `빌드 로그: …/build.log`, `Finder에서 보기` 버튼
- 다시 확인 버튼 `상태 다시 확인`(`failure.recheck`). 위쪽 기존 `다시 확인` 버튼과 구분됩니다.

접근성 트리 확인(VoiceOver 낭독 아님):

```
AXHeading  desc=빌드: 실패  help=종료 코드: 1
AXStaticText id=failure.kind value=실패
AXHeading  desc=실패한 단계   → AXStaticText 빌드 (build)
AXHeading  desc=원인          → AXStaticText the build failed — …/App/App.swift:11:28: error: cannot convert value …
AXHeading  desc=다음 단계     → AXStaticText The whole build log is at …/build.log.
AXHeading  desc=진행 상황     → AXStaticText 완료한 단계: validate
AXHeading  desc=로그 위치     → AXStaticText 빌드 로그: …/build.log
AXButton   id=failure.recheck help=환경과 변경 계획을 다시 확인합니다. 변경하지 않습니다.
```

### 2. 환경 검증 실패 (`validate` 단계, 오류·확인 불가 섞임)

사본: 같은 프로젝트에 `mobile.yml`로 없는 scheme(`DoesNotExist`)을 지정한 폴더(`FoodTruckBadScheme`).

CLI: 종료 코드 1, 단계 없음, `Environment is not ready: config.values`, 상태 `failed`.

GUI: [07-badscheme-blocked.png](07-badscheme-blocked.png)

- 실패한 단계 `환경 검증 (validate)`
- 확인 결과를 심각한 것부터 보여 줍니다. `오류: config.values`가 먼저, 그다음 `확인 불가: simulator.runtime`, `확인 불가: project.native-ios`
- `확인 불가`는 물음표 아이콘과 글자로 보이고, 성공 표시가 아닙니다.
- 로그 위치: `이 단계에서 기록된 로그 파일이 없습니다. 도구가 남긴 메시지는 위 원인에 있습니다.` (없는 로그를 지어내지 않습니다.)

접근성 트리 확인(VoiceOver 낭독 아님): `AXHeading 확인 결과` 아래에 항목 3개가 `AXUnknown`으로 노출됩니다. 항목 안의 글자는 트리에서 읽히지 않았습니다. 화면 캡처에서만 확인했습니다. 이 점은 아래 막힌 곳에 적었습니다.

### 3. 직접 준비 필요 (실패와 구분)

사본: node_modules·Pods가 없는 Expo prebuilt 프로젝트(`prebuilt`).

CLI: `setup --plan`은 `needs-approval`(17단계). `setup --approve <plan-id> --json`은 저장소 신뢰 없이 실행되어 종료 코드 1, 상태 `waiting-manual`, 직접 할 일 17개, nextAction `Preserve completed resources. Finish manual steps, inspect again, and approve the remaining plan.`

GUI (`다시 확인` → `계획 승인하고 준비`): [10-prebuilt-manual.png](10-prebuilt-manual.png), [11-prebuilt-manual-panel.png](11-prebuilt-manual-panel.png)

- 위쪽 제목: `직접 준비할 항목이 17개 있습니다. 마친 뒤 다시 확인하세요.` (경고 삼각형 아이콘)
- 패널 종류 `직접 준비 필요`(손 아이콘, 주황). 문구: `Runstir가 대신 할 수 없는 단계입니다. 실패가 아닙니다. 직접 마친 뒤 다시 확인하세요.`
- `직접 할 일 17개` 목록과 각 항목의 명령
- 버튼 `직접 마친 뒤 다시 확인`. 실패 화면의 `상태 다시 확인`과 글자가 다릅니다.

접근성 트리 확인(VoiceOver 낭독 아님):

```
AXHeading  desc=환경 준비: 직접 준비가 필요합니다  help=종료 코드: 1
AXStaticText id=failure.kind value=직접 준비 필요
AXStaticText value=Runstir가 대신 할 수 없는 단계입니다. 실패가 아닙니다. 직접 마친 뒤 다시 확인하세요.
AXHeading  desc=직접 할 일 17개
AXButton   id=failure.recheck help=직접 할 일을 마친 뒤 누릅니다. 환경과 변경 계획을 다시 확인하고, 변경하지 않습니다.
```

### 4. 계획 필요 (`managed`)

사본: node_modules가 없는 Expo managed 프로젝트(`managed`).

CLI: `mobile build --platform ios --json` 종료 코드 1, 단계 없음, `Environment is not ready: project.detected`, remediation `managed Expo app: prebuild is needed…`.

GUI: 플랫폼을 고르지 않으면 `빌드: 선택 필요`(`needs-selection`)가 나옵니다. 이 상태는 실패가 아니므로 실패 화면을 쓰지 않습니다(`FailureSummary`가 nil). 캡처는 남기지 않았습니다.

## 단위·통합 테스트로 확인한 것

- `FailureSummaryTests`: 실패 빌드(단계·원인·다음 단계·명령·로그), 환경 검증 차단(오류가 경고·확인 불가보다 앞에 오는 순서), 도구 실패(지어낸 내용 없음), Metro 로그, 취소, 선택 필요와 정상 성공은 요약 없음, 성공이지만 경고·확인 불가 남음은 `caution`, 정리(down) 성공·실패, 준비 단계의 실패·직접 준비·부분 완료·비실패.
- `WorkflowExecutionTests.failedBuildSummary`: 가짜 실행기로 실제 iOS 빌드 실패 경로를 거쳐 단계 `build`, 로그 이름 `빌드 로그`, 경로 끝 `/build.log`를 확인합니다.
- `BuildStageTests.failureReportsLog`: 빌드가 실패해도 `context.buildLog`가 채워집니다. 이 테스트는 `BuildStage` 변경 전에는 실패했습니다.
- `PreparationExecutionTests`: `installFailure`에서 `failedStep == "dependencies.node"`, `approvalBoundary`에서 신뢰 없는 실행은 `failedStep == nil`이고 요약 종류는 `manual`.
- `spoken`(VoiceOver 안내 글)에는 로그 경로를 읽지 않고 `로그 위치는 화면에 있습니다`로 바꿉니다.

## 경고·확인 불가를 성공으로 보여 주지 않는 방법

- 종료 코드 0이어도 `UpReport`/`TeardownReport`에 경고나 확인 불가가 남아 있으면 `FailureSummary.Kind.caution`이 되어 `…: 끝났지만 확인할 것이 있습니다`와 `확인할 항목` 목록을 보여 줍니다. 성공 표시(초록 체크)를 쓰지 않습니다.
- #481의 `ProjectReadiness` 규칙(`allowsRun`, `needsAttention` 등)은 바꾸지 않았습니다. 위 캡처에서도 위쪽 한 줄은 `ProjectReadiness` 그대로입니다.
- 상태는 색만으로 전달하지 않습니다. 모든 상태에 아이콘과 글자(`실패`, `직접 준비 필요`, `취소됨`, `확인 필요`, `오류`, `경고`, `확인 불가`)를 함께 씁니다.

## 완료 기준

| 기준 | 결과 |
| --- | --- |
| 실제 실패 사례 캡처 | 있음: 위 1~3 (빌드 실패, 환경 검증 실패, 직접 준비 필요) |
| VoiceOver 확인 기록 | 없음: VoiceOver 미확인(소유자 확인 대기) |
| warning·unknown을 성공으로 표시하지 않음 | 있음: 캡처 2(확인 불가), 테스트 `caution`·`down success with unknown` |
| 실패 시 단계·원인·다음 단계·로그 위치 | 있음: 캡처 1, 2 |
| 직접 할 일과 "다시 확인" 구분 | 있음: 캡처 3 (`직접 마친 뒤 다시 확인`) |
| 실패·직접 준비 대기 VoiceOver 안내 | 코드로 `announceAfterFocus` 연결, 실제 낭독은 없음: VoiceOver 미확인(소유자 확인 대기) |

## 막힌 곳

- VoiceOver 낭독: 없음: VoiceOver 미확인(소유자 확인 대기). 접근성 트리만 확인했습니다.
- 확인 결과 항목(`AXUnknown`): SwiftUI가 항목을 하나의 요소로 묶어 내보내서 글자가 트리에 안 나옵니다. VoiceOver에서 어떻게 읽히는지는 확인하지 못했습니다.
- 경고(`warning`)만 남는 실제 캡처: 없음: 이 Mac에서 경고만 나오는 프로젝트를 만들지 못했습니다. 단위 테스트(`up success with caution`)로만 확인했습니다.
- Android·Flutter 실패 캡처: 없음: 이번에는 iOS 사본만 만들어 확인했습니다.
- 키보드 포커스 순서: 없음: 직접 눌러 보지 않았습니다.
