# GitHub 저장소 설정

대상은 `minjunkim-labs/mobile-runtime` / repository ID `1332714423` / public / `main`이다.
GitHub 품질 운영은 1인 개발 기준이다. 로컬 절차는 [리뷰 문서](agents/review.md)를 따른다.

## 기준선과 서버 검증

[repository-settings.json](../.github/repository-settings.json)은 기대값이다. GitHub가 자동 적용하는 파일이 아니다.
감사와 적용은 소유자가 자기 기기에서 `python3 -I .baseline/baseline.py github plan`·`apply`로 한다. 에이전트는 `apply`를 돌리지 않는다. 출력과 종료 코드는 repo-baseline [`github/README.md`](https://github.com/minjunkim-labs/repo-baseline/blob/main/github/README.md) 「plan과 apply」를 따른다.
CodeQL workflow는 경로와 active 상태만 본다. 분석 job이 빠져도 차이가 없다고 나올 수 있으니 스캔 범위의 증거로 쓰지 않는다.
기본 Actions token에 관리 권한을 추가하지 않는다.

## 공통 정책

| 항목 | 기준 |
| --- | --- |
| 병합 | Squash만, PR title/body, 작업 브랜치 자동 삭제·업데이트 제안 On |
| Allow auto-merge | Off. 병합은 리뷰한 head SHA를 지정해 머지 큐에 넣는다 |
| main 보호 | PR 필수·관리자 적용·선형 이력·대화 해결 On. `strict`는 끈다(머지 큐가 최신 base와 합쳐 다시 검사한다) |
| 승인 | GitHub 0명. 병합은 `AGENTS.md`의 병합 줄을 따른다. 되돌리기 어려움은 사람이 diff를 읽은 head에서 병합 |
| 필수 체크 | 판정 job `ci` 하나(GitHub Actions App `15368`). 값은 repo-baseline `github/README.md` 「저장소 설정 파일」을 따른다 |
| 머지 큐 | ruleset `merge-queue`: `main`, squash, `ALLGREEN`. `ci`는 `merge_group`에서도 돈다. 큐 실행은 macOS job을 건너뛴다. macOS job이 읽지 않는 경로만 바꾼 PR 실행도 건너뛴다 |
| force push·main 삭제 | Off |
| Actions | GitHub 공식과 `.github/repository-settings.json`의 `patterns_allowed`(`jdx/mise-action@*`)만, 전체 SHA 필수, 기본 token read, PR 생성·승인 Off |
| fork | 모든 외부 기여자 승인. Secret과 쓰기 token 분리 |
| 보안 | Dependency graph·Dependabot alerts/security updates·Secret scanning·Push protection On |
| version update | GitHub Actions 주간. Swift 패키지의 기존 lock과 제품 CI 유지 |
| Release | 미래 공개 Release immutability On. 기존 공개 파일 소급 변경 없음 |

## CodeQL

[advanced workflow](../.github/workflows/codeql.yml)는 Actions·Python·Ruby·Swift를 분석한다.
default setup은 `not-configured`로 둔다. 필수 체크 `ci`는 바꾸지 않는다. CodeQL은 검증 전 필수 체크에 추가하지 않는다.
같은 저장소 PR·main push·주간·수동 이벤트를 사용한다. fork PR 분석 job은 제외한다.
PR에서는 Swift를 분석하지 않는다. Swift 분석은 공유 macOS runner를 약 25분 점유하고 제품 CI와 macOS runner를 나눠 쓰기 때문이다.
main push의 Swift 분석은 `Sources/`·`Tests/`·`Package*.swift`·`Package.resolved`·CodeQL workflow가 바뀐 경우만 실행한다. diff를 읽지 못하면 Swift도 분석한다. 주간·수동 실행은 항상 Swift를 분석한다.
main push는 Swift 결과를 마지막으로 올린 main 커밋과 비교한다. 그래서 취소되거나 실행기를 받지 못한 분석은 다음 main push가 이어서 한다. 마지막 결과가 8일보다 오래됐으면(주간 실행이 빠졌으면) 바뀐 것이 없어도 분석한다.
PR의 code scanning은 main의 Swift 구성을 찾지 못했다는 안내를 보일 수 있다. 이 안내는 정상이다. Swift 경고는 병합 뒤 main 분석에서 확인한다.
CodeQL workflow의 Swift 단계나 `codeql-action` 판을 바꾸는 PR을 병합 전에 확인하려면 그 브랜치에서 CodeQL workflow를 수동 실행한다.
기본 권한은 `contents: read`다. 분석 job만 `security-events: write`를 사용한다. 언어를 고르는 job은 `security-events: read`를 사용한다. credential persistence는 Off다.

Swift는 기존 제품 CI와 같은 `macos-26` runner의 기본 toolchain을 사용한다. 잠근 의존성을 init 전에 준비하고 init 후 실제 Swift 빌드를 추적한다.
관측한 기존 runner image는 `20260907.0351.1`이며 [공식 목록](https://github.com/actions/runner-images/blob/macos-26-arm64/20260907.0351/images/macos/macos-26-arm64-Readme.md)의 기본 Xcode는 26.6이다.
[CodeQL 2.27.2 공지](https://github.blog/changelog/2026-10-09-codeql-2-27-2-improves-c-go-rust-and-javascript-analysis/#macos-27-compatibility)는 macOS 27 또는 Xcode 27에서 컴파일 추적을 지원하지 않는다고 명시한다.
실행 중 macOS/Xcode major를 확인한다. 미지원 조합이면 실패한다. 제품 SDK를 낮추거나 검사를 skip해서 성공으로 표시하지 않는다. 지원 공백이 생기면 Issue로 추적한다.

성공은 분석과 결과 게시를 뜻한다. 취약점 0건을 뜻하지 않는다. PR 변경분과 main 전체 분석의 경고를 구분한다.
경고는 현재 소스에서 검토한다. 확실한 결함은 직접 수정한다. 오탐은 근거를 기록한다. 경고를 자동 dismissal하지 않는다.

## 자체 리뷰와 배포 경계

2026-10-26부터 Bugbot 전용 파일·검사·실행 요구를 제거하고 자체 리뷰를 사용한다. 고유 기준은 코딩 규칙·리뷰 자료 선택 표에 보존한다. 서버 서비스·계정 연결은 변경하지 않는다.
Copilot MCP tools·PR 승인과 추가 자동 AI 리뷰를 켜지 않는다. ChatGPT/Codex Cloud 계정은 탐색하지 않는다.

기존 [Draft workflow](../.github/workflows/draft-release.yml)는 수동 입력·source SHA·main CI·checksum·미공개 상태를 검증한다. 그 workflow는 이 기준선 갱신에서 바꾸거나 실행하지 않는다.
공개·production 배포 job이 없으므로 사용하지 않는 release Environment를 만들지 않는다.
설정 적용·PR 검증·main 반영·Draft 실행·공개 배포를 각각 보고한다. 새 쓰기 권한은 사람이 최종 head를 승인한다.

## 설정 관측 기록

repo-baseline v2 코어(`.baseline/`)를 쓴다. 옮겨 온 이력은 git 이력과 [repo-baseline#71](https://github.com/minjunkim-labs/repo-baseline/issues/71)·[#194](https://github.com/minjunkim-labs/repo-baseline/issues/194)에 있다.

- 리뷰 기준은 루트 `REVIEW.md`, 에이전트 권한은 `.claude/settings.json`이다.
- 머지 큐 ruleset은 조직이 소유한 공개 저장소에서만 쓸 수 있다.
- `repository-settings.json`에는 저장소마다 다른 값(저장소 이름·ID, 필수 체크 `ci`, `patterns_allowed`, CodeQL advanced setup)만 두고, 공통값은 repo-baseline에서 받는다.
- 집계 job `All jobs`는 release 근거(`scripts/verify-release-evidence.py`)가 그 이름을 찾으므로 남긴다. 옛 이름은 `CI`이고, 이름을 바꾸기 전 실행도 근거로 쓸 수 있게 두 이름을 모두 받는다.
- 관측 기록은 감사 항목을 빼지 않는다. 실제 미지원·비해당을 감사에서 빼려면 repo-baseline `github/README.md`의 `exceptions` 형식과 사유·근거가 필요하다. release Environment는 「자체 리뷰와 배포 경계」, Swift CodeQL toolchain guard는 「CodeQL」 절에 있다.
