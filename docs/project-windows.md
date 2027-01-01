# 프로젝트 창과 독립 개발 연결

관련: #217, #199 AC07·AC09. 기준 main: `b2e18620490fdf3aac9ca36e66d5138214d0f5a6`.

> [ADR-0050](./adr/0050-one-click-run-with-one-approval-scope.md)이 프로젝트별 창, 기기 고르기, 포트 충돌, 승인 막대, 저장소 스크립트 허용의 규칙을 바꿨다. 지금까지 구현한 것은 결정 1의 승인 범위(아래 「한 번의 승인으로 이어 가기」), 결정 2의 폴더별 허용(아래 「폴더의 코드 실행 허용」), 결정 6의 플랫폼(아래 「실행할 플랫폼」), 결정 7과 8의 기기와 포트(아래 「기기와 포트」), 결정 5와 9의 이어 실행하기와 Simulator 창(아래 「승인에서 앱까지」)이다. 설치할 것이 있는 폴더에서 허용과 승인을 한 번에 받는 일은 아직이다. 나머지는 구현 전까지 이 문서가 지금 앱의 동작이다.

## 사용하는 계약

GUI는 기존 `AppDelegate.windows[FolderIdentity]`를 사용한다.
폴더 이름이나 Git 공통 저장소 경로로 창을 합치지 않는다.
선택·진행 task·event·결과는 창별 `InspectionView` state다.
작업은 공통 `WorkflowExecution`을 사용한다. CLI와 GUI가 같은 lease와 상태를 읽는다.
workspace의 변경 lease는 workspace 폴더에 걸린다. 서로 다른 worktree는 별도 폴더다.

React Native GUI의 `Metro port`와 CLI build/up의 `--port`는 같은 `WorkflowInput.port`다.
기본값은 8081이다. 두 독립 작업에는 서로 다른 포트와 기기를 선택한다.
`--port 8081`도 명시적 입력이다. 기존 Gradle `reactNativeDevServerPort=8097`이나
iOS 앱의 `RCT_jsLocation` 값이 있어도 8081을 start·build·launch에 전달한다.
port를 생략한 경우만 기존 native 인자를 유지한다. 명시적 8081에도 전달 지원 검사를 적용한다.
명시한 포트가 이미 사용 중이면 소유 작업과 이유를 표시하고 멈춘다. CLI는 기본 포트도 같다. 창에서 포트를 비워 두었을 때만 빈 포트를 고른다(「기기와 포트」). 다른 작업의 서버는 종료하지 않는다.
native iOS·native Android는 이 개발 서버 입력을 소비하지 않는다. 명시하면 중단한다.
Flutter iOS·Android up도 같은 `WorkflowInput.port`를 소비한다. Flutter의 VM service와
RN의 Metro는 다른 개발 연결이다. Flutter는 생략 시 사용 가능한 포트를 선택한다.
Flutter build/down은 명시적 port를 거부한다. GUI Flutter build/down은 port를 전달하지 않는다.
두 port 필드나 별도 parser를 만들지 않는다.

통합 검토 기준은 #207 `47509165a12bd1ea0dafad495e01ba1ee1f4df3a`와
#208 `7d3c02723d725f26b17e24403730d49cef8e4121`이다.
#207과 현재 변경 파일의 교집합은 없다. #208과의 교집합은 아래와 같다.

| 기존 파일 | 통합할 hunk |
| --- | --- |
| `Core/Up/Stage.swift` | RN `MetroProcess.port`와 Flutter `UpContext` 확장을 함께 유지 |
| `Core/Up/WorkflowOperation.swift` | `port`는 한 필드만 유지. Flutter entrypoint·service URI 추가 유지 |
| `EnvironmentKit/WorkflowExecution.swift` | `WorkflowInput.port`는 한 입력만 유지. RN/Flutter의 provider별 validation·port lease·factory 연결을 모두 유지 |
| `RunstirGUI/RunstirApp.swift` | 하나의 `port @State`와 parser 사용. RN Metro/Flutter VM service 표시와 entrypoint·scheme·device 흐름 유지 |
| `SimulatorKit/BuildStage.swift` | RN `RCT_METRO_PORT`와 Flutter build environment를 framework별로 적용 |
| `SimulatorKit/IOSUpStages.swift` | RN `metroPort`와 Flutter `flutterPort`를 같은 factory에 각각 전달 |
| `SimulatorKit/LaunchStage.swift` | RN launch argument·readiness port와 Flutter launch·service 관측·취소 동작을 함께 유지 |
| `mobile/WorkflowOptions.swift` | `--port`를 하나만 등록. Flutter entrypoint와 provider별 help·입력 전달 유지 |

RN custom port는 `react-native start` script와 설치된 native port 입력을 확인한다.
지원 근거가 없는 wrapper/custom 경로는 변경 전에 설명하고 중단한다.
프로젝트·lockfile·전역 설정·지속 앱 preference를 자동으로 바꾸지 않는다.
선택 포트의 build·launch·reverse·probe·cleanup 연결은 ADR-0042를 따른다.
선택 포트 기록은 iOS·Android별로 분리한다. 한 폴더의 다른 플랫폼 실행이
기존 플랫폼의 down 입력을 바꾸지 않는다. 기록 오류는 해당 플랫폼을 차단한다.

