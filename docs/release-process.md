# Runstir 배포 절차

관리하는 사람이 읽는다. 사용자가 읽는 글은 [설치 안내](release-install.md)다. 설치 안내는 배포 파일에 `INSTALL.md`로 함께 들어간다.

## 서명 없는 베타

[ADR-0051](adr/0051-unsigned-beta-before-signed-release.md)의 순서와 조건을 따른다. 공개, 태그, Formula 변경은 단계마다 소유자가 승인한다.

준비:

1. 베타에 넣을 기능이 `main`에 있고 그 commit의 `main` push CI가 성공했는지 확인한다. 그 commit이 베타의 source SHA다.
2. 아래 [Draft Release 생성](#draft-release-생성)으로 후보를 만든다. 초안만 있어도 그 번호는 다시 쓸 수 없다.
3. 같은 SHA로 앱 formula를 만든다. 태그가 없어도 commit으로 설치되므로 공개 전에 확인할 수 있다.

   ```sh
   python3 -I scripts/render-app-formula.py 0.1.0-beta.1 <source SHA> > runstir-app.rb
   ```

Mac에서 확인:

1. `brew tap-new --no-git <user>/runstir-beta`로 만든 로컬 tap의 `Formula/`에 `runstir-app.rb`를 넣는다. `brew install <user>/runstir-beta/runstir-app`으로 빌드하고 앱이 경고 없이 열리는지 본다. 끝나면 앱과 로컬 tap을 지운다. `tap-new`가 Homebrew의 개발자 모드를 켜므로 `brew developer off`로 끈다.
2. 초안의 DMG를 브라우저로 내려받는다. checksum을 확인하고 [설치 안내](release-install.md#dmg로-설치하기)대로 연다. 첫 경고가 `손상됨`이 아니고 `그래도 열기`로 열리는지 본다. 명령줄로 내려받은 파일에는 검역 표시가 없어서 이 확인이 되지 않는다.
3. 두 방법으로 설치한 앱에서 프로젝트 하나를 골라 첫 화면까지 실행한다.
4. 초안의 CLI archive로 [ADR-0019](adr/0019-first-external-pre-release.md)의 실행 검증을 한다.
5. 설치 안내의 지우는 방법이 맞는지 본다.

공개:

1. 릴리스 노트 맨 위에 설치 안내 링크와 내려받을 파일 하나(DMG)를 쓴다. 그 아래에 확인한 결과와 알려진 문제를 쓴다. 서명과 공증이 없다는 것, source SHA, 파일별 SHA-256, 확인한 macOS와 Xcode 판을 넣는다.
2. 초안을 pre-release로 공개한다. `latest`로 표시하지 않는다.
3. `Formula/runstir-app.rb`를 더하고 `Formula/runstir.rb`를 같은 판으로 바꾸는 PR을 만든다. 이 저장소가 Homebrew tap이므로 `main`에 들어가는 순간 누구나 설치할 수 있다. 공개 전에 넣지 않는다. CLI formula는 공개한 archive의 SHA-256을 고정하고, `test`가 기대하는 버전도 제품 버전으로 바꾼다. Node·Ruby·JDK·Android SDK는 프로젝트마다 버전이 달라서 formula 의존성으로 넣지 않는다.
4. 공개한 파일과 tap으로 다시 설치해 본다. checksum과 버전을 확인한다.

공개한 판의 파일은 바꾸지 않는다. 문제가 있으면 다음 번호를 낸다.
첫 사용자 확인은 [첫 사용자 확인 목록](beta-first-users.md)으로 한다.

## Draft Release 생성

공개 전 후보 생성은 `.github/workflows/draft-release.yml`로 실행한다.
workflow는 `main`에서 수동 실행한다. 버전은 `v` 없는 alpha나 beta 형식이다.
source SHA는 `main`에 포함된 전체 40자리 SHA다. 해당 SHA의 `main` push CI가 성공해야 한다.

```sh
gh workflow run draft-release.yml --repo minjunkim-labs/mobile-runtime --ref main \
  -f version=0.1.0-beta.1 -f source_sha=<full-40-character-main-SHA>
```

workflow는 잠근 의존성으로 macOS arm64 CLI archive·GUI DMG·checksum·`CANDIDATE.json`을 만들고 검증한다.
workflow는 Developer ID 서명이 없는 unsigned 후보를 만든다. 앱 묶음은 ad-hoc 서명으로 봉인한다. 봉인이 없으면 내려받은 앱을 macOS가 손상된 파일로 막고 열 방법을 주지 않는다([ADR-0051](adr/0051-unsigned-beta-before-signed-release.md)).
GitHub에 `draft=true`, `prerelease=true`인 Release만 생성한다.
기존 Release와 태그가 있는 버전은 거절한다. 기존 asset을 덮어쓰지 않는다.
Draft 생성 직전에 입력을 다시 검증한다. 생성 후 같은 태그가 생겼으면 실패로 처리하고 Draft를 공개하지 않는다.
이 검사는 외부 태그 변경을 원자적으로 잠그지 않는다. 실패한 Draft는 검토 후 처리한다.
빌드 job은 읽기 권한만 사용한다. Draft 생성 job만 `contents: write`를 사용한다.
공개 전환과 Homebrew formula 갱신은 실행하지 않는다.
workflow 등록은 권한 확대다. 병합 전에 사람이 최종 head를 승인한다.

Draft를 만들기 전에 [실제 Simulator 스모크](ci-reproducibility.md#실제-simulator-스모크는-수동으로-실행한다)를 같은 SHA에서 수동 실행한다.
결과 URL을 릴리스 티켓에 기록한다.

Draft의 archive를 내려받아 [ADR-0019](adr/0019-first-external-pre-release.md)의 실제 실행 검증을 완료한다.
archive smoke와 CI는 그 실행 검증을 대체하지 않는다. 공개는 별도 승인으로 처리한다.

## 배포 파일의 근거

`BUILD.json`에 release version, source SHA, CLI version, 빌드 도구·의존성·Core object digest를 기록한다.
새 후보는 disposable source의 공유 버전 상수만 입력 버전으로 고정한 뒤 CLI와 GUI를 한 번에 빌드한다.
`sourceRevision`과 `sourceSHA`는 `git archive`의 입력 commit이다. 제품 버전은 복사본의 `Sources/Core/ProductVersion.swift`에 적용한 version stamp 입력이다.
CLI·GUI·Core는 이 입력 commit과 제품 버전을 공유한다. 기존 공개 `0.1.0-alpha.4`의 내부 CLI version은 `0.1.0`이다.

Package.swift의 macOS 최소 버전 선언은 14다. 첫 실행 검증 범위는 macOS 27.0.1 arm64다.
릴리스 노트의 BlueWallet iOS·FreeKiosk Android 검증 조합을 확인한다.
그 결과로 다른 프로젝트·도구 버전의 호환성을 보증하지 않는다.

## 제한 CLI·GUI 후보

1. 같은 source SHA의 필수 CI를 확인한다. `Draft Release` 또는 로컬 `scripts/package-release.sh <version> <새-output-directory>`로 후보를 만든다.
2. 이 저장소는 public이다. `Draft Release` run의 `draft-release` Actions artifact는 7일간 보관하지만 제한 후보 배포 위치로 취급하지 않는다. 제한 후보 배포 위치와 검증자 접근 권한은 별도로 확정한다.
3. 후보 디렉터리에서 두 `.sha256` 파일을 확인한다. `scripts/verify-candidate.sh <candidate-directory>`로 archive·DMG의 source/version/Core identity, resource bundle과 앱 아이콘([브랜드 자산](brand-assets.md))을 확인한다. 이 명령은 마지막에 후보의 `mobile`을 실행하므로 checksum을 먼저 확인한다.
4. 후보 Homebrew formula는 `runstir-candidate.rb`다. 제한 위치의 archive는 brew 밖에서 내려받고 `.sha256`을 확인한다. brew는 받은 URL을 로그에 출력하므로 인증값이 있는 URL을 brew에 넘기지 않는다. 내려받은 archive의 절대 `file://` URL을 `HOMEBREW_RUNSTIR_CANDIDATE_URL`에 지정한다. Homebrew는 tap 밖의 formula 파일을 설치하지 않는다. `brew tap-new --no-git <user>/runstir-candidate`로 만든 로컬 tap의 `Formula/`에 formula를 복사한 뒤 `brew install <user>/runstir-candidate/runstir-candidate`를 실행한다. 같은 셸에서 이 변수를 유지한 채 검증하고, 끝나면 `brew uninstall`과 `brew untap`으로 후보와 로컬 tap을 지운다. 후보는 keg-only다. `brew --prefix runstir-candidate` 아래의 `bin/mobile`로 검증한다. 기존 CLI를 link하거나 교체하지 않는다. 이 설치 검사는 AC16의 제한 위치 다운로드·설치 검증을 대체하지 않는다.
5. `Runstir.app`을 검증용 Applications 경로로 복사한다. GUI에 제품 버전과 공식 다운로드 링크가 표시된다. 새 DMG의 앱으로 수동 교체한다. GUI bundle에는 `mobile`이 없고 별도 CLI 경로를 변경하지 않는다.

제작기는 unsigned 후보만 만든다. `verify-candidate.sh`는 모든 후보에서 앱 묶음의 봉인을 확인한다. Developer ID 서명·공증 제작과 Gatekeeper 실행 검증은 기능 게이트 뒤 #222의 최종 후보에서 추가한다. `verify-candidate.sh`는 `CANDIDATE.json`이 서명 상태를 주장할 때만 그 서명을 확인한다.

`CANDIDATE.json`은 artifact SHA-256·source SHA·제품 버전·Core build identity와 서명·공증 상태를 고정한다.
`ciRun`은 후보를 제작한 Actions workflow의 `GITHUB_RUN_ID`다. 로컬 제작에서는 `null`이다.
같은 source의 필수 `ci` run URL과 최종 head는 별도 검증 근거에 기록한다.
PR CI의 source SHA는 합성 merge commit일 수 있다. `CANDIDATE.json`의 `sourceSHA`를 확인한다. PR head와 같다고 추정하지 않는다.
`distributionReady`는 자동으로 참이 되지 않는다. 실제 다운로드·설치·CLI 없는 GUI·Gatekeeper·후보 간 수동 업데이트는 AC16의 별도 실제 검증이다.
CLI·GUI의 실제 실행, 알려진 성공 표본, tuple, 화면 증거를 같은 후보에 연결한다. 기능이 바뀌면 새 버전의 후보와 증거를 만든다.
후보 제작은 공식 제품 공개를 수행하지 않는다.
