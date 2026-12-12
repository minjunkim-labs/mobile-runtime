# #458 기기 홈: 실행과 종료 — 증거

Refs #458. 2026-12-12에 이 Mac(macOS, Xcode 27.2, 기존 Simulator 13대와 기존 AVD 4개)에서 확인했습니다. 기기는 만들거나 지우지 않았습니다. 시작할 때 모든 Simulator와 Emulator는 꺼져 있었고, 끝날 때도 모두 꺼져 있었습니다(`booted simulators: 0`, `adb devices` 빈 목록).

실행 방법: `swift build --force-resolved-versions`로 만든 `.build/debug/Runstir`를 직접 띄우고, System Events 접근성 API(AXPress)로 버튼을 눌렀습니다. 화면은 창 단위 `screencapture -l <windowid>`로만 찍었습니다. CLI 판정은 같은 빌드의 `.build/debug/mobile devices --json --platform <ios|android>`로 같은 기기를 읽었습니다. 전체 기록은 `run.log`입니다(UUID는 `<UUID>`, AVD 폴더는 `<AVD_HOME>`으로 가렸습니다). 버튼 이름·도움말·결과 문구는 접근성 트리 확인(VoiceOver 낭독 아님)입니다.

## 1. iOS 실행·종료 (iPhone 18 Pro Max, 기존 Simulator)

| 단계 | GUI | CLI `devices --json` |
| --- | --- | --- |
| 전 | `01-home.png`: 종료됨, `iPhone 18 Pro Max 실행` 버튼 사용 가능 | `state: stopped`, `usage: free` |
| 실행 중 | 버튼 비활성, `iPhone 18 Pro Max 실행하는 중` | 3초 뒤 `state: running`, `usage: in-use, project: device-home, command: device start`(기기 홈의 임대가 CLI에도 보임) |
| 실행 결과(8초) | `03-ios-started.png`: `iPhone 18 Pro Max을(를) 실행했습니다.`, 포커스가 같은 행의 `종료` 버튼으로 돌아옴 | `state: running`, `usage: free`(claim을 남기지 않음) |
| 종료 결과 | `06-ios-stopped.png`: `iPhone 18 Pro Max을(를) 종료했습니다.`, 포커스는 `실행` 버튼 | `state: stopped`, `usage: free` |

## 2. Android 실행·종료 (Pixel_10_API_37_1_Play16k, 기존 AVD)

| 단계 | GUI | CLI |
| --- | --- | --- |
| 전 | 종료됨, `실행` 사용 가능 | `stopped`, `free` |
| 실행 | `emulator -avd <AVD>`를 띄우고 `sys.boot_completed`까지 기다림. 8초 뒤 `08-android-started.png`: `실행했습니다.`, 포커스는 `종료` | `running`, `free` |
| 종료 | `adb -s <serial> emu kill` 뒤 adb 목록에서 사라질 때까지 기다림. `09-android-stopped.png`: `종료했습니다.` | `stopped`, `free` |

## 3. 사용 중인 기기의 종료 거부

iPhone 18 Pro Max가 실행 중일 때, `lease-holder.py.txt`(테스트용 보유 프로세스)가 `mobile up`이 잡는 것과 같은 임대 파일(`~/Library/Caches/dev.runstir/leases/<FNV-1a(device:ios:<UDID>)>.lock`)에 배타 `flock`을 걸고 `LeaseOwner`(command `up`, project `/tmp/458/shop`)를 썼습니다. 실제 `mobile up`이 아니라 같은 잠금을 잡은 대역입니다. 프로세스가 끝나면 커널이 잠금을 풉니다.

- CLI: `usage: in-use, project: /tmp/458/shop, command: up, detail: up operation evidence-458 is running`.
- 새로고침 없이 GUI에서 `종료`를 누름(목록은 아직 사용 가능으로 보던 상태): Core의 `ResourceLeases.acquire`가 거부했습니다. `04-ios-stop-refused.png`: `iPhone 18 Pro Max을(를) 종료하지 않았습니다. shop의 up 작업이 사용 중입니다. 이유: held by up operation evidence-458 for /tmp/458/shop (pid …)`. 그 뒤에도 Simulator는 Booted였습니다(`still booted: 1`).
- 새로고침 뒤: 목록 판정(`DevicePowerJudgement`)이 버튼을 비활성으로 바꾸고 이유를 글로 보였습니다. `05-ios-held.png`: `사용 중: shop (실행). 다른 작업이 쓰는 기기라 종료할 수 없고 Runstir는 건드리지 않습니다. 이유: up operation evidence-458 is running`. 접근성 트리에서 버튼은 `disabled`, 도움말에 같은 이유가 있습니다.
- 보유 프로세스를 끝낸 뒤 새로고침하면 CLI는 `free`, GUI 종료는 성공했습니다(1절 마지막 줄).
- 이 Mac에 원래 있던 보유도 같은 방식으로 표시됐습니다: iPhone 17(다른 프로젝트 up의 결과 미확인 예약), iPhone 18 Pro(끝난 실행이 남긴 앱 claim). 두 기기 모두 `실행` 버튼이 비활성이고 소유 프로젝트와 이유가 글로 나왔습니다(`04-ios-stop-refused.png` 위쪽).

