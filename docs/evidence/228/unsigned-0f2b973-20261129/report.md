alpha.19 후보를 고정하고 네이티브 Android 최소 앱 Todo와 OSS 앱 Now in Android(NIA)를 후보 CLI와 후보 GUI로 다시 실행했습니다. CLI 두 행은 올바른 첫 화면과 정상 종료를 확인했습니다. GUI 두 행은 build가 앱을 설치하지 않고 종료가 앱을 멈추는 것까지 확인했지만, 올바른 첫 화면을 봤다는 기록이 없어 inconclusive로 남깁니다. alpha.18에서 fail이던 AC03 Todo 경로(이름을 읽지 못하는 Emulator로 up이 실패한 뒤)는 이번에 다시 만들었고, down이 남은 기록 없이 통과하고 다음 up도 통과했습니다. 다만 실패 직후 다른 프로젝트가 같은 AVD를 쓸 수 있는지는 직접 재지 못해 inconclusive입니다. 이 문서는 alpha.19 후보 고정(#224 범위)과 #228의 실제 실행을 한 묶음으로 기록합니다.

후보는 `ec1d73ae51775c50a887ab4e96f7e48053b2d6f48a69b20b3bbafda2eeeafc85`, 제품 source는 main `0f2b9732b9c0ba4354d2261947e0a2e12c0ae396`입니다. 이 SHA의 main push CI(run 46239159074)는 모든 job이 성공했고 헤드 SHA가 후보 source와 같음을 영수증으로 확인했습니다. `scripts/package-release.sh` 한 번으로 CLI와 GUI를 만들었고 `scripts/verify-candidate.sh`가 통과했습니다. alpha.18 뒤 제품 변경은 #420, #422, #424, #426(IPA 테스트만)입니다. signing은 unsigned, notarization은 not-requested, distributionReady는 false입니다. AC15는 이 묶음에서 후보와 입력 연결을 새 후보 기준으로 시작했지만 네이티브 Android 밖의 입력은 연결하지 못해 unverified입니다.

## 입력을 새로 만든 방식

alpha.17까지 재사용한 고정 입력은 디스크에 없어 이번에도 재감사하지 않았습니다. Todo `ee66e152`와 NIA `a49ed253`을 행마다 새 clone으로 받았고 Gradle user home은 비어 있는 상태(cold Gradle cache)에서 시작했습니다. alpha.18과 달리 SDK는 소유 사본이 아니라 호스트 Android SDK 루트를 그대로 썼고, JDK는 Zulu 17.0.19 하나입니다. AVD `Runstir228a19_cli35`는 API35 Google APIs arm64로 새로 만들었으며 CLI 행과 GUI 행이 같은 AVD를 썼고, GUI 행 때는 두 앱이 이미 설치돼 있었습니다. Emulator는 37.3.10입니다. 따라서 AC15의 후보 연결은 네이티브 Android 범위만 되고 나머지 tuple은 unverified입니다. 실행 전 조건은 `requirements-before-execution` 없이 이 보고서의 기대 문장으로 대신했고, 이전 후보의 요구 목록을 그대로 승계하지 않았습니다.

## 결과

| 앱 | CLI | GUI |
| --- | --- | --- |
| Todo `:app` debug | 첫 화면 "You have no tasks!", down이 앱 중지와 Emulator 중지와 claim 해제를 보고 | build가 앱을 설치하지 않음, 실행 완료, 종료가 앱 중지와 claim 해제를 보고하고 Emulator 보존, 첫 화면 기록 없음 |
| NIA `:app` demoDebug | 알림 권한을 UI에서 거부한 뒤 관심 주제 첫 화면, down 항목 같음 | 같은 확인, 첫 화면 기록 없음 |

**AC03 Todo.** 이름을 읽지 못하는 Emulator가 떠 있을 때 up이 launcher 종료로 실패했습니다. 이어서 down은 네 항목 모두 "no Android active run recorded"로 skipped였고(alpha.18은 기록을 보존), 다음 up과 down이 통과했으며, 그 뒤 NIA up이 같은 AVD에서 통과했습니다. 수집기가 먼저 켠 Emulator는 실패 직후에도 adb에 보였고 약 17초 뒤 정상 종료 절차로 끝나 down보다 먼저 사라졌는데, 그 무렵 수집 세션이 한 번 중단된 일이 있었지만 시각이 대응하는지는 확인하지 못했고, 그 중단과 Runstir의 실패 처리 중 어느 쪽 때문인지 가리지 못했습니다. Runstir가 소유하지 않은 Emulator를 멈춘 경우라면 AC03의 기존 자원 보존 문제이므로 열린 질문으로 남깁니다.

**수집 사정.** Todo 첫 화면의 첫 캡처에는 System UI 응답 없음 창이 있어 수집기가 adb로 "Wait"를 눌러 넘긴 뒤에야 첫 화면이 나왔고, 두 캡처를 모두 보존했습니다. NIA의 첫 down 시도는 수집기가 모듈과 변형 인수를 넘겨 제품이 인수 오류로 거절했고 그 시도를 보존했습니다. 소유 AVD의 첫 Emulator는 CLI Todo 행에서 수집기가 -no-window로 먼저 켰으므로 제품 cold boot 증거가 아닙니다. 준비 단계에서 Gradle 8.11.1이 로컬 캐시에 없으면 GUI와 CLI 모두 직접 준비를 안내했고, 수집기가 wrapper와 help 단계를 사람 단계로 실행했습니다. GUI 행은 그 뒤 환경 다시 확인으로 선택을 열었습니다.

## 판정

현재 결과는 pass 2개, inconclusive 3개, unverified 46개입니다. pass는 AC05 CLI 두 행이고, inconclusive는 AC05 GUI 두 행과 AC03 Todo입니다. 나머지 요구는 새 후보에서 아직 보지 않아 unverified입니다. 이전 후보(alpha.18)의 pass, fail 결과는 다른 후보이므로 승계하지 않았고 저장소의 alpha.18 묶음에 그대로 있습니다. AC17 기준으로 실패와 inconclusive 이력을 보존했습니다. 남은 미검증은 독립 build의 앱 미설치 CLI 관측, 원본과 기존 자원 보존 비교, 빈 SDK 루트 준비 재실행, 같은 SDK 루트 동시 승인, 잘못된 variant와 module 재실행, 원래 도구 기준선, 보존 기준 VM, Android 실기기(AC19), 다른 프레임워크와 공동 게이트입니다. unsigned 배포 제한 때문에 공동 출시 판정은 blocked입니다.
