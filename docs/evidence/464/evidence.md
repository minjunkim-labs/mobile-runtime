# #464 환경 설치 원클릭 화면 증거

기준: origin/main efde228 위의 이 브랜치. Mac: macOS 27, Xcode 27.2.
GUI는 `.build/out/Products/Debug/Runstir`를 직접 실행하고 System Events(Cmd-O, Cmd-R, Tab)로 조작했다. 프로젝트 창에는 Tab·Cmd-R만 보냈고 Space·Return은 보내지 않았다. `계획 승인하고 준비`는 누르지 않았다.
대상은 `validation/expo-462-sdk58-20261210/prebuilt`의 APFS 복사본(`<scratch>/prebuilt`)이다. 원본과 사용자 프로젝트는 건드리지 않았다.
글의 경로 앞부분은 `<scratch>`(= `/Volumes/P41_USB4/Developer/worktrees/claude/.scratch-464`)로 바꿨다. 화면(PNG)에는 이 scratch 경로가 그대로 보인다. 사용자 이름·홈 경로·UDID는 들어 있지 않다.

## #481이 이미 한 것과 이 PR이 더한 것

#481(프로젝트 창)에 이미 있던 것: `환경 준비 계획` 영역, 정확한 plan-id 승인(`계획 승인하고 준비`), 승인과 따로 켜는 `저장소 스크립트 실행 허용`, 맨 위 `다시 확인`, 단계를 `id [kind] → target`으로 나열하는 목록. 승인한 plan-id만 실행하고 바뀐 계획은 재승인을 요구하는 판단은 Core(`PreparationExecution`)에 이미 있었다.

이 PR이 더한 것:
- `EnvironmentKit/EnvironmentInstallPlan`: 계획을 "승인하면 설치할 도구(패키지·버전·설치 위치)", "승인하면 맞출 의존성", "승인에 들어가지 않는 사람 단계"로 나누는 판단. `approvalScope`는 `PreparationExecution`이 승인 뒤 실행하는 단계(`install`·`align`)와 같은 필터다. 사람 단계 종류: 저장소 스크립트 실행 허용(align이 있을 때), 라이선스 동의(`license`), 관리자 권한·쓰기 권한(`permission`), 실행 환경 신뢰(`trust`), 직접 준비(그 밖).
- 프로젝트 창: 위 세 묶음을 아이콘과 글로 나눠 보인다(색만으로 구분하지 않음). 승인 버튼 옆에 승인 범위 문장(`GUIText.approvalScope`)을 보인다. 사람 단계 뒤에 `직접 할 단계를 마친 뒤 다시 확인` 버튼(`project.plan.recheck`)을 둔다.
- 승인할 단계(install·align)가 없는 계획에서는 `계획 승인하고 준비`를 숨긴다. 그런 계획의 승인은 `PreparationExecution`에서 아무것도 실행하지 않고 `waiting-manual`로 끝났다(빈 동작).

## 완료 기준 2: 승인한 범위를 넘는 변경이 없다는 확인

Core 테스트 `Tests/EnvironmentKitTests/EnvironmentInstallPlanTests.swift`(fixture 러너, 네트워크·실제 설치 없음):

| 테스트 | 확인한 것 |
|---|---|
| `grouping` | install·align만 승인 범위다. 사람 단계 id는 승인 범위와 겹치지 않는다. align이 있을 때만 저장소 스크립트 실행 허용 단계가 붙는다. 사람 단계만 있는 계획은 승인할 수 없다 |
| `samePlan` | 같은 프로젝트를 두 번 계획하면 plan-id와 나눈 결과가 같다. 계획만으로 다운로드 0회, 설치 폴더 없음 |
| `approvedScope` | plan-id를 승인하면 완료 단계 ⊆ 승인 범위, 다운로드 수 = 승인한 설치 수, 설치 폴더에는 `node`만, `.nvmrc`·전역 선택 파일·기존 설치는 그대로 |
| `changedPlan` | 계획 뒤 `package.json`을 바꾸고 옛 plan-id로 실행하면 `needs-approval`, 완료 0, 다운로드 0, 설치 폴더 없음. 새 계획의 plan-id는 다르다 |

결과: `swift test --filter "EnvironmentInstallPlanTests|ProjectReadinessTests|GUITextTests"` → `Test run with 18 tests in 3 suites passed`. 전체 게이트 결과는 PR 본문에 적었다.

GUI 쪽: 세 번의 GUI 실행 뒤에도 `MISE_DATA_DIR`(`<scratch>/mise-store`)는 비어 있었다(`ls -A` 0줄). 계획 확인만으로는 아무것도 설치되지 않았다.

## 완료 기준 1: 새 Mac·깨끗한 환경 설치 기록

`없음: 이 Mac에는 아무것도 설치하지 않는다는 작업 규칙 때문에 승인·설치를 하지 않았다. 새 Mac이나 깨끗한 계정이 필요하다.`

대신 도구가 없는 환경을 흉내 낸 계획 화면을 기록했다: `PATH=/usr/bin:/bin:/usr/sbin:/sbin`, `MISE_DATA_DIR=<scratch>/mise-store`(설치 위치를 scratch로 돌려 둠).

