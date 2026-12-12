# #463 Expo managed prebuild 계획·승인·실행 증거

실행일 2026-12-11. Mac: macOS 27, Xcode 27.2, node 26.15.0, npm 11.21.3. 표본은 #462의 managed 표본(`expo-template-blank@58.0.38`, expo 58.1.2, `node_modules` 설치됨)을 `ditto`로 복사한 것이다. 원본은 바꾸지 않았다.

- 복사본 A: CLI로 실행했다(`<scratch>/A/managed`).
- 복사본 G: GUI로 실행했다(`<scratch2>/1`). 열기 대화상자의 「폴더로 이동」 칸에 한글 입력기 때문에 영문 경로를 칠 수 없어서, 숫자만으로 칠 수 있는 경로에 복사본을 두었다.
- 글 속 경로의 앞부분은 `<scratch>`·`<scratch2>`·`<tmp>`로 바꿨다. 화면(PNG)에는 `/Volumes/…`와 `/var/folders/…` 경로가 그대로 보인다. 사용자 이름은 들어 있지 않다.
- 빌드: A의 CLI 실행과 G의 CLI 계획은 커밋 `21e309c`의 `mobile`이다. GUI는 그 위에 `ExpoPrebuildExecution.isOffered`를 더한 빌드다(아래 「GUI에서 고친 것」). 두 빌드의 계획·실행 코드는 같다.

## 판단 함수 (CLI와 GUI가 공유)

`Sources/EnvironmentKit/ExpoPrebuildExecution.swift`의 `ExpoPrebuildExecution.run`이 계획·승인·실행·전후 차이를 모두 낸다. `mobile prebuild`(`Sources/mobile/Prebuild.swift`)와 GUI 프로젝트 창(`Sources/RunstirGUI/ExpoPrebuildView.swift`)이 이 함수를 부른다. GUI는 터미널 글을 읽지 않는다.

- 계획: 이 프로젝트에 설치된 `node_modules/.bin/expo`로 `prebuild --no-install`을 앱 폴더에서 실행한다. 만들 폴더는 `android/`, `ios/`, `.expo/`(Expo 로컬 캐시)다. 바뀔 수 있는 파일은 있는 것만 `app.json`, `package.json`, `.gitignore`다. 로컬 expo가 없으면 계획을 만들지 않는다(`waiting-manual`). 레지스트리에서 생성기를 받지 않는다.
- plan-id: 공개 계획(JSON)과, 앱 폴더 원본 파일의 비공개 digest로 만든다. 파일이 하나라도 바뀌면 plan-id가 바뀐다.
- 승인: setup과 같은 규칙이다. plan-id가 정확히 같아야 하고, 저장소 신뢰(`--trust-repository` / `저장소 스크립트 실행 허용`)는 따로 필요하다. 실행 직전에 폴더 lease를 잡고 다시 계획해 plan-id를 비교한다.
- 결과: 실행 전후 원본 파일 snapshot(`PreparationExecution.sourceFiles`, `node_modules`·`Pods`·`.git` 제외)의 차이를 상대 경로로 낸다. 계획 밖 변경(계획에 없는 파일의 추가·수정과 모든 삭제)은 `unplanned`로 따로 낸다. 실패·취소·계획 밖 변경이 있어도 아무것도 되돌리거나 지우지 않는다.
- `--no-install`을 쓴 까닭: #462 기록에서 `npx expo prebuild`의 CocoaPods 설치는 C 로케일에서 실패했는데도 exit 0이었다. Pods는 `mobile up`의 의존성 단계가 종료 상태와 로그를 갖고 설치한다.

## 완료 기준 1: 승인 없이 파일이 바뀌지 않는다는 Core 테스트

`Tests/EnvironmentKitTests/ExpoPrebuildExecutionTests.swift`

- `nothingChangesWithoutApproval`(4개 경우: 승인 없음, 계획만, 틀린 plan-id, 신뢰 없음): `.git`·`node_modules`까지 모든 항목의 바이트와 link를 실행 전후로 비교해 같고, runner에 명령이 하나도 가지 않는다.
- `staleApproval`: 계획 뒤 `app.json`을 바꾸고 옛 plan-id로 승인하면 거부하고, 명령이 가지 않고, 트리가 그대로다.
- 그 밖에: 승인 실행의 전후 차이(`approvedRun`), 계획 밖 변경과 빠진 폴더(`unplannedChanges`), 실패해도 남은 파일(`failedRun`), native 폴더가 있거나 로컬 expo가 없는 앱(`noPlan`), 같은 폴더의 같은 계획(`planContents`), 창이 prebuild를 보일지(`offered`).
- `swift test --filter ExpoPrebuildExecutionTests`: 8개 테스트 통과(신뢰 없음 등 4개 경우 포함).

실제 폴더에서도 확인했다(A, CLI):

| 명령 | exit | 결과 | 트리 |
|---|---|---|---|
| `mobile prebuild --project A --plan --json` | 0 | `needs-approval`, plan-id `78a587cd…` | 같음(`logs/A-tree-after-plan.txt`) |
| `mobile prebuild --project A --approve 0000 --non-interactive` | 1 | `needs-approval` | 같음 |
| `mobile prebuild --project A --approve 78a587cd… --non-interactive`(신뢰 없음) | 1 | `waiting-manual` | 같음(`logs/A-tree-after-refusals.txt`) |

트리는 `find . -path ./node_modules -prune -o -type f -o -type l | shasum -a 256`이다(`node_modules` 밖 13개 파일).