## 프로젝트 창 화면

창은 위에서 아래로 네 부분이다. 키보드 이동도 이 순서다.

1. 머리: 폴더 이름과 경로, 기기 목록, `다시 확인`·`종료`·`실행`. 도구 설치가 첫 승인을 기다리는 동안에는 `실행`을 보이지 않는다. 승인한 준비가 취소되거나 실패하면 다시 보인다. 기기 목록은 고른 이름에 맞춰 160~360pt이고, 잘린 이름은 도움말에 전부 나온다.
2. 실행까지의 단계: `환경 확인 → 도구 설치 → 직접 할 일 → 기기 선택 → 실행`. 전체 진행률은 보이지 않는다.
3. 본문: 제목 한 줄과 환경 확인이 남긴 항목, 실행·준비 결과, 변경 계획, 실행 설정, 접어 둔 상세.
4. 아래 막대: 진행 중인 작업과 `작업 취소`, 화면에 보이는 계획을 승인하면 바꾸는 것, plan-id와 `승인하고 실행`(직접 할 일이나 prebuild가 남으면 `승인하고 준비`). 둘 다 없으면 막대도 없다.

변경 계획은 설치나 직접 할 일이 있을 때 펼쳐서 보인다. 설치할 도구마다 버전, 내려받는 최대 크기, 설치 위치, 설치 안내를 접지 않고 보이고, 그 아래에 크기의 합을 쓴다. 크기는 올림하고, 모르면 `크기 확인 불가`라고 쓴다. 의존성 정렬만 남아 바로 실행할 수 있으면 접어 두고, 펼쳤을 때만 승인 버튼이 나온다. 환경 확인에 주의가 있으면 정렬 계획을 펼쳐서 보인다. 이때 제목은 `의존성 정렬 권장`, 지금 단계는 `도구 설치`, 채운 버튼은 승인이고 `실행`도 할 수 있다. 정렬을 승인해 마쳤거나 앱을 실행했으면 다시 접는다. 그 뒤에 의존성 선언이나 잠금 파일이 바뀌면 다시 펼친다(`DependencyInput`). 여러 도구의 안내가 같으면 묶음 아래에 한 번만 쓴다. 아는 안내는 한국어로, 모르는 안내는 원문으로 보인다(`GUIText.projectText`).

### 폴더의 코드 실행 허용

환경 준비, 빌드, 실행은 폴더에 있는 스크립트와 빌드 설정을 이 Mac에서 실행한다. 허용하지 않은 폴더를 열면 제목은 `이 폴더의 코드 실행 허용 필요`이고, 그 아래에 이유와 폴더 경로, `허용하고 실행` 버튼을 접지 않고 보인다. 이때 채운 버튼은 이것 하나다.

- 허용하기 전에는 변경 계획을 만들지 않는다. 준비, prebuild, 빌드, 실행도 시작하지 않는다. `실행` 버튼은 없고 `빌드만 하기`는 쓸 수 없다. `종료`는 쓸 수 있다. 전에 실행한 앱과 기기, 이 프로젝트의 Metro 서버만 멈춘다. Android는 프로젝트가 정한 SDK의 `adb`로 멈춘다.
- 허용하기 전의 환경 확인은 폴더의 코드를 실행할 수 없는 명령만 시작한다(`RepositoryCodeGate`). 남는 것은 macOS가 가진 `xcodebuild`·`xcrun`·`xcode-select`·`which`·`curl`로 Xcode와 Simulator, 공식 배포 정보를 읽는 명령뿐이다. 목록에 없는 명령, 같은 이름의 다른 실행 파일, PATH나 환경값이 폴더 안이나 상대 경로를 가리키는 명령은 시작하지 않는다. Git(저장소 설정의 명령을 실행할 수 있다), `mise`(`mise exec`는 설정을 스스로 신뢰한다), 버전 관리 도구의 shim일 수 있는 `node`·`ruby`·`java`, 패키지 관리자, Bundler, CocoaPods, Dart, Gradle, 프로젝트를 여는 `xcodebuild`가 여기에 든다. 그 검사는 실패가 아니라 `확인 불가`다.
- 허용은 한 번 받아 기억한다(`RepositoryPermissionStore`, `~/Library/Application Support/dev.runstir/repository-permissions.json`). 경로가 아니라 볼륨 UUID, 파일 번호, 만든 때로 폴더를 구분한다. 폴더 이름을 바꿔도 유지하고, 같은 경로에 새로 만든 폴더나 다른 worktree에는 적용하지 않는다. 기록을 읽지 못하면 다시 묻고 기록을 덮어쓰지 않는다.
- 확인을 마친 초점은 승인할 계획이 있을 때처럼 `다시 확인`에 있다. 경고를 지나야 허용 버튼에 닿는다.
- 명령을 시작하기 직전에 기록을 다시 읽는다. `세부 선택`의 `이 폴더 허용 취소`로 되돌린다.
- `허용하고 실행`은 허용을 기록하고, 계획까지 확인한 뒤 채운 버튼이 `실행`이면 앱을 실행한다. 이때 `실행`과 같이 이 폴더의 의존성을 잠금 파일에 맞춰 설치할 수 있다. 승인할 계획이나 직접 할 일이 있으면 보이고 멈춘다. 그 계획은 `승인하고 실행`으로 따로 승인받는다. 허용하기 전에는 무엇을 설치할지 확인할 수 없기 때문이다. 실행하지 않고 허용만 하는 버튼은 `세부 선택`에 있다.
- 승인과는 다른 결정이다. 허용만으로는 아무것도 설치하지 않고, 준비 실행부는 둘을 따로 받는다. `mise trust` 같은 도구 설정의 신뢰는 사용자가 직접 한다.
- CLI는 이 기록을 읽거나 쓰지 않는다. `mobile doctor`의 검사와 `--trust-repository`는 그대로다.

