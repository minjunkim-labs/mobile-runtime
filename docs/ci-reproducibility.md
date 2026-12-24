# CI 캐시 재현성 검증

CI는 저장소 위생, macOS job(release package와 build·test), Linux Core compile을 병렬로
실행한다. 필수 check는 `ci` 하나고, 그 앞의 `All jobs`가 결과를 모은다. 셋 중 실패·취소·skip이 있으면
`All jobs`와 `ci`도 실패한다. 예외는 `Select checks`가 건너뛰기로 정한 macOS job이다.
`Select checks`는 머지 큐(`merge_group`)와, macOS job이 읽지 않는 경로만 바꾼 PR에서 건너뛰기로 정한다.
그 경로 목록은 `ci.yml`의 `scope` job에 있다. 목록에 없는 경로가 하나라도 바뀌거나 diff를 읽지 못하면 macOS job을 돌린다.
`docs/release-install.md`와 `.gitattributes`는 release package의 내용을 바꾸므로 바뀌면 macOS job을 돌린다. `scope`가 실패하면 `ci`도 실패한다.
`main` push 실행은 항상 macOS job을 돌린다. macOS 실행기를 받지 못한 PR이 큐에서 빠지거나,
macOS 결과와 무관한 PR이 막히는 일을 막기 위해서다. 합친 코드의 Swift 테스트는 `main` push에서 처음 돈다.
그 실행이 통과하지 못하면 `main-ci-alert.yml`이 Issue 하나를 열고 병합한 PR의 작성자에게 맡긴다. 다음 통과가 그 Issue를 닫는다. LICENSE와 README의 SPDX 선언은 #132의 공개 문서를 기준으로 한다.

## 캐시와 무효화

release package는 build·test와 같은 macOS 실행기에서, mise 설치와 캐시 복원보다 먼저 disposable build를 수행한다.
debug 빌드 캐시를 사용하지 않는다. archive의 리소스 독립 검증을 그대로 실행한다.
한 job에서 차례로 돌려 필요한 macOS 실행기를 하나로 줄인다. 실행기를 받지 못해 기다리는 시간이 병렬 실행으로 줄인 시간보다 길었다.
패키징이 실패해도 테스트를 돌려 두 결과를 함께 본다. 둘 중 하나라도 실패하면 job이 실패한다. 필수 `ci`가 두 결과를 모두 요구한다. `Select checks`가 건너뛰기로 정한 실행에서만 두 결과를 요구하지 않는다.

SwiftPM 공유 의존성과 빌드 산출물을 따로 캐시한다. key는 `CACHE_VERSION`(`v1`),
runner OS·arch, 툴체인 fingerprint, `Package.resolved` 해시로 만든다. 빌드 key에는
manifest·소스·resource·검증 script·workflow 해시를 더하고 macOS는 테스트도 포함한다.
Linux 소스 해시는 Core에 한정한다. macOS fingerprint는
Xcode·Swift·SDK 버전이며, Linux는 고정 Swift 이미지 digest와 컨테이너 Swift 버전이다.
다른 key로 복원하는 fallback은 없다. 전체 무효화는 workflow의 `CACHE_VERSION`을
`v2`처럼 올린다. 툴체인이나 Linux 이미지가 바뀌어도 기존 캐시는 재사용하지 않는다.

모든 build·test는 `--force-resolved-versions`로 lockfile만 사용한다. 캐시 없이
실행할 때는 `workflow_dispatch`의 `use-cache=false`를 지정한다. 이 경우 캐시 복원과
저장을 모두 건너뛴다. 이때도 build·test는 같은 job의 패키지 검사가 방금 받은 SwiftPM 의존성을 쓴다. 의존성을 처음부터 받는 것은 패키지 검사가 확인한다. 머지 큐 실행은 빌드 산출물을 복원만 하고 저장하지 않는다.
큐 브랜치의 캐시는 다른 실행이 복원할 수 없기 때문이다. 툴체인 버전과 캐시 hit 여부는 각 job의 step summary에 남는다.

## 공개 전환 후 같은 SHA로 검증한다

현재 billing으로 실행할 수 없는 원격 검증은 전환 후 티켓에서 수행한다.

1. 검증할 branch의 full SHA를 기록한다. LICENSE/SPDX를 포함한 같은 SHA에서 아래
   실행을 끝낼 때까지 branch를 변경하지 않는다.
