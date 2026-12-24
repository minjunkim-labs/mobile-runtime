# PR 품질 절차

로컬 구현 → 로컬 독립 리뷰 → 직접 수정 → 최종 CI → 병합이 기본 흐름이다.
자동 병합 PR은 `enqueue`로 병합하고, 소유자 병합 PR은 사람이 최종 head를 읽고 병합한다. 사람은 목표와 합격 기준을 정한다.
CI 성공은 티켓의 실제 측정이나 독립 리뷰를 대체하지 않는다. 리뷰 기준은 루트 [`REVIEW.md`](../../REVIEW.md)다.

## 구현과 리뷰

1. 최신 `origin/main`과 변경 범위를 기록한다. 티켓의 acceptance criteria를 확인한다.
2. 로컬 구현 에이전트가 필요한 변경을 구현한다. 영향받는 동작 검사를 실행한다.
3. 별도 컨텍스트의 로컬 리뷰 에이전트에게 base SHA, 변경 파일, acceptance criteria, 검증 결과를 전달한다. 리뷰 에이전트는 `REVIEW.md`와 거기서 고른 문서를 읽는다.
4. 리뷰 에이전트는 지적만 보고한다. 구현 세션이 지적을 판정하고 고쳐 커밋한다(repo-baseline `POLICY.md` §3). 각 에이전트의 파일 소유권을 구분한다. 다른 작업을 되돌리지 않는다.
5. 수정 후 영향받는 검사를 다시 실행한다. 고쳤으면 직전에 리뷰한 head 뒤의 변경만 다른 컨텍스트에서 `REVIEW.md`로 다시 본다(POLICY §3, 최대 3라운드). 최종 head의 필수 `ci` 성공을 확인한다. PR 본문의 Evidence·Merge Danger·Review를 갱신한다.

리뷰는 테스트가 요구 동작을 실행하는지 확인한다. fake가 실제 실패를 표현하는지 확인한다.
독립 리뷰를 실행할 수 없으면 그 한계를 PR에 기록한다.
리뷰 에이전트는 구현 세션의 모델을 물려받고 컨텍스트는 분리한다. 쓴 모델은 Review 칸에 기록한다.

## CI

필수 check 이름 `ci`는 `.github/workflows/ci.yml`의 판정 job이다. 모든 하위 job과 집계 job `All jobs`가 성공해야 `ci`가 성공한다. 예외로 머지 큐(`merge_group`)와, macOS job 둘이 읽지 않는 경로만 바꾼 PR에서는 `Select checks`가 두 job을 건너뛴다. 이때 `ci` 통과는 Swift 테스트와 패키지 검증을 뜻하지 않는다. `.github/repository-settings.json`이 `ci`를 필수 체크로 기록한다. `All jobs`는 release 근거가 찾는 이름이라 남긴다.

| 검사 | 확인하는 것 | 확인하지 않는 것 |
| --- | --- | --- |
| Select checks | 바뀐 경로를 보고 macOS job 둘을 돌릴지 정한다 | 코드 동작 |
| Repository hygiene | 라이선스, workflow, shell, `baseline.py check`·`budget`, source-only 합성 테스트(`run check`). 큐에서도 돈다 | 실제 ADB 자원과 provenance |
| test (macos-26) | `baseline.py check`·`budget`, source-only 합성 테스트(`run check`), 잠근 의존성, 경고 없는 빌드, Swift 동작, 실제 CLI 입력 계약 | 실제 모바일 첫 화면과 release 승인 |
| macOS release package | 별도 disposable build와 배포 archive의 리소스 독립성 | 공개 배포와 release 승인 |
| Linux Core compile | Apple 프레임워크 없는 Core 컴파일 | Linux 제품 지원 |

수동 `Simulator smoke` workflow는 필수 `ci`가 아니다. 실제 simctl 동작을 확인한다. 실행 시점은 `docs/ci-reproducibility.md`를 따른다.
source-only 테스트는 `test_*.py`를 자동 탐색한다. AST 검사는 정적 I/O 금지 제약에만 사용한다.
새 동작 검사는 interface를 실행한다. 기존 검사를 약화해서 CI를 통과시키지 않는다.
새 formatter 도입은 별도 변경으로 평가한다. 기존 전체 소스를 포맷하는 변경을 섞지 않는다.

## CI 실패 처리