### 실행할 플랫폼

창은 실행할 플랫폼 하나만 확인하고 준비한다. 앱에 `ios`와 `android`가 다 있으면 `실행 설정` 맨 위에 플랫폼 칸이 있고 언제든 바꿀 수 있다. 사용자가 고르지 않으면 창이 아래 순서로 고르고, 칸에 `자동 선택: iOS`처럼 이름과 까닭을 보인다(`PlatformSelection`).

1. 한쪽만 준비됐으면 그쪽이다. 설치할 것과 직접 할 일이 없으면 준비된 것이다. 주의와 의존성 정렬은 세지 않는다.
2. 둘 다 아니면 승인 한 번으로 받을 크기가 작은 쪽이다. 직접 할 일이 있거나 크기를 모르는 쪽은 비교하지 않는다. 남은 한쪽만 승인으로 준비할 수 있으면 그쪽이다. 도구를 설치한 뒤에야 드러나는 크기는 아직 세지 않는다.
3. 그래도 못 정하면 이 앱을 창에서 마지막에 실행한 쪽이다(`LastRunStore`, `~/Library/Application Support/dev.runstir/last-runs.json`).
4. 기록이 없으면 켜진 가상 기기가 한쪽에만 있을 때 그쪽이다.
5. 모두 아니면 `플랫폼 선택 필요`로 사용자에게 묻는다. 고르기 전에는 계획을 만들지 않는다.

- 고르려면 플랫폼마다 읽기만 하는 계획이 필요하다. 그래서 두 플랫폼이 있고 고르지 않은 앱은 폴더를 열 때도 계획을 만들고, 고른 플랫폼의 계획을 그대로 보인다. 허용하지 않은 폴더에서는 고르지 않는다.
- `다시 확인`을 누르면 다시 고른다. 다른 플랫폼으로 바뀌면 Scheme, 모듈, 기기처럼 이전 플랫폼에서 고른 것은 지운다. 자동 선택일 때 `종료`는 마지막에 실행한 플랫폼을 멈춘다. 승인한 준비가 끝난 뒤의 자동 확인은 플랫폼을 바꾸지 않는다.
- 다른 플랫폼은 제목 아래에 `확인하지 않았습니다`라고 쓴다. 준비됐다고 쓰지 않는다.
- 한 플랫폼의 승인은 그 플랫폼만 든 계획에만 쓴다(`ApprovalScope`). iOS만 준비할 때는 Android 도구를, Android만 준비할 때는 Ruby·CocoaPods를 계획에 넣지 않는다.
- `mobile setup`은 그대로 두 플랫폼을 준비한다.

### 기기와 포트

창은 환경 확인이 끝나면 기기를 골라 두고, 기기 칸과 `실행 설정`에 이름과 까닭을 보인다(`DeviceSelection`). 순서는 이 앱이 그 플랫폼에서 마지막에 실행한 기기, 프로젝트가 정한 기기, 앱을 실행할 수 있는 기기다. 마지막 묶음에서는 iPad보다 iPhone, 다른 도구가 만든 기기보다 Runstir가 만든 기기, 낮은 OS보다 높은 OS가 먼저다.

- 다른 프로젝트가 쓰거나 쓰는지 확인할 수 없는 기기는 건너뛴다. 공유 lease와 앱 사용 기록으로 판단한다. 마지막 기기나 정한 기기를 건너뛰었으면 그 기기 이름과 쓰는 프로젝트를 보인다. 쓰는 기기를 끄지 않는다.
- 사용자가 직접 고른 기기는 바꾸지 않는다. 그 기기가 목록에서 사라지면 다시 고르라고 한다. 실행을 시작한 뒤에도 바꾸지 않는다. 그 사이 다른 작업이 잡았으면 실행이 이유를 보이고 멈춘다.
- 실기기는 고르지 않는다.

React Native에서 `Metro 포트`를 비워 두고 `실행`을 누르면 기본 포트 8081을 먼저 쓴다. 다른 작업이 8081을 쓰고 있으면 8082~8181에서 빈 포트를 고른다(`PortSelection`). 이 프로젝트의 서버가 전에 쓴 포트에서 아직 실행 중이면, 다른 플랫폼을 실행할 때 띄운 서버라도 그 포트를 다시 쓴다. 전에 쓴 포트가 비었거나 다른 프로젝트의 Metro가 쓰고 있으면 새로 고른 포트로 기록을 바꾼다. 누가 쓰는지 확인할 수 없거나 Android 실행 기록이 남았으면 ADR-0042대로 먼저 종료하라고 한다. CLI는 이전 포트가 비어야만 포트를 바꾼다. 고른 포트는 직접 쓴 포트와 같은 길로 빌드와 앱까지 전달하고, 결과에 `Metro 포트`로 보인다. 앱에 포트를 전달할 수 없는 프로젝트면 이유를 보이고 멈춘다. 직접 쓴 포트는 바꾸지 않는다.

