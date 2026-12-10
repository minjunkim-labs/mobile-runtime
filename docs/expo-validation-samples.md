# Expo 검증 표본

[#462](https://github.com/minjunkim-labs/mobile-runtime/issues/462)의 표본 확정 기록이다. 버전은 npm 레지스트리에서 2026-12-10에 읽은 값이다. 실제 Runstir 실행 기록은 아직 없다. 아래 "실행 기록" 칸이 채워지기 전에는 Expo 지원을 주장하지 않는다.

## 표본 세 종류

| 종류 | 표본 | 고정 버전 | 만드는 법 |
| --- | --- | --- | --- |
| managed | `expo-template-blank` | `55.1.39` (`expo ~55.0.32`, `react-native 0.83.10`) | 이 템플릿 tarball을 풀고 `npm install`. `ios/`·`android/`가 없다. |
| prebuild된 앱 | 위 managed 표본에 공식 prebuild | 위 표본이 설치한 `expo`의 `@expo/cli` | managed 표본 폴더에서 `npx expo prebuild`. 생성은 사람이 한다. Runstir의 prebuild 계획·승인·실행은 #464 몫이다. |
| expo-router | `expo-template-default` | `55.1.40` (`expo ~55.0.32`, `expo-router ~55.0.18`, `react-native 0.83.10`) | 위와 같다. 이 템플릿은 managed이고 expo-router를 쓴다. |

실제 앱 표본으로 Mattermost `c2fe3beda22befd2178dce431793c09111ed903e`(`expo 55.0.23`, `react-native 0.83.9`, ExpoRouter `55.0.14`, `ios/`·`android/`가 저장소에 있음)가 있다. 이 앱은 prebuild된 expo-router 앱에 해당한다.

**고정되는 것과 아닌 것.** 템플릿 버전과 tarball 무결성은 고정된다. 템플릿 안의 `expo ~55.0.32`·`expo-router ~55.0.18`은 범위이고 tarball에 lockfile이 없다. 그래서 `npm install`은 실행하는 날마다 다른 하위 의존성을 고를 수 있다. 실행 기록을 만들 때 첫 설치가 만든 `package-lock.json`의 sha256과 설치된 `expo`·`@expo/cli`·`react-native` 정확한 버전을 함께 기록한다. 그 기록이 있어야 표본이 고정된 것이다.

템플릿 tarball 무결성(npm `dist.integrity`):

- `expo-template-blank@55.1.39`: `sha512-69dY3Du/t39U0NJLLwnk0jDl2gXF7dVpfOkvsOaDmCn8vIM/asZASnmqAuaKhCPBoqBhlb9UnjBvcfMK32WpiA==`
- `expo-template-default@55.1.40`: `sha512-S+MdOkvcK+1NbMtibqx9ejSoXiTLoCLbsFjZz5m4O2TAfnN/fzc8Eyic/BuPg1lBN28r4FkFR/H2yuabWgRRQA==`

세 표본 모두 React Native `0.83`이라 [호환 매트릭스](../Sources/Core/Resources/matrix.json)에 행이 있다(Xcode `16.1`). 매트릭스에 `expo` 행은 없고, 판정은 React Native 버전으로 한다.

## ADR-0022·0023 확인

두 ADR은 Mattermost의 생성 ExpoRouter framework target 하나의 Debug 배포 하한을 다룬다. ADR-0022는 ExpoRouter target의 `15.1`을 Swift가 받지 않은 실패(`16.0+` 요구)를, ADR-0023은 `16.0`으로 컴파일하는 앱이 `16.4` 모듈을 import하지 못한 실패를 다룬다. 이 값은 Runstir 제품 코드가 아니라 외부 수동 준비다. 이 PR은 그 준비를 하지 않고 코드에 넣지도 않는다. 두 ADR은 Expo를 인식하는 방법을 정하지 않았다. Expo 인식 근거는 이 저장소 코드와 `package.json`의 `expo` 선언뿐이다.

[attempt-22](rn-baseline-212-attempt-22.md)는 Mattermost의 iOS 첫 화면을 직접 실행으로 확인한 기록이다. Runstir를 사용하지 않았다. Runstir 실행 기록으로 세지 않는다.

## 실행 기록

| 표본 | 기대 | Runstir 실행 기록 |
| --- | --- | --- |
| managed | `mobile doctor`가 `project.detected` 경고와 prebuild 명령을 낸다. iOS `up`은 그 경고에서 멈춘다. 폴더가 생기지 않는다. | 없음. Mac 필요 |
| prebuild된 앱 | React Native와 같은 경로로 doctor·up이 진행되고, 제목이 `Expo project detected`다. | 없음. Mac 필요 |
| expo-router | 위 둘 중 해당하는 경로를 따른다. | 없음. Mac 필요 |

Core 판정은 합성 fixture 테스트(`Tests/CoreTests/ProjectChecksTests.swift`의 `ExpoProjectDetectedTests`)가 본다. fixture는 실행 기록이 아니다.