담당 로컬 에이전트는 맡은 PR의 CI가 완료될 때까지 결과를 확인한다.

1. PR의 head·base SHA와 실패한 run·attempt를 기록한다. `gh run view <RUN_ID> --repo <OWNER/REPO> --log-failed`로 실패 로그를 확인한다.
2. 코드 결함과 인프라 장애를 구분한다. 가능한 실패는 로컬에서 재현한다. 재현하지 못한 범위는 기록한다.
3. 범위 안의 원인을 수정하고 관련 검사를 실행한다. 검사 삭제·skip·조건 완화로 실패를 숨기지 않는다. 같은 실패를 근거 없이 반복 재실행하지 않는다.
4. 수정 내용을 커밋·푸시한다. 새 head의 CI를 확인한다. 이전 커밋의 성공을 새 head의 근거로 사용하지 않는다.
5. 직전에 리뷰한 head 뒤의 변경을 별도 컨텍스트에서 `REVIEW.md`로 다시 검토한다. `REVIEW.md` 「민감한 파일」을 건드리면 보안 리뷰도 다시 한다.

접근 권한 부족이나 해결하지 못한 실패가 남으면 원인과 미확인 범위를 보고한다.

## PR 본문과 병합

`.github/pull_request_template.md`의 Summary, Evidence, Merge Danger, Review를 사용한다.
`등급:`에는 `python3 -I .baseline/baseline.py review-preflight <PR 번호나 URL>`이 출력한 등급(자동 병합, 소유자 병합)을 쓴다. 리뷰어는 등급을 올릴 수만 있다. `민감한 파일:`에는 `없음` 또는 건드린 경로를 쓴다. 기준은 repo-baseline `POLICY.md` §3·§4와 `REVIEW.md`다. 애매하면 소유자 병합이다.
Summary에는 변경 흐름을 보여주는 작은 도식을 둔다. Evidence에는 실제 명령과 결과를 둔다.
문서 변경이면 기존 규칙과 새 규칙을 비교한다. 실행하지 않은 검사를 성공으로 기록하지 않는다.

- 병합 조건은 repo-baseline `POLICY.md` §5와 `AGENTS.md` 「병합」을 따른다. 자동 병합 PR은 `python3 -I .baseline/baseline.py enqueue <PR> <리뷰한 head>`로 머지 큐에 넣는다. `enqueue`는 소유자 병합 PR을 넣지 않는다. `gh pr merge`와 큐 우회는 쓰지 않는다. GitHub의 auto-merge는 쓰지 않는다(`allow_auto_merge: false`). 큐가 base와 합친 결과에서 필수 `ci`를 다시 돌리므로 PR 브랜치에 base를 합치지 않는다.
- 되돌리기 어려운 데이터 변경, 외부 대량 발송, 파괴적인 정리, 권한 확대, `REVIEW.md` 「민감한 파일」 경로는 소유자 병합으로 처리한다. 사람이 최종 head와 영향 범위를 읽고 그 head에서 병합한다. 그 뒤 push가 있으면 다시 읽는다. 병합할 때 읽은 head SHA를 `expectedHeadOid`로 지정해 머지 큐에 넣는다.
- 많은 프로젝트의 실행 동작이나 공개 계약을 바꾸는 변경은 broad로 PR에 적는다. diff 크기로 위험을 결정하지 않는다.
- 소유자 병합 PR에서 3라운드 뒤에도 남은 P1을 소유자가 정할 일이면 `review-report --owner-decision`으로 「남은 지적」에 `- [소유자 판단] P1: <file:line> …`을 남긴다(`REVIEW.md` 「Review 칸」. P0과 자동 병합 PR에서는 막는다). `review-status`가 「소유자 판단 대기」를 내면 그대로 보고한다. `ready-for-human` 라벨은 사람이 구현할 Issue에 쓴다.
- 리뷰 이후 커밋이나 base가 바뀌면 영향받는 검증을 갱신한다.

## 회고

사용자가 요청할 때만 한다. 매 PR·정기 자동 회고는 만들지 않는다. repo-baseline `prompts/retro.md`를 따른다.
같은 지적이 두 번 나오면 린트·검사 > `REVIEW.md` 한 줄 > `AGENTS.md` 길잡이 순서로 옮긴다. 사용자가 고른 개선만 반영한다.