### 한 번의 승인으로 이어 가기

설치가 끝나야 정확한 내용을 알 수 있는 변경은 계획의 `이어서 할 일`에 미리 보인다. 승인하면 이것까지 다시 묻지 않고 이어 간다. 판단은 `ApprovalScope`, 실행은 `PreparationExecution.runApproved`가 한다.

| 계획이 설치하는 것 | 이어서 할 일 | 같은지 확인하는 것 |
| --- | --- | --- |
| iOS 런타임 | iPhone 시뮬레이터 한 대 만들기 | 런타임 버전·build·아키텍처, Xcode, 기기 저장 위치, iPhone 종류 |
| Android 시스템 이미지 | Pixel 7 AVD 한 대 만들기 | 이미지 이름·리비전, SDK 위치, 기기 프로필, AVD 이름과 폴더 |
| 프로젝트 도구(Node·Ruby·JDK) | 잠금 파일대로 맞추는 `dependencies.*` 명령 | 명령, 설치 폴더, 환경값. Bundler의 설치 폴더는 도구가 생긴 뒤에야 알 수 있어서, 화면에 보인 앱 폴더·작업공간 폴더·선언한 Ruby 폴더 가운데 한 곳의 안인지 본다 |
| Flutter SDK | `dart pub get --enforce-lockfile` | SDK 경로, pub cache, 이 폴더의 `pubspec.lock` |

- 단계마다 새 계획을 만들고 그 plan-id로 실행한다. 조건 재확인과 lease도 매번 한다.
- 새 계획의 변경이 하나라도 범위를 벗어나거나 확인할 수 없으면 아무것도 더 바꾸지 않고 멈춘다. 새 계획을 보이고 다시 승인받는다. 끝난 단계는 그대로 둔다. 프로젝트의 선언이나 잠금 파일, 폴더, 앱이 달라져도 같다.
- 의존성 명령은 저장소의 코드를 실행하므로, 비교하는 것은 명령과 설치 폴더이지 그 코드가 쓰는 모든 파일이 아니다. 이번 승인에서 이미 끝낸 의존성 명령은 내용이 같고 결과가 남아 있으면 되풀이하지 않는다.
- 승인은 그 준비와 이어지는 실행 한 번에만 쓴다. 실패하거나 취소하면 다시 승인받는다.
- 도구를 설치한 뒤 다시 확인하는 일은 승인이 하므로 `직접 할 일`에 쓰지 않는다. 범위를 벗어나 멈추면 끝난 단계를 새 계획 위에 `완료`로 보인다.
- 이어 간 plan-id는 `진행 기록`에 모두 보인다.
- CLI의 `mobile setup`은 그대로 계획 하나만 승인받는다.

아직 이어 가지 않는 것은 새 계획으로 다시 승인받는다. 이때 새 계획의 의존성 명령도 함께 기다린다.

- 도구를 설치한 뒤에야 드러나는 iOS 런타임, Android SDK 패키지, 새 기기
- 시스템 이미지가 이미 있고 Emulator나 명령줄 도구만 설치한 뒤에 만드는 AVD
- `mobile.yml`이 이름을 정한 AVD

### 승인에서 앱까지

`승인하고 실행`은 준비, 다시 확인, 기기 켜기, 빌드, 설치, 앱 실행을 잇는다(`RunContinuation`). 준비가 끝난 뒤 다시 확인한 결과에서 채운 버튼이 `실행`일 때만 이어서 실행한다. 새 승인, 직접 할 일, 기기 선택, 확인 오류가 남으면 실행하지 않고 그 상태를 보인다.

- 승인할 때 화면에 있던 기기는 바꾸지 않는다. 그 기기가 사라졌으면 다른 기기로 실행하지 않고 고르라고 한다. 아래 막대에 `실행할 기기`로 그 이름을 쓴다. 승인할 때 고를 기기가 없었거나 `허용하고 실행`으로 시작했으면 준비한 뒤 고른 기기로 실행한다.
- Scheme이나 기기처럼 고를 것이 남았으면 버튼은 `승인하고 준비`이고 이어 실행하지 않는다.
- 준비가 `일부 완료`로 끝나도 오류가 없으면 다시 확인한다. 도구가 생긴 뒤 주의만 남았으면 이어서 실행한다.
- `작업 취소`를 누르거나 창을 닫으면 이어지는 실행도 하지 않는다.
- 준비만 하거나 빌드만 하는 버튼은 `세부 선택`에 있다. `준비만 하기`도 화면에 보이는 계획을 승인하는 버튼이다.
- 환경 확인에서 오류를 찾으면 `다시 확인`을 누르지 않아도 변경 계획까지 만든다. 그래서 준비가 필요한 폴더를 열면 바로 승인할 수 있다.
- iOS 실행이 성공하면 같은 Xcode의 Simulator를 열어 앞으로 가져온다(`SimulatorWindow`). Simulator가 스스로 다른 기기를 켜지 않도록 기기가 켜진 뒤에 연다. 열지 못해도 실행은 성공이고, 결과에 그 사실을 쓴다. CLI는 열지 않는다.

