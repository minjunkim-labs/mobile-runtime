# Runstir

Reproducible mobile development runtime. 프로젝트가 요구하는 환경을 추론·검증·기동한다 — North Star는 `git clone → mobile up`.

현재 `main`은 iOS React Native MVP와 Android Phase 4A CLI provider를 제공한다.
Private Phase 4A Android 내부 alpha는 SHA를 고정한 공개 OSS 실제 앱 표본 하나와
macOS 검증 조합 하나에서 통과했다(`docs/private-android-alpha-runbook.md` 6절). CLI가 현재 실행 표면이며 SwiftUI
macOS 앱은 EnvironmentKit의 공통 확인·빌드·실행·종료 진입을 사용한다.
native iOS는 선택한 Xcode 컨테이너와 공유 app scheme을 이 진입에 연결한다.
실제 Runstir 실행과 GUI 조작의 검증 범위는 각 티켓의 근거로 별도 기록한다.

## Language

**Runstir (런스터)**:
프로젝트의 모바일 개발 환경을 추론·검증·기동하는 제품의 이름이다. `run`과 `stir`를 결합한 조어다.
_Avoid_: mobile-runtime (제품명), mobile (working name)

### 프로젝트와 실행 환경

**프로젝트 작업 폴더 (Project working directory)**:
프로젝트를 열고 작업을 수행하는 실제 폴더다. 같은 Git 저장소의 서로 다른 워크트리도 각각 별도 작업 폴더다. 저장소를 공유하는 관계와 같은 작업 폴더를 다시 여는 일을 구분한다.

**프로젝트 종류 (Project kind)**:
앱의 도구와 실행 경로를 구분하는 네이티브·Flutter·React Native 분류다. iOS·Android 플랫폼과 별개의 구분이다.

`ProjectFramework`의 공통 값은 `react-native`, `flutter`, `native-ios`, `native-android`다.
`ProjectCandidate`와 `ProjectAnchor`는 같은 framework를 유지한다.
native iOS 후보는 앱 루트와 선택한 `.xcodeproj` 또는 `.xcworkspace`를 별도로 유지한다.
복수 컨테이너는 보고된 `--app` 후보 id로 선택한다.
RN 후보 id는 기존 값을 유지한다.

**Expo**는 별도 `ProjectFramework` 값이 아니다. `expo`를 `dependencies`에 선언한 React Native 앱이며 `framework`는 `react-native`로 남고 `ProjectAnchor.isExpo`·`ProjectCandidate.isExpo`가 구분한다. `ios/`·`android/`가 있으면 React Native와 같은 경로로 실행한다. 둘 다 없는 managed 앱(`isManagedExpo`)은 `project.detected`가 `unknown`이 아니라 prebuild 필요 경고를 내고, iOS `up`·`build`는 그 경고에서 멈춘다. Android 검사는 managed 앱에서만 같은 이유로 오류를 낸다(`ios/`가 있는 앱은 기존 React Native 문구). prebuild를 계획·승인·실행하는 일은 이 판정의 몫이 아니다. 표본은 [Expo 검증 표본](docs/expo-validation-samples.md)이다.
RN·Flutter의 `ios/`와 `android/`는 독립 네이티브 후보로 중복 등록하지 않는다.
Flutter 준비는 ADR-0040의 공통 승인 계획에 공식 정식 arm64 SDK·bundled Dart exact와 locked Dart 정렬을 연결한다.
기존 적합 SDK를 재사용한다. 새 SDK는 승인한 exact 버전·경로에 나란히 설치한다.
native 생성·migration은 수동 단계로 남긴다. 예외는 Expo managed 앱의 공식 `expo prebuild`뿐이며, 변경 계획의 diff를 승인한 뒤에만 실행한다(GUI 계약 §3). 앱 build/run은 별도로 검증한다.
native Android는 평가한 Gradle application module·runnable variant를 공통 Android doctor/build/up/down에 연결한다.
native Android의 공유 CLI·GUI 실행 경계는 ADR-0037을 따른다. 실제 실행 검증 범위는 #211의 근거에 기록한다.
native iOS의 공유 CLI·GUI 실행 경계는 ADR-0036과 `docs/native-ios.md`를 따른다.

**플랫폼 (Platform)**:
앱이 빌드되고 실행되는 iOS 또는 Android 환경이다. Runstir를 실행하는 호스트 macOS와 구분한다.

**실행 기기 (Execution device)**:
앱을 설치하고 실행할 Simulator·Emulator 또는 연결된 실기기다. 실행 기기는 특정 플랫폼에 속한다.

**프로젝트 목록 (Project list)**:
GUI 창의 첫 화면이다(GUI 계약 §1). 사용자가 더한 프로젝트 작업 폴더와 각각의 실행 상태를 보여 준다.
_Avoid_: 대시보드, 최근 항목

**기기 홈 (Device home)**:
창의 `기기` 메뉴에 있는 화면이다. 이 머신의 가상 실행 기기를 OS·모델·플랫폼·기기 출처·실행 여부·쓰는 프로젝트와 함께 보여 주고, 프로젝트를 열지 않고 기기를 실행·종료한다. 프로젝트 창과 구분한다. 기기 삭제·생성은 이 용어에 없다.
_Avoid_: 대시보드, 기기 관리자

**기기 출처 (Device origin)**:
가상 실행 기기를 누가 만들었는지에 대한 Runstir의 판단이다. **Runstir가 만듦**, **외부 기기**, **출처 불명** 중 하나다. 실기기에는 쓰지 않는다. 기기 선택과 `down`의 정리 동작을 바꾸지 않는다. 안 쓰는 항목 정리를 구현하면 지울 수 있는 기기를 가리는 근거로도 쓴다(ADR-0050).
_Avoid_: 소유 기기(활성 실행의 소유 자원과 섞인다), 확인 불가(Metro 판정 용어다)

**Runstir가 만듦 (Runstir-created)**:
승인된 환경 준비가 새로 만들었고, 지금 기기가 그때 만든 바로 그 기기임을 Runstir가 다시 확인할 수 있는 가상 기기다. Runstir가 설치한 runtime·system image 위에 다른 도구가 만든 기기는 포함하지 않는다.

