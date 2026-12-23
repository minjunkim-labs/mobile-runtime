import Core
import Foundation

/// One change plan read as "what one approval installs" and "what a person must do". The GUI shows it; the
/// CLI prints the same `PreparationPlan`. Execution stays in `PreparationExecution`, which runs only the plan's
/// `install` and `align` steps after the exact plan-id is approved; `approvalScope` names exactly those steps.
public struct EnvironmentInstallPlan: Equatable, Sendable {
    public struct Install: Equatable, Sendable {
        public let id: String
        public let package: String
        public let version: String
        /// Every place the install writes (an AVD also writes its pointer file); existing versions beside it are kept.
        public let destinations: [String]
        public let note: String?
    }

    /// Runs repository scripts, so it also needs repository trust (`--trust-repository`), separate from approval.
    public struct Alignment: Equatable, Sendable {
        public let id: String
        public let target: String
        public let command: String?
    }

    /// Steps Runstir never does for the user. Each is finished by hand and followed by 다시 확인.
    public enum HumanKind: String, Equatable, Sendable, CaseIterable {
        case repositoryTrust, license, adminRights, executionTrust, manual
    }

    public struct HumanStep: Equatable, Sendable {
        public let id: String
        public let kind: HumanKind
        public let summary: String?
        /// Where the person acts (e.g. the folder that needs write access) and what it must reach.
        public let target: String?
        public let required: String?
        public let command: String?
    }

    public let planID: String
    public let installs: [Install]
    public let alignments: [Alignment]
    public let humanSteps: [HumanStep]

    /// Step ids an approval of `planID` may change. Nothing else is installed or aligned.
    public var approvalScope: Set<String> { Set(installs.map(\.id) + alignments.map(\.id)) }
    public var isApprovable: Bool { !approvalScope.isEmpty }

    public init(_ plan: PreparationPlan) {
        planID = plan.id
        // The same filters `PreparationExecution` runs after approval, so the scope shown is the scope executed.
        installs = plan.steps.filter { $0.kind == "install" }.map { step in
            Install(id: step.id, package: step.installation?.package ?? step.id, version: step.installation?.revision ?? step.required ?? "",
                    destinations: step.installation?.mutationTargets.map(\.path) ?? [step.target], note: step.remediation?.summary)
        }
        alignments = plan.steps.filter { $0.kind == "align" }.map { Alignment(id: $0.id, target: $0.target, command: $0.command) }
        let manual = plan.steps.filter { !["install", "align"].contains($0.kind) }.map { step in
            HumanStep(id: step.id, kind: Self.humanKind(step.kind), summary: step.remediation?.summary ?? step.observed,
                      target: step.target, required: step.required, command: step.command)
        }
        let trust = alignments.isEmpty ? [] : [HumanStep(id: "repository.trust", kind: .repositoryTrust, summary: nil, target: nil, required: nil, command: nil)]
        humanSteps = trust + manual
    }

    private static func humanKind(_ kind: String) -> HumanKind {
        switch kind {
        case "license": .license
        case "permission": .adminRights
        case "trust": .executionTrust
        default: .manual
        }
    }
}

public extension GUIText {
    /// A planned package in words. The raw id stays in the technical details; an unknown one keeps it here too.
    static func plannedPackage(_ id: String) -> (name: String, purpose: String?) {
        switch id {
        case "tools.mise": ("mise", "도구 버전 관리")
        case "tools.node": ("Node.js", "JavaScript 실행")
        case "tools.ruby": ("Ruby", "CocoaPods 실행")
        case "tools.java": ("JDK", "Android 빌드")
        case "ios.runtime": ("iOS 시뮬레이터 런타임", nil)
        case "ios.simulator": ("iOS 시뮬레이터 기기", nil)
        case "android.avd": ("Android 에뮬레이터 기기", nil)
        default: (id, nil)
        }
    }

    /// What the person does for each kind of human step. Runstir never accepts, grants or trusts on their behalf.
    static func humanStep(_ kind: EnvironmentInstallPlan.HumanKind) -> (title: String, guidance: String) {
        switch kind {
        case .repositoryTrust: ("저장소 스크립트 실행 허용",
            "의존성 정렬은 이 저장소의 스크립트를 실행합니다. 계획 승인과 별도로 세부 선택의 저장소 스크립트 실행 허용을 직접 켜세요.")
        case .license: ("라이선스 동의",
            "Runstir는 라이선스에 대신 동의하지 않습니다. 안내한 도구에서 내용을 읽고 직접 동의하세요.")
        case .adminRights: ("관리자 권한·쓰기 권한",
            "Runstir는 관리자 권한을 요청하지 않습니다. 안내한 위치의 권한을 직접 확인하거나 허용하세요.")
        case .executionTrust: ("프로젝트 실행 환경 신뢰",
            "이 프로젝트의 실행 환경 설정을 직접 확인하고 신뢰하세요.")
        case .manual: ("직접 준비",
            "Runstir가 설치하지 않는 항목입니다. 안내대로 직접 준비하세요.")
        }
    }

    /// Exactly what one approval does, and what it does not. The plan-id stands next to the approve button.
    /// `approved`: the plan is being applied.
    static func approvalScope(_ plan: EnvironmentInstallPlan, approved: Bool = false) -> String {
        var parts: [String] = []
        if !plan.installs.isEmpty { parts.append("도구 \(plan.installs.count)개 설치") }
        if !plan.alignments.isEmpty { parts.append("의존성 정렬 \(plan.alignments.count)단계") }
        return "\(approved ? "승인한" : "승인하면 이") 계획의 \(parts.joined(separator: ", "))만 합니다. 목록에 없는 도구는 설치하지 않습니다. 준비 중에 목록 밖의 프로젝트 파일이 바뀌면 멈추고 바뀐 파일을 보여 줍니다. "
            + "실행 직전에 계획이 달라졌으면 설치를 시작하지 않고 다시 승인을 요청합니다."
    }
}