CLI: `env PATH=/usr/bin:/bin:/usr/sbin:/sbin MISE_DATA_DIR=<scratch>/mise-store mobile setup --plan --json --project <scratch>/prebuilt` → 종료 코드 0, `needs-approval`, plan-id `da2ea81ac8a1a8b12c50f9b93077e34b101a5dd6529a3b05c9cba764ec2c0d1a`.

| 단계 | kind | 화면의 묶음 |
|---|---|---|
| tools.00.mise | install | 승인하면 설치할 도구 (tools.mise 2026.10.7 → `<scratch>/mise-store/manager/2026.10.7`) |
| tools.node | install | 승인하면 설치할 도구 (22.23.2 → `<scratch>/mise-store/installs/node/22.23.2`) |
| tools.ruby | install | 승인하면 설치할 도구 (3.2.2 → `<scratch>/mise-store/installs/ruby/3.2.2`) |
| android.tools.reinspect, ios.tools.reinspect, ios.xcode.version, tools.java | provider | 직접 할 단계 · 직접 준비 |
| dependencies.node, dependencies.pods | migration | 직접 할 단계 · 직접 준비 |

GUI(같은 환경 변수로 실행, 폴더 열기 뒤 Cmd-R):
- 01-opened.png: 열기만 했을 때 `플랫폼 선택이 필요합니다.`(계획 없음, 변경 없음).
- 02-plan.png: `환경이 요구 사항과 다릅니다. 변경 계획 3개를 확인하고 승인하세요.`, `실행` 비활성, plan-id `da2ea81a…`(CLI와 같음), `승인하면 설치할 도구 3개`(버전·설치 위치·Core 안내), `직접 할 단계 6개 · 승인에 포함되지 않습니다`.
- 화면 아래쪽(승인 범위 문장·`계획 승인하고 준비`·`직접 할 단계를 마친 뒤 다시 확인`)은 창 높이를 넘어 화면으로 잡지 못했다(AX `AXScrollToVisible`과 스크롤 막대 값 설정이 듣지 않았다). 접근성 트리 `ax-plan.txt`에 그 글과 버튼이 있다: `승인하면 plan-id da2ea81ac8a1의 도구 3개 설치만 합니다. …`.

이 표본에는 align·license·permission 단계가 없다. 그래서 저장소 스크립트 실행 허용·라이선스 동의·관리자 권한 묶음의 GUI 화면은 `없음: 이 표본에 해당 단계 없음`이고, Core `grouping` 테스트로만 확인했다.

## CLI와 GUI의 같은 계획

| 출처 | plan-id | 단계 |
|---|---|---|
| CLI `mobile setup --plan --json` | da2ea81ac8a1a8b12c50f9b93077e34b101a5dd6529a3b05c9cba764ec2c0d1a | install 3, provider 4, migration 2 |
| GUI 접근성 트리 `승인 대상 plan-id:` | da2ea81ac8a1a8b12c50f9b93077e34b101a5dd6529a3b05c9cba764ec2c0d1a | 설치할 도구 3개, 직접 할 단계 6개 |

## 완료 기준 3: 접근성(VoiceOver·키보드)

`없음: VoiceOver 미확인(소유자 확인 대기)`. 그래서 PR은 `Refs #464`다.

접근성 트리 확인(VoiceOver 낭독 아님): `ax-plan.txt`(AXUIElement API로 읽은 계획 창), Tab 순서는 `tab-order.txt`.
- 이름: 묶음 제목은 heading(`승인하면 설치할 도구 3개`, `직접 할 단계 6개 · 승인에 포함되지 않습니다`). 도구 한 줄은 하나의 요소로 합쳐져 `tools.node 22.23.2, 설치 위치: …, <Core 안내>`로 읽힌다. 사람 단계 한 줄은 `직접 준비 · <id>, <할 일>, <Core 안내>[, 명령: …]`. 두 `다시 확인`은 이름이 다르다: 맨 위 `다시 확인`, 계획 안 `직접 할 단계를 마친 뒤 다시 확인`(`project.plan.recheck`).
- 첫 초점: Cmd-R로 계획이 나온 뒤 `계획 승인하고 준비`(`ProjectView.inspect`의 `needsChange → .approve`). 누르지 않았다.
- Tab 순서(tab-order.txt): 계획 승인하고 준비 → 세부 선택 → 앱 → 플랫폼 → Metro 포트 → 미리 준비한 의존성 사용 → 저장소 스크립트 실행 허용 → 빌드만 하기 → 환경 확인 상세 → (창 처음으로) 다시 확인 → 종료 → 직접 할 단계를 마친 뒤 다시 확인 → 검사 근거 → 계획 승인하고 준비. `실행`은 비활성이라 건너뛴다.
- 한계: 초점이 창 아래쪽 버튼에 있어도 스크롤이 따라가지 않았다(위 화면 기록). #481부터 있던 ScrollView 동작이며 이 PR에서 바꾸지 않았다.

## 게이트

`python3 -I .baseline/baseline.py run check|build|test` 결과는 PR 본문에 적었다.
