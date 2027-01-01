import Foundation

/// One row of the sidebar.
public enum SidebarItem: String, CaseIterable, Sendable {
    case projects, devices, tools

    public var title: String {
        switch self {
        case .projects: "프로젝트"
        case .devices: "기기"
        case .tools: "도구"
        }
    }

    public var symbol: String {
        switch self {
        case .projects: "folder"
        case .devices: "iphone"
        case .tools: "wrench.and.screwdriver"
        }
    }

    /// The menu's shortcut, in the sidebar's order.
    public var key: String { String(Self.allCases.firstIndex(of: self)! + 1) }
}

/// What the one window shows: a screen of the sidebar, or a project or an app file that was opened from 프로젝트.
public enum ShellPage: Hashable, Sendable {
    case home(SidebarItem)
    case project(String)
    case appFile(String)

    /// The selected row of the sidebar.
    public var sidebar: SidebarItem {
        if case .home(let item) = self { item } else { .projects }
    }
}
