# 브랜드 자산: 색, 앱 아이콘, 글꼴

관련: #455, 명세 #452 「디자인(잠정…)」. 색 값은 `Sources/RunstirDesign/DesignTokens.swift`의 `RunstirPalette`가 기준이다. 토큰마다 라이트·다크 값이 있고, 창은 시스템 설정을 따른다.

## 브랜드 색: 먹색

| 토큰 | 라이트 | 다크 | 쓰는 곳 |
| --- | --- | --- | --- |
| `accent` | `#1F2328` | `#F2F2F4` | 버튼·선택 면 |
| `accentSoft` | `accent`와 같음 | `accent`와 같음 | 글자, tint, 기기 홈에서 초점이 있는 기기 줄의 테두리 |
| `onAccent` | `#FFFFFF` | `#16161A` | `accent` 면 위의 글자 |

- 색상은 상태(`success`·`warning`·`danger`)에만 쓴다.
- 버튼·사이드바 등 나머지 초점 테두리는 macOS가 시스템 색으로 그린다. 앱이 색을 바꾸지 않는다.
- 먹색은 본문 글자와 비슷하게 보인다. 링크와 글자 버튼은 색에만 기대지 않고 밑줄·테두리·버튼 모양으로 누를 수 있음을 알린다.
- 브랜드 색을 바꿀 때는 `RunstirPalette`의 `Brand accent` 묶음과 앱 아이콘만 고친다.

## 앱 아이콘

- 모양: 먹색 둥근 사각형(`accent`의 라이트 값 `#1F2328`) 위에 소용돌이(stir, 흰색 50%를 불투명하게 적은 `#8F9194`)와 흰 재생 삼각형(run)이다. 어두운 배경에서도 사각형 모양이 보이도록 안쪽 가장자리에 얇은 선(흰색 25%를 불투명하게 적은 `#575A5E`)을 두른다. 아이콘은 다크 모드에서도 같은 그림이다.
- 원본: `packaging/make-icon.swift`. AppKit·CoreGraphics로 1024 캔버스에 그리고, 16~512의 1x·2x PNG 10장을 `iconutil`로 묶는다. 내려받는 파일이 없다.
- 결과: `packaging/Runstir.icns`. 생성 결과를 커밋한다. 다시 만들면 같은 그림이 나오지만 macOS 판에 따라 바이트는 다를 수 있다.

  ```sh
  swift packaging/make-icon.swift packaging/Runstir.icns
  ```

- `accent`·`onAccent`의 라이트 값을 바꾸면 이 스크립트의 색도 같이 바꾸고 다시 만든다. 스크립트는 토큰을 읽지 않고 같은 값을 적어 둔다.
- 패키징: `packaging/Runstir-Info.plist`의 `CFBundleIconFile`이 `Runstir`다. `scripts/package-release.sh`가 `Runstir.icns`를 `Runstir.app/Contents/Resources/`에 복사한다. 개발용 `scripts/run-gui.sh` 번들도 같은 파일을 복사한다.
- 검증: `scripts/verify-candidate.sh`가 DMG를 열어 `CFBundleIconFile`이 가리키는 `Contents/Resources`의 파일이 있고 `icns` 형식인지 확인한다. 없으면 `Missing GUI icon`으로 실패한다. `scripts/verify-release.sh`는 CLI archive만 보므로 아이콘을 보지 않는다.
- 아이콘은 이 저장소가 만든 그림이다. 저장소 `LICENSE`(Apache-2.0)를 따른다. 별도 출처 표기가 없다.

## 글꼴: 시스템 글꼴을 쓴다

결론: 앱에 글꼴 파일을 담지 않는다. 명세의 글꼴 계열은 macOS 시스템 글꼴로 대신한다. `RunstirFont`(`Sources/RunstirDesign/Theme.swift`)는 지금처럼 `Font.system`만 쓴다.

