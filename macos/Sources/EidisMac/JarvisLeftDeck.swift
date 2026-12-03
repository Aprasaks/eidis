import SwiftUI
import AppKit

/// 대시보드 왼쪽 열 카드 덱 (2026-11-30, DECHIVE 요청).
/// - 카드 7장: DEV · APP · GUNSAN · 탁구 · WIKI · SNS · YOUTUBE. 모두 같은 큰 카드 형식.
/// - 세로로 도는 원통(드럼) 캐러셀: 가운데(정위치) 카드가 정면에 크게, 위아래 카드는 원통을 따라 뒤로 기울며 작아지고 흐려진다.
///   끝과 처음이 이어져 있어 계속 돈다. 옆 카드를 누르면 그 카드가 정위치로 굴러오고, 정위치 카드를 누르면 연다.
/// - 직접 움직이기: 마우스 휠·트랙패드·드래그. 손을 떼면 가장 가까운 칸에 맞춰 멈춘다.
/// - 음성: "이디스, 유튜브 열어줘" → 드럼이 위에서 아래로 굴러 그 카드가 가운데(정위치)에 멈추고 → 금색으로 빛난 뒤 → 작업실이 열린다.
/// 숫자는 모두 실제 기록(사이트 점검·위키 DB 스냅샷·성장 기록·YouTube API)에서만 온다. 없으면 "—".
enum JarvisDeckCard: String, CaseIterable, Identifiable {
    case dev, app, gunsan, tableTennis, wiki, sns, youtube
    var id: String { rawValue }

    var project: JarvisWorkroomProject? {
        switch self {
        case .dev: .dev
        case .app: .app
        case .gunsan: .gunsan
        case .tableTennis: .tableTennis
        case .wiki, .sns, .youtube: nil
        }
    }
    var title: String {
        if let project { return project.title }
        switch self {
        case .wiki: return "DECHIVE.WIKI"
        case .sns: return "SNS"
        default: return "YOUTUBE"
        }
    }
    var domain: String {
        if let project { return project.domain }
        switch self {
        case .wiki: return "dechive.wiki · 지식 지도"
        case .sns: return "Instagram · Threads · Facebook  @dechive.wiki"
        default: return "DECHIVE 채널"
        }
    }
    var symbol: String {
        if let project { return project.symbol }
        switch self {
        case .wiki: return "books.vertical"
        case .sns: return "bubble.left.and.text.bubble.right"
        default: return "play.rectangle"
        }
    }
    var accent: Color {
        if let project { return project.accent }
        switch self {
        case .wiki: return Color(red: 0.88, green: 0.78, blue: 0.52)
        case .sns: return Color(red: 0.93, green: 0.47, blue: 0.68)
        default: return Color(red: 0.97, green: 0.38, blue: 0.34)
        }
    }
    /// 이디스가 대답할 때 부르는 이름
    var spokenName: String {
        switch self {
        case .dev: "DECHIVE.DEV"
        case .app: "DECHIVE.APP"
        case .gunsan: "군산닷컴"
        case .tableTennis: "탁구협회"
        case .wiki: "위키"
        case .sns: "SNS"
        case .youtube: "유튜브"
        }
    }

    /// 영어 대화에서 이디스가 부르는 이름 ("Opening YouTube.")
    var englishName: String {
        switch self {
        case .dev: "DECHIVE dot dev"
        case .app: "DECHIVE dot app"
        case .gunsan: "Gunsan dot com"
        case .tableTennis: "table tennis"
        case .wiki: "the wiki"
        case .sns: "social"
        case .youtube: "YouTube"
        }
    }

    /// "이디스, 유튜브 열어줘" / "open YouTube" → .youtube. 대시보드(관제실)가 떠 있을 때만 쓴다.
    static func parse(_ phrase: String) -> JarvisDeckCard? {
        let cleaned = phrase.lowercased()
            .replacingOccurrences(of: #"^(이디스|자비스|데카|jarvis|eidis|edith)[,，.!?\s]*"#, with: "", options: .regularExpression)
            .filter { !$0.isWhitespace && !$0.isNewline }
        guard ["열어", "띄워", "보여줘", "켜줘", "들어가", "open", "show", "pullup"].contains(where: { cleaned.contains($0) }),
              !["열지마", "띄우지마", "보여주지마", "하지마", "말고", "닫아", "꺼줘", "close",
                "대시보드", "현황판", "관제실", "dashboard", "파일", "폴더", "검색", "찾아",
                "게시해", "올려", "삭제", "보관함", "저장자료", "프로필", "profile"].contains(where: { cleaned.contains($0) })
        else { return nil }
        let table: [(JarvisDeckCard, [String])] = [
            (.youtube, ["유튜브", "youtube"]),
            // 영어 받아쓰기는 "SNS"를 "S&S"·"S and S"로 적기도 한다 (2026-12-01 리허설)
            (.sns, ["인스타", "스레드", "페이스북", "페북", "sns", "s&s", "에스엔에스", "소셜",
                    "instagram", "threads", "facebook", "social"]),
            (.wiki, ["위키", "wiki"]),
            (.tableTennis, ["탁구", "tabletennis", "pingpong"]),
            (.gunsan, ["군산", "gunsan"]),
            (.app, ["dechive.app", "dechiveapp", "데카이브앱", "디카이브앱", "뉴스레터", "newsletter", "레터"]),
            (.dev, ["dechive.dev", "dechivedev", "데카이브데브", "디카이브데브", "데브", "날리지", "knowledge"]),
        ]
        return table.first { _, words in words.contains { cleaned.contains($0) } }?.0
    }
}

/// 음성 명령 → 덱. 대화 쪽(JarvisOverlayConversation)이 요청을 올리고, 덱 뷰가 받아서 돌린다.
@MainActor
final class JarvisDeckBus: ObservableObject {
    static let shared = JarvisDeckBus()
    struct Request: Equatable { let card: JarvisDeckCard; let id = UUID() }
    @Published private(set) var request: Request?
    func spin(to card: JarvisDeckCard) { request = Request(card: card) }
    func consume(_ id: UUID) { if request?.id == id { request = nil } }
}