**외부 기기 (External device)**:
Runstir가 만든 기록이 없는 가상 기기다. Xcode·Android Studio·직접 명령으로 만든 기기, 그리고 기기 출처를 기록하기 전에 만든 기기를 포함한다.

**출처 불명 (Origin unknown)**:
Runstir가 만든 기록은 있지만 지금 기기가 그 기기와 같은지 다시 확인할 수 없는 가상 기기다. 외부 기기로 단정하지 않는다.

**기기 목록 (Device list)**:
이 머신의 가상 기기를 OS 버전·모델·실행 여부·기기 출처·사용 중인 프로젝트와 함께 나열한 읽기 전용 판단이다. 플랫폼 도구가 지금 보고하는 기기만 싣는다. 없어진 기기는 기록이 남아 있어도 싣지 않는다. 기기가 없는 경우(`empty`)와 플랫폼을 읽지 못한 경우(`unavailable`)를 구분한다. 사용 중은 공유 임대(lease)·claim이 기록한 표시이며 종료·삭제 권한을 주지 않는다. CLI `mobile devices`와 GUI가 같은 Core 판단을 쓴다.

**환경 준비 (Environment preparation)**:
프로젝트가 요구하는 도구·프로젝트 의존성과 가상 기기·실기기의 실행 조건을 갖추는 일이다. 특정 실행 기기에 앱을 설치하고 실행하는 일과 구분한다.

**준비 완료 (Preparation complete)**:
준비 대상의 도구·프로젝트 의존성과 필요한 실행 조건을 갖춘 상태다. 실제 빌드나 앱 실행의 성공을 뜻하지 않는다.

**부분 완료 (Preparation partially complete)**:
일부 준비 대상만 준비 완료이며 다른 대상에는 남은 작업이나 수동 단계가 있는 상태다. 전체 준비 완료와 구분한다.

**변경 계획 (Change plan)**:
환경 준비에서 수행할 변경과 대상, 요구 근거, 기존 자원에 대한 영향을 나타내는 승인 대상이다.

**준비 승인 (Preparation approval)**:
사용자가 확인한 변경 계획의 범위 안에서 환경 준비를 수행하도록 허용하는 결정이다. 저장소 신뢰·라이선스 동의·관리자 권한 승인을 대신하지 않는다. GUI는 저장소 신뢰를 폴더마다 한 번 받는다. 미리 알 수 있는 설치가 있으면 `허용하고 실행`이 둘을 함께 받지만 두 결정은 따로 다룬다.

**승인 범위 (Approval scope)**:
GUI의 `실행`에서 사용자가 한 번 승인하는 변경의 한계다. 설치할 도구와 버전, 내려받는 주소와 설치 위치, 최대 크기, 새로 만들 기기, 실행할 작업 폴더와 그 폴더의 의존성 정렬을 담는다. 그 실행 동안 새로 나온 변경 계획도 이 범위 안이면 다시 승인받지 않는다. 변경 계획과 구분한다. 프로젝트 창의 `승인하고 실행`과 `승인하고 준비`에 적용한다(ADR-0050).
_Avoid_: 전체 허용, 자동 승인

**안 쓰는 항목 정리 (Unused item cleanup)**:
Runstir가 설치했거나 만든 도구와 가상 기기 중 쓰이지 않는 것을 사용자가 고르고 확인해 지우는 일이다. `down`과 실패 뒤 복구에서는 하지 않는다. 창의 `도구` 화면에서 한다(ADR-0050).
_Avoid_: 정리 대상(`down`의 용어다), 초기화

**준비 복구 (Preparation recovery)**:
중단이나 실패 뒤 실제 상태를 다시 확인하고 남은 환경 준비를 계획하는 일이다. 완료한 공유 설치를 일괄 삭제하는 일과 구분한다.

### 로컬 앱 파일

**로컬 앱 파일 (Local app file)**:
호스트에 있는 앱 설치 산출물이다. 프로젝트 소스와 구분한다. 같은 파일 확장자라도 플랫폼·실행 기기·서명 조건에 따라 설치 가능 여부가 다르다.

**직접 설치 (Direct installation)**:
로컬 앱 파일을 확인하고 선택한 실행 기기에 설치하는 일이다. 프로젝트 소스 빌드와 구분한다.

**앱 파일 작업 (App file task)**:
프로젝트 소스 없이 특정 로컬 앱 파일을 확인하고 실행 기기에 설치·실행하는 작업이다. 프로젝트 작업과 구분한다.

**앱 ID (App ID)**:
플랫폼 안에서 앱을 구분하는 iOS bundle ID 또는 Android package name이다. 앱 이름이나 표시 버전과 구분한다.

**로컬 앱 목록 (Local app catalog)**:
사용자가 등록한 로컬 앱 파일과 Runstir가 생성한 빌드 산출물을 참조하는 목록이다. 목록 기록과 원본 파일을 구분한다.

**앱 버전 선택 (App version selection)**:
로컬 앱 목록에서 보유 파일을 선택하여 다시 설치하는 일이다. 소스 checkout·재빌드 또는 이전 버전 설치 성공을 뜻하지 않는다.

**설치 이력 (Installation history)**:
특정 파일과 실행 기기에 수행한 설치·실행의 시각과 관측 결과를 기록한 이력이다. 실행 기기의 현재 설치 상태와 구분한다.

### 출시

**출시 후보 (Release candidate)**:
공동 출시 대상으로 묶은 Runstir 버전과 CLI·GUI 배포 파일이다. 검증 성공이나 출시 완료를 뜻하지 않는다.
공동 후보의 source SHA는 `git archive`의 입력 commit이다. 제작기는 disposable source의 공유 버전 상수를 제품 버전으로 고정한다. 한 빌드의 Core object digest를 CLI·GUI `BUILD.json`과 `CANDIDATE.json`에 연결한다. 원본 checkout은 수정하지 않는다. 서명·공증 결과와 실제 배포 실행 결과는 별도로 기록한다.

**출시 게이트 (Release gate)**:
출시 후보를 공개하기 전에 충족해야 하는 검증 증거와 배포 조건이다. 필수 조건의 실패·판정 불가·미검증은 출시를 막는다.

