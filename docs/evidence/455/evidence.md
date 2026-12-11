# #455 브랜드 자산 증거

- 기록일: 2026-12-11. macOS 27.2.1 arm64.
- 제품 커밋: `74867f707d9154f7937e6be4ef86225b060c345b`(base `9d4d80c`). 이 문서를 더한 뒤 커밋은 문서·증거만 바꾼다.
- 경로 표기: `<scratch>`는 작업용 임시 폴더, `<worktree>`는 작업 worktree다. 둘 다 작업 뒤 지웠거나 저장소 밖이다.

## 1. 실제 설치본의 Dock·앱 전환기 아이콘

### 패키지 제작(별도 clone)

worktree가 아닌 새 clone에서 저장소의 실제 제작 경로를 돌렸다. Developer ID 서명 비밀값 없이 도는 unsigned 후보 흐름이다(`docs/release-install.md` 「제한 CLI·GUI 후보」).

```sh
git clone --branch claude/brand-assets-179697168031182 <worktree> <scratch>/clone455
git -C <scratch>/clone455 rev-parse HEAD   # 74867f707d9154f7937e6be4ef86225b060c345b, 변경 파일 0개
cd <scratch>/clone455 && scripts/package-release.sh 0.1.0-alpha.1 <scratch>/cand455
```

종료 코드 0. 끝 부분 출력:

```text
Archive smoke passed outside the build directory (iOS + Android).
Candidate identities, checksums and mounted GUI bundle passed; interactive GUI and Gatekeeper remain separate gates.
Syntax OK
```

후보 DMG `Runstir-0.1.0-alpha.1-macos-arm64.dmg`는 5,344,127바이트다.

### 설치와 실행

DMG를 읽기 전용으로 붙이고 `ditto`로 `Runstir.app`을 `<scratch>/install455/`에 복사했다(시스템 `/Applications`는 건드리지 않았다).

- 설치본 `Contents/Info.plist`의 `CFBundleIconFile` = `Runstir`.
- 설치본 `Contents/Resources/Runstir.icns`(140,544바이트)의 SHA-256 `89332f4d13fae7c76d72e21a6c04566b1ac90b711d3c3bbe55000519000c809b`가 저장소 `packaging/Runstir.icns`와 같다.

Mac 잠금을 잡고(16:01:01~16:02:07) `open <scratch>/install455/Runstir.app`으로 실행했다. 끝난 뒤 그 PID만 `kill`로 멈췄다.

- Dock 접근성 트리: `UI element "Runstir" of list 1 of application process "Dock"`가 있다.
- Dock 설정은 읽기만 했다: `defaults read com.apple.dock autohide` = `1`(자동 숨김). 설정은 바꾸지 않았다.
- 포인터를 아래 가장자리로 옮긴 합성 이벤트로는 Dock이 나오지 않았다. 「Dock으로 포커스 이동」 단축키(Control-F3, System Events key code 99)로 Dock을 띄우고 찍은 뒤 Escape로 닫았다. 그때 Dock의 `Runstir` 항목 위치는 (1596, 1092), 크기 55×71 포인트였다(화면 1800×1169).

| 파일 | 무엇 |
| --- | --- |
| [dock.png](dock.png) | Dock 오른쪽 부분. 구분선 바로 왼쪽, 실행 중 점이 있는 보라 아이콘(소용돌이+재생 삼각형)이 설치본 Runstir다. 위 좌표와 같은 자리다 |
| [app-switcher.png](app-switcher.png) | Command-Tab 앱 전환기의 첫 칸. 방금 앞에 있던 Runstir가 같은 아이콘으로 보인다. 오른쪽은 다음 앱이다 |

두 사진은 다른 앱의 내용과 개인 정보를 빼려고 Runstir 주변만 잘랐다.

## 2. 글꼴 라이선스 판단

결과와 근거는 [docs/brand-assets.md](../../brand-assets.md)에 있다. 확인한 것:

