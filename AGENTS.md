# Runstir

프로필: 1인

재현 가능한 모바일 개발 런타임(`mobile` CLI와 macOS GUI). North Star: `git clone → mobile up`.
현재 상태는 [README](README.md)의 Status와 `GLOSSARY.md`·`docs/adr/`가 기준이다.

## 명령

모든 에이전트와 사람이 같은 명령을 쓴다. `python3 -I .baseline/baseline.py run test`처럼 부른다. 이 칸은 `.baseline/commands.json`과 같아야 한다. 없는 칸은 `N/A: <이유>`다.

- setup: `swift package resolve --force-resolved-versions`
- check: `sh -c 'python3 -B -m unittest discover -s scripts/source-only -p "test_*.py" && python3 -B scripts/test-release-input.py'`
- test: `swift test --force-resolved-versions -Xswiftc -warnings-as-errors`
- build: `swift build --force-resolved-versions -Xswiftc -warnings-as-errors`

CI 전체(`.github/workflows/ci.yml`)는 위에 더해 actionlint·shellcheck, `scripts/verify-*-input.py`, release 패키지 검증, Linux Core 컴파일을 돌린다.

## 길잡이

| 경로 | 무엇 |
| --- | --- |
| `Sources/` | Core(플랫폼 독립), EnvironmentKit(CLI·GUI 공통 판단), SimulatorKit·AndroidKit, `mobile` CLI, RunstirGUI |
| `Tests/` | Swift 테스트와 fixture |
| `scripts/` | 패키징·검증 스크립트. `scripts/source-only/`는 합성 테스트 |
| `GLOSSARY.md`, `docs/adr/` | 도메인 용어와 결정. [도메인 읽기](docs/agents/domain.md) |
| `docs/agents/` | [개발 절차](docs/agents/development.md)(작업 진입), [리뷰 절차](docs/agents/review.md)(CI·병합), [이슈 추적](docs/agents/issue-tracker.md), [라벨](docs/agents/triage-labels.md) |
| `.mise.toml` | 툴체인 판. `run`이 이 판(Python)으로 돈다. Swift·Xcode는 mise 밖이다. CI는 `macos-26` runner image의 기본 Xcode, Linux Core 컴파일은 `ci.yml`이 digest로 고정한 `swift` Docker image를 쓴다. 로컬은 Xcode를 App Store나 developer.apple.com에서 설치한다 |
| `docs/REPOSITORY_SETUP.md` | GitHub 설정 기대값과 감사 방법 |
| `REVIEW.md` | 리뷰 기준. 리뷰할 때만 읽는다. 상세 규칙은 `docs/coding-standards.md` |

이 파일이 에이전트 공통 지침이다. `CLAUDE.md`는 이 파일을 불러오는 `@AGENTS.md` 한 줄이다. 도구별 지침은 그 밖에 두지 않는다. 이슈는 GitHub Issues(`minjunkim-labs/mobile-runtime`)를 `gh`로 다룬다.

## 병합

- 상시 지시: 문서·쉬움 PR은 리뷰가 끝나면 `python3 -I .baseline/baseline.py enqueue <PR> <리뷰한 head>`로 머지 큐에 넣는다. 소유자가 끄려면 이 줄을 지운다.

<!-- baseline:start -->
## 작업 방식