**서명 없는 베타 (Unsigned beta)**:
정식판 전에 CLI와 Mac 앱을 함께 공개하는 `-beta.N` pre-release다. Developer ID 서명과 공증이 없다. 출시 후보의 게이트 통과나 1.0.0의 검증을 뜻하지 않는다([ADR-0051](docs/adr/0051-unsigned-beta-before-signed-release.md)).

### 요구사항 계층

**Tier 1 (선언 파일)**:
앱 repo에 이미 존재하는 선언 파일(.nvmrc, package.json engines, Gemfile.lock, .xcode-version, Podfile의 deployment target, 락파일 등)에서 파싱한 요구사항.
_Avoid_: 설정 파일 추론

**Tier 2 (호환성 매트릭스)**:
어디에도 선언되지 않는 요구사항(Xcode, JDK 상한 등)을 프레임워크 버전에서 도출하는 실측 데이터.
_Avoid_: 하드코딩 버전 표

**Tier 3 (mobile.yml)**:
추론 불가능해서 사용자가 직접 선언하는 정보. 추론 가능한 것은 넣지 않는다.

**Override**:
Tier 2 추론과 mobile.yml이 충돌할 때 mobile.yml이 이기는 규칙. Tier 2 전용 — Tier 1은 정본 파일 수정이 올바른 경로라 override 대상이 아니다. 충돌 사실은 숨기지 않는다.

**Matrix (매트릭스)**:
Tier 2의 데이터 그 자체. 프레임워크 버전 → 요구 도구 버전 매핑.

### doctor

**Check (검사)**:
doctor가 실행하는 단위 검증. 안정적인 id가 계약이다.
_Avoid_: health check, validation item

**Status (상태)**:
Check의 결과. `pass` / `warning`(동작하지만 어긋남) / `error`(빌드·실행 실패 예상) / `unknown`(판단 불가) 4단계.

**unknown**:
"모른다"를 침묵 대신 명시하는 1급 상태. 판단 근거 소스가 없을 때 쓴다.
_Avoid_: skipped, N/A

**Remediation**:
warning/error에 반드시 붙는 복구 안내. 설명 + 복붙 가능한 명령(가능한 경우) + 문서 URL(선택).
_Avoid_: fix suggestion, hint

**근거 체인 (Evidence chain)**:
하나의 요구에 대해 같은 Tier 안에서 경합하는 근거들의 우선순위. 먼저 답하는 근거를 쓰되 어느 것이었는지 결과에 싣는다. Tier가 "요구가 어느 계층에서 오는가"라면 근거 체인은 "그 계층 안에서 무엇을 먼저 믿는가"다. ADR-0003 참조.
_Avoid_: fallback(조용히 내려앉는다는 뜻이 섞인다)

**Host check**:
프로젝트와 무관하게 머신 상태만 보는 Check (Xcode 설치, CoreSimulator 데몬 등).

`xcode.ready`는 선택한 Xcode의 초기 설정 상태를 읽는다. `host.workspace-access`는 알려진 작업·cache 경로의 접근을 파일 생성 없이 관측한다. `host.storage`는 여유 공간과 10 GiB 준비 권고를 보고한다. 실제 쓰기나 빌드 성공을 보증하지 않는다. Android SDK·선택 AVD 검사는 설치 package metadata와 정확히 일치하는 라이선스 승인 기록을 확인한다. 확인할 수 없는 기록은 unknown이다. 설치·라이선스 동의·권한 변경은 수행하지 않는다. 절차는 `docs/environment-setup.md`를 따른다.

**Project check**:
프로젝트 선언을 읽어야 성립하는 Check. 프로젝트 미탐지 시 실행되지 않는다.

### CLI

**Envelope**:
모든 `--json` 문서가 공유하는 공통 필드 집합(스키마 버전·도구 버전·명령·종합 상태). 명령별 본문은 envelope 위에 얹힌다.

