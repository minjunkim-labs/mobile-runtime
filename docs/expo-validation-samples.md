# Expo 검증 표본

[#462](https://github.com/minjunkim-labs/mobile-runtime/issues/462)의 표본 확정 기록이다. 버전은 npm 레지스트리에서 2026-12-10에 읽은 값이다. 현재 표본(SDK 58)의 Runstir 실행 기록은 아래 "실행 기록" 표와 [evidence](evidence/462/evidence.md)에 있다.

## 표본 세 종류

| 종류 | 표본 | 고정 버전 | 만드는 법 |
| --- | --- | --- | --- |
| managed | `expo-template-blank` | `58.0.38` (`expo ~58.1.2`, `react-native 0.88.2`) | 이 템플릿 tarball을 풀고 `npm install`. `ios/`·`android/`가 없다. |
| prebuild된 앱 | 위 managed 표본에 공식 prebuild | 위 표본이 설치한 `expo`의 `@expo/cli`(`expo 58.1.2`는 `^58.1.24`를 요구) | managed 표본 폴더에서 `npx expo prebuild`. 생성은 사람이 했다. Runstir의 prebuild 계획·승인·실행은 #463(`mobile prebuild`, GUI 프로젝트 창)이다. |
| expo-router | `expo-template-default` | `58.0.38` (`expo ~58.1.2`, `expo-router ~58.0.35`, `react-native 0.88.2`) | 위와 같다. 이 템플릿은 managed이고 expo-router를 쓴다. |

실제 앱 표본으로 Mattermost `c2fe3beda22befd2178dce431793c09111ed903e`(`expo 55.0.23`, `react-native 0.83.9`, ExpoRouter `55.0.14`, `ios/`·`android/`가 저장소에 있음)가 있다. 이 앱은 prebuild된 expo-router 앱에 해당한다. 템플릿 표본과 달리 Expo SDK 55이므로 Xcode 27 SDK에서 첫 화면이 뜨는지는 [attempt-22](rn-baseline-212-attempt-22.md)의 직접 실행 기록으로만 안다.

**왜 SDK 58인가.** Xcode 27 SDK로 만든 앱은 UIScene 수명주기가 없으면 첫 화면 전에 `UIScene life cycle is required for apps built with this SDK`로 죽는다. 이 저장소의 Mac 검증(PR #468 댓글, Xcode `27.2`)에서 SDK 55 prebuild 표본이 그렇게 죽었다. Expo 유지보수자는 [expo/expo#46664](https://github.com/expo/expo/issues/46664)에서 다음과 같이 답했다: SDK 57은 `57.0.23` 이상에서 Xcode 27 빌드를 지원하지만 `expo-build-properties` `57.0.20` 이상의 `"ios": { "enableSceneSupport": true }`를 직접 켜야 하고, SDK 58 이상은 UIKit scene 수명주기를 기본으로 포함한다. 같은 이슈의 SDK 56 재현은 같은 실패다. SDK 55에 대한 유지보수자의 공식 답은 찾지 못했다. 그래서 설정을 따로 고치지 않아도 되는 SDK 58을 쓴다. 이 선택의 근거는 이슈 댓글 하나이고 공식 릴리스 노트가 아니다. **SDK 58 prebuild 표본은 Xcode 27.2에서 첫 화면까지 떴다(실행 기록 참고).**

SDK 58이 안 뜨면 SDK 57(`expo-template-blank@sdk-57` `57.0.36`, `react-native 0.86.3`)에 위 `enableSceneSupport`를 켜서 쓴다. 템플릿을 고치게 되므로 그 변경을 기록에 함께 남긴다. SDK 57의 `react-native 0.86`은 [호환 매트릭스](../Sources/Core/Resources/matrix.json)에 행이 있다.

**호환 매트릭스.** SDK 58의 `react-native 0.88`은 2027-01-02부터 [호환 매트릭스](../Sources/Core/Resources/matrix.json)에 행이 있다. 아래 실행 기록은 행을 더하기 전에 만든 것이라, 세 표본 모두 doctor의 Xcode 판정이 `unknown`이다. iOS 런타임 판정은 managed와 expo-router 표본에서 `unknown`이고, prebuild된 앱에서는 통과(`iOS 27.2 installed and available`)다. 매트릭스에는 `expo` 행이 없고 판정은 React Native 버전으로 한다.

**고정되는 것과 아닌 것.** 템플릿 버전과 tarball 무결성은 고정된다. 템플릿 안의 `expo ~58.1.2`·`expo-router ~58.0.35`는 범위이고 tarball에 lockfile이 없다. 그래서 `npm install`은 실행하는 날마다 다른 하위 의존성을 고를 수 있다. 실행 기록을 만들 때 첫 설치가 만든 `package-lock.json`의 sha256과 설치된 `expo`·`@expo/cli`·`react-native` 정확한 버전을 함께 기록한다. 그 기록이 있어야 표본이 고정된 것이다.

템플릿 tarball 무결성(npm `dist.integrity`, 2026-12-10 읽음):

- `expo-template-blank@58.0.38`: `sha512-MkY1mzI2bI6X6xlMMhQqY0FE7USFitll+RQiURNPSs5fi7ytsrzKAGr8l7VCCRVYXEMWa6C1T2yZ2idtm+W5lQ==`
- `expo-template-default@58.0.38`: `sha512-21mkQ5EtbxeYE6KyXEfD6PTooeIS2kHRbfCb8TLUPKe7lFpcCwynaSfJTozo1BZJt/wJC8nTmkR9r795Wr0Ifw==`

### 이전 표본(SDK 55)과 그 결과

처음에는 SDK 55(`expo-template-blank@55.1.39`, `expo-template-default@55.1.40`)를 골랐다. Mac 검증([PR #468 댓글](https://github.com/minjunkim-labs/mobile-runtime/pull/468#issuecomment-7576972144), Xcode `27.2`)에서 managed·expo-router 표본은 prebuild 안내에서 기대대로 멈췄다. prebuild한 표본은 iOS에서 인식·빌드·설치·실행 요청까지 통과했지만 위 UIScene 오류로 첫 화면 전에 죽었다. 그 실행의 `package-lock.json` sha256은 managed `3f906cdf…c8da`, expo-router `6b2878a8…58f`이고 설치된 `expo 55.0.32`, `@expo/cli 55.0.37`, `react-native 0.83.10`이다. 이 기록은 SDK 58 표본의 결과로 세지 않는다.

## ADR-0022·0023 확인

두 ADR은 Mattermost의 생성 ExpoRouter framework target 하나의 Debug 배포 하한을 다룬다. ADR-0022는 ExpoRouter target의 `15.1`을 Swift가 받지 않은 실패(`16.0+` 요구)를, ADR-0023은 `16.0`으로 컴파일하는 앱이 `16.4` 모듈을 import하지 못한 실패를 다룬다. 이 값은 Runstir 제품 코드가 아니라 외부 수동 준비다. 이 PR은 그 준비를 하지 않고 코드에 넣지도 않는다. 두 ADR은 Expo를 인식하는 방법을 정하지 않았다. Expo 인식 근거는 이 저장소 코드와 `package.json`의 `expo` 선언뿐이다.

[attempt-22](rn-baseline-212-attempt-22.md)는 Mattermost의 iOS 첫 화면을 직접 실행으로 확인한 기록이다. Runstir를 사용하지 않았다. Runstir 실행 기록으로 세지 않는다.

## 실행 기록

| 표본 | 기대 | Runstir 실행 기록 (`mobile` `9d4d80c`, 2026-12-11, Xcode 27.2, iPhone 18 Pro iOS 27.2) |
| --- | --- | --- |
| managed | `mobile doctor`가 `project.detected` 경고와 prebuild 명령을 낸다. iOS `up`은 그 경고에서 멈춘다. 폴더가 생기지 않는다. | doctor iOS exit 0, `[!] Project — Expo (React Native 0.88.2), no ios/ or android/` + `npx expo prebuild` 안내 ([log](evidence/462/logs/managed-doctor-ios.out)). iOS `up` exit 1, `Environment is not ready: project.detected` ([log](evidence/462/logs/managed-up-ios.out)). 폴더 생성 없음(`ls` 출력은 커밋하지 않음). Android doctor exit 1(android/·Gradle wrapper 없음). 기대와 같다. |
| prebuild된 앱 | React Native와 같은 경로로 doctor·up이 진행되고, 제목이 `Expo project detected`다. | doctor iOS exit 0, `Project — Expo (React Native 0.88.2)` ([log](evidence/462/logs/prebuild-doctor-ios.out)). iOS `up` exit 0, 237s, build·install·launch pass, 최종 status `unknown`(Metro 번들 중) ([log](evidence/462/logs/prebuild-up-ios.out)). 5초 뒤 첫 화면이 떴고 `UIScene` 오류 없음 ([화면](evidence/462/screenshots/prebuild-ios-first-screen.png)). Android: JDK 없이는 doctor exit 1(`Unable to locate a Java Runtime`), `JAVA_HOME`을 mise temurin-17로 지정하면 doctor exit 0, `up` exit 0·`pass`, 권한 대화상자가 앞을 가려 본문은 못 봄 ([화면](evidence/462/screenshots/prebuild-android-permission-dialog.png)). 제목 문구는 `Expo project detected`가 아니라 doctor 줄 `Project — Expo (…)`로 보였다. |
| expo-router | 위 둘 중 해당하는 경로를 따른다. | managed 경로를 따랐다. doctor iOS exit 0, 같은 prebuild 경고 ([log](evidence/462/logs/router-doctor-ios.out)). iOS `up` exit 1, `project.detected`로 멈춤 ([log](evidence/462/logs/router-up-ios.out)). 폴더 생성 없음(`ls` 출력은 커밋하지 않음). prebuild한 router 표본은 만들지 않았다. |

고정 기록(`package-lock.json` sha256, 설치 버전)과 실행 환경, 못 확인한 것은 [evidence.md](evidence/462/evidence.md)에 있다.

Core 판정은 합성 fixture 테스트(`Tests/CoreTests/ProjectChecksTests.swift`의 `ExpoProjectDetectedTests`)가 본다. fixture는 실행 기록이 아니다.
