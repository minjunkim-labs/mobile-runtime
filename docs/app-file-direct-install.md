# 소스 없는 Simulator·Emulator 앱 파일 실행

관련 구현 티켓은 [#218](https://github.com/minjunkim-labs/mobile-runtime/issues/218)이다.
수용 기준은 [로컬 앱 설치 계약](./local-app-installation-contract.md)을 따른다.
이 문서는 명령과 구현 경계, 아래의 범위별 개발 검증 상태를 설명한다.

> [ADR-0050](./adr/0050-one-click-run-with-one-approval-scope.md)이 GUI의 앱 파일 놓기, 기기 고르기, Simulator 창, 창 닫기 규칙을 바꿨다. CLI 규칙은 그대로다. 모두 구현했다.

## 지원과 실제 검증 상태

2026-10-23 기준 개발 `main`의 직접 파일 설치 경로다. 각 행의 실제 결과는 연결한
티켓의 고정 source·표본·기기에서 관측한 범위다. 현재 공개 배포판의 지원표나
공동 1.0.0 후보 전체 검증 결과로 옮기지 않는다.

| 입력·대상 | 구현 범위 | 실제 개발 검증과 남은 조건 |
| --- | --- | --- |
| Simulator `.app` | 설치된 iOS Simulator 선택·승인·설치·실행 | CLI·GUI 설치/실행과 표본 교체·취소·충돌 검증. [#218](https://github.com/minjunkim-labs/mobile-runtime/issues/218) |
| 단일 `.apk`·Android Emulator | 설치된 AVD 또는 실행 중인 Emulator 선택·승인·설치·실행 | CLI·GUI 설치/실행과 표본 교체·이전 버전 거부·취소·연결 해제 검증. [#218](https://github.com/minjunkim-labs/mobile-runtime/issues/218) |
| Development `.app`·iOS 실기기 | 서명/profile·대상 조건 검사 후 설치·실행 | iPhone 13/iOS 27.0.1의 전용 테스트 앱으로 CLI·GUI 설치/실행·표본 교체·취소를 확인. 공통 설치 흐름의 연결 해제도 확인. [#219 실제 기록](https://github.com/minjunkim-labs/mobile-runtime/issues/219#issuecomment-6339741143) |
| Development `.ipa`·iOS 실기기 | 안전 추출 후 같은 실기기 설치 경로 | 같은 대표 기기에서 CLI·GUI 설치/실행·플랫폼 거부·취소·연결 해제를 확인. [#220](https://github.com/minjunkim-labs/mobile-runtime/issues/220) |
| Ad Hoc `.app`·`.ipa`·iOS 실기기 | 조건 검사와 설치 경로 구현 | 실제 설치 미검증. 필요한 유료 Apple 계정·profile을 준비하는 마지막 단계까지 보류. Development 결과로 대체하지 않음. [#219](https://github.com/minjunkim-labs/mobile-runtime/issues/219), [#220](https://github.com/minjunkim-labs/mobile-runtime/issues/220) |
| `.apk`·Android 실기기 | 현재 직접 파일 실행 후보는 Emulator/AVD로 제한 | **미검증**. USB/RSA 승인·설치·연결 해제는 실제 기기 확보 후 후속 검증. Emulator나 클라우드 APK 결과로 대신하지 않음. |

위 실기기 결과는 앱 파일 직접 설치의 대표 표본이다. React Native·Flutter·네이티브
프로젝트의 전체 실기기 행렬이나 임의 앱의 호환성을 보장하지 않는다. 각 입력에서
현재 파일·기기·서명 조건을 다시 확인하고 승인한다. Simulator/Emulator 개발·시험은
유료 Apple 멤버십이나 Runstir 배포 서명·공증 준비를 기다리지 않는다.

설치 거부 뒤 미확정 device reservation이 다른 파일 경로의 실행을 막는
[#220 후속](https://github.com/minjunkim-labs/mobile-runtime/issues/220#issuecomment-6346658355)은
미해결이다. 재관측만으로 설치 rollback을 보장하거나 예약을 강제로 지우지 않는다.
최종 공동 후보의 직접 설치·지원 표시 증거는 [#229](https://github.com/minjunkim-labs/mobile-runtime/issues/229)에서
별도 기록한다. 이 표는 명세 AC19의 Android 실기기 미검증 표시와 대표 iOS 결과를 연결한다.

## 입력과 명령

이 경로는 iOS Simulator `.app` 디렉터리와 Android Emulator의 단일 `.apk`를 받는다.
iOS 실기기용 Development·Ad Hoc `.app`은 아래 [iOS 실기기 `.app`](#ios-실기기-app)의 같은 경로를 쓴다(#219).
실기기용 `.ipa`는 [IPA](#ipa)에서 안전하게 추출한 `.app`을 같은 경로로 보낸다(#220).
프로젝트 소스와 계정은 필요하지 않다. 소스 빌드와 환경 준비를 시작하지 않는다.
AAB·split APK 묶음·범용 압축 파일, 앱 목록·보유 버전·설치 이력과 앱 콘솔은 이 경로에 추가하지 않는다.

```sh
mobile app inspect /path/Local.app --json
mobile app run /path/Local.app --platform ios --device SIMULATOR-UDID --plan --json
mobile app run /path/Local.app --device SIMULATOR-UDID --approve EXACT-PLAN-ID --non-interactive --json --progress-json

mobile app inspect /path/Local.apk --json
mobile app run /path/Local.apk --platform android --device avd:EXISTING-AVD --plan --json  # 꺼진 AVD는 승인 뒤 부팅
mobile app run /path/Local.apk --device avd:EXISTING-AVD --approve EXACT-PLAN-ID --non-interactive --json
```

`inspect`와 `run`의 `--platform ios|android`는 선택 사항이다. 생략하면 검사한 파일의 플랫폼을 사용한다.
명시한 플랫폼이 검사한 파일과 다르면 계획·설치·실행 전에 중단한다. 기존 승인은 불일치를 허용하지 않는다.
`--device`에는 현재 후보의 고정 ID를 사용한다. 기기를 자동 선택하거나 전환하지 않는다.
꺼진 Simulator와 실행하지 않은 AVD도 고를 수 있다. 아래 [꺼진 가상 기기 부팅](#꺼진-가상-기기-부팅)을 따른다([ADR-0043](./adr/0043-app-file-boots-selected-virtual-device.md)).
Android 후보는 현재 연결된 Emulator와 설치된 AVD다. 실제 기기와 새 AVD 생성은 이 경로에 포함하지 않는다.
기기 준비 상태·OS·architecture 호환 조건을 확인하지 못하면 설치하지 않는다.

iOS는 기존 Xcode 선택과 `DEVELOPER_DIR` 계약을 따른다.
같은 고정 Xcode의 devices·runtimes inventory를 runtime identifier로 정확히 연결한다.
기기의 사용 가능·Booted 상태와 runtime의 architecture capability를 구분한다.
runtime identifier·build·available과 `supportedArchitectures`의 출처를 계획과 CLI·GUI에 보존한다.
이는 실제 기기 CPU 측정이 아니다. Simulator 안의 `uname` 실행은 필요하지 않다.
native macOS arm64와 앱·runtime의 공통 arm64 slice가 있어야 한다. universal 입력도 이 조건을 따른다.
x86 전용·Rosetta 의존 경로와 누락·중복·불명확한 runtime capability는 판정 불가로 중단한다.
runtime identity·build·capability·준비 상태가 승인 뒤 바뀌면 설치 전에 중단하고 다시 검사한다.
Android는 절대 경로 `ANDROID_HOME`과 설치된 `platform-tools/adb`·`build-tools/aapt2`·`apksigner`가 필요하다.
`JAVA_HOME`에는 이미 설치한 JDK를 지정한다. 서명 검사에는 그 JDK만 사용한다.
프로젝트 인식 Java shim과 환경의 Java agent 옵션을 실행하지 않는다.
`ANDROID_SDK_ROOT`가 다르면 중단한다. 프로젝트가 없으므로 `local.properties`를 추측하지 않는다.
설치된 build-tools 중 가장 높은 정상 버전의 aapt2 경로를 계획에 고정한다.
SDK 설치·라이선스 동의·설정 변경은 하지 않는다.

터미널 대화 모드는 현재 계획과 경고를 표시한 뒤 정확한 승인 문자열을 요구한다.
`--json`, `--progress-json`, `--non-interactive`에서는 묻지 않는다.
승인 없이 실행하면 `needs-approval`을 반환한다.
`--plan`과 `--approve`는 함께 사용할 수 없다.
이전 빌드는 별도 경고를 표시한다. `--approve DOWNGRADE:EXACT-PLAN-ID`로 그 경고를 확인한다.
이는 플랫폼의 이전 버전 거부를 우회하는 옵션이 아니다.

## 검사와 승인 경계

CLI와 GUI는 `AppFileExecution`을 호출한다.
파일 metadata에는 플랫폼, 앱 ID, 표시 정보, 빌드, 최소 OS, architecture와 확인 가능한 설치 조건이 있다.
필수 정보가 없으면 중단한다. 선택적 이름·표시 버전이 없으면 확인 불가로 남긴다.
사용자 파일의 제작 출처와 안전성을 추정하지 않는다.

`.app`의 Info.plist와 모든 실행 architecture의 Mach-O platform/minimum OS를 확인한다.
`lipo`와 `otool`은 metadata를 읽는다. bundle 안의 실행 파일과 스크립트는 실행하지 않는다.
외부로 나가는 link, 절대 link, dangling link와 특수 파일을 거부한다.
APK는 기존 Android badging parser를 재사용한다. split APK와 필수 정보 불명은 거부한다.
compiled manifest의 split 요구도 확인한다. 단독 base APK가 추가 split을 요구하면 중단한다.
`apksigner verify --verbose --print-certs`로 선택한 APK의 서명과 인증서 식별값을 검사한다.
설치된 SDK의 Java 조건이 없으면 수동 조치와 다시 확인을 안내한다. JDK를 설치하거나 선택하지 않는다.
검사 명령은 [공식 apksigner 문서](https://developer.android.com/tools/apksigner)의 verify 경로를 따른다.
기존 앱과의 서명자 호환성의 최종 수락은 플랫폼 설치 결과로 구분한다. 재서명하지 않는다.

계획은 원본의 canonical 경로·물리 파일 식별·SHA-256, 앱 정보, 기기 identity·준비 상태·도구 경로,
현재 설치 정보와 경고를 포함한다. 변경되면 새 승인이 필요하다.
내용 식별값은 파일 제작자의 신뢰나 안전성을 증명하지 않는다.
APK의 `sha256`은 파일 바이트의 SHA-256이다.
`.app`의 `sha256-tree-v1`은 정렬한 상대 경로·파일 종류·권한·크기·link 대상·파일 바이트를 구분해 해시한다.
bundle digest와 단일 파일 checksum을 같은 알고리즘 이름으로 표시하지 않는다.

승인 뒤 작업 전용 임시 디렉터리에 입력을 복사한다. 원본을 이동하거나 변경하지 않는다.
사본의 전체 내용과 metadata가 승인한 값과 같은지 검사한다.
설치 직전에 원본·기기·기존 앱·공통 자원 소유권을 다시 검사한다.
설치기는 이 작업 전용 사본만 읽는다. 나중의 원본 변경이 설치 입력을 바꾸지 못하게 한다.
사본 복사가 안전하게 돌아온 뒤 취소를 처리한다. 사본은 해당 작업이 끝날 때만 정리한다.
기존 앱·데이터·다른 작업의 파일은 정리하지 않는다.

파일 lease는 canonical 파일 경로와 volume·inode identity를 함께 잠근다.
symlink와 hardlink 별칭은 같은 화면과 실제 파일 lease를 사용한다.
같은 경로의 atomic 교체도 동시에 실행하지 않는다.
화면을 다시 열 때 현재 경로의 실제 파일 identity를 다시 읽는다.
별도 복사본은 내용이 같아도 합치지 않는다.
기기·앱 lease와 실행 claim은 프로젝트 흐름과 같은 `ResourceLeases`를 사용한다.
다른 작업의 실행 중·확인 불가 claim은 소유 작업과 이유를 표시하고 보존한다.
실기기 iOS의 서명 앱 ID 불일치 업그레이드 거부는 실제 확인한 구조화 오류와 설치 전후 재관측이 일치할 때만 이전 기기 예약을 복원한다.
Android는 정확한 설치 사본 경로·승인한 앱 ID·확인된 native 서명 불일치 거부 출력과 설치 전후 재관측이 모두 일치할 때만 같은 복원을 적용한다.
이전 앱의 확인된 소유권과 미확정 예약도 그대로 복원하며, 복구와 재관측이 끝날 때까지 기기 lease를 유지한다.
취소·시간 초과·연결 해제·알 수 없는 거부에서는 미확정 예약을 유지한다. 과거에 남은 예약을 자동으로 해제하지 않는다.

## 꺼진 가상 기기 부팅

후보는 `boot: required`로 `꺼짐(승인하면 켬)`을 표시한다.
iOS는 `Shutdown`·사용 가능이고 runtime capability를 읽을 수 있는 Simulator다.
Android는 `emulator -list-avds`의 AVD 중 실행 중인 Emulator가 없고 `config.ini`·system image·API·ABI가 있는 것이다.
실행 중인 Emulator의 AVD 이름을 하나라도 읽지 못하면 부팅 후보를 내지 않는다.
`Booting` 같은 다른 상태와 runtime·image가 없는 기기는 `직접 준비 필요`다. runtime·AVD 생성과 image 다운로드는 하지 않는다.

계획의 기존 앱은 `unobserved`다. `BOOT:` 경고가 부팅과 계속 실행을 알린다. `inspect`·`--plan`·승인 없는 실행은 부팅하지 않는다.
승인 뒤 기기 lease 안에서 파일 사본과 기기 상태를 다시 확인하고 그 기기만 부팅한다.
부팅 직전 기기를 다시 읽는다. 더는 꺼져 있지 않으면 부팅하지 않고 `deviceBoot`도 남기지 않는다.
iOS는 `up`과 같은 headless `simctl bootstatus <UDID> -b`를 실행한다. Simulator.app을 열지 않는다.
Android는 `up`과 같은 `emulator -avd <name>`을 분리 실행하고 같은 준비 판정으로 최대 300초 기다린다.
준비된 AVD는 Runstir가 시작한 launcher가 살아 있을 때만 인정한다. launcher가 끝나면 즉시 실패한다.
AVD 목록을 읽지 못하면 부팅 후보만 빠지고 실행 중인 Emulator는 그대로 쓸 수 있다.
부팅 뒤 이름·OS·runtime identity와 호환성을 다시 확인한다. 기존 앱이 없을 때만 승인한 설치를 계속한다.
앱이 있거나 확인 불가면 설치하지 않는다. 부팅한 기기로 만든 교체 계획을 다시 승인받는다.

결과의 `deviceBoot`는 Runstir가 시작한 기기의 `requested`·`started`·`unconfirmed`와 UDID 또는 serial·launcher PID·Emulator log를 기록한다.
Runstir는 부팅한 기기를 계속 실행 상태로 둔다. 나중에 종료하지 않는다. 필요 없으면 사용자가 직접 종료한다.
iOS `down`도 Simulator를 끄지 않는다(ADR-0007). Android `down`은 프로젝트 active run의 Emulator만 끈다(ADR-0013).
이미 실행 중인 기기는 부팅하지 않고 쓴다. 다른 기기를 부팅·전환·종료하지 않는다.
부팅 중 실패·취소하면 `unconfirmed`로 기록하고 기기 상태를 별도 작업에서 다시 관측한다. 설치하지 않고 기기를 끄지 않는다.

## 설치와 결과

iOS는 `simctl install`을 사용한다. Android는 `adb install -r`을 사용한다.
자동 uninstall, clear-data, 삭제 후 재시도, 강제 종료와 개발 서버 연결은 하지 않는다.
현재 앱 ID와 빌드의 설치 관측이 성공해야 실행을 요청한다.
이 관측은 설치된 payload 전체 hash나 표본 데이터 보존의 증명이 아니다.

JSON은 기존 `schemaVersion: 1`, `toolVersion`, `command`와 공통 encoder를 사용한다.
사람용 CLI 출력은 제어문자를 `\u{001B}`처럼 표시한다.
`--verbose` 도구 로그도 마지막 출력 경계에서 같은 규칙을 적용한다.
logger가 붙인 마지막 줄바꿈 하나만 유지한다. 실제 도구 argv는 바꾸지 않는다.
파일 metadata·승인 hash·JSON 값은 원본을 유지한다.
빌드 비교는 숫자 구간과 iOS의 `d`·`a`·`b`·`fc` suffix를 포함한다.
정식 build는 같은 숫자 구간의 prerelease build 뒤에 온다.
`downgrade`는 확인한 이전 빌드를 뜻한다. `buildOrderUnknown`은 비교 불가를 뜻한다.
두 경우 모두 별도 `DOWNGRADE:` 위험 승인을 요구한다.
GUI도 두 경우에 위험 확인을 요구한다. 비교 불가를 안전한 upgrade로 처리하지 않는다.
`operation`은 다음 값을 별도로 제공한다.

| 값 | 의미 |
| --- | --- |
| `installation` | 요청 전·설치 요청·설치 관측·확인 불가 |
| `installed` | 현재 앱 설치 metadata의 재관측 |
| `launch` | 요청 전·요청·플랫폼 요청 수락 |
| `running` | 실제 process 관측·중지·확인 불가 |
| `firstScreen` | 항상 `unverified`. 실제 화면 증거는 별도다. |
| `externalServer` | 확인 불가. Runstir가 서버를 만들거나 연결하지 않았다. |

실패·취소 뒤에는 가능한 범위에서 설치 상태를 다시 관측한다. 취소된 작업은 새 도구를 시작하지 못하므로 이 관측은 취소를 물려받지 않는 별도 작업에서 한다.
재관측이 실패하면 확인 불가로 남긴다. 설치와 데이터를 삭제하지 않는다.
설치 요청 후 결과를 확인하지 못한 device reservation도 보존한다.
다음 실행은 현재 상태로 새 계획을 만든다. 파일·기기·교체 내용이 바뀌면 다시 승인한다.

## GUI와 취소

프로젝트 목록의 `앱 파일 열기…`(⇧⌘O)로 고르거나 창에 끌어다 놓는다. 고른 파일은 검사만 시작하고, 기기 선택과 계획·이전 빌드 경고·명시적 승인을 표시한다. 실제 파일마다 화면이 하나다.

끌어다 놓기는 가상 기기 한 대에 새로 설치하고 실행하는 일의 승인이다(ADR-0050 결정 12, `AppFileDrop`). 꺼진 기기를 켜는 일도 들어간다.

- 첫 화면 아래의 `앱 파일 놓기` 칸이 설치할 기기를 먼저 보인다. `.app`은 iOS 시뮬레이터, `.apk`는 Android 에뮬레이터 한 대다. 켜져 있는 기기, iPhone, Runstir가 만든 기기, 높은 OS 순으로 고른다. 다른 작업이 쓰거나 쓰는지 모르는 기기는 고르지 않는다.
- 끄는 동안에는 파일이 창에 들어올 때의 기기를 그대로 보인다. 그 이름이 화면에 있었고, 파일 하나만 놓았고, 파일을 확인한 뒤 만든 계획이 같은 기기에 새로 설치하는 것일 때만 묻지 않고 설치한다. 파일 검사, 서명과 호환 조건, 설치 직전 재확인은 같다.
- 다음이면 기기를 고른 계획을 보이고 한 번 묻는다: 기기 이름이 화면에 없었다(다른 화면이었다). 같은 앱이 이미 있거나 이전 빌드거나 설치 여부를 모른다. 기기가 달라졌다. 기기 목록이 그 기기의 OS 버전을 모른다. 꺼진 기기를 켠 뒤 같은 앱을 찾았다.
- 전에 설치한 파일을 다시 놓으면 그 가상 기기에 교체하는 계획을 보이고 묻는다. 다른 기기를 새로 켜지 않는다.
- 실기기용 파일(`.ipa` 등)이거나 쓸 수 있는 가상 기기를 모르면 사용자가 기기를 고른다. Runstir는 실기기를 대신 고르지 않는다.
- 여러 개를 함께 놓으면 목록에 더하기만 하고 열거나 확인하지 않는다. 폴더도 프로젝트 목록에 더하기만 한다. 웹 주소는 받지 않는다.

iOS 시뮬레이터에서 실행이 성공하면 Simulator를 앞으로 가져온다([승인에서 앱까지](./project-windows.md#승인에서-앱까지)). CLI는 열지 않는다.

화면은 프로젝트 화면([프로젝트 창 화면](./project-windows.md#프로젝트-창-화면))과 같은 네 부분이다. 키보드 이동도 이 순서다.

1. 머리: 파일 이름, 종류와 경로, 기기 목록, `다시 확인`. 승인할 계획이 없고 다음 할 일이 계획 확인이거나 앱이 실행 중이면 `변경 계획 확인`도 있다.
2. 실행까지의 단계: `파일 확인 → 기기 선택 → 설치 → 실행`. 전체 진행률은 보이지 않는다.
3. 본문: 제목 한 줄, 승인하면 생기는 일의 경고(위험, 부팅, 교체. 위험이 먼저다), 멈춘 원인, 직접 맞춰야 할 조건, 설치와 실행 결과, 앱 정보, 확인하지 않은 것(제작자, 첫 화면), 접어 둔 기술 정보와 진행 기록.
4. 아래 막대: 진행 중인 작업과 `작업 취소`, 화면에 보이는 계획의 기기 이름·OS·기기 ID·plan-id와 승인 버튼. 이전 빌드이거나 비교할 수 없으면 승인 버튼 위에서 위험을 따로 확인해야 한다.

기기를 고르기만 해서는 계획을 만들지 않는다. 끌어다 놓은 파일이 아니면 Runstir가 기기를 대신 고르지 않는다. 고른 기기가 목록에서 사라지면 선택을 비우고 다시 고르게 한다. 취소했거나 실패한 확인에 기기가 하나도 없으면 고른 기기를 그대로 둔다.
다른 기기를 고르면 앞 기기의 계획과 결과는 보이지 않고 승인할 수도 없다. 끝났거나 실패했거나 취소한 작업의 계획은 다시 승인할 수 없다. 새 계획을 확인해야 한다.

설치하고 교체할 앱의 이름, 앱 ID, 버전과 기기에 이미 있는 앱은 접지 않고 앱 정보에 보인다. 교체이면 버전을 `기기 1.3 (13) → 파일 1.2 (12)`로 쓴다.
경고는 종류마다 기호가 다르지만 색은 모두 경고색이고 글이 함께 있다. 승인하면 생기는 일의 경고는 VoiceOver 알림에도 넣는다.
위험을 확인하고 승인한 설치를 요청했으면, 결과와 상관없이 기존 앱 데이터를 확인하지 않았다고 제목 아래에 쓴다.

제목은 `AppFileHeadline`, 단계는 `AppFileProgress`, 채운 버튼은 `AppFileMainAction`(EnvironmentKit)이 CLI와 같은 `AppFileOperation`에서 정한다.

| 단계 | 완료 | 주의·확인 불가·실패 | 결과 없음 |
| --- | --- | --- | --- |
| 파일 확인 | 파일 정보를 읽었다 | 읽지 못했다 | 확인 중, 취소 |
| 기기 선택 | 고른 기기로 계획을 만들었다 | 기기를 읽지 못했거나, 고른 기기에 지금 설치할 수 없다 | 고르지 않음, 계획을 확인하지 않음, 취소 |
| 설치 | 설치된 앱과 빌드를 관측했다 | 설치를 시작하거나 확인하지 못했다. 설치 요청 뒤 취소해 결과를 모르면 확인 불가다 | 승인 전, 설치 요청 전에 취소 |
| 실행 | 앱 프로세스가 실행 중인 것을 관측했다 | 실행을 마치지 못하면 실패, 실행을 요청했지만 종료돼 있으면 주의, 관측하지 못하면 확인 불가다 | 실행 요청 전에 취소 |

채운 버튼은 한 화면에 많아야 하나다. 앱이 실행 중이면 남은 일이 없으므로 채운 버튼이 없다. 승인을 기다리는 계획이 있으면 승인이다. 파일이나 기기를 읽지 못했거나 작업이 실패·취소·일부 완료로 끝났으면 `다시 확인`이다.
그 밖에는 `변경 계획 확인`이다. 기기를 고르지 않았으면 이름이 `기기 선택`이다. 고른 기기가 사라져 다시 골라야 할 때도 같다. 기기를 고르지 않고 누르면 기기 목록으로 초점이 간다.
계획의 경고, 직접 맞춰야 할 조건, 실패 원인, 다음 단계, 진행 기록은 한국어로 모두 보인다(`GUIText`). 아는 문장이 아니면 원문을 그대로 보인다. CLI와 JSON의 문장은 바꾸지 않는다.
실패 원인에 든 도구의 출력은 원문을 보인다. 사람이 읽을 수 없는 Swift 오류 값은 한국어 문장으로 바꾸고, 원본은 접어 둔 기술 정보의 `원본 오류`에 보인다. 취소에는 원본을 보이지 않는다.

프로젝트와 앱 파일은 각자의 `GUIOperationSession`으로 같은 취소 완료 경계를 사용한다.
하나를 취소해도 다른 작업을 취소하지 않는다.
창을 닫아도 묻지 않고 작업을 계속한다([창 하나와 프로젝트 목록](./project-windows.md#창-하나와-프로젝트-목록)).
전체 종료는 진행 중인 작업을 표시한다. 새 작업을 막고 모든 취소 처리가 끝날 때까지 기다린다.
완료한 모바일 앱과 가상 기기를 창 닫기와 GUI 종료로 중단하지 않는다. Runstir가 부팅한 기기도 같다.

## iOS 실기기 `.app`

관련 구현 티켓은 [#219](https://github.com/minjunkim-labs/mobile-runtime/issues/219)다.
Info.plist의 `CFBundleSupportedPlatforms`가 `iPhoneOS`인 `.app`은 실기기 provider로 보낸다.
명령·계획·승인·파일 lease·작업 전용 사본·교체/이전 빌드·충돌·결과 형식은 위 경로와 같다.

```sh
mobile app inspect /path/Device.app --device DEVICE-UDID --json
mobile app run /path/Device.app --device DEVICE-UDID --plan --json
mobile app run /path/Device.app --device DEVICE-UDID --approve EXACT-PLAN-ID --non-interactive --json
```

파일 검사는 Simulator와 같은 Info.plist·Mach-O 규칙을 쓴다. platform은 `iPhoneOS`와 Mach-O platform 2다.
`embedded.mobileprovision`은 `security cms -D`로 읽는다. 서명은 `codesign --verify --deep --strict -R=anchor apple generic`로 확인한다. profile CMS 서명 자체의 최종 확인은 설치 결과다.
서명 leaf 인증서를 추출해 profile의 `DeveloperCertificates`에 있는지 SHA-256으로 비교한다.
`get-task-allow`가 참이면 Development, 아니면 Ad Hoc이다.
모든 기기를 허용하는 Enterprise profile, 기기 목록이 없는 App Store profile, profile 없는 `.app`은 검사에서 중단한다.
profile의 UDID 목록은 JSON과 사람용 출력에 넣지 않는다. 개수와 선택 기기의 포함 여부만 보고한다.

기기는 고정한 Xcode의 `devicectl list devices`에서 `reality: physical`, `platform: iOS`만 후보로 쓴다.
`--device`는 UDID다. 선택한 기기만 `devicectl device info details`로 현재 상태를 읽는다.
이 조회가 실패하면 연결 조건을 `unreachable`로 기록한다. 다른 기기로 바꾸지 않는다.
선택하지 않은 기기와 페어링되지 않은 기기는 연락하지 않는다. pairing 요청을 만들지 않기 위해서다.
목록의 유휴 연결은 준비 여부 판정에 쓰지 않는다.
architecture는 CoreDevice의 `supportedCPUTypes` capability다. 기기 CPU 측정이 아니다.

선택 기기가 있으면 `operation.prerequisites`에 아래 조건을 `satisfied`·`unsatisfied`·`unknown`으로 기록한다.
충족하지 않은 조건은 `observed`와 수동 `action`을 가진다. 하나라도 충족하지 않으면 계획을 만들지 않는다.
조치 뒤 같은 `inspect` 명령이 다시 확인이다. 승인 뒤 설치 직전에도 같은 검사를 다시 한다.

| id | 확인 |
| --- | --- |
| `signature` | strict 서명 검증, 서명 team과 profile team, 서명 인증서의 profile 포함 |
| `profile-app-id` | profile의 application-identifier와 앱 ID |
| `profile-expiration` | profile 만료 시각 |
| `profile-device` | 선택 UDID의 profile 포함 |
| `os` | 앱 최소 iOS와 기기 iOS |
| `architecture` | 앱 slice와 기기 CPU capability |
| `trust` | CoreDevice pairing |
| `developer-mode` | Developer Mode |
| `connection` | 선택 기기의 현재 연결 |

Runstir는 기기 등록·profile 생성·재서명·계정 입력·pairing 변경·Developer Mode 변경을 하지 않는다.
기기를 계정에 등록해도 기존 앱 파일은 바뀌지 않는다. 그 기기를 포함한 profile로 다시 서명·내보내야 한다.
이 조건 검사는 사전 검사다. 최종 수락은 `devicectl device install app`의 결과다.
설치 관측은 `devicectl device info apps --include-all-apps --bundle-id`의 build다.
실행 요청은 `devicectl device process launch`다. 기존 실행 종료 옵션을 쓰지 않는다.
실행 관측은 `devicectl device info processes`에서 설치 위치 바로 아래 실행 파일의 process다.
`/private/var`와 `/var` 표기를 같은 위치로 비교한다. 비교할 수 없는 위치는 중지가 아니라 확인 불가다.
실패·취소 뒤 설치 상태 재관측은 위 경로와 같다. 연결이 끊기면 확인 불가로 남긴다.

## IPA

관련 구현 티켓은 [#220](https://github.com/minjunkim-labs/mobile-runtime/issues/220)이다.
`.ipa`는 실기기 provider만 쓴다. 명령은 위 `.app`과 같다. 내용 식별값은 IPA 파일 바이트의 `sha256`이다.

```sh
mobile app inspect /path/Device.ipa --device DEVICE-UDID --json
mobile app run /path/Device.ipa --device DEVICE-UDID --approve EXACT-PLAN-ID --non-interactive --json
```

압축을 풀기 전에 central directory의 모든 entry를 검사한다. 이 검사에서 부적합하면 아무것도 쓰지 않고 이유를 표시한다.
크기·CRC 불일치는 추출 중에, 실제 link 해석의 탈출·dangling은 추출 직후에 발견한다. 그때도 작업 소유 위치 밖에는 쓰지 않고 그 위치를 지운다.

- 절대경로, `..`·`.`·빈 경로 구성요소, 역슬래시, `:`, 제어문자, UTF-8이 아니거나 앞에 byte-order mark가 있는 이름, 1,024바이트·64단계를 넘는 경로
- 대소문자만 다른 두 번째 `payload` 폴더
- 같은 이름과 대소문자·Unicode 정규화만 다른 이름, 파일·링크 아래의 entry
- 일반 파일·디렉터리·symlink가 아닌 entry, 암호화, stored·deflate 이외의 압축
- `Payload` 바로 아래가 `.app` 디렉터리 하나가 아닌 구조(없음·복수·다른 파일)
- ZIP64·분할 archive, local header와 central directory의 이름·방식·CRC·크기 불일치, 서로 겹치는 entry 데이터
- 자원 한도: entry 65,534개(end record의 16비트 한도, ZIP64는 거부), central directory 64 MiB, 풀린 크기 합계 8 GiB, 임시 volume 여유 공간

추출은 작업 소유 임시 디렉터리(0700)에서 한다. `Payload/<이름>.app` 아래만 푼다. 그 밖의 entry는 검사만 하고 풀지 않는다.
디렉터리는 한 단계씩 만들고 경로에 이미 파일·link가 있으면 중단한다. volume이 같게 보는 이름의 충돌도 이렇게 막는다.
파일은 새로 만든다(`O_EXCL`·`O_NOFOLLOW`). 선언한 크기를 넘는 출력은 즉시 중단하고 크기와 CRC를 확인한다.
권한은 Unix·macOS에서 만든 entry의 rwx 비트를 보존한다. 권한이 없는 entry는 파일 0644, 디렉터리 0755다. setuid·setgid·sticky는 제거한다. 읽기와 정리를 위해 파일에는 소유자 읽기·쓰기, 디렉터리에는 소유자 rwx를 더한다.
symlink는 파일을 모두 쓴 뒤 만든다. 대상은 상대 경로이고 앱 안에 머물러야 한다.
추출한 `.app`은 위 `.app`과 같은 외부·절대·dangling link와 특수 파일 검사를 다시 통과해야 한다.

inspect는 IPA를 임시 위치에 풀어 metadata와 9개 조건을 읽고 그 위치를 지운다.
승인 뒤 실행은 IPA를 작업 전용 stage에 복사하고 승인한 SHA-256과 비교한다. 그 사본에서 다시 풀어 metadata를 비교하고 그 `.app`만 설치한다.
서명 검사(`codesign --verify --deep`)는 bundle 전체를 읽으므로 inspect도 전체를 푼다. 한 번의 `app run`은 최초 검사, 설치 직전 원본 재검사, stage 사본에서 세 번 푼다.
원본 IPA는 바꾸지 않는다. 재서명·기기 등록·계정 입력을 하지 않는다. 성공·실패·취소 모두 이 작업이 만든 임시 위치만 지운다.
안전 parser fixture는 실제 Development·Ad Hoc IPA의 설치 증거가 아니다.

## 완료 판정에 필요한 실제 검증

fixture 테스트는 parser·승인·충돌·실패 경계만 확인한다.
실제 SDK 설치·가상 기기 실행·표본 데이터 보존의 증거로 사용하지 않는다.
#218의 기존 수용 기준을 모두 유지한다.

1. 같은 파일과 기기 입력으로 CLI와 GUI의 파일 확인·계획·승인·설치·실행 요청·첫 화면을 확인한다.
2. 실제 Simulator `.app`와 Emulator APK를 각각 확인한다. 파일·내용 식별·기기·OS·architecture·도구를 고정한다.
   #219는 대표 iOS 실기기의 Development 또는 Ad Hoc `.app`을 같은 기준으로 확인한다. 미충족 조건의 거부와 다시 확인,
   선택 기기 조회가 미신뢰 기기에 pairing을 요청하는지도 기록한다. 전체 framework 실기기 행렬은 추가하지 않는다.
   #220은 실제 Development·Ad Hoc `.ipa`에서 추출한 앱의 서명 보존·확인·승인·설치·실행·첫 화면과 교체·취소 뒤 임시 위치 정리를 확인한다.
   안전 parser fixture의 부적합 archive 거부와 실제 IPA 설치 결과를 구분해 기록한다.
3. 같은 앱의 표본 데이터를 넣고 교체·이전 버전 거부·재시도 뒤 데이터 보존을 관측한다.
4. 부적합·필수 정보 불명·파일 변경·설치 실패·취소·연결 해제 뒤 상태와 재승인을 확인한다.
5. 파일과 프로젝트의 독립 실행과 기기 충돌을 확인한다. 기존 자원과 다른 작업의 보존을 확인한다.
6. 파일별 화면 재사용·창 하나·키보드·포커스·VoiceOver·창 닫기·전체 종료를 실제 GUI에서 확인한다.
7. #199 AC12·AC13·AC14에 증거를 연결한다. 서명·공증·배포는 전체 개발·테스트 뒤 마지막 단계로 유지한다.
