import AppKit
import SwiftUI

enum JarvisWorkroomProject: String, CaseIterable, Identifiable {
    case dev, app, gunsan, tableTennis
    var id: String { rawValue }
    var title: String {
        switch self {
        case .dev: "DECHIVE.DEV"
        case .app: "DECHIVE.APP"
        case .gunsan: "GUNSAN.COM"
        case .tableTennis: "GUNSAN TABLE TENNIS"
        }
    }
    var domain: String {
        switch self {
        case .dev: "dechive.dev"
        case .app: "dechive.app"
        case .gunsan: "군산.com"   // 실제 주소는 퓨니코드 xn--6e0b287a.com (JarvisSitePulse.site)
        case .tableTennis: "gunsan-table-tennis-association.vercel.app"
        }
    }
    var symbol: String {
        switch self {
        case .dev: "book.closed"
        case .app: "square.stack.3d.up"
        case .gunsan: "map"
        case .tableTennis: "figure.table.tennis"
        }
    }
    var accent: Color {
        switch self {
        case .dev: Color(red: 0.94, green: 0.70, blue: 0.32)
        case .app: Color(red: 0.39, green: 0.80, blue: 0.91)
        case .gunsan: Color(red: 0.47, green: 0.83, blue: 0.63)
        case .tableTennis: Color(red: 0.75, green: 0.62, blue: 0.95)
        }
    }
}

extension JarvisAgentID {
    var workroomAccent: Color {
        switch self {
        case .claude: Color(red: 1, green: 0.58, blue: 0.31)
        case .gemini: Color(red: 0.29, green: 0.81, blue: 0.98)
        case .codex: Color(red: 0.94, green: 0.46, blue: 0.76)
        }
    }
}