GUI(G): `계획 승인하고 prebuild 실행`을 저장소 신뢰 없이 누르면 `prebuild: 직접 준비가 필요합니다`가 보이고, 초점이 `저장소 스크립트 실행 허용`으로 간다(03-approve-without-trust.png, `logs/ax-notrust.txt`). 트리는 같다(`logs/G-tree-after-notrust.txt`).

## 완료 기준 2: 실제 prebuild 전후 diff와 실행 기록

A, CLI: `mobile prebuild --project A --approve 78a587cd… --trust-repository --json` → exit 0, 1.97초, `succeeded`(`logs/A-cli-run.json`, 진행 이벤트 `logs/A-cli-run.err`, expo 출력 `logs/A-expo-prebuild.log`).

- Core가 낸 차이: 파일 13개 → 110개. 새 파일 97개(`.expo/` 26, `android/` 53, `ios/` 18), 바뀐 파일 `app.json`·`package.json`, 지운 파일 없음, 계획 밖 변경 없음.
- 따로 잰 차이(`logs/A-tree-before.txt` ↔ `logs/A-tree-after-run.txt`, shasum): 같은 97개 추가, 같은 2개 수정, 삭제 없음. Core의 목록과 같다.
- 바뀐 내용은 #462 기록과 같다: `app.json`에 `ios.bundleIdentifier`·`android.package`(`com.anonymous.expotemplateblank`), `package.json`의 `ios`·`android` script가 `expo run:*`.
- 실행 뒤: `mobile prebuild --plan`은 `not-required`(exit 0). `mobile doctor --platform ios`는 `[✓] Project — Expo (React Native 0.88.2) at managed/`(exit 0, `logs/A-doctor-ios-after.out`).

G, GUI: 열면 `Expo prebuild` 영역과 `prebuild 계획 확인`이 보인다(01). 누르면 계획이 보이고 초점이 `계획 승인하고 prebuild 실행`으로 간다(02, `logs/ax-plan.txt`). 신뢰를 켜고 승인하면 `prebuild: 완료`, `실행 전 파일 13개, 실행 후 110개`, `새 파일: .expo/ 26개, android/ 53개, ios/ 18개`, `바뀐 파일: app.json, package.json`, `지운 파일: 없음`, `계획 밖 변경: 없음`, 로그 경로가 보인다(04, `logs/ax-after-run.txt`, `logs/G-expo-prebuild.log`). 창은 곧 환경을 다시 확인해 한 줄이 `직접 준비할 항목이 12개 있습니다…`로 바뀌었다(이제 native 폴더가 있어 setup 계획이 나온다).

## 완료 기준 3: 같은 입력의 CLI와 GUI 결과가 일치

- 같은 폴더(G)의 계획: `mobile prebuild --project <scratch2>/1 --plan --json`의 plan-id `464e22c1b423c42cb481ff9087fec4bd7c70fad5963231ced0ff95c040cb1ccf`(`logs/G-cli-plan.json`)와 GUI가 보인 plan-id(02, `logs/ax-plan.txt`)가 같다. 명령·만들 폴더·바뀔 파일도 같다.
- 같은 입력(같은 표본의 두 복사본)의 실행 결과: CLI(A)와 GUI(G)의 추가 97개·수정 2개·삭제 0개 목록이 상대 경로로 같다. 99개 파일의 내용 SHA-256도 모두 같다(차이 0개). 상태는 둘 다 `succeeded`/`완료`다.
- 한계: plan-id는 폴더 identity(경로·volume·inode)를 담으므로 복사본마다 다르다. 그래서 plan-id는 같은 폴더에서, 실행 결과는 두 복사본에서 비교했다.

## GUI에서 고친 것

처음 빌드는 doctor 보고서의 `project.detected` 경고로 prebuild 영역을 보였다. 실제 managed 앱은 플랫폼이 없어 `플랫폼 선택이 필요합니다`에서 doctor가 돌지 않았고, 영역이 나오지 않았다. 폴더만 읽는 Core 판단 `ExpoPrebuildExecution.isOffered(selection)`으로 바꾸고 테스트(`offered`)를 더했다.

## 접근성

접근성 트리 확인(VoiceOver 낭독 아님): `logs/ax-plan.txt`, `logs/ax-notrust.txt`, `logs/ax-after-run.txt`. 제목(heading) `Expo prebuild`·`prebuild 변경 계획`·`prebuild: <상태>`, 식별자 `prebuild.plan`·`prebuild.trust`·`prebuild.approve`. 초점은 계획 뒤 승인 단추, 신뢰 대기 뒤 신뢰 토글, 실행 뒤 창의 재확인 결과(`다시 확인`)로 옮겨졌다. 상태 바뀜은 `announceAfterFocus`로 알린다.
`없음: VoiceOver 미확인(소유자 확인 대기)`.

## 확인하지 못한 것

- `없음: 로컬 expo가 없는 실제 프로젝트` — Core 테스트(`noPlan`)로만 확인했다.
- `없음: 실행 중 취소의 실제 화면` — prebuild가 2초 안에 끝나 누를 틈이 없었다. 취소는 기존 창 세션(`session.start`)과 같은 경로를 탄다.
- `없음: prebuild 뒤 실제 build·launch` — 이 티켓 범위 밖이다. #462가 같은 표본의 prebuild 결과로 iOS·Android 실행을 기록했다.
- 정리: 복사본 A·G와 탐색용 복사본은 scratch에만 있다. 원본 표본은 바꾸지 않았다. GUI는 실행 뒤 종료했다. Simulator·Emulator는 쓰지 않았다.