- 규칙은 repo-baseline의 [POLICY.md](https://github.com/minjunkim-labs/repo-baseline/blob/main/POLICY.md)다. 이 블록은 그 요약이다.
- 시작 전에 열린 PR과 Issue에서 같은 일을 찾는다. 있으면 그 PR을 잇거나 소유자에게 묻는다.
- 시작 전에 완료 기준을 정해 PR 본문 Summary에 쓴다. 완료 주장은 명령의 실제 출력이다.
- 리뷰 등급은 셋이다(POLICY §3).
  - 문서: 필수 CI만 본다.
  - 쉬움: 마크업 문서·바이너리·생성 파일뿐인 PR이다. 구현 대화를 물려받지 않는 하위 에이전트가 한 번 리뷰한다. 코드·설정·지침 파일을 바꾸면 어려움이다. 단 태그와 바이트가 같은 upgrade PR은 POLICY §3 예외로 쉬움이다.
  - 어려움: 아래 절차대로 고른, 구현 대화를 물려받지 않는 새 세션 하나가 Spec·Standards와 보안 관점을 본 뒤 소유자가 병합한다.
- 외부 리뷰 마무리까지가 PR을 연 세션의 일이다.
  - 어려움 PR은 push 뒤 리뷰 봇에 리뷰를 한 번 요청한다(방법은 POLICY §3. 2라운드부터는 다시 요청하지 않는다).
  - 리뷰어가 구현자와 같은 모델 패밀리일 때만 다른 모델 패밀리 리뷰 앱을 POLICY §3 우선순위에서 남은 첫 앱으로 PR마다 한 번 `baseline.py cross-review`로 부른다(head가 바뀌어도 다시 부르지 않는다).
  - push 10~15분 뒤 `review-status <PR>`로 봇 리뷰와 열린 스레드를 본다. 리뷰어가 판정하지 않은 지적마다 판정해 `review-report`로 답한다. Review 칸은 손으로 쓰지 않는다.
  - `review-status`가 "병합 준비: 예"를 낼 때만 "병합 준비"라고 보고한다. "소유자 판단 대기"면 그대로 보고한다. 봇이 실패하거나 15분(리뷰 앱은 30분) 넘게 안 끝나면 기다리지 않는다(POLICY §3).
- 사람이 연 세션은 조율한다. 설계·구현·수정·리뷰는 하위 에이전트·새 세션·headless 실행으로 띄우고, 판정·보고와 기계적 작업만 직접 한다(POLICY §3).
  - 어려움 리뷰어 선택: 층 표의 도구 우선순위에서 구현자 패밀리가 아닌 첫 도구로 띄운다. 도구를 쓸 수 없거나 층 표의 모델 층이 바닥보다 낮으면 다음 도구로 간다. 다른 패밀리 도구가 모두 안 되거나, 층 표 또는 도구 우선순위가 없거나, 세션에서 다른 회사 도구를 실행할 수 없으면 같은 패밀리 리뷰어를 띄운다.
  - headless 리뷰 제한: 60분 제한을 건다. 제한에 걸리거나 보고 없이 끝나면, 어려움에서 다른 패밀리 도구를 쓴 경우에는 다음 도구로 간다. 쉬움 리뷰어와 같은 패밀리의 어려움 리뷰어는 이때 한 번 다시 띄운다.
  - 모델·effort 지정: POLICY §3의 모델 층과 effort를 사용자 전역 지시가 가리키는 층 표로 실제 모델과 effort로 바꿔 둘 다 명시한다. 층 표가 있고 모델을 바꿀 수 있으면 물려받기에 맡기지 않는다. 표가 없으면 부른 세션의 모델을 물려받는다. 모델이나 effort를 층 표대로 정할 수 없으면 정할 수 있는 값을 쓰고 실제 모델과 effort를 보고에 적는다.
  - 커밋 trailer와 바닥: 커밋 trailer는 프롬프트에 붙이지 않는다(띄운 에이전트가 자기 실제 모델 이름으로 쓴다). 층은 내리지 않는다. 실제 모델 층이나 effort가 리뷰 바닥보다 낮으면 리뷰하지 않고 사람에게 알린다.
- `grill-with-docs`, `wayfinder`, `to-spec`, `to-tickets`는 `/이름`으로 부르는 스킬이다. 무엇을 만들고 무엇이라 부를지 정할 일이 크면 이름을 대어 권하고, 사용자가 맡기면 `SKILL.md`를 읽고 진행한다.
- 이 블록은 repo-baseline이 관리한다. 고치지 않는다. 블록 밖은 프로젝트가 쓴다.

## 하지 않는 것

- 비밀값(`.env*`, 키, 토큰)을 읽거나 커밋하지 않는다. 커밋됐으면 먼저 키를 폐기한다.
- `main`에 직접 push하지 않는다. `enqueue`를 거치지 않고 병합하지 않는다.
- 우선순위·일정·내부 판단과 취약점 설명을 공개 Issue·PR·커밋에 쓰지 않는다.
- 브랜치 보호·저장소 설정·CI workflow를 사람 승인 없이 바꾸지 않는다.
<!-- baseline:end -->