- 라이선스 원문(GitHub API, 글꼴 파일은 받지 않음): `rsms/inter` `LICENSE.txt`, `JetBrains/JetBrainsMono` `OFL.txt`, `notofonts/noto-cjk` `Sans/LICENSE`. 셋 다 SIL Open Font License 1.1이다.
- 파일 크기(GitHub API 메타데이터): `Sans/SubsetOTF/KR`의 굵기별 OTF 4,254,020~5,033,248바이트, `NotoSansKR-VF.otf` 8,698,600바이트, Inter 4.1 zip 33,707,794바이트, JetBrains Mono 2.304 zip 5,622,857바이트.
- 한국어 대체 글꼴: CoreText `CTFontCreateForString`에 「기기 실행」을 넣었다.

  ```text
  system .AppleSystemUIFont | Korean -> .Apple SD Gothic NeoI
  mono .AppleSystemUIFontMonospaced | Korean -> .Apple SD Gothic NeoI
  ```

## 3. 릴리스 패키지 검증이 아이콘을 확인한다

### 실제 후보로 통과와 실패

```sh
cd <worktree> && scripts/verify-candidate.sh <scratch>/cand455
```

종료 코드 0, `Candidate identities, checksums and mounted GUI bundle passed; …`.

같은 후보를 `<scratch>/neg455`로 복사했다. DMG의 앱을 `ditto`로 꺼내 `Contents/Resources/Runstir.icns`만 지우고 `hdiutil create -fs HFS+ -volname Runstir -srcfolder …`로 DMG를 다시 만들었다. `CANDIDATE.json`의 GUI SHA-256을 새 DMG에 맞췄다.

```sh
cd <worktree> && scripts/verify-candidate.sh <scratch>/neg455
```

종료 코드 1:

```text
Missing GUI icon: Contents/Resources/Runstir.icns
```

### 합성 테스트(`scripts/test-release-input.py`)

`test_candidate_requires_product_files_and_smoke_rejects_wrong_doctor_json`의 fixture 앱에 아이콘과 `CFBundleIconFile`을 넣었다. 아이콘 파일이 없을 때, `CFBundleIconFile`이 없거나 비었거나 `../Runstir`이거나 없는 파일(`Other`)을 가리킬 때 실패해야 한다.

- 이 PR의 `verify-candidate.sh` 변경만 되돌리고 실행: 종료 코드 1, `FAILED (failures=5)`. 다섯 subtest(아이콘 파일 없음, 키 4가지)가 모두 「검증이 통과해 버림」(`0 == 0`)으로 실패했다.
- 변경을 되살리고 실행: `Ran 16 tests … OK`, 종료 코드 0.

## 4. 로컬 게이트

| 명령 | 결과 |
| --- | --- |
| `python3 -I .baseline/baseline.py run check` | 종료 코드 0. source-only `OK`, `test-release-input.py` `Ran 16 tests … OK` |
| `python3 -I .baseline/baseline.py run test` | 종료 코드 0. `Test run with 139 tests in 13 suites passed`, 경고 0 |
| `python3 -I .baseline/baseline.py run build` | 종료 코드 0. `Build complete!`, 경고 0 |
| `python3 -I .baseline/baseline.py check` / `budget` | `check: 통과` / 상한 안 |
| `shellcheck scripts/verify-candidate.sh scripts/package-release.sh scripts/run-gui.sh` | 출력 없음, 종료 코드 0 |

## 확인하지 않은 것

- 없음: Developer ID 서명·공증과 Gatekeeper 아래 실행. 제작기가 unsigned 후보만 만든다(#222).
- 없음: VoiceOver 낭독. 전역 설정을 바꾸지 않는 규칙에 따라 조율자가 따로 한다.
- 없음: `scripts/run-gui.sh` 개발 번들의 아이콘 화면 확인. 복사 줄만 더했고 실행하지 않았다.
