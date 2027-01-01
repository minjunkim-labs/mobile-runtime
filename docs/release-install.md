# Runstir 설치

Runstir는 모바일 프로젝트의 환경을 준비하고 앱을 실행해 주는 Mac 앱입니다. 지금은 베타입니다.

베타 버전은 `0.1.0-beta.1`처럼 표시합니다. [공개한 버전 목록](https://github.com/minjunkim-labs/mobile-runtime/releases)에 베타가 없으면 아직 공개하기 전이고, 아래의 Mac 앱 설치는 되지 않습니다.

- **필요한 것:** Apple Silicon Mac, macOS 14 이상
- **실행할 수 있는 것:** iOS 앱을 실행하려면 Xcode 27 이상이 필요합니다.

## 먼저 알아 둘 것

**이 베타는 Apple의 서명과 공증을 받지 않았습니다.** 서명은 만든 사람을 Apple이 확인했다는 표시이고, 공증은 Apple이 알려진 악성 코드가 있는지 검사했다는 표시입니다. 둘 다 정식판부터 받습니다.

그래서 만든 사람을 믿을지는 직접 정해야 합니다. 소스는 [모두 공개](https://github.com/minjunkim-labs/mobile-runtime)되어 있습니다. Runstir는 승인을 받고 이 Mac에 개발 도구를 설치하며, 고른 프로젝트의 빌드 코드를 실행합니다. 회사가 관리하는 Mac이라면 먼저 관리자에게 물어보세요.

## 설치 방법 고르기

| | Homebrew | DMG |
| --- | --- | --- |
| 이런 분께 | Xcode가 있는 분(추천) | Xcode나 Homebrew가 없는 분 |
| 하는 일 | 공개된 소스를 내 Mac에서 앱으로 만듭니다 | 만들어 둔 앱을 내려받습니다 |
| 첫 실행 | 경고 없이 열립니다 | macOS가 한 번 막습니다. 직접 허용해야 합니다 |
| 업데이트 | 명령 한 줄 | 새로 내려받고 다시 허용합니다 |

## Homebrew로 설치하기

[Homebrew](https://brew.sh)와 Xcode 26.6 이상이 필요합니다. Xcode를 한 번도 열지 않았다면 먼저 열어 라이선스에 동의하세요.

1. 터미널에서 Runstir의 설치 목록을 등록합니다.

   ```sh
   brew tap minjunkim-dev/runstir https://github.com/minjunkim-labs/mobile-runtime
   ```

   `remote mismatch`로 끝나면 예전 주소로 등록되어 있는 것입니다. 같은 명령에 `--custom-remote`를 넣어(`brew tap --custom-remote …`) 주소를 바꾸세요.

2. 설치합니다. 내 Mac에서 빌드하므로 4분쯤 걸립니다. Mac에 따라 더 걸릴 수 있습니다.

   ```sh
   brew install minjunkim-dev/runstir/runstir-app
   ```

3. 엽니다.

   ```sh
   open "$(brew --prefix)/opt/runstir-app/Runstir.app"
   ```

4. 응용 프로그램 폴더에서도 열고 싶으면 연결해 둡니다. 이미 DMG로 설치한 Runstir가 있으면 그 앱을 먼저 휴지통에 넣으세요.

   ```sh
   ln -s "$(brew --prefix)/opt/runstir-app/Runstir.app" /Applications/Runstir.app
   ```

**경고가 없는 이유:** macOS는 인터넷에서 내려받은 앱을 처음 열 때 검사합니다. 이 앱은 내 Mac에서 만들었으므로 그 검사 대상이 아닙니다. Apple이 확인했다는 뜻은 아닙니다.

업데이트:

```sh
brew update
brew upgrade minjunkim-dev/runstir/runstir-app
```

빌드가 실패하면 [문제를 알려 주세요](#문제가-생기면). 그동안은 DMG로 설치할 수 있습니다.

## DMG로 설치하기

1. [공개한 버전 목록](https://github.com/minjunkim-labs/mobile-runtime/releases)에서 `Runstir-<버전>-macos-arm64.dmg`와 이름이 같은 `.sha256` 파일을 내려받습니다.

2. 파일이 바뀌지 않았는지 확인합니다. 터미널에서 아래 명령을 실행하고 `OK`가 나오는지 보세요. 버전은 내려받은 파일에 맞춥니다.

   ```sh
   cd ~/Downloads
   version=0.1.0-beta.1
   shasum -a 256 -c "Runstir-$version-macos-arm64.dmg.sha256"
   ```

   `OK`가 아니면 열지 말고 지운 뒤 다시 내려받으세요. 이 확인은 공개한 파일과 같다는 것만 보여 줍니다. 안전하다는 보증은 아닙니다.

3. DMG를 열고 `Runstir`를 `Applications` 폴더로 끌어다 놓습니다.

4. `Runstir`를 엽니다. macOS가 악성 소프트웨어가 있는지 확인할 수 없다고 알리며 막습니다. 공증을 받지 않은 앱이라서 나오는 경고입니다. `완료`를 누르세요.

5. 파일을 확인했고 열기로 정했으면 `시스템 설정` → `개인정보 보호 및 보안`에서 아래로 내려 `그래도 열기`를 누릅니다. 버튼은 막힌 뒤 약 1시간 동안만 보입니다. 사라졌으면 Runstir를 다시 열어 보세요.

6. 다시 확인하는 창에서 열기를 고르고 로그인 암호를 입력합니다. 다음부터는 바로 열립니다.

**`손상되었기 때문에 열 수 없습니다`가 나오면** 여는 방법을 찾지 말고 지운 뒤 [알려 주세요](#문제가-생기면). 파일이 바뀌었거나 저희가 잘못 만든 것입니다. macOS의 보안 기능을 끄거나 터미널 명령으로 경고를 없애라는 글은 따르지 마세요.

업데이트할 때는 새 DMG로 1번부터 다시 하고 기존 앱을 바꿉니다. 한 번 더 허용해야 합니다.

## 명령줄 도구만 설치하기

터미널에서 쓰는 `mobile` 명령입니다. Mac 앱에는 들어 있지 않고, Mac 앱에 필요하지도 않습니다.

```sh
brew tap minjunkim-dev/runstir https://github.com/minjunkim-labs/mobile-runtime
brew install minjunkim-dev/runstir/runstir
mobile --version
```

Homebrew 없이 설치하기:

1. [공개한 버전 목록](https://github.com/minjunkim-labs/mobile-runtime/releases)에서 `runstir-<버전>-macos-arm64.tar.gz`와 이름이 같은 `.sha256` 파일을 내려받아 확인합니다. 아래 버전은 예시이니 내려받은 파일에 맞추세요.

   ```sh
   cd ~/Downloads
   version=0.1.0-alpha.4
   shasum -a 256 -c "runstir-$version-macos-arm64.tar.gz.sha256"
   ```

2. 압축을 풀고 폴더째 옮깁니다. 실행 파일과 두 `.bundle` 폴더가 같은 곳에 있어야 합니다.

   ```sh
   tar -xzf "runstir-$version-macos-arm64.tar.gz"
   mkdir -p "$HOME/.local/lib/runstir" "$HOME/.local/bin"
   mv "runstir-$version-macos-arm64" "$HOME/.local/lib/runstir/"
   ln -s "$HOME/.local/lib/runstir/runstir-$version-macos-arm64/mobile" "$HOME/.local/bin/mobile"
   export PATH="$HOME/.local/bin:$PATH"
   mobile --version
   ```

   macOS가 막으면 checksum을 먼저 확인하고 위의 DMG 5번과 같은 방법으로 허용하세요.

믿는 프로젝트 폴더에서 실행합니다. `mobile`은 프로젝트의 Gradle, package manager, Podfile 코드를 실행합니다. 검토하지 않은 프로젝트를 민감한 환경값이 있는 곳에서 실행하지 마세요.

```sh
mobile doctor --json
mobile up
mobile down
# Android
mobile doctor --platform android --json
mobile up --platform android
mobile down --platform android
```

부족한 것이 있으면 [환경 준비 안내](https://github.com/minjunkim-labs/mobile-runtime/blob/main/docs/environment-setup.md)를 보세요.

## 확인한 범위

배포마다 실제로 실행해 본 macOS, 도구, 프로젝트 조합을 릴리스 노트에 적습니다. 적지 않은 조합은 확인하지 않은 것입니다. macOS 14부터 열 수 있게 만들었지만 모든 버전에서 실행해 보지는 않았습니다.

## 지우기

먼저 Runstir를 완전히 종료합니다.

| 설치한 방법 | 지우는 방법 |
| --- | --- |
| Homebrew의 Mac 앱 | `brew uninstall minjunkim-dev/runstir/runstir-app`. 응용 프로그램 폴더에 연결해 뒀으면 `/Applications/Runstir.app`도 휴지통에 넣습니다 |
| DMG의 Mac 앱 | 응용 프로그램 폴더의 `Runstir`를 휴지통에 넣습니다 |
| Homebrew의 `mobile` | `brew uninstall minjunkim-dev/runstir/runstir` |
| archive의 `mobile` | `~/.local/bin/mobile` 링크와 `~/.local/lib/runstir` 폴더를 지웁니다 |

Homebrew에서 다 지웠으면 `brew untap minjunkim-dev/runstir`로 설치 목록도 지웁니다.

앱을 지워도 아래는 남습니다. 필요 없으면 직접 지우세요.

- `~/Library/Application Support/dev.runstir`: Runstir가 받은 Flutter SDK
- `~/Library/Caches/dev.runstir`: 작업 기록과 Runstir가 만든 기기의 목록. 지우면 Runstir가 만든 기기를 구분하지 못합니다
- `~/Library/Logs/dev.runstir`: Flutter 실행의 보호 기록
- `~/Library/Preferences/dev.runstir.gui.plist`: 앱 설정
- 임시 폴더의 `mobile` 폴더: 실행 로그와 iOS 빌드 결과. macOS가 나중에 비웁니다. 바로 지우려면 터미널에서 `open "$TMPDIR"`로 엽니다
- 승인하고 설치한 도구와 기기: Node, Ruby, JDK, Android SDK, Simulator, Emulator. 다른 프로젝트에서도 쓸 수 있으니 확인하고 지우세요

프로젝트 파일은 지우지 않습니다.

## 문제가 생기면

[GitHub Issue](https://github.com/minjunkim-labs/mobile-runtime/issues/new)에 Runstir 버전, 설치 방법, macOS와 Xcode 버전, 화면에 나온 문구를 적어 주세요. Issue는 누구나 볼 수 있으니 로그 전체나 비밀값은 붙이지 마세요.
보안 문제는 [비공개로 알려 주세요](https://github.com/minjunkim-labs/mobile-runtime/security/advisories/new).