환경 확인, 준비, 실행, 종료의 원인과 다음 단계도 같은 표로 옮긴다. 확인 항목과 단계는 이름만 쓰고(`GUIText.projectItem`) 원래 ID는 도움말이나 변경 계획의 `기술 정보`에 보인다. 이름을 모르는 단계는 ID를 그대로 쓴다. Core가 `mobile up`·`mobile down`을 권하면 창은 `실행`·`종료` 버튼을 말한다. 컴파일러와 도구의 출력, 기술 정보, CLI와 JSON은 원문 그대로다. Core 문장을 바꾸면 `scripts/source-only/test_project_text.py`가 실패하므로 표도 함께 고친다.
`다시 확인` 버튼은 언제나 보이는 머리에 하나만 둔다. prebuild의 `prebuild 계획 확인`은 prebuild 계획을 만드는 다른 명령이고, prebuild가 끝나면 사라진다.
직접 할 일의 `대상`은 손댈 위치일 때만 쓴다. 검사가 읽은 근거(`host`, 빌드 파일)는 `기술 정보`에 있다.
승인하면 모두 설치되는 SDK 패키지는 직접 할 일에 다시 쓰지 않는다. 라이선스처럼 직접 할 것이 남은 패키지만 자기 항목으로 보인다. 다른 확인을 기다리는 항목은 `… 뒤에 확인: …` 한 줄로 묶고 수에 넣지 않는다. 결과 칸의 `남음`은 직접 할 일에 있는 항목을 다시 쓰지 않는다.
실행 결과의 Scheme·빌드 구성·모듈·빌드 변형 선택지는 `실행 설정`에서 고를 수 없을 때만 보인다.
확인·준비·빌드·실행·종료가 끝나면 본문을 제목까지 올린다. 올리는 것 자체는 초점을 옮기지 않는다. 초점은 작업이 끝난 뒤 다음에 쓸 컨트롤로, VoiceOver 초점은 결과로 간다. 포트를 잘못 쓰면 `세부 선택`을 열어 포트 칸으로 초점을 옮기고 그 아래에 이유를 보인다. 포트를 고치거나 다시 확인하거나 준비·빌드·실행·종료를 시작할 때까지 제목은 `포트를 다시 입력하세요`다.
확인을 마친 뒤 승인할 계획이 있어도 초점은 승인 버튼이 아니라 머리의 `다시 확인`으로 간다. 계획을 지나야 승인 버튼에 닿는다.

환경 확인의 주의·확인 불가·오류는 원인과 할 일까지 제목 바로 아래에 보인다. 화면에 있는 변경 계획이나 실행 결과가 이미 이름을 댄 항목은 다시 쓰지 않는다. 계획이 이름을 댄 오류와 확인 불가는 접어 둔 `환경 확인 상세`에 있고 그 제목에 수를 쓴다. 주의는 계획이 있어도 제목 아래에 남기고, 계획의 `직접 할 일`에는 다시 쓰지 않는다.

제목은 `ProjectHeadline`(EnvironmentKit)이 아래 순서로 고른다. 제목이 실행이나 준비, prebuild의 결과를 말하면 그 결과 칸은 제목을 다시 쓰지 않는다. 제목이 `선택 필요`로 말한 항목만 기다리는 실행도 결과 칸에 같은 말을 쓰지 않는다. 음성 알림은 실행이 멈춘 이유까지 읽는다.

1. 진행 중인 작업. 경고 표시와 진행률을 붙이지 않는다.
2. 잘못 쓴 포트. `포트를 다시 입력하세요`다. 이때 실행이나 준비 결과는 자기 칸의 제목으로 보인다.
3. 가장 최근 `up`의 결과나 실패한 `종료`. 그 뒤에 다시 확인하거나 준비를 시작하거나 prebuild가 끝나면 내려간다. 승인을 기다리는 prebuild 계획은 끝난 것이 아니다. 실행이 성공해도 환경 확인의 주의, 직접 할 일, 마치지 못한 준비가 남았거나 환경이나 변경 계획을 확인하지 않았으면 제목 아래에 쓴다.
4. 채운 버튼이 prebuild이면 `prebuild 승인 필요`나 `prebuild 필요`다. prebuild의 계획이나 실행이 끝까지 가지 못했으면 `prebuild: 실패`나 `prebuild: 일부 완료`이고, 취소했거나 계획 없이 직접 할 일이 남았으면 `prebuild 필요`다. 자동으로 이어지는 확인과 플랫폼·Scheme 같은 선택은 이 결과를 지우지 않는다. `다시 확인`을 누르거나 준비·빌드·실행·종료를 시작하면 결과 칸도 함께 지우고 `prebuild 필요`로 돌아간다. 승인을 기다리는 계획, 완료한 결과, 계획 밖 변경이 있는 결과는 남긴다. 3번 제목일 때는 이 말을 제목 아래에 쓴다. prebuild가 만들 `ios`·`android` 폴더는 직접 할 일에 쓰지 않고, 아직 없는 플랫폼을 고르라고 하지 않는다.
5. 취소됐거나 일부만 끝났거나 실패한 준비. 취소와 일부 완료는 실패로 쓰지 않는다. 원인은 결과 칸에만 쓴다.
6. 실행을 채울 차례인데 기기를 고르지 않았으면 `실행할 기기를 선택하세요`다. 목록이 비었으면 `실행할 기기 없음`, 읽지 못했으면 `실행할 기기를 읽지 못함`이다. 환경 상태는 제목 아래에 쓴다. 3번 제목일 때는 이 말을 제목 아래에 쓴다.
7. 환경 상태. 변경 계획 없이 확인만 했으면 검사가 찾은 결과대로 표시를 붙인다. 변경 계획이 남은 일을 말하는 동안에도 환경 확인의 주의 수를 제목 아래에 쓴다.