2. Actions의 `CI` → `Run workflow`에서 `use-cache=true`로 두 번 실행한다. 첫 실행의
   miss 또는 기존 hit를 기록하고, 두 번째 실행의 의존성·빌드 exact hit를 확인한다.
3. 같은 branch에서 `use-cache=false`로 실행한다. summary의 disabled 상태와 캐시
   step의 skip을 확인한다. 세 실행의 head SHA와 OS·arch·툴체인이 같은지도 확인한다.
4. 세 실행의 위생 검사, macOS build·test 결과와 테스트 수, Linux Core compile,
   `Package.resolved` 무변경 결과를 대조한다. 같은 결과와 `CI` success를 확인한 뒤
   실행 URL·full SHA·툴체인·hit 여부를 후속 티켓에 기록한다. 두 번째 캐시 사용 실행도
   miss이거나 게이트가 실패하면 그 상태를 남기고 재현성 통과로 처리하지 않는다.

로컬 검증은 `swift build --force-resolved-versions`,
`swift test --force-resolved-versions`, `scripts/verify-core-linux.sh`, `actionlint`,
`shellcheck scripts/*.sh`다. Docker·Swift 이미지나 검사 도구가 없으면 설치하지 않고
미실행 사유를 PR에 적는다. 이 검증은 CI 재현성 판정이며 앱 alpha·지원 범위 판정이 아니다.

## 실제 Simulator 스모크는 수동으로 실행한다

필수 `ci`의 SimulatorKit 테스트는 저장한 simctl 출력을 가짜 runner에 넣는다.
Xcode나 runner image가 바뀌어 실제 simctl 출력·동작이 달라져도 필수 `ci`는 이 변화를 잡지 못한다.
`.github/workflows/simulator-smoke.yml`(`Simulator smoke`)이 이 빈틈을 맡는다.
이 workflow는 `workflow_dispatch` 전용이다. PR·main push·schedule에서 실행하지 않는다.
macOS runner 동시 실행 슬롯은 계정 전체가 공유한다. 실제 Simulator 부팅은 비용이 크다.
필수 check가 아니다. `CI`의 구성과 병합 조건을 바꾸지 않는다.

실행하는 것:

1. `scripts/build-simulator-smoke-app.sh`로 Xcode project·CocoaPods·Node 없는 최소 SwiftUI 앱을 만든다.
2. `RealSimulatorSmokeTests`가 실제 simctl로 `simulator.daemon` Check와 runtime·device type·device 목록 해석을 확인한다.
3. 같은 테스트가 `device` Stage로 Simulator를 고르고 부팅한다. `install`·`launch` Stage로 앱을 설치·실행하고 pid를 확인한다.
4. `down`의 app 정리(`AppTeardown`)로 앱을 종료한다. 테스트 앱을 제거한다. 테스트가 부팅한 Simulator만 종료한다.

실행하지 않는 것: React Native build, Metro, CocoaPods, 실제 프로젝트의 `mobile up`.
그 범위는 [ADR-0019](adr/0019-first-external-pre-release.md)와 internal alpha runbook의 실제 실행 검증이 맡는다.
환경 변수 `RUNSTIR_SIMULATOR_SMOKE_APP`가 없으면 이 테스트는 skip된다. 필수 `ci`에서도 skip된다.

아래 경우에 Actions의 `Simulator smoke` → `Run workflow`로 실행한다.

- Draft Release를 만들기 전
- `macos-26` runner image나 Xcode 버전이 바뀐 뒤
- SimulatorKit의 simctl 호출·해석·`device`·`install`·`launch`·app teardown을 크게 바꾼 PR의 병합 전

```sh
gh workflow run simulator-smoke.yml --repo minjunkim-labs/mobile-runtime --ref <branch>
```

실행 URL·head SHA·결과와 step summary의 Xcode·runtime·부팅된 기기 목록을 해당 PR이나 릴리스 티켓에 기록한다.
테스트 전에 부팅된 기기가 있으면 그 실행은 부팅·종료 경로를 검사하지 않았다.
로컬에서는 `scripts/build-simulator-smoke-app.sh <dir>`가 출력한 앱 경로를 `RUNSTIR_SIMULATOR_SMOKE_APP`에 넣고
`swift test --filter RealSimulatorSmokeTests`를 실행한다. 이미 부팅된 Simulator를 고르면 부팅 경로는 검사하지 않는다.
