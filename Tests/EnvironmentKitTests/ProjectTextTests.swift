import Core
import EnvironmentKit
import Testing

@Suite("the project window's Korean for Core's sentences")
struct ProjectTextTests {
    @Test("a known sentence keeps its values, commands and paths")
    func sentences() {
        #expect(GUIText.projectText("least free storage at /Volumes/Data: 4.2 GB") == "남은 공간이 가장 적은 곳: /Volumes/Data: 4.2 GB")
        #expect(GUIText.projectText("SDK root /sdk; license acceptance missing: /sdk/licenses/a, /sdk/licenses/b")
            == "SDK 위치: /sdk. 동의하지 않은 라이선스: /sdk/licenses/a, /sdk/licenses/b")
        #expect(GUIText.projectText("Fix the bundling error in the Metro log at /tmp/a.b/metro.log and run mobile up again.")
            == "Metro 로그에서 번들 오류를 찾아 고치세요: /tmp/a.b/metro.log. 그다음 다시 실행(mobile up)하세요.")
        // The path holds the full stop that ends the sentence.
        #expect(GUIText.projectText("The whole build log is at /tmp/my. app/build.log.") == "빌드 로그에서 원인을 확인하세요: /tmp/my. app/build.log.")
        #expect(GUIText.projectText("Expected folders are missing: ios. Changes outside the approved plan: app.json, a.txt.")
            == "있어야 할 폴더가 없습니다: ios. 승인한 계획 밖에서 바뀐 파일이 있습니다: app.json, a.txt.")
    }

    @Test("findings that Core joins are all translated, and what a tool said stays")
    func joined() {
        #expect(GUIText.projectText("the build failed — error: no such module 'React'") == "빌드하지 못했습니다 — error: no such module 'React'")
        #expect(GUIText.projectText("2 environment checks failed — node is not on PATH") == "환경 확인 오류 2개 — PATH에 node가 없습니다")
        #expect(GUIText.projectText("no `ios/` directory — a managed project generates it on demand, so the native checks have nothing to read; node_modules is missing too")
            .hasSuffix("; node_modules 폴더도 없습니다"))
        #expect(GUIText.projectText("the offline Gradle model is not locally materialized — Gradle inputs are not materialized locally").hasSuffix(" — Gradle 파일이 이 Mac에 없습니다"))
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
                     "error: missing file; foo is not on PATH", "첫 줄 — bar is not on PATH"] {
            #expect(GUIText.projectText(text) == text)
        }
        #expect(GUIText.projectText("Select iPhone. Then wait.") == "고르세요: iPhone. Then wait.")
    }

    @Test("a step is named with its raw id beside it, for one platform too, and an unknown one keeps its id")
    func items() {
        #expect(GUIText.projectItem("host.storage") == "남은 저장 공간 (host.storage)")
        #expect(GUIText.projectItem("android.host.storage") == "남은 저장 공간 (android.host.storage)")
        #expect(GUIText.projectItem("android.sdk.package.platforms;android-35") == "Android SDK (android.sdk.package.platforms;android-35)")
        #expect(GUIText.projectItem("ios.tool.node.path") == "node 위치 (ios.tool.node.path)")
        #expect(GUIText.projectItem("validate") == "환경 검증 (validate)")
        #expect(GUIText.projectItem("metro: this project's Metro is still on 8081 after SIGTERM")
            == "Metro 개발 서버 (metro): 종료를 요청했지만 이 프로젝트의 Metro가 아직 실행 중입니다. 포트: 8081")
        #expect(GUIText.projectItem("android.claim: unknown") == "앱 사용 기록 (android.claim): 확인 불가")
        #expect(GUIText.projectItem("later.step") == "later.step")
    }

    @Test("a check without a name keeps Core's title")
    func titles() {
        func check(_ id: String) -> CheckResult { CheckResult(id: id, category: "c", title: "Core's title", outcome: .pass()) }
        #expect(GUIText.checkTitle(check("ruby.version")) == "Ruby 버전")
        #expect(GUIText.checkTitle(check("later.check")) == "Core's title")
    }
}
