# ADR-0013: Android 활성 실행은 소유 자원만 역순 정리한다

- 상태: 채택
- 날짜: 2026-08-23
- 관련: [Android Emulator up·down 소유권 계약 확정](https://github.com/minjunkim-dev/mobile-runtime/issues/113) · [Private Android alpha runbook과 후보 SHA 검증](https://github.com/minjunkim-dev/mobile-runtime/issues/117) · PR [#124](https://github.com/minjunkim-dev/mobile-runtime/pull/124) · ADR-0007 · ADR-0010

Android provider는 프로젝트·플랫폼별 활성 실행 기록에 Emulator, Metro, `adb reverse`, 앱의 `started|reused` 또는 `created|reused` 상태를 자원 획득 즉시 원자적으로 남긴다. 같은 대상을 향한 반복 `up`은 기존 실행에 합류하되 소유권을 낮추지 않고, 다른 대상이나 동시 lifecycle 명령은 멈춘다. PID만 믿지 않고 AVD 이름·serial·프로젝트 anchor·현재 mapping·application ID처럼 자원별 identity를 다시 확인한 뒤, 이번 활성 실행이 만든 자원만 정리한다.

`up`은 `validate → dependencies → android.build`를 무부작용 prefix(예외: `node_modules`를 다시 만들기 전에 자기 Metro를 끈다, [ADR-0007](0007-down-and-metro-identity.md) 7번)로 끝낸 다음 Emulator, 앱 설치, Metro, reverse, launch를 진행한다. 실패하면 소유 자원을 역순으로 best-effort rollback하고, `down`도 같은 non-fail-fast 정리 job을 `app → adb.reverse → metro → emulator` 순서로 사용한다. 재사용한 자원과 identity를 확인할 수 없는 자원은 보존하며 uninstall, clear-data, AVD 생성·삭제, `SIGKILL`은 하지 않는다. 남은 기록은 후속 `down`이 재시도하고, 기록이 없으면 세계를 재추론하지 않고 할 일 없음으로 끝낸다.

이 결정은 실패한 `up`이 자원을 남기는 기존 iOS 계약보다 엄격하지만 ADR-0007을 바꾸지 않는다. Android의 정확한 소유 증거가 기존 iOS의 Metro 정체성·설치 기록과 다르므로 공통 provider abstraction도 아직 만들지 않는다. lifecycle 계약은 Core의 CLI 출력과 향후 SwiftUI macOS 앱 표현 양쪽에서 사용할 수 있도록 UI와 분리하되, Private Phase 4A의 납품 범위는 CLI Android provider까지다.

## SDK root 실패 분류 (#265, 2026-10-15)

SDK root 선언 누락과 선언 간 충돌은 사용자 환경의 도메인 실패다. `up`·Android rollback·`down`은 같은 원인과 remediation을 보고하며 exit 1을 사용한다. SDK root를 정하지 못해 소유권을 관측하지 못한 정리 항목은 `unknown`으로 남긴다. 해당 자원과 소유 기록을 보존한다. SDK root 없이도 안전하게 확인할 수 있는 자원은 기존 best-effort 정리를 계속한다. 실제 도구 실행·기록 장애가 함께 있으면 exit 2를 유지한다. 취소는 exit 130을 유지한다. rollback은 원래 `up` 실패를 보존하며 종료 코드만 기존 우선순위에 따라 올릴 수 있다.

## 남은 앱 claim 정리 (#361, 2026-11-01)

claim은 이 프로젝트의 Runstir 실행이 그 기기에 남긴 앱을 뜻한다. `down`이 그 앱의 force-stop과 중지를 관측하면 실행은 끝난다. Emulator를 보존해도 그 기기의 claim을 해제한다. 중지를 관측하지 못하면 claim을 보존하고 `android.claim` 항목에 이유를 남긴다. 그 뒤 OS나 앱 자신이 프로세스를 다시 띄워도 Runstir 실행이 아니다. 재시작을 막거나 감시하지 않는다. active run 기록이 없어도 claim 파일은 소유 기록이다. 소유 프로젝트의 `down`은 기기 lease를 잡고 claim의 앱을 관측한다. 중지됐으면 claim을 해제한다. 실행 중이면 AVD와 serial 대응을 확인한 뒤 그 application ID만 force-stop하고, 중지를 관측하면 해제한다. 관측할 수 없으면 claim을 보존하고 AVD를 켠 뒤 다시 `down`하라고 안내한다. 다른 프로젝트의 claim과 claim 없는 reservation은 바꾸지 않는다. 다른 프로젝트의 `up`이 남은 claim 때문에 거부되면 owner 프로젝트와 `mobile down --platform android`를 안내한다. 기록이 없을 때 세계를 재추론하지 않는다는 원칙과 충돌하지 않는다. claim 파일 자체가 기록이다.

## 기기에 닿지 않은 up의 reservation (#373, 2026-11-02)

`up`은 단계 전에 기기 reservation을 쓴다. 이때 그 기기에 있던 이 프로젝트의 reservation을 대체한다. `up`이 빌드된 제품 없이 끝나면 fail-fast pipeline이 런타임 단계를 하나도 실행하지 않은 것이다. 이때 `up`은 대체한 reservation을 되돌린다. 이전 claim이 있으면 다시 쓰고, 없으면 파일을 지운다. 빌드 중 취소와 빌드 실패가 여기에 해당한다. 기기에 닿은 뒤의 실패와 강제 종료가 남긴 claim 없는 reservation은 그대로 보존한다. 소유 프로젝트의 `down`은 여전히 그것을 바꾸지 않는다. 다른 프로젝트의 Android `up`이 이 reservation 때문에 거부되면 owner 프로젝트에서 그 AVD를 지정한 `mobile up --platform android --device <AVD>`을 다시 실행해 결과를 기록하고 `mobile down --platform android`을 실행하라고 안내한다. iOS reservation은 바꾸지 않는다(2027-01-02에 바꿨다. 아래 「iOS reservation」).

## AVD 이름을 읽지 못한 다른 Emulator (#383, 2026-11-24)

`up`은 `adb -s <serial> emu avd name`에 답하지 않거나 시간 안에 답하지 않는 Emulator를 대상 AVD 선택에서 뺀다. 다른 HOME·사용자가 띄워 console 인증 token이 다른 Emulator, 부팅 중이거나 `offline`인 Emulator가 여기에 해당한다. 그런 Emulator 하나 때문에 `up` 전체를 멈추지 않는다. 그 Emulator는 재사용하지 않고 소유 기록에도 넣지 않는다. 그 Emulator가 대상 AVD를 이미 잡고 있을 수 있다. `up`이 Emulator를 새로 띄우면 launcher PID와 `started`를 먼저 기록하고, serial은 준비된 뒤에 기록한다. launcher를 띄우기 전에 이미 있던 serial은 나중에 이름이 읽혀도 그 serial로 받아들이지 않는다. 매 준비 확인에서는 Runstir가 시작한 launcher가 살아 있는지 `ps -p`로 본다. launcher가 끝났거나 살아 있는지 확인하지 못하면 serial을 기록하지 않고 즉시 실패한다. 이때 남은 PID만 있는 기록은 기존 `down` 규칙이 다룬다. 실패 문구는 이름을 읽지 못한 serial을 함께 보고한다. ADR-0043과 같은 기준이다. 앱 파일 작업의 부팅 후보 규칙(ADR-0043)은 바꾸지 않는다.

## serial 없이 끝난 launcher (#417, 2026-11-27)

`up`이 띄운 launcher가 준비 전에 끝나면 active-run 기록에 serial 없이 launcher PID와 `started`만 남는다. serial은 Emulator가 준비된 뒤에 기록하므로, 이 기록에서 소유한 Emulator가 있었다고 볼 근거는 PID뿐이다. `down`과 `up`의 rollback은 그 PID를 `ps -p`로 본다. PID가 없으면 소유한 Emulator는 존재하지 않는다. 이 항목은 `skipped`이고 `ownedRuntimeStopped`는 true다. 기록의 기기를 지운다. 살아 있는 PID나 확인하지 못한 관측은 지금처럼 `unknown`으로 보존한다. 어느 쪽에서도 신호를 보내지 않는다. 재사용된 PID는 살아 있는 것으로 보이므로 보존하는 쪽으로만 틀린다.

`up`이 빌드된 제품은 있으나 기기 단계가 기기를 넘기지 못했고, rollback이 소유한 Emulator의 부재를 확인했다면 이 `up`은 기기에 아무것도 남기지 않았다. 설치도 새 claim도 없다. 이때 `up`은 대체한 reservation을 위 규칙대로 되돌린다. 이전 claim이 있으면 그것을 다시 쓴다. serial 없이 끝난 launcher가 대표 경우이고, 기록된 소유 Emulator가 이미 꺼져 있던 경우도 같다. 그 밖에 기기에 닿은 뒤의 실패가 남긴 claim 없는 reservation은 그대로 보존한다.

### 앞선 확인 불가가 남긴 reservation (#421)

앞선 `up`이나 `down`이 `ps`를 확인하지 못해 claim 없는 reservation과 기록을 보존했고, 같은 프로젝트의 다음 `up`이 기기 단계에서 실패한 뒤 rollback이 소유 Emulator의 부재를 확인해 기록 전체를 정리하면 기록이 지워진다. 그 `up`이 띄운 launcher가 serial 전에 끝난 경우도, 앞선 기록의 불완전한 identity 때문에 실패한 경우도 같다. 이때 되돌릴 "이전" reservation이 claim 없는 것이면 다시 쓰지 않고 지운다. 기록이 사라진 뒤에는 `down`이 기기를 찾지 못하고 `leases.claims`도 claim 없는 reservation을 나열하지 않아 풀 방법이 없기 때문이다. 조건은 rollback이 소유 Emulator의 부재를 확인했고, 기록 전체를 정리했고(`androidRequiresTeardown`이 false), rollback 항목이 모두 `stopped`나 `skipped`일 때뿐이다. 통과한 `down`의 규칙과 같다. 기록이 선택한 기기와 다른 AVD를 가리키는 `up`은 `runAndroidUp`의 사전 검사에서 어떤 단계도 돌기 전에 실패해 이 rollback에 닿지 않고 기록과 reservation을 그대로 둔다. 이전 claim은 이 경우에도 다시 쓴다. 기기를 찾는 `leases.claims` 경로가 남아 있기 때문이다.

## iOS reservation (2027-01-02)

Mac 확인에서 실패한 iOS `up`의 claim 없는 reservation이 `down`으로 풀리지 않았다. 소유자가 고치기로 했다. 위 #373의 규칙 가운데 iOS에 관한 두 가지를 바꾼다.

- **실패한 `up`:** iOS `up`도 빌드된 제품 없이 끝나면 대체한 reservation을 되돌린다. 앱을 바꾸는 단계는 빌드 뒤의 설치와 실행뿐이다. 그 전에는 시뮬레이터를 켜기만 한다. 전에는 이때 이전 claim도 잃었다.
- **`down`:** 강제 종료나 기록 실패가 남긴 claim 없는 reservation은 소유 프로젝트의 iOS `down`이 푼다. 기기 lease를 잡고 그 시뮬레이터에서 켜진 앱을 본다. 예약은 앱 이름을 남기지 않고, 설치 기록은 같은 워크스페이스의 다른 앱 것일 수 있다. 그래서 Apple 앱 말고 켜진 앱이 하나도 없을 때만 푼다. 꺼졌거나 지워진 시뮬레이터에는 켜진 앱이 없다. 앱이 켜져 있거나 관측할 수 없으면 `ios.reservation` 항목에 이유를 남기고 보존한다. 기록된 앱 말고는 끄지 않는다.

다른 프로젝트의 iOS `up`이 이 reservation 때문에 거부되면 owner 프로젝트와 `mobile down --platform ios`를 안내한다. Android의 규칙은 바꾸지 않는다.
