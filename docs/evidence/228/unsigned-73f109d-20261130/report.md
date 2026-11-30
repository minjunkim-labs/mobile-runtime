alpha.20 후보를 고정하고 네이티브 Android 최소 앱 Todo와 OSS 앱 Now in Android(NIA)를 후보 GUI에서 행마다 새 프로세스로 다시 실행했습니다. 두 행 모두 build가 앱을 설치하지 않았고, 실행과 종료가 기대대로였으며, 종료 뒤 앱 PID가 사라졌습니다. 이름을 읽지 못하는 Emulator에서 Todo up이 실패한 경우는 한 번 재현했고 먼저 켠 Emulator가 실패 뒤 표본 끝까지 약 4.9분 살아 있었습니다(#430).

후보는 `a9af959286ee9a93bc85dff7ace833026c58bc1bc4bc681ba47a82526a29aba3`, 제품 source는 main `73f109d0605476743a69da1249b37a5c835ebb1a`(0.1.0-alpha.20, unsigned)입니다. 이 SHA의 main push CI(run 46359085212)와 CodeQL이 모두 성공했고 헤드 SHA가 후보 source와 같음을 영수증으로 확인했습니다. 후보는 `scripts/package-release.sh` 한 번으로 만들었고 `scripts/verify-candidate.sh`를 제작 때와 이 묶음을 만들 때 두 번 통과했습니다.

## 입력

Todo `ee66e152`와 NIA `a49ed253`을 행마다 새 clone으로 받았고 Gradle user home은 비어 있는 상태(cold Gradle cache)에서 시작했습니다. AVD `Runstir228a19_cli35`와 그 안에 설치된 두 앱은 alpha.19 입력을 재사용했고, 후보 해시가 alpha.19와 다름을 기록합니다. **Emulator는 수집기가 -no-window로 먼저 켰으며 제품 cold boot 증거가 아닙니다.**

## 결과

| 앱 | GUI |
| --- | --- |
| Todo `:app` debug | 처음 환경 확인은 Gradle wrapper 부재로 기기·모듈 칸이 비활성, 준비 승인 뒤 "직접 준비가 필요합니다", 수동 gradlew 실행 뒤 `:app` debug가 열림. build는 앱을 설치하지 않음, 실행 PID 3897, 종료가 앱 중지와 claim 해제를 보고하고 Emulator 보존, 14초 동안 PID 없음 |
| NIA `:app` demoDebug | 같은 흐름, 모듈과 변형을 직접 선택. build는 앱을 설치하지 않음, 실행 PID 4221, 종료 항목 같음, 25초 동안 PID 없음(alpha.19의 PID 재출현은 보이지 않음) |

화면 이미지는 이번에 보존하지 않았고 관측 노트(텍스트)가 원본입니다. 이 한계 때문에 첫 화면 판정은 노트 기준입니다.

**#430 재현.** HOME을 분리해 이름을 읽지 못하게 만든 -no-window Emulator가 떠 있을 때 Todo up이 약 30초 뒤 같은 메시지로 실패했습니다(launcher가 AVD 준비 전에 종료). 제품이 띄운 launcher는 2초 보이다 사라졌고, 먼저 켠 Emulator는 실패 뒤 표본 끝까지 약 4.9분(296초) 살아 있었고 그 뒤 ps로도 확인했습니다(자식 행 310개 모두 확인, 마지막에 adb 기기로 남음). 표본 필터가 Emulator 본체 이름을 놓쳐 본체 생존은 자식 행과 마지막 ps로 보정했습니다. 제품이 소유하지 않은 Emulator를 멈춘 증거는 없고, alpha.19의 종료 원인은 이 관측으로 가리지 못했습니다(수집 세션 중단은 추측일 뿐 확인하지 못했습니다).

## 판정

현재 결과는 pass 2개, inconclusive 1개, unverified 48개입니다. pass는 AC05 GUI 두 행이고, inconclusive는 AC03 Todo입니다(실패 직후 down과 다음 up은 이번에 실행하지 않았습니다). 나머지 요구는 새 후보에서 아직 보지 않아 unverified입니다. 이전 후보의 결과는 승계하지 않았습니다. AC15와 AC17은 후보 고정과 이력 보존 기준을 같은 방식으로 따랐고, 공동 출시 판정은 unsigned 배포 제한 때문에 blocked입니다.
