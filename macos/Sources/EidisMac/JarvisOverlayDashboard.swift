import Foundation
import SwiftUI

/// Recognize only explicit read-only dashboard intents. Other utterances go to Qwen.
/// No mutation, network search, or LLM is involved in command routing.
enum JarvisDashboardIntent: Equatable {
    case show, hide

    static func parse(_ text: String) -> Self? {
        let normalized = text.lowercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: ".", with: "")
        let dashboard = normalized.contains("대시보드") || normalized.contains("현황판") || normalized.contains("dashboard")
        let work = normalized.contains("작업") || normalized.contains("프로젝트") ||
            normalized.contains("할일") || normalized.contains("해야할일")
        guard dashboard || work else { return nil }
        let hide = ["닫아", "닫기", "꺼", "숨겨", "감춰", "치워", "없애"].contains { normalized.contains($0) }
        if hide { return .hide }
        let open = ["보여", "띄워", "열어", "알려", "확인", "현황", "목록", "정리"].contains {
            normalized.contains($0)
        }
        return open ? .show : nil
    }
}

/// The same read-only model as the existing native Work tab, fetched on demand.
/// The database is never modified or replaced by generated sample values.
@MainActor
final class JarvisOverlayDashboard: ObservableObject {
    @Published private(set) var isVisible = false
    @Published private(set) var isLoading = false
    @Published private(set) var projects: [WorkProject] = []
    @Published private(set) var errorText: String?
    @Published private(set) var refreshedAt: Date?

    private let session: URLSession
    private var revision = UUID()

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 8
        session = URLSession(configuration: config)
    }

    var totalTodo: Int { projects.reduce(0) { $0 + $1.taskCounts.todo } }
    var totalDoing: Int { projects.reduce(0) { $0 + $1.taskCounts.doing } }
    var totalBlocked: Int { projects.reduce(0) { $0 + $1.taskCounts.blocked } }
    var totalDone: Int { projects.reduce(0) { $0 + $1.taskCounts.done } }

    func show() async -> String {
        return JarvisRoom.legacyBoardRemoved
    }

    func hide() -> String {
        revision = UUID()
        isVisible = false
        isLoading = false
        projects = []
        refreshedAt = nil
        errorText = nil
        return "작업 대시보드를 닫았습니다."
    }

    func cancel() {
        _ = hide()
        session.invalidateAndCancel()
    }
}
