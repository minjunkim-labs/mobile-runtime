import Core
@testable import EnvironmentKit
import Foundation
import Testing

@Suite("the project window's Korean for Core's sentences")
struct ProjectTextTests {
    @Test("a known sentence keeps its values, commands and paths")
    func sentences() {
        #expect(GUIText.projectText("least free storage at /Volumes/Data: 4.2 GB") == "남은 공간이 가장 적은 곳: /Volumes/Data: 4.2 GB")
        #expect(GUIText.projectText("missing SDK Platform android-36, Build Tools 36.0.0, NDK 27.1") == "없음: SDK Platform android-36, Build Tools 36.0.0, NDK 27.1")
        #expect(GUIText.projectText("missing Android Emulator, NDK 27.1") == "없음: Android Emulator, NDK 27.1")
        #expect(GUIText.projectText("missing executable android/gradlew, android/gradle/wrapper/gradle-wrapper.jar") == "없음: 실행할 수 있는 android/gradlew, android/gradle/wrapper/gradle-wrapper.jar")
        #expect(GUIText.projectText("SDK root /sdk; license acceptance missing: /sdk/licenses/a, /sdk/licenses/b")
            == "SDK 위치: /sdk. 동의하지 않은 라이선스: /sdk/licenses/a, /sdk/licenses/b")
        #expect(GUIText.projectText("Fix the bundling error in the Metro log at /tmp/a.b/metro.log and run mobile up again.")
            == "Metro 로그에서 번들 오류를 찾아 고치세요: /tmp/a.b/metro.log. 그다음 실행을 다시 누르세요.")
        // #554: the dialog comes first, and no command is named.
        #expect(GUIText.projectText("A permission dialog was open on emulator-5554, and com.a.b (pid 81) sent no bundle request to Metro on 8081 within 120 seconds of its launch. — No bundle request appeared in the Metro log at /v/metro.log after launch. adb reverse tcp:8081 and the Metro identity were confirmed at launch. App process pid 81: still running.")
            == "기기(emulator-5554)에 권한 창이 떠 있었습니다. 앱 com.a.b(pid 81)은 Metro(8081번 포트)에 번들을 120초 동안 요청하지 않았습니다. — 실행한 뒤 Metro 로그(/v/metro.log)에 번들 요청이 없습니다. 포트 연결(tcp:8081)과 Metro는 실행할 때 확인했습니다. 앱 프로세스(pid 81)는 켜져 있습니다.")
        #expect(GUIText.projectText("Run mobile up again and answer the permission dialog as soon as the device shows it.") == "앱을 다시 실행하고, 기기에 권한 창이 뜨면 바로 답하세요.")
        // Several generated inputs at once (#560).
        #expect(GUIText.projectText("selected SDK has no ios debug engine artifact marker; plugin metadata is missing for reachable Flutter plugins; Generated.xcconfig does not identify this SDK, app and entrypoint")
            == "이 Flutter SDK에 디버그 엔진(ios)이 없습니다; 이 앱이 쓰는 플러그인의 정보 파일이 없습니다; Generated.xcconfig가 이 SDK, 앱, 실행 파일을 가리키지 않습니다")
        #expect(GUIText.projectText("the offline Gradle model is not locally materialized — The wrapper and project inputs must already exist locally; inspection never downloads them")
            == "Gradle을 오프라인으로 읽는 데 필요한 파일이 이 Mac에 없습니다 — Gradle과 프로젝트 파일이 이 Mac에 먼저 있어야 합니다. 확인할 때는 내려받지 않습니다")
        // The path holds the full stop that ends the sentence.
        #expect(GUIText.projectText("The whole build log is at /tmp/my. app/build.log.") == "빌드 로그에서 원인을 확인하세요: /tmp/my. app/build.log.")
        #expect(GUIText.projectText("Expected folders are missing: ios. Changes outside the approved plan: app.json, a.txt.")
            == "있어야 할 폴더가 없습니다: ios. 승인한 계획 밖에서 바뀐 파일이 있습니다: app.json, a.txt.")
    }

    @Test("every listed sentence gets its own Korean, not that of a wider template")
    func everyRow() {
        for (table, translate) in [(GUIText.projectSentences + GUIText.sentences, GUIText.projectText), (GUIText.sentences, GUIText.appFileSentences),
                                   (GUIText.conditions, { GUIText.appFileCondition(AppFilePrerequisite(id: "x", satisfied: false, observed: $0, action: "x")).observed })] {
            for row in table {
                // A different value for each place; the same ones are expected in the Korean.
                func filled(_ text: String) -> String {
                    let parts = text.components(separatedBy: "{}")
                    return parts.indices.dropFirst().reduce(parts[0]) { "\($0)v\($1)\(parts[$1])" }
                }
                #expect(translate(filled(row.core)) == filled(row.korean), "\(row.core)")
            }
        }
    }

    @Test("what has to be chosen is named, one or several")
    func selection() {
        #expect(GUIText.projectText("Select device, platform.") == "고르세요: device, platform.")
    }

    @Test("findings that Core joins are all translated, and what a tool said stays")
    func joined() {
        #expect(GUIText.projectText("the build failed — error: no such module 'React'") == "빌드하지 못했습니다 — error: no such module 'React'")
        #expect(GUIText.projectText("2 environment checks failed — node is not on PATH") == "환경 확인 오류 2개 — PATH에 node가 없습니다")
        #expect(GUIText.projectText("no `ios/` directory — a managed project generates it on demand, so the native checks have nothing to read; node_modules is missing too")
            .hasSuffix("; node_modules 폴더도 없습니다"))
        #expect(GUIText.projectText("the offline Gradle model is not locally materialized — Gradle inputs are not materialized locally").hasSuffix(" — Gradle 파일이 이 Mac에 없습니다"))
    }

    @Test("who holds the Metro port is in Korean, and what the port answered stays")
    func metroPort() {
        #expect(GUIText.projectText("port 8081 is held by another project's Metro — it is serving /tmp/other app") == "다른 프로젝트의 Metro가 8081번 포트를 쓰고 있습니다 — 그 프로젝트: /tmp/other app")
        #expect(GUIText.projectText("port 8081 is held by something that is not Metro — <html>hello</html>") == "Metro가 아닌 프로그램이 8081번 포트를 쓰고 있습니다 — <html>hello</html>")
        #expect(GUIText.projectText("port 8081 is held by something that is not Metro — curl exited 52 — the port answered but Metro did not")
            == "Metro가 아닌 프로그램이 8081번 포트를 쓰고 있습니다 — 포트는 응답했지만 Metro의 응답이 아닙니다(curl 종료 코드 52)")
        #expect(GUIText.projectText(MetroVerdict.silent(observed: "no answer to /status within 8 seconds").blocker(port: 8081)?.message ?? "")
            == "8081번 포트를 쓰는 프로그램이 제때 응답하지 않았습니다 — 8초 동안 답이 없었습니다")
        #expect(GUIText.projectText("port 8081 answered, but which project's Metro is there could not be confirmed — packager-status:running, with no project root header")
            == "8081번 포트가 응답했지만 어느 프로젝트의 Metro인지 확인하지 못했습니다 — Metro가 프로젝트 위치를 알려 주지 않았습니다")
        #expect(GUIText.projectText("port:8081 is in use: a running process holds it and its owner record is missing or unreadable")
            == "사용 중입니다: port:8081 — 실행 중인 작업이 쓰고 있지만 그 기록을 읽을 수 없습니다")
    }

    @Test("the window names its own button for a command, and the check that another one waits for")
    func window() {
        #expect(GUIText.projectText("The Metro this run started is still on 8081 — `mobile down` stops it.")
            == "이번에 켠 Metro가 아직 실행 중입니다. 포트: 8081. 끄려면 종료를 누르세요.")
        #expect(GUIText.projectButton("mobile down --platform android") == "종료를 누르세요.")
        #expect(GUIText.projectButton("sdkmanager --licenses") == nil)
        #expect(GUIText.projectText("depends on `android.sdk`, which did not pass") == "먼저 Android SDK 확인을 통과해야 합니다")
        #expect(GUIText.projectText("depends on `other.check`, which did not pass") == "먼저 other.check 확인을 통과해야 합니다")
    }

    @Test("why a launch or an approved preparation stopped is in Korean, with the tool's own code after it")
    func stopped() {
        #expect(GUIText.projectText("Could not read bounded Flutter app log history. [query-timeout]") == "Flutter 앱 로그를 읽지 못했습니다. [query-timeout]")
        #expect(GUIText.projectText("`xcrun simctl launch` started the app without printing a pid — it printed nothing")
            == "`xcrun simctl launch` 명령이 앱을 켰지만 프로세스 번호를 알려 주지 않았습니다 — 출력이 없습니다")
        #expect(GUIText.projectText("Approved installation identity is no longer available before commit") == "승인한 설치 항목이 지금 계획에 없습니다")
    }

    @Test("what the SDK, the Emulator and the compatibility matrix ask for is in Korean, also behind another finding")
    func sdkAndMatrix() {
        let gradle = "이 Mac에서 읽은 Gradle 설정과 Gradle wrapper가 있어야 합니다. SDK 조건을 짐작하지 않습니다."
        #expect(GUIText.projectText("An exact locally evaluated Gradle model and wrapper are required; setup does not guess SDK requirements.") == gradle)
        #expect(GUIText.projectText("neither android/local.properties sdk.dir nor ANDROID_HOME declares the SDK root; An exact locally evaluated Gradle model and wrapper are required; setup does not guess SDK requirements.")
            == "android/local.properties 파일의 sdk.dir에도 ANDROID_HOME에도 SDK 위치가 없습니다; " + gradle)
        #expect(GUIText.projectText("Exact SDK root, AVD home, selected Gradle target and minSdk are required before Emulator preparation.")
            == "Emulator를 준비하려면 SDK 위치, AVD 폴더, Gradle 대상, minSdk가 먼저 정해져야 합니다.")
        #expect(GUIText.projectText("the compatibility matrix has no row for react-native 0.99.0 from node_modules/react-native (it covers 0.74–0.87)")
            == "호환표에 react-native 0.99.0 버전이 없습니다. 버전을 읽은 곳: node_modules/react-native, 호환표 범위: 0.74–0.87")
    }

    @Test("a native project is named in Korean, other frameworks by their own name")
    func frameworks() {
        #expect([ProjectFramework.nativeIOS, .nativeAndroid, .reactNative, .flutter].map(GUIText.framework)
            == ["iOS 네이티브", "Android 네이티브", "React Native", "Flutter"])
        #expect(GUIText.projectText("native iOS at App/ — App.xcodeproj") == "iOS 네이티브, 폴더: App/ — App.xcodeproj")
    }

    @Test("an uncertain result does not read as a certain one")
    func uncertainty() {
        #expect(GUIText.projectText("check could not run — timed out") == "확인을 실행하지 못했습니다 — timed out")
        #expect(GUIText.projectText("Node 22.1.0, and this project declares no Node version — mobile cannot tell whether the one here would do")
            == "Node 22.1.0. 이 프로젝트가 Node 버전을 정하지 않아, 맞는지 알 수 없습니다")
    }

    @Test("unknown text, and a tool's line that only resembles a sentence, stays as it was written")
    func unknown() {
        for text in ["", "error: linker command failed", "the build failed because of a script", "node is not on PATH yet",
                     "error: missing file; foo is not on PATH", "error: Info.plist could not be read", "unknown option: --foo",
                     "missing return in a function expected to return 'Int'", "missing required module 'React'", "missing executable foo",
                     "Select a different way.", "첫 줄 — bar is not on PATH"] {
            #expect(GUIText.projectText(text) == text)
        }
        #expect(GUIText.projectText("Set ios.scheme to one of them. Then wait.") == "ios.scheme에 그중 하나를 쓰세요. Then wait.")
    }

    @Test("a step is named without its raw id, for one platform too, and an unknown one keeps its id")
    func items() {
        #expect(GUIText.projectItem("host.storage") == "남은 저장 공간")
        #expect(GUIText.projectItem("android.host.storage") == "남은 저장 공간")
        #expect(GUIText.projectItem("ios.tool.node.path") == "node 위치")
        #expect(GUIText.projectItem("validate") == "환경 검증")
        #expect(GUIText.projectItem("metro: this project's Metro is still on 8081 after SIGTERM")
            == "Metro 개발 서버: 종료를 요청했지만 이 프로젝트의 Metro가 아직 실행 중입니다. 포트: 8081")
        #expect(GUIText.projectItem("android.claim: unknown") == "앱 사용 기록: 확인 불가")
        #expect(GUIText.projectItem("later.step") == "later.step")
        // A package that cannot be prepared is named, a missing location or requirement is the SDK itself.
        #expect(GUIText.projectItem("android.sdk.cmdline-tools;23.0") == "Android SDK · cmdline-tools;23.0")
        #expect(["root", "requirements"].map { GUIText.projectItem("android.sdk.\($0)") } == ["Android SDK", "Android SDK"])
        // Two packages stay apart; the same check of two platforms is one line.
        #expect(GUIText.projectItems(["android.sdk.package.platforms;android-36", "android.sdk.package.build-tools;36.0.0", "ios.host.storage", "android.host.storage"])
            == "platforms;android-36, build-tools;36.0.0, 남은 저장 공간")
    }

    @Test("what a manual step asks for, and a Node that gave no version, are in Korean")
    func requirements() {
        #expect(GUIText.projectText("an existing compatible AVD; Phase 4A does not create one") == "이미 만든 맞는 AVD")
        #expect(GUIText.projectText("all SDK packages required by :app") == ":app에 필요한 모든 SDK 패키지")
        #expect(GUIText.projectText("10 GiB free recommended; actual project requirements vary") == "여유 공간 10 GiB 권장(프로젝트마다 다름)")
        #expect(GUIText.projectText("existing Podfile.lock; declared installation") == "Podfile.lock과 선언한 설치 명령")
        #expect(GUIText.projectText("multiple compatible installed AVDs: A, B") == "맞는 AVD가 여러 개입니다: A, B")
        #expect(GUIText.projectText("`node --version` did not report a version") == "`node --version` 명령이 버전을 알려 주지 않았습니다")
        #expect(GUIText.projectText("`node --version` did not report a version, and this project declares no Node version — mobile cannot tell whether the one here would do")
            == "`node --version` 명령이 버전을 알려 주지 않았습니다. 이 프로젝트가 Node 버전을 정하지 않아, 맞는지 알 수 없습니다")
        // The tool's own words stand in the observed line above, so the advice only says what to do.
        let said = "the diagnostic above is what"
        #expect(GUIText.projectText("`node` is on PATH but reports no version, so it cannot be used. Fix whatever provides it — \(said) it said — then re-run mobile doctor.")
            == "PATH에 있는 `node` 명령을 제공하는 도구를 고치고 다시 확인하세요.")
        #expect(GUIText.projectText("`ruby` is a shim provided by rbenv, and it reports no version. Fix rbenv — \(said) it said — then re-run mobile doctor.")
            == "`ruby` 명령은 rbenv의 shim이니 rbenv 설정을 고치고 다시 확인하세요.")
        #expect(GUIText.projectText("`node` is a shim provided by mise, and mise refused it. Ask mise to diagnose its setup — \(said) mise said.")
            == "`node` 명령은 mise의 shim이니 mise 설정을 점검하세요.")
        #expect(GUIText.projectText("`node` is a shim provided by mise, and mise refused it. This repo commits a mise config, so trust it first — \(said) mise said.")
            == "`node` 명령은 mise의 shim이니 먼저 저장소의 mise 설정을 신뢰하도록 직접 허용하세요.")
        // The same step stands on a screen with nothing to approve, so it does not ask for an approval.
        #expect(!GUIText.projectText("Review mobile setup --plan for approved SDK package installation. Runtime provisioning and license acceptance remain manual.").contains("승인"))
    }

    @Test("a check without a name keeps Core's title")
    func titles() {
        func check(_ id: String) -> CheckResult { CheckResult(id: id, category: "c", title: "Core's title", outcome: .pass()) }
        #expect(GUIText.checkTitle(check("ruby.version")) == "Ruby 버전")
        #expect(GUIText.checkTitle(check("later.check")) == "Core's title")
    }

    @Test("a choice is named as its picker, not as an option of the command line")
    func options() {
        #expect(GUIText.projectText("Select --scheme, --configuration before starting changes.") == "바꾸기 전에 고르세요: Scheme, 빌드 구성.")
        #expect(GUIText.projectText("Select --app.") == "고르세요: 앱.")
    }

    @Test("what picked an install command, and how a tool ended, are in Korean")
    func evidence() {
        let install = "프로젝트 의존성을 설치하세요. 환경 확인은 설치하지 않습니다. "
        let core = "Install the project's dependencies — doctor never installs them for you. "
        #expect(GUIText.projectText(core + "`yarn.lock` is what picks it.") == install + "명령은 `yarn.lock` 파일에 맞춰 골랐습니다.")
        #expect(GUIText.projectText(core + "`yarn.lock` at the workspace root is what picks it.") == install + "명령은 작업공간 최상위 폴더의 `yarn.lock` 파일에 맞춰 골랐습니다.")
        #expect(GUIText.projectText("`package.json` `scripts.pod-install` is what picks it.") == "명령은 `package.json` 파일의 `scripts.pod-install` 항목에 맞춰 골랐습니다.")
        #expect(GUIText.projectText("Pinned artifact download failed (\(TerminationStatus.exited(1)))") == "설치 파일을 내려받지 못했습니다(종료 코드 1)")
        #expect(GUIText.projectText("expo prebuild failed (\(TerminationStatus.signaled(9))): boom") == "expo prebuild가 신호 9번으로 끝났습니다: boom")
    }

    @Test("a prebuild that changed nothing does not ask to look at changed files")
    func prebuildNextStep() {
        func next(_ state: String, _ changes: ExpoPrebuildChanges?) -> String? {
            var operation = ExpoPrebuildOperation(id: "op")
            operation.state = state
            operation.changes = changes
            operation.log = "/tmp/expo-prebuild.log"
            operation.nextAction = "Read the log. Runstir did not restore or delete any file; inspect the listed changes before trying again."
            return GUIText.prebuildNextStep(operation)
        }
        let listed = next("partial", ExpoPrebuildChanges(modified: ["app.json"]))
        #expect(listed?.contains("바뀐 파일을 확인") == true)
        for state in ["failed", "partial", "cancelled"] {
            #expect(next(state, ExpoPrebuildChanges(filesBefore: 4, filesAfter: 4))?.hasSuffix("바뀐 파일은 없습니다.") == true)
        }
        #expect(next("failed", ExpoPrebuildChanges())?.contains("로그") == true)
        // What changed is not known.
        #expect(next("failed", nil) == listed)
    }
}