채운 버튼은 한 화면에 많아야 하나다. 제목이 `포트를 다시 입력하세요`면 채운 버튼이 없다. 허용하지 않은 폴더면 `허용하고 실행`이다. prebuild 계획이 승인을 기다리면 prebuild 승인이다. `ios`·`android` 폴더가 없는 Expo 앱에서 `실행`을 채울 차례거나 직접 할 일이나 환경 확인의 오류가 남았으면 `prebuild 계획 확인`이다.
다음이면 `다시 확인`이다: 가장 최근 `종료`가 실패했다. 직접 할 일만 남았다(의존성 정렬이 함께 있어도). 주의는 직접 할 일로 세지 않는다. 준비가 실패·취소·일부 완료로 끝났다. 환경 확인에 오류가 있다. 환경 확인이 실패했거나 취소됐다(이전 계획과 승인 버튼도 보이지 않는다). 실행할 앱을 찾지 못했다. 실행할 차례지만 환경 확인의 검사를 실행하지 못했다. 설치가 남았으면 승인할 계획이 화면에 있을 때 승인, 없을 때 `다시 확인`이다. 제목이 `선택 필요`면 채운 버튼이 없다. 초점은 고를 칸으로 가고, 고르면 다시 확인한다. 그 밖에는 실행할 차례다(`ProjectMainAction`). 기기를 골랐으면 `실행`이다. 고를 기기가 있는데 고르지 않았으면 채운 버튼이 없고 초점은 기기 목록으로 간다. 목록이 비었거나 읽지 못했으면 `다시 확인`이다. 기기 없이 `실행`을 눌러도 초점은 같은 곳으로 간다.
준비가 무엇이라도 바꾸고 멈추면 그 전 계획은 plan-id가 맞지 않아 승인할 수 없다. 그래서 다시 확인할 때까지 계획과 승인 버튼을 보이지 않고, 남은 직접 할 일은 결과 칸에 보인다.
주의만 남기고 끝난 준비는 성공했을 때처럼 바로 다시 확인한다(`AppliedPreparation`). 결과 칸에는 `일부 완료`와 완료한 항목, 바뀐 파일, 로그 경로가 남는다. 다시 확인이 실패하거나 취소돼도 이전 계획과 승인 버튼은 나오지 않는다.
채운 버튼은 `실행`을 허용할지와 상관없다. 허용은 `ProjectReadiness.allowsRun`이 정한다.

단계 판정은 `ProjectProgress`(EnvironmentKit)가 `ProjectReadiness`와 준비·실행 결과를 읽어 낸다. 결과가 없는 단계는 끝나지 않은 단계다.
`종료`가 실패하거나 포트를 잘못 써도 단계는 그대로다. 그 일은 제목과 채운 버튼만 말한다.
앞 단계가 완료가 아니면 뒤 단계의 결과와 상관없이 그 단계가 지금 단계다.
예외는 셋이다. 실행할 차례면 주의·확인 불가가 있거나 계획을 확인하지 않았어도 지금 단계는 `실행`이고, 기기를 고르지 않았으면 `기기 선택`이다. 그래서 제목, 지금 단계, 채운 버튼이 같은 일을 말한다. 가장 최근 `up`이 실패했거나 주의·확인 불가를 남겼으면 언제나 실행 단계에 보인다. 가장 최근 `up`을 취소했으면 결과 표시 없이 실행 단계가 지금 단계다. 이렇게 멈춘 실행이 환경 검증을 마쳤고 검사가 모두 `pass`면 환경 확인은 완료다. 주의와 확인 불가는 실행을 막지 않으므로(ADR-0004) 실행이 성공해도 그 결과를 실행 단계에 보인다. 앞 단계는 자기 표시를 그대로 둔 `지나온 단계`가 되고, 그 사이에 근거가 없는 단계는 남은 단계로 둔다.