| 명세 | 대신 쓰는 시스템 글꼴 | `RunstirFont` |
| --- | --- | --- |
| Inter | SF Pro | `title`·`heading`·`emphasis`·`body`·`caption` (`Font.system`) |
| Noto Sans KR | 시스템 한국어 대체 글꼴(Apple SD Gothic Neo) | 같은 역할. 한글은 시스템이 대체 글꼴로 그린다 |
| JetBrains Mono | SF Mono | `mono` (`Font.system(design: .monospaced)`) |

한국어 대체 글꼴은 macOS 27.2.1에서 CoreText `CTFontCreateForString`으로 확인했다. 시스템 UI 글꼴과 고정폭 시스템 글꼴 모두 한글에 `Apple SD Gothic Neo`를 골랐다(`docs/evidence/455/evidence.md`).

### 라이선스 확인

세 계열의 라이선스 원문을 GitHub API로 읽었다. 글꼴 파일은 내려받지 않았다.

| 계열 | 라이선스 | 읽은 원문 |
| --- | --- | --- |
| Inter | SIL Open Font License 1.1 | `rsms/inter`의 `LICENSE.txt` |
| Noto Sans KR | SIL Open Font License 1.1 | `notofonts/noto-cjk`의 `Sans/LICENSE` |
| JetBrains Mono | SIL Open Font License 1.1 | `JetBrains/JetBrainsMono`의 `OFL.txt` |

OFL 1.1은 앱에 담아 재배포하는 것을 허락한다. 대신 저작권 표시와 라이선스 전문을 함께 내야 한다. 글꼴만 따로 팔 수 없다. 글꼴을 고치면(부분 집합 만들기 포함) 예약 글꼴 이름(Reserved Font Name)을 확인해야 한다. 이 저장소에서는 이 확인을 하지 않았다.

### 시스템 글꼴을 고른 까닭

- 크기: GitHub API가 알려 준 파일 크기는 Noto Sans KR 부분 집합 OTF가 굵기마다 약 4.3~5.0 MB, 한국어 가변 글꼴이 약 8.7 MB다. Inter 4.1 배포 zip은 약 33.7 MB, JetBrains Mono 2.304 zip은 약 5.6 MB다. 이 PR로 만든 후보 DMG 전체가 약 5.3 MB이므로, 한국어 글꼴 한 굵기만 담아도 DMG가 크게 늘어난다(압축 뒤 크기는 재지 않았다).
- 라이선스 의무: 담으면 세 라이선스 전문과 저작권 표시를 앱과 `THIRD_PARTY_NOTICES.md`에 넣어야 한다. 그 검증도 패키징 검증에 더해야 한다.
- 등록과 검증 비용: 앱 시작 때 글꼴 등록(`ATSApplicationFontsPath` 또는 `CTFontManagerRegisterFontsForURL`)이 필요하다. 패키지에 글꼴이 빠지면 조용히 시스템 글꼴로 돌아가므로 따로 검사해야 한다.
- 한국어: 시스템 글꼴은 한글을 Apple SD Gothic Neo로 그린다(위 CoreText 확인). 담는 글꼴과 달리 한글·라틴 굵기를 따로 맞추고 화면으로 비교할 일이 없다.
- 내려받기: 글꼴 파일을 내려받을 승인이 없다.

### 나중에 담기로 하면 바꿀 것

1. 글꼴 파일을 소유자 승인 아래 공식 저장소의 태그 판에서 받고 SHA-256을 기록한다.
2. 라이선스 전문을 `licenses/`에 둔다. 지금 `licenses/libyaml-LICENSE`가 같은 방식이다. `scripts/package-release.sh`가 그 전문을 `THIRD_PARTY_NOTICES.md`에 더한다.
3. 글꼴을 `Contents/Resources/Fonts/`에 복사하고 Info.plist에 `ATSApplicationFontsPath`를 더한다.
4. `RunstirFont`를 `Font.custom`으로 바꾸고, 글꼴이 없을 때의 대체를 정한다.
5. `scripts/verify-candidate.sh`가 글꼴 파일과 라이선스 전문이 있는지 확인한다.
6. 한글을 굵기마다 화면으로 비교한다. 부분 집합을 만들면 예약 글꼴 이름부터 확인한다.