## 4. 실패를 성공으로 보이지 않음

첫 실행(run1)에서 iPhone Air를 골랐습니다. `xcrun simctl bootstatus <UDID> -b`가 이 Mac에서 `Data Migration Failed`로 끝났고(직접 실행해도 같았습니다), `up`과 같은 `bootSimulator` 판정이라 GUI는 `iPhone Air 실행에 실패했습니다. iPhone Air did not boot — Data Migration Failed`로 표시했습니다(`run1-ios-boot-failure.txt`). Simulator 자체는 Booted로 보였지만 성공으로 표시하지 않았습니다. 이 첫 실행은 스크립트 순서 오류로 거부 사례를 기록하지 못해, 2절·1절·3절은 iPhone 18 Pro Max로 다시 실행한 기록입니다. run1에서 켜진 iPhone Air는 GUI의 종료로 껐습니다.

## 5. 키보드·포커스·알림

- 각 행의 버튼은 `.focusable()`이라 Tab으로 갑니다. 버튼에서 위/아래 화살표는 행 사이를 움직입니다.
- 실행·종료가 끝나면 포커스가 누른 행의 버튼으로 돌아갑니다(위 표의 `FOCUSED`). 결과 문구는 `announceAfterFocus`로 알리고, 목록 다시 읽기는 알리지 않아 결과 알림을 끊지 않습니다.
- 진행 중에는 모든 버튼이 비활성입니다(창마다 작업 하나). 기기 홈 창에도 `GUIOperationSession`을 붙여, 진행 중 창 닫기·Runstir 종료 때 기존 시트가 나옵니다(`run-sheets.log`):
  - Pixel_10 실행 중 창 닫기 → `10-close-sheet.png`: `이 창에서 작업이 진행 중입니다.`, `작업 계속`을 눌러 창과 작업을 유지.
  - 같은 실행 중 Cmd-Q → `11-quit-sheet.png`: `1개 작업이 진행 중입니다.`, `Runstir — Pixel_10_API_37_1_Play16k 실행하는 중`, `작업 계속`으로 유지. 그 뒤 `실행했습니다.`
  - 작업이 없을 때 Cmd-Q → Runstir가 바로 끝남. Emulator는 계속 실행 중(`adb devices`에 `emulator-5554 device`, CLI `running`/`free`). 계약 §5대로 Runstir 종료가 기기를 끄지 않았습니다.
  - Runstir를 다시 띄워 이 세션이 시작하지 않은 실행 중 기기를 `종료` → `12-relaunch-stopped.png`: `종료했습니다.`, CLI `stopped`.
- 없음: `모두 취소 후 종료`로 기기 실행을 취소하는 경로의 실제 기록(취소 결과 문구는 `DevicePowerTextTests`가 확인).
- 알려진 한계(이 기록의 빌드): 실행·종료가 끝나기 전에 사이드바에서 다른 화면으로 옮기면, 결과 알림은 기기 화면으로 돌아와도 다시 말하지 않습니다. 결과 문구는 행에 남습니다. 리뷰에서 돌아올 때 한 번 알리도록 고쳤습니다. 고친 동작의 실제 GUI 기록은 없습니다.
- 상태는 아이콘과 글자(실행 중/종료됨, 손 아이콘+거부 이유, 체크/X/물음표 아이콘+결과 문장)로 보입니다.
- 없음: VoiceOver 미확인(소유자 확인 대기).

## 게이트

- `python3 -I .baseline/baseline.py run check` 종료 0.
- `python3 -I .baseline/baseline.py run test` 종료 0(경고를 오류로). 새 테스트: `DevicePowerJudgementTests`(Core), `DevicePowerTests`·`DevicePowerTextTests`(EnvironmentKit).
- `python3 -I .baseline/baseline.py run build` 종료 0, 경고 0.