| 단계 | 완료 | 주의·확인 불가·실패 | 결과 없음 |
| --- | --- | --- | --- |
| 환경 확인 | 모든 검사가 `pass`이고 계획까지 확인했거나 실행할 차례이거나 앱이 문제없이 실행됐거나 멈춘 `up`이 환경 검증을 마쳤다. 또는 남은 일을 담은 변경 계획이 있다. 이때 검사에 주의·확인 불가·오류가 있으면 완료 표시 대신 그 표시를 둔 `지나온 단계`다 | 계획에 담기지 않은 검사 결과가 `warning`·`unknown`·`error`다. 확인이나 계획 만들기가 실패했다 | 확인 중, 취소, 선택 필요 |
| 도구 설치 | 계획에 설치 단계가 없거나 승인한 설치를 모두 마쳤다. 주의가 있을 때의 정렬 계획은 마칠 때까지 남은 일이다. 계획이 없으면 앱이 문제없이 실행됐다 | 승인한 준비가 실패했다 | 계획도 문제없는 실행도 없거나 설치가 남았다 |
| 직접 할 일 | 계획을 확인했고 직접 할 단계와 남은 설치가 없다. 계획이 없으면 앱이 문제없이 실행됐다 | 없음 | 계획도 문제없는 실행도 없거나, 직접 할 단계·설치가 남았다 |
| 기기 선택 | 기기를 골랐다. 또는 가장 최근 `up`의 결과가 있거나 취소했다 | 기기 목록이 비었거나 읽지 못했다 | 고르지 않음 |
| 실행 | `up`이 주의·확인 불가 없이 성공했다 | `up`이 실패했거나 주의·확인 불가를 남겼다 | 아직 실행하지 않음, 취소, 빌드나 종료만 함. 실패나 주의·확인 불가 뒤에 다시 확인하거나 준비를 시작하거나 prebuild가 끝났다 |

"문제없이 실행됐다"는 가장 최근 `up`이 주의·확인 불가 없이 성공했다는 뜻이다. 창에 남은 일을 적은 계획이 있거나 지금 환경 확인에 주의·확인 불가·오류가 있으면 그쪽이 먼저다.
폴더를 열 때는 계획을 만들지 않는다. 플랫폼을 골라야 하는 앱(「실행할 플랫폼」)과 환경 확인에 오류가 있는 폴더만 예외다. 계획이 없을 때 검사가 모두 `pass`이고 Scheme처럼 먼저 고를 것이 없으면 환경 확인은 완료, 지금 단계는 `기기 선택`이다. 먼저 고를 것이 있으면 환경 확인이 지금 단계다. 도구 설치와 직접 할 일은 남은 단계로 둔다.

## 자동 검증 범위

| 요구 | 자동 근거 | 실제 검증 잔여 |
| --- | --- | --- |
| 일반 폴더·symlink·worktree identity | 기존 FolderIdentity fixture와 같은 repo marker의 두 폴더 fixture | 일반 폴더·alias 재열기와 별도 GUI 창 관측 |
| 같은 폴더 직렬화·독립 작업 병렬 | 실제 async build gate 중 alias 충돌, 다른 폴더 완료, event operation id·로그 경로 분리 | 두 독립 repo와 같은 repo의 실제 두 worktree 실행 |
| 포트 전달 | iOS build setting·launch argument·JSON, Android Gradle native input·reverse·launch-ready, 선택 endpoint의 probe·down | 선택 포트·listener·앱 요청·첫 화면을 같은 실행에서 확인 |
| 충돌·부분 실패 | 공통 port lease, 기록 오류·symlink·write 실패·이전 port 변경 거부, Metro bind 실패 후 기록 보존 | 실제 CLI·GUI 교차 프로세스 충돌과 기존 자원 보존 |
| 산출물·로그·상태 | 기존 RunLogs 경로와 provider product, 독립 event/result 검사 | 실제 Xcode/Gradle 산출물·앱·로그의 독립 identity |

이 표는 #217 AC를 완료로 표시하지 않는다. 실제 GUI 창·동시 앱·첫 화면은 아직 미검증이다.
창 닫기·앱 종료 정책은 #218의 별도 범위다.

로컬 검사는 기존 `/usr/bin/swift`와 `/usr/bin/python3`를 사용했다.
private HOME·CFFIXED_USER_HOME·TMPDIR·SwiftPM cache/config/security 경로를 사용했다.
기존 checkout의 locked dependencies를 복사했다. 자동 도구 설치·keychain·netrc는 사용하지 않았다.
`RUNSTIR_SIMULATOR_SMOKE_APP`은 전달하지 않았다.
최종 전체 `swift test -Xswiftc -warnings-as-errors`는 794개를 통과했다.
SimulatorKit 123개·EnvironmentKit 209개·Core 381개·AndroidKit 81개다.
source-only 검사는 61개를 통과했다. CLI `up --help`는 port 옵션을 표시했다.
CLI의 숫자가 아닌 port 입력은 usage exit 64로 중단했다.
Android launch-ready의 8081 잔존 질의는 8097 fixture에서 실패한 뒤 수정했다.
컴파일·fixture 준비 오류와 모든 실패 로그는 최종 성공 로그와 별도로 보존했다.
Spec 리뷰의 명시적 8081 누락을 RED 회귀로 재현했다.
8081·8097의 start·native build·launch 전달과 nil 입력의 기존 인자 보존을 확인했다.
원래 프로젝트에 선언한 Android 포트 8097은 수정하지 않았다.
명시적 8081의 미지원 native 입력은 CLI JSON에서 변경 단계 없이 중단했다.
전체 검사 부하에서 독립 build fixture의 5초 gate가 만료한 로그도 보존했다.
gate 한도를 30초로 바꿨다. 독립 작업 선행 완료·원작업 성공·timeout 부재 검사는 유지했다.