**도메인 실패 / 도구 장애**:
exit code로 구분되는 실패 2종. 도메인 실패는 사용자 프로젝트·환경의 문제(remediation 동반), 도구 장애는 mobile 자체의 인프라 문제. 도메인 에러의 2층 구분(#9)과 같은 축.

**build**:
프로젝트 환경과 의존성을 검증하고 앱 산출물까지 만들되 설치·실행하지 않는 명령. `up`의 launch 계약과 앱 UI dogfooding 게이트를 약화시키지 않고, 앱 환경값 없이 가능한 검증을 분리한다.

### up

**Stage (단계)**:
up 파이프라인의 실행 단위. doctor의 Check처럼 안정적인 id가 계약이다. 직렬 실행, fail-fast.

**Stage status**:
Stage의 결과. `pass` / `skipped`(이미 되어 있어 할 일이 없었다) / `failed` 3단계. Check의 Status와 다른 어휘다 — Check는 머신에 대한 판정을 내리고 Stage는 자기가 무엇을 했는지 보고한다. 여기서의 `skipped`는 doctor가 금지한 그 `skipped`(판단 불가를 침묵으로 덮는 말)가 아니라 수행된 작업에 대한 사실이라 예외로 둔다.

**Stage 컨텍스트 (Stage context)**:
Stage가 다음 Stage에 넘기는 값의 명시적 타입. 앞 Stage가 실제로 넣은 것만 뒤가 읽는다 — 전역 가변 상태 없음.

**기기 선택 (Device selection)**:
어느 시뮬레이터를 쓸지 정하는 순서 — `mobile.yml`의 `ios.device` → 이미 booted된 기기 → 사용 가능한 최신 runtime의 최신 iPhone(세대가 높은 쪽, 같으면 이름이 가장 단순한 모델). doctor의 `config.values`와 up의 `device` Stage가 **같은 셀렉터**를 쓴다 — 판정과 실행이 갈리면 doctor가 쓸 수 있다고 한 기기를 up이 안 쓰는 일이 생긴다. 후보가 없으면 `simctl create` 명령을 주고 멈춘다. 기기 선택은 기기를 만들지 않는다. 기기 생성은 승인된 환경 준비에서만 한다. ADR-0050을 구현하면 GUI의 `실행`은 그 결정 7의 순서로 고른다. CLI의 순서는 그대로다.

**scheme 결정 (Scheme selection)**:
어느 scheme을 빌드할지 정하는 순서 — `mobile.yml`의 `ios.scheme` → 프로젝트에 하나뿐이면 그것. 여럿인데 선언이 없으면 고르지 않는다. GUI는 여럿이어도 마지막에 실행한 공유 scheme이나, 앱을 실행하는 하나뿐인 공유 scheme을 쓴다. doctor의 `config.values`와 up의 `build` Stage가 **같은 셀렉터**를 쓰고, 등급만 다르다 — doctor는 warning(아직 아무도 고르지 않았을 뿐 머신은 멀쩡하다, ADR-0004), up은 error(고르지 않으면 빌드할 수 없다). scheme 목록은 언제나 `.xcodeproj`에서 읽는다 — workspace를 읽으면 Pod scheme이 쏟아진다.

**빌드 대상 (Build target)**:
xcodebuild가 겨누는 것 — `ios/*.xcworkspace`가 정확히 하나면 그것, 하나도 없으면 `ios/*.xcodeproj`. CocoaPods는 workspace로만 링크되므로 이 순서가 뒤집히면 링크 실패로 끝난다. workspace가 여럿이면 "없음"이 아니라 모호함이라 project로 내려가지 않고 멈춘다. "scheme 목록을 어디서 읽는가"와는 다른 질문이다.

**빌드 산출물 (Built product)**:
build Stage가 확정해 install·launch에 넘기는 `.app` 경로와 bundle id. 빌드 로그 파싱이 아니라 `xcodebuild -showBuildSettings`가 근거다 — 로그 포맷은 Xcode 버전마다 움직인다.

iOS build와 관련 `-showBuildSettings`는 같은 실제 입력의 `FolderIdentity` volume·file로
`RunLogs/folder-<volume>-<file>/DerivedData`를 정하고 `-derivedDataPath`로 명시한다. 선택용 build settings 조회도 같은 경로를 쓴다.
독립 clone·worktree의 산출물을 분리한다. 같은 실제 폴더의 symlink는 같은 경로를 쓴다.
현재 입력 identity를 읽지 못하면 도구 실행 전에 중단한다.
기존 output 부모나 output 자체가 symlink·일반 파일이면 중단한다.
기존 32-bit digest의 `RunLogs.directory`는 legacy 읽기 경계로 유지한다.
새 로그·설치 기록·Android active-run과 lock·Metro 포트는 같은 volume·file child에 쓴다.
`RunLogs.url`은 현재 입력과 경로를 확인하지 못하면 throw한다.
legacy Android는 canonical project와 기존 PID·root 검사를 통과한 down만 원래 경로에서 정리한다.
legacy iOS install은 기존 reservation book의 owner project·device·appID 일치가 있어야 down에 사용한다.
소유권을 확인하지 못한 기록과 자원은 보존하고 차단한다. 자동 이관은 하지 않는다.
이 경로 검사는 외부 도구 실행 중 경로 교체를 원자적으로 막지 않는다.
scheme의 `-list` 조회에는 검증하지 않은 flag를 추가하지 않는다.
Xcode의 전체 cache·HOME·임시 경로 격리를 보장하는 계약은 아니다.

**실행 로그 (Run log)**:
Stage의 전체 출력을 담는 파일. 앱 repo가 아니라 시스템 임시 디렉터리 아래 프로젝트별 경로에 쓴다(앱 repo에 `.gitignore` 항목을 요구하지 않기 위해). 경로는 언제나 실패와 함께 출력된다 — 사람이 찾을 수 없는 로그는 없는 로그다.

**UpReport / 파이프라인 status**:
up의 종합 결과. envelope의 `status`는 doctor와 같은 어휘를 쓴다 — 실패는 `error`, 그 외에는 Stage들이 관측한 것(validate의 warning은 up에서도 warning)이다. 실행의 성패는 `status`가 아니라 exit code로 판단한다. exit `0`이면 `status: warning`이어도 성공이다. JSON 문서만 보존한 소비자는 최상위 `error` 키의 부재로 성공을 판정한다 — 성공 문서에는 `error: null`이 아니라 키 자체가 없다. 실패 문서에도 실패 전까지 확보한 기기·Metro 같은 부분 `result`가 있을 수 있다. exit code 규칙(0/1/2)은 `DoctorReport`와 같다.

**프로젝트 의존성 (Project dependencies)**:
앱 repo 자신의 의존성(node_modules, Pods). up이 설치하는 정상 단계 — "자동 설치 금지" 원칙의 대상이 아니다.

**프로젝트 의존성 정렬 (Project dependency alignment)**:
lockfile을 읽기 전용 정본으로 두고 node_modules·Bundle gems·Pods 같은 설치 산출물을 그 상태에 맞추는 일. 소스 선언이나 lockfile을 바꾸는 마이그레이션과 다르다.

**직접 준비한 의존성 (Manually prepared dependencies)**:
사용자가 의존성 정합성을 확인하고 RN·Flutter build/up에서 명시적으로 재사용하도록 선택한 설치 산출물이다.
ADR-0047과 ADR-0048의 `--prepared-dependencies`와 GUI 선택은 재설치·lock 정렬 재검증을 생략하며 기본값은 꺼짐이다.
Flutter에서는 GUI 환경 확인도 같은 선택으로 판정한다. CLI doctor·setup의 판정은 바꾸지 않는다.
Flutter는 plugin resolver 정합성 판정도 생략한다. 필수 산출물·경로·SDK·미완료 표식·Pods lock 일치 검사는 유지한다.
이 명시적 Flutter 모드에서는 추적된 내부 source 파일 링크만 양쪽 bytes·identity와 부모를 고정해 허용한다.
기본 source alias 거부 및 lock·metadata·entrypoint·SDK·tool 경계는 유지한다(ADR-0048).
정렬 검증 PASS나 준비 완료의 증거로 취급하지 않는다.
_Avoid_: 정렬 검증된 의존성, 설치 성공 기록

**도구체인 활성화 (Toolchain activation)**:
프로젝트가 선언한 이미 설치된 Node·Ruby·JDK 등을 이번 실행이 사용하도록 고르는 비파괴적 Resolve 단계. 커밋된 도구 관리자 설정이 있으면 그것이 정본이며, 없을 때만 현재 셸의 도구를 쓴다.

**프로젝트 실행 환경 (Project execution environment)**:
도구체인 활성화 결과를 project check·의존성 정렬·Metro·build가 함께 쓰는 명령 환경. 호스트 capability를 다루는 명령 환경과 구분한다. `packageManager`가 Yarn/pnpm을 선언하면 세 package-manager 경로는 모두 Corepack을 오프라인으로 사용하며, cache에 없는 manager는 자동 다운로드하지 않고 validation에서 멈춘다. 선언과 lockfile이 서로 다른 manager를 고르면 어느 쪽도 임의로 우선하지 않고 validation error로 멈춘다. 복구 명령도 같은 프로젝트 실행 환경을 보존하지만 사람이 명시적으로 실행하기 전에는 설치하지 않는다. 복구 명령 표현은 프로젝트 실행 환경이 제공하며, Check는 runner의 구체 타입을 추론하지 않는다(#266 선택지 B).

**선언된 pod 설치 (Declared pod install)**:
Pods를 어떻게 설치하는가에 대한 근거 체인 — 앵커 `package.json`의 관행 이름 스크립트(`pod-install`, `install-pods` 등) → 맨 `pod install`. 스크립트로 인정하려면 **이름이 관행 목록에 있고 본문이 실제로 pod 설치를 돈다**는 두 조건이 함께 성립해야 한다. 한쪽만 보면 `pods`라는 이름의 청소 스크립트를 설치로 돌리거나(이름만), 루트 `postinstall` 전체를 pod 설치로 착각한다(본문만). repo가 설치 방법을 적어두는 것은 맨 `pod install`이 거기서 통하지 않기 때문이다 — mattermost-mobile의 `RCT_NEW_ARCH_ENABLED=1`이 없으면 `Podfile` 평가 자체가 거부된다. up이 돌리는 명령과 실패 remediation이 주는 복붙 명령은 언제나 같은 답에서 나오고, 그 명령을 무엇이 골랐는지도 함께 나간다. ADR-0006 참조.

**Metro 판정 (Metro verdict)**:
선택한 개발 서버 포트의 질의(`/status`)가 내는 여섯 갈래. **내 것** = 응답 바디가 Metro이고 `X-React-Native-Project-Root` 헤더가 앵커와 같다(URL 인코딩된 값도 읽는다), **남의 것** = Metro이지만 헤더가 다른 프로젝트를 가리킨다, **확인 불가** = 포트는 답했는데 정체성을 물을 수 없거나, 답이 두 폴더에 맞거나 그 폴더를 읽지 못한다, **Metro 아님** = 응답이 있으나 Metro의 것이 아니다(연결 자체가 실패한 것과 구분된다 — 연결이 끊긴 것도 여기다), **답 없음** = 연결은 됐는데 한 번 더 기다려도 답이 없다. 바쁜 자기 Metro도 이렇게 보인다, **비어 있음** = 연결 실패, 그때만 띄운다. 기본값은 8081이다. 명시적 `--port`는 CLI·GUI의 같은 입력으로 native build와 앱 실행에 전달한다. 전달 근거가 없는 경로는 변경 전에 중단한다. 선택 포트 기록은 `down`의 입력이며 PID 소유권 증거가 아니다. ADR-0042 참조.

`up`의 재사용 판정과 `down`의 "죽여도 되는가"는 **같은 판정기**를 쓴다 — 기기 셀렉터를 doctor와 up이 공유하는 것과 같은 이유로, up이 내 것이라 재사용한 Metro를 down이 남의 것이라 못 죽이면 그 균열은 사용자에게 나타난다. 내 것만 재사용하고 내 것만 죽인다. 비어 있음이 아닌 나머지 넷은 멈춘다. ADR-0050을 구현하면 GUI는 사용자가 포트를 정하지 않았을 때만 빈 포트를 고른다.

**확인 불가 (Unidentifiable)**:
포트가 답했지만 어느 프로젝트의 Metro인지 물을 수 없거나, 답이 이 Mac의 두 폴더에 맞거나 그 폴더를 읽지 못해 하나로 정할 수 없는 상태. RN 0.76부터 `@react-native-community/cli-server-api`가 없으면 `/status` 미들웨어가 no-op 스텁이 되고, metro 본체는 `/status`를 서빙하지 않아 엔드포인트 자체가 사라진다. doctor의 `unknown`과 같은 급의 1급 상태다 — "Metro 아님"으로 뭉뚱그리면 사용자는 자기 Metro를 남으로 지목하는 문장을 읽는다. 멈추는 것은 같지만 말하는 것이 다르다.
_Avoid_: 점유(무엇이 잡고 있는지 안다는 뜻이 섞인다)

**Detached spawn**:
자식을 띄우고 기다리지 않는 실행. 출력은 실행 로그로 리다이렉트되고 PID만 돌아온다. up이 종료해도 Metro가 따라 죽지 않게 하려는 것 — 프로세스 그룹까지 떼지는 않으므로 터미널의 Ctrl-C는 아직 닿는다.
_Avoid_: daemon, background job

**Metro 기동 (Metro launch)**:
프로젝트 start 스크립트를 detached spawn하고 선택 포트의 listener가 생길 때까지 기다리는 절차다. bind 대기는 시작 PID의 조기 종료를 함께 확인하며 기본 60초다. 새 실행의 readiness는 현재 시작 PID·부모·시작 시각으로 연결한 자식 트리와 프로젝트 cwd를 확인한 뒤 PID-bound listener 조회를 쓴다. Metro 판정이 `mine`이어야 성공한다. 불명확한 트리·PID·cwd와 도구 timeout·취소를 전역 조회나 HTTP-only 성공으로 우회하지 않는다. `down`의 전역 listener 조회와 정체성 판정은 유지한다. iOS와 Android가 같은 기동 절차를 쓰며 플랫폼별 정리 계약은 유지한다(ADR-0007, ADR-0013).

**MetroProcess**:
up이 남긴 Metro의 보고. `state`(reused/spawned)와, spawn했을 때만 PID·로그 경로. 재사용에는 PID가 없다 — **우리가 띄우지 않은** 프로세스이고, CI는 자기가 띄운 것만 정리해야 한다. 재사용이 성립했다는 것은 그 Metro가 이 프로젝트의 것이라는 뜻이지(Metro 판정), 이 실행이 시작했다는 뜻이 아니다. `up`이 `node_modules`를 다시 만들 때는 재사용하지 않고 끈 뒤 새로 띄운다(ADR-0007 7번). 실패한 `up`이 `mobile down`을 권하는 것은 `spawned`일 때뿐인 이유가 그것이다.

spawn 직후에는 시작 PID·로그 경로·선택 포트를 부분 결과로 보존한다. listener PID는 readiness를 통과한 뒤에만 채운다. 부분 결과는 listener 준비 성공이나 프로세스의 현재 생존을 뜻하지 않는다. iOS 실패·취소는 detached Metro를 자동 종료하지 않는다.

**도구 프로비저닝 (Tool provisioning)**:
Xcode·iOS runtime·도구 관리자 자체 또는 누락된 Node·Ruby·JDK 버전을 설치하거나 저장소 설정을 trust하는 일. 명시적 사용자 동의가 필요한 별도 흐름이며 `up`은 수행하지 않는다.

**앱 환경값 (App environment)**:
Firebase·ENS·`.env`처럼 앱 기능 실행에 필요한 프로젝트별 설정과 비밀값. 일반 도구체인 활성화·프로젝트 의존성 정렬과 분리한다. build 입력 자체인 값이 없으면 build도 실패할 수 있지만, build 성공만으로 launch나 Firebase·ENS 기능 성공을 주장하지 않는다.

**Settle**:
launch 리턴 ≠ UI 렌더 완료라서 두는 설정형 고정 대기(기본 3s). 폴링 가능한 신호가 생기면 교체 대상.

**Relaunch**:
launch Stage가 매 실행에서 terminate 후 다시 띄우는 것. `simctl launch`는 이미 떠 있는 앱에 대해 재시작 없이 옛 인스턴스의 PID를 돌려주므로, terminate 없이는 "up이 끝나면 화면에 방금 빌드한 코드가 있다"는 보장이 디스크에서만 참이 된다. terminate 실패는 무시한다 — 안 떠 있던 앱을 못 끈 것은 실패가 아니다.

**Android 활성 실행 (Android active run)**:
한 프로젝트의 Android `up`이 얻은 실행 자원을 `down`까지 이어서 식별하는 생명주기. 같은 대상을 향한 반복 `up`은 기존 활성 실행에 합류하며, 별개의 CLI 호출이나 앱 세션을 뜻하지 않는다.
_Avoid_: Android 세션, `up` 호출

**Android 소유 자원 (Android-owned resource)**:
Android 활성 실행이 새로 시작·연결·launch했고 현재 identity까지 다시 확인할 수 있는 정리 대상. 실행 전부터 존재했거나 재사용한 Emulator·Metro·adb reverse는 포함하지 않는다.
_Avoid_: Android 정리 대상, 프로젝트 자원

**Android rollback**:
Android `up` 실패 시 그 활성 실행의 소유 자원만 획득 역순으로 정리하는 best-effort 복구. 확인할 수 없거나 정리하지 못한 자원은 기록에 남아 후속 `down`이 재시도한다.
_Avoid_: 초기화, 강제 정리

### down

**정리 대상 (Teardown target)**:
`down`이 플랫폼 계약에 따라 겨누는 집합. 기준은 누가 띄웠는가가 아니라 **누구의 것인가**다. iOS에서는 이 프로젝트의 Metro와 설치 앱을 겨누며 시뮬레이터는 포함하지 않는다. Android에서는 Android active run이 identity를 기록한 이 프로젝트의 앱·adb reverse·Metro와 이번 실행이 부팅한 Emulator를 역순으로 겨눈다. 재사용했거나 identity를 확인할 수 없는 자원은 보존한다.
_Avoid_: 띄운 것(누가 시작했는가라는 틀린 축을 가리킨다), 잔존물(치워야 할 쓰레기라는 뜻이 섞인다 — 살아 있는 Metro는 정상이고 의도된 상태다)

**설치 기록 (Install record)**:
`up`이 `install` 직후 남기는 `{udid, bundleId}`. `down`이 어느 기기의 어느 앱을 끌지 아는 유일한 경로다 — 시뮬레이터는 "어느 앱이 mobile이 설치한 것인가"를 말해주지 않고, 다시 계산하려면 scheme 결정이 필요한데 그것은 dogfooding 3/3 repo가 걸린 자리다. Metro가 상태를 두지 않는 것과 모순이 아니라 같은 규율의 다른 답이다: **있는 근거를 쓴다** — Metro는 세계에 물어볼 수 있고 앱은 물어볼 데가 없다. **캐시가 아니라 기록이다** — 없으면 앱을 건너뛰고 그렇게 말하지, 재계산으로 메우지 않는다. 자리는 실행 로그와 같은 프로젝트별 temp 디렉터리다.

**Teardown 결과**:
`down`이 항목마다 내는 보고. 항목 id는 `metro`·`app`으로 `up`의 stage id와 같은 단어를 쓴다 — 가리키는 대상이 같기 때문이다. 항목 상태는 다섯이다: **stopped**(끔), **skipped**(정리할 것이 없었음), **blocked**(무언가 있는데 이 프로젝트의 것이 아니라 손대지 않음 — Metro 판정의 남의 것/확인 불가/Metro 아님/답 없음이 여기로 온다. 판정이 쓴 문장을 그대로 싣는다 — 어느 프로젝트를 서빙하는지와 `lsof` 줄까지), **failed**(우리 것인데 끄지 못함), **unknown**(job을 돌리지 못해 아무것도 관측하지 못함 — doctor의 그 `unknown`이다). `blocked`·`unknown`이 `skipped`와 갈리는 이유는 화면에 나가는 문장이다 — 남의 Metro가 8081을 쥐고 있거나 아예 물어보지도 못했는데 "nothing to stop"을 읽으면 기계가 비어 있다는 뜻이 된다. `up`과 달리 **fail-fast가 아니다**: 두 일은 서로 독립이고, Metro를 못 죽였다고 앱을 안 끌 이유가 없다(doctor 쪽 규율). 정리할 것이 하나도 없으면 exit 0이다 — 할 일이 없었다는 사실이지 판단 불가가 아니다.

### Dogfooding

**파손 시나리오 (Fault scenario)**:
doctor의 error 경로를 검증하기 위해 호스트를 의도적으로 깨뜨리는 재현 절차. 호스트 파손이라 검증 repo와 무관하다.
_Avoid_: failure injection, chaos test

**미탐 / 오탐**:
doctor 정확성의 두 실패 축. 미탐 = 실재 문제를 pass로 통과(치명 — doctor 신뢰의 근간), 오탐 = 멀쩡한데 warning/error(경고 — 개선 대상).

**Go/No-Go 게이트**:
사전에 잠근 증거 기준으로 특정 전환 또는 주장을 허용할지 내리는 판정. 기준과 차단 범위는 계획 시점에 잠그며, No-Go는 그 경계를 통과하지 못했다는 뜻이지 프로젝트 전체 중단을 뜻하지 않는다. #1 = feasibility(spike), #2 = 유용성(dogfooding). 게이트는 플랫폼별로 잠근다. 현재 iOS 게이트는 ADR-0018의 단일 표본 1/1이다. ADR-0008·ADR-0017의 세 repo 판정은 과거 기록으로 유지한다. 게이트의 fresh clone은 사람이 앱 환경값을 준비하는 것을 허용한다. `mobile`이 앱 환경값을 만들거나 입력하는 것은 허용하지 않는다(ADR-0016).

**Go round**:
Go/No-Go 게이트를 판정하는 단일 실행 묶음이다. 같은 `mobile` SHA와 같은 host로 잠긴 표본 전부를 한 번에 실행한다. 다른 round의 성공을 합산하지 않는다.
_Avoid_: dogfooding round, 검증 실행

**내부 alpha (Internal alpha)**:
private 저장소 접근권이 있고 검증 표본의 앱 환경값을 직접 준비하는 maintainer가
실제 프로젝트에서 해당 플랫폼의 MVP/provider를 사용하는 단계다. iOS round는
초대된 RN iOS 개발자를 별도 표본으로 포함할 수 있지만, Private Phase 4A Android의
필수 표본은 SHA를 고정한 공개 OSS 실제 RN Android 앱 한 개다. maintainer 소유
프로젝트 검증은 후속 milestone이다. 외부 배포, 일반적인
React Native 지원 주장, Go 판정을 뜻하지 않는다.

**첫 외부 배포 (First external pre-release)**:
iOS와 Android를 함께 제공하는 첫 GitHub Releases 공개 pre-release다. 각 플랫폼의 검증 조합을 명시한다. 공개 게시와 실제 다운로드한 배포 파일의 설치·실행 검증을 완료 기준으로 삼는다.

**설치와 환경 준비**:
macOS Apple Silicon CLI는 GitHub archive와 같은 저장소의 Homebrew tap으로 설치한다. Homebrew formula는 검증한 archive의 SHA-256을 고정한다. Node·Ruby·JDK·Xcode·Android SDK는 프로젝트별 요구에 맞춰 사람이 준비한다. `doctor`는 부족한 도구·초기 설정·라이선스 승인 기록·경로 접근을 검사하고 복구 절차를 안내한다. 도구 설치·라이선스 동의·권한 변경을 자동 실행하지 않는다. DMG는 GUI를 제공할 때 추가한다.

**Alpha blocker**:
필수 증거·독립 실행·안전성·tracked 파일 무변경 중 하나를 깨뜨려 내부 alpha 완료를 막는 결함. 기록된 warning, 미관 문제, 초기 UI 이후의 프로젝트 고유 기능 문제는 포함하지 않는다.
_Avoid_: release blocker, Go/No-Go blocker

**Go blocker**:
Go round에서 잠긴 표본의 앱 UI 도달을 막는 `mobile` 결함. 표본 고유 문제와 사람의 host 준비 누락은 포함하지 않는다.
_Avoid_: Alpha blocker, release blocker

**검증 조합 (Validation tuple)**:
프레임워크·도구체인·플랫폼 런타임 버전을 함께 고정한 하나의 관측 단위다. 결과는 그 조합에만 귀속하며 더 넓은 버전 범위로 일반화하지 않는다.
_Avoid_: 지원 범위, 호환성 정책

**지원 범위 (Support envelope)**:
공식 근거와 누적된 검증 조합으로 설정한 지원 경계다. 하나의 로컬 검증 조합만으로는 성립하지 않는다.
_Avoid_: 검증 조합, tested on

**Known-good 표본 (Known-good sample)**:
고정된 프로젝트 revision이 같은 검증 조합에서 mobile 없이도 build·install·launch·초기 UI에 도달하고 tracked 파일을 바꾸지 않는 검증 표본이다. ADR-0018의 고정 iOS 게이트와 ADR-0020·ADR-0021·ADR-0022·ADR-0023의 고정 RN baseline만 각 ADR의 준비 예외를 적용한다. 다른 tracked byte는 같아야 한다. mobile SHA는 표본이 아니라 각 검증 실행에서 별도로 고정한다.
_Avoid_: clean repo, test project

**준비 입력 (Prepared input)**:
고정된 프로젝트 revision과 그 revision에 적용할 준비 조건을 함께 식별한 검증 입력이다. 준비 입력의 고정은 known-good 판정이 아니며, known-good 여부는 별도 baseline 결과로 판정한다. ADR-0024의 RN 준비 입력은 최소 RN과 Mattermost 각각의 새 내장 경로와 원본 Metro 조건을 고정한다. ADR-0025의 원본 선언 Bundler 준비와 ADR-0026의 원본 Ruby plugin 준비도 clone별 독립 조건으로 식별한다. ADR-0027의 제한된 STATE metadata link 조건도 같은 준비 입력에 포함한다. ADR-0028의 최소 Bundler installer 순서 정정과 비식별 관측 진단도 같은 준비 입력에 포함한다. ADR-0029의 기존 executable 조회를 유지한 private errno copy 초기화·실패 직후 읽기·고정 enum 기록도 같은 준비 입력에 포함한다. ADR-0030의 고정한 원본 Pod 호출 여섯 개에 대한 own launcher cwd 경계와 제한된 cache metadata 감사도 같은 준비 입력에 포함한다. ADR-0031의 기존 observer loop 오류 ordinal·완전한 관측 누적 개수·바로 다음 기존 loop-head poll enum 연결도 같은 준비 입력에 포함한다. ADR-0032의 공식 raw asset과 exact인 기존 canonical mise identity 및 새 source-only 준비도 같은 준비 입력에 포함하며 실제 실행 권한은 별도로 유지한다. ADR-0033의 GUI 상태와 ADB phase별 receipt·ownership·STOP·CLEANUP_PENDING 계약도 문서와 source-only memory 모델로 준비하며, 실제 state 적용·startup·snapshot·hostwrite·재개와 원본 resource predicate 변경은 포함하지 않는다. 기존 성공을 새 조건으로 승계하지 않는다. 두 표본 각각의 양플랫폼 첫 화면을 확인한 뒤 독립 fresh를 준비한다.
_Avoid_: known-good 표본, 준비 성공

**실행 환경 기록 (Execution environment receipt)**:
한 검증 실행의 특정 호출에 연결한 환경 증거다. 선언값·launcher 전달값·실제 수신 증거를 구분한다. 미수집·부재·빈 값·값 존재는 서로 다른 상태다. 향후 기록은 과거 원본 환경의 공백을 소급 보완하지 않는다. ADR-0034는 이 기록의 source-only 준비 범위를 고정한다.
_Avoid_: 원본 환경 복원, 현재 환경으로 원본 보충

**Source/build 증거 기록 (Source/build evidence receipt)**:
공식 산출물과 정확한 build identity 및 source·dependency·toolchain·build 입력 사이의 연결 근거와 판정을 기록한 증거다. 후보·선언·입증을 구분하며 실제 준비 권한을 부여하지 않는다.
_Avoid_: version 일치 증명, 준비 완료 기록

**검증 결과 (Validation verdict)**:
고정된 검증 실행의 결과로, 전체 증거 체인이 성공하면 `validated`, known-good baseline 이후 동일한 mobile/toolchain 실패가 재현되면 `failed`, 결과를 귀속할 수 없으면 `inconclusive`다. 검증 조합에만 귀속하며 doctor의 Status나 지원 판정으로 일반화하지 않는다.
_Avoid_: support status, doctor status

**조사 실행 (Investigation run)**:
known-good 표본에서 `unknown`을 기록한 뒤 고정된 mobile SHA와 검증 조합으로 build·up·초기 UI까지 진행해 검증 결과를 얻는 실행이다. Internal alpha pass가 아니며 runbook이나 프로젝트 선언을 바꾸지 않는다.
_Avoid_: alpha exception, override run

**검증 실행 (Validation run)**:
project SHA·mobile SHA·검증 조합을 함께 고정한 한 번의 증거 수집이다. 하나라도 바뀌면 새 실행이며 기존 결과는 변경된 입력으로 승계하지 않는다.
_Avoid_: rerun, latest result

**표본 교체 (Sample replacement)**:
known-good baseline 전에 부적격 표본을 다른 프로젝트로 바꾸는 일이다. 검증 결과가 나온 뒤에는 교체하지 않고 추가 표본의 결과를 누적한다.
_Avoid_: retry, failed sample replacement

### 구조

**Adapter**:
프레임워크별 프로젝트 해석기. MVP는 RN adapter 하나.
_Avoid_: plugin, provider(→ 플랫폼 쪽 용어)

**앵커 (Anchor)**:
프로젝트 탐지의 기준점 — RN에서는 react-native를 의존성으로 가진 package.json. adapter 활성화와 mobile.yml 탐색이 같은 앵커를 공유한다.
native iOS에서는 선택한 Xcode 컨테이너의 앱 루트가 앵커다.
`detect(candidate:)`는 framework와 컨테이너 선택을 보존한다.
앱 루트만 다시 탐지하여 선택한 컨테이너를 바꾸지 않는다.

**워크스페이스 루트 (Workspace root)**:
앵커에서 위로 올라가 만나는 첫 락파일의 위치. 패키지 매니저와 install 실행 위치가 여기서 나오고, 루트가 선언한 `packageManager`·`engines`도 앵커의 것과 함께 요구가 된다. 단일 repo에서는 앵커와 같은 자리다. `workspaces` 필드는 파싱하지 않는다 — ADR-0003.
_Avoid_: monorepo root(모노레포가 아닌 단일 repo에도 있다)

**도메인 에러**:
외부 도구의 exit code + stderr를 해석해 만든 의미 있는 실패(복구 힌트 포함). 인프라 에러(spawn 실패·타임아웃)와 구분된다.

**출력 목적지 (Output sink)**:
자식 프로세스의 출력이 어디로 가는가 — `collected`(문자열로 모아 결과에 실어 돌려준다, 상한 있음) 또는 `streamed`(파일로 흘려보내고 메모리에는 한 줄만 남는다). 커맨드가 들고 다니는 **데이터**이고, 흘러가는 줄을 볼지 말지는 `run`의 콜백 파라미터라 커맨드는 순수한 값으로 남는다. 어느 줄이 의미 있는지는 목적지가 아니라 호출자의 지식이다 — `error:`가 중요하다는 것은 xcodebuild에 대한 앎이지 프로세스에 대한 앎이 아니다(ADR-0002).
_Avoid_: streaming 모드(무엇이 흐르는지가 아니라 어디로 가는지가 축이다)

**주목 줄 (Notable line)**:
흘러가는 출력 중 사람 화면에 끼워 넣을 만한 줄 — xcodebuild에서는 `error:`와 빌드 종료 줄. Stage가 판정하고, 실패 문장의 `observed`도 여기서 나온다(하나도 없으면 tail로 내려간다). 긴 빌드의 heartbeat는 이 목록과 별개로 최근 `(in target '…' from project '…')` 대상을 보여준다. 전체는 언제나 로그 파일에 남으므로 이 선별은 버리는 것이 아니라 **먼저 보여줄 것을 고르는** 일이다.
