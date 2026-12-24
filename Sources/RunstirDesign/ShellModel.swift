import Foundation

/// One row of the shell sidebar. The last three are placeholders for post-1.0 tools.
public enum SidebarItem: String, CaseIterable, Sendable {
    case devices, projects, appFiles
    case appCenter, testTools, logs

    public var title: String {
        switch self {
        case .devices: "기기"
        case .projects: "프로젝트"
        case .appFiles: "앱 파일"
        case .appCenter: "앱 센터"
        case .testTools: "테스트 도구"
        case .logs: "로그"
        }
    }

    public var symbol: String {
        switch self {
        case .devices: "iphone"
        case .projects: "folder"
        case .appFiles: "shippingbox"
        case .appCenter: "square.grid.2x2"
        case .testTools: "wrench.and.screwdriver"
        case .logs: "text.alignleft"
        }
    }

    /// Text shown with the rows that do nothing yet, so the state never rests on color alone.
    public var tag: String? { isAvailable ? nil : "1.0 이후" }
    public var isAvailable: Bool { Self.available.contains(self) }

    public static let available: [SidebarItem] = [.devices, .projects, .appFiles]
    public static let later: [SidebarItem] = [.appCenter, .testTools, .logs]
}

/// What the shell window shows. Choosing a post-1.0 row changes nothing.
public struct ShellState: Equatable, Sendable {
    public private(set) var selection: SidebarItem = .devices

    public init() {}

    /// Opens on `selection`; on 기기 when that row does nothing yet.
    public init(selection: SidebarItem) { select(selection) }

    @discardableResult
    public mutating func select(_ item: SidebarItem) -> Bool {
        guard item.isAvailable else { return false }
        selection = item
        return true
    }
}