## RN 입력 원문 확인

준비된 원본은 읽기만 수행했다. source·SDK·Pods를 실행하거나 수정하지 않았다.
이 경로는 지원 성공 표본이나 archive provenance 증거가 아니다.

| 입력 | source SHA | 관측 |
| --- | --- | --- |
| RN 최소 역할 생성 앱 | `b62e3a4d5e7cfc05d7d948a5a4e30f0cc6a82bb4` | RN 0.87.1, start=`react-native start`, 기존 untracked `ios/RunstirBaselineRN.xcworkspace/`, React-Core-prebuilt |
| BlueWallet | `69adb1555038c8b2385952edd0404d2e1ecd7ca7` | tracked clean, RN 0.85.3, start=`react-native start` |

| 파일 SHA-256 | RN 0.87.1 | RN 0.85.3 |
| --- | --- | --- |
| `React-Core.podspec` | `dac625d28190d986319bc1241f20698feddf1fe546c4cf63762aa2ce3d28c3bb` | `240b6b4df47e980d38c3ac4ca0f1fbcf56816866e3a06d4d5fdf9cd5544f75f5` |
| `AgpConfiguratorUtils.kt` | `a4bd2483f21b31ccf09db2a1a08896aafa1cc64ab1812c1aed244347f9aa1f83` | `3db99fbea567e6a582c8d88f64642e1a0be24a51b74f6acfece047ba72b9e23c` |

RN 0.87.1 `RCTBundleURLProvider.mm` SHA-256은
`fbe72a474fd22a9f558f80266630f3865be0f85a2395b7a085c282379c523703`다.
이 원문은 `RCT_jsLocation`의 `NSUserDefaults` 값과 host:port URL 소비를 보여 준다.
Apple의 argument domain 계약은 실행 인자가 저장된 preference보다 먼저 적용되고
실행 후 사라지는 경로를 제공한다. 실제 iOS 앱의 요청 포트 검증은 별도다.

## 실제 실행 준비

1. 원본을 보존하고 실행 전용 fresh clone 두 개를 만든다.
2. Runstir source·binary·SDK·앱 source·의존성·기기·포트·산출물 identity를 고정한다.
3. root의 자원 일정에 따라 두 작업에 서로 다른 기기와 포트를 예약한다.
4. CLI·GUI로 독립 repo와 같은 repo의 worktree 조합을 실행한다.
5. 포트와 앱 요청·첫 화면·로그·산출물·기존 자원 보존을 같은 시도에 기록한다.

실패·inconclusive·취소는 별도 시도로 보존한다. 원본 환경을 수정하거나 실패를 fixture 성공으로 대체하지 않는다.
기존 수용 기준은 유지한다. 배포 서명·공증·업로드·공개는 수행하지 않는다.


## 실제 폴더 identity와 기존 실행 호환 경계

새 log·install.json·Android active-run/lock·선택 port는 기존 RunLogs의
folder-<volume>-<file> child를 공유한다. volume·file은 FolderIdentity의 값이다.
실제 owned temp FNV collision 입력으로 로그·설치 기록·port·Android record/lock 분리를 검사한다.
CLI/GUI는 같은 WorkflowExecution과 lease를 유지한다. 검사는 실제 병렬 앱·첫 화면의 근거가 아니다.

base-MAIN의 검증된 legacy Android down은 원래 경로의 lock과 cleanup을 사용한다.
legacy iOS install은 같은 reservation book의 confirmed owner project·device·appID가 필요하다.
legacy port 파일은 base-MAIN에 없었다. 이전 미병합 개발 head의 FNV-only port 파일은
소유권 미확인으로 보존·차단한다. 자동 이관과 값 복제는 하지 않는다.

### main65의 #208 통합

통합한 main은 `65e14c4e32dda320f2fda7fb0c5156eee437139e`다.
main의 #208 산출물은 `aacd2482925ea51a29a26059fff1ff7c45ad8beb`과 같은 tree다.
RunLogs의 folder identity namespace를 유지한다. InstallRecord.read의 throws를 새 fixture에 전파한다.
FlutterIOSWorkflow.swift의 profile 생성은 기존 best-effort logs.write를 유지한다.
profile UUID·기존 sandbox와 보호 입력 검사·stage guard·concrete destination 계약을 보존한다.
공통 CLI/GUI down은 같은 lease book과 선택 app의 owner project를 AppTeardown에 전달한다.
Flutter의 native 입력과 RN의 selected port를 framework별로 유지한다.
위 자동 검증 수치와 9fcc의 실제 실행 기록은 통합 전 근거다.
통합 source의 host 검증은 별도 receipt로 기록한다. 통합 source의 실제 VM·기기·GUI 실행은 별도다.

기존 runtime02의 c008 DerivedData 모델과 query packet은 과거 probe 기록으로만 보존한다.
새 namespace의 getter 실측이나 실행 계획으로 재사용하지 않는다. 이 수정으로 candidate를
새로 복사하거나 실제 query·build·VM·기기·GUI 실행을 하지 않았다.
