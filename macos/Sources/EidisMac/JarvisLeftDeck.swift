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

struct JarvisLeftDeck: View {
    @ObservedObject var model: JarvisLiveDashboard
    @ObservedObject var agentBay: JarvisAgentTerminalBay
    let scale: CGFloat
    let open: (JarvisDeckCard) -> Void

    @ObservedObject private var sitePulse = JarvisSitePulse.shared
    @ObservedObject private var wikiStore = JarvisWikiStore.shared
    @ObservedObject private var growth = JarvisGrowthLog.shared
    @ObservedObject private var bus = JarvisDeckBus.shared

    /// 정위치(가운데 정면)에 있는 카드의 번호. 0.5면 두 카드 사이.
    @State private var position: Double = 0
    @State private var animation: Task<Void, Never>?
    @State private var snap: Task<Void, Never>?
    @State private var dragStart: Double?
    @State private var hovering = false
    @State private var wheelMonitor: Any?
    @State private var highlighted: JarvisDeckCard?
    @State private var spinning = false
    @State private var appearedAt = Date()
    @State private var igToday: (text: String, warning: Bool) = ("확인 중", false)

    private let cards = JarvisDeckCard.allCases
    /// 드럼에서 카드 한 장이 차지하는 각도. 360/7보다 작게 잡아 위아래로 두 장씩 보이게 한다.
    private let stepDegrees: Double = 34
    private let spacing: CGFloat = 11
    private let muted = Color(red: 0.64, green: 0.66, blue: 0.68)
    private let mint = Color(red: 0.46, green: 0.84, blue: 0.69)

    var body: some View {
        GeometryReader { geo in
            let height = geo.size.height
            // 정면 카드 높이와 원통 반지름: 이웃 카드가 틈(spacing)만큼 떨어져 붙도록 현의 길이로 맞춘다.
            let cardHeight = max(120, min(height * 0.40, 420))
            let radius = (cardHeight + spacing) / (2 * sin(stepDegrees / 2 * .pi / 180))
            let step = cardHeight + spacing   // 드래그·트랙패드 한 칸 거리
            ZStack {
                ForEach(Array(cards.enumerated()), id: \.element) { index, card in
                    let d = Self.offset(Double(index) - position, cards.count)
                    let angle = d * stepDegrees
                    let radians = angle * .pi / 180
                    let facing = cos(radians)   // 1 = 정면, 0 = 옆으로 누움
                    if facing > 0.05 {
                        cardView(card, scale: scale, front: abs(d) < 0.5)
                            .frame(height: cardHeight)
                            .modifier(JarvisDeckIntroDrawIn(enabled: Date().timeIntervalSince(appearedAt) < 0.4,
                                                            delay: 0.15 + abs(d) * 0.16,
                                                            accent: card.accent))
                            .rotation3DEffect(.degrees(-angle), axis: (x: 1, y: 0, z: 0),
                                              anchor: .center, perspective: 0.3)
                            .scaleEffect(0.72 + 0.28 * facing)
                            .opacity(pow(facing, 1.15))
                            .brightness(-0.12 * (1 - facing))
                            .offset(y: radius * sin(radians))
                            .zIndex(facing)
                            .allowsHitTesting(facing > 0.6)
                    }
                }
            }
            .frame(width: geo.size.width, height: height)
            .overlay(alignment: .trailing) { positionDots }
            .clipped()
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .simultaneousGesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { value in
                        guard !spinning else { return }
                        if dragStart == nil { animation?.cancel(); dragStart = position }
                        position = (dragStart ?? position) - value.translation.height / step
                    }
                    .onEnded { value in
                        guard let start = dragStart else { return }
                        dragStart = nil
                        let predicted = start - value.predictedEndTranslation.height / step
                        let target = min(position + 2, max(position - 2, predicted)).rounded()
                        move(to: target, duration: 0.38)
                    }
            )
            .onAppear {
                appearedAt = Date()
                installWheel(step: step)
                if let pending = bus.request {
                    // 코어 화면에서 명령이 온 경우: 카드가 그려진 뒤에 돈다.
                    Task { try? await Task.sleep(for: .seconds(1.3)); spin(pending) }
                }
            }
            .onChange(of: step) { _, newStep in installWheel(step: newStep) }
            .onDisappear {
                if let wheelMonitor { NSEvent.removeMonitor(wheelMonitor) }
                wheelMonitor = nil
                animation?.cancel()
                snap?.cancel()
            }
            .onChange(of: bus.request) { _, request in
                if let request { spin(request) }
            }
            .task {
                // 게시 기록 파일은 1분마다만 읽는다 (덱이 도는 동안 매 프레임 읽지 않게)
                while !Task.isCancelled {
                    igToday = Self.instagramToday()
                    try? await Task.sleep(for: .seconds(60))
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("jarvis-left-deck")
        }
    }

    // MARK: Motion

    private static func wrap(_ value: Int, _ count: Int) -> Int { ((value % count) + count) % count }
    /// 정위치에서 몇 칸 떨어졌는지를 -count/2 ..< count/2 로 (원통이라 가장 가까운 쪽으로)
    private static func offset(_ value: Double, _ count: Int) -> Double {
        let n = Double(count)
        var v = value.truncatingRemainder(dividingBy: n)
        if v < -n / 2 { v += n }
        if v >= n / 2 { v -= n }
        return v
    }

    /// 오른쪽 가장자리의 작은 점 7개: 지금 정위치에 있는 카드
    private var positionDots: some View {
        let current = Self.wrap(Int(position.rounded()), cards.count)
        return VStack(spacing: 6) {
            ForEach(Array(cards.enumerated()), id: \.element) { index, card in
                Circle()
                    .fill(index == current ? card.accent : Color.white.opacity(0.22))
                    .frame(width: index == current ? 6 : 4, height: index == current ? 6 : 4)
            }
        }
        .padding(.trailing, 2)
        .allowsHitTesting(false)
    }

    /// 카드를 눌렀을 때: 정위치 카드면 열고, 옆 카드면 그 카드를 정위치로 굴린다.
    private func tap(_ card: JarvisDeckCard) {
        guard !spinning else { return }
        let index = cards.firstIndex(of: card) ?? 0
        let d = Self.offset(Double(index) - position, cards.count)
        if abs(d) < 0.5 { open(card) } else { move(to: (position + d).rounded(), duration: 0.42) }
    }

    /// position을 target까지 부드럽게 옮긴다 (프레임마다 직접 갱신해야 들어오는 카드도 자연스럽게 미끄러진다).
    private func move(to target: Double, duration: Double, then: (() -> Void)? = nil) {
        animation?.cancel()
        let start = position
        let began = Date()
        animation = Task { @MainActor in
            while !Task.isCancelled {
                let t = min(1, Date().timeIntervalSince(began) / max(0.01, duration))
                let eased = t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2   // easeInOutCubic
                position = start + (target - start) * eased
                if t >= 1 { break }
                try? await Task.sleep(for: .milliseconds(16))
            }
            guard !Task.isCancelled else { return }
            // 숫자가 너무 커지지 않게 같은 자리의 작은 번호로 되돌린다 (화면은 그대로).
            position = Double(Self.wrap(Int(position.rounded()), cards.count))
            then?()
        }
    }

    /// 음성 요청: 드럼이 위에서 아래로 굴러 그 카드가 정위치(가운데)에 오게 하고 → 금색으로 빛나고 → 연다.
    private func spin(_ request: JarvisDeckBus.Request) {
        guard !spinning else { return }
        bus.consume(request.id)
        spinning = true
        snap?.cancel()
        let current = Int(position.rounded())
        let target = cards.firstIndex(of: request.card) ?? 0
        // 번호가 줄어드는 쪽으로 돌면 카드가 위에서 내려온다 (위 → 아래 회전).
        var distance = Self.wrap(current - target, cards.count)
        if distance < 3 { distance += cards.count }   // 가까워도 한 바퀴 돌아 "찾아오는" 느낌
        move(to: Double(current - distance), duration: 0.8 + 0.085 * Double(distance)) {
            withAnimation(.easeOut(duration: 0.25)) { highlighted = request.card }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(0.55))
                open(request.card)
                try? await Task.sleep(for: .seconds(0.6))
                highlighted = nil
                spinning = false
            }
        }
    }

    /// 휠·트랙패드: 덱 위에 마우스가 있을 때만 받는다.
    private func installWheel(step: CGFloat) {
        if let wheelMonitor { NSEvent.removeMonitor(wheelMonitor) }
        wheelMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            guard hovering, !spinning, dragStart == nil else { return event }
            if event.hasPreciseScrollingDeltas {
                // 트랙패드: 손가락을 따라 움직이고, 멈추면 가까운 칸으로
                animation?.cancel()
                position -= Double(event.scrollingDeltaY) / Double(step)
                snap?.cancel()
                snap = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(140))
                    guard !Task.isCancelled else { return }
                    move(to: position.rounded(), duration: 0.28)
                }
            } else if event.scrollingDeltaY != 0 {
                // 마우스 휠: 한 칸씩
                let base = position.rounded()
                move(to: base + (event.scrollingDeltaY > 0 ? -1 : 1), duration: 0.34)
            }
            return nil
        }
    }

    // MARK: Cards

    @ViewBuilder
    private func cardView(_ card: JarvisDeckCard, scale: CGFloat, front: Bool) -> some View {
        let lit = highlighted == card
        Button { tap(card) } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Image(systemName: card.symbol)
                        .font(.system(size: 21 * scale, weight: .light))
                        .foregroundStyle(card.accent)
                        .frame(width: 42 * scale, height: 42 * scale)
                        .background(card.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(card.title)
                            .font(.system(size: 15 * scale, weight: .semibold, design: .monospaced))
                            .foregroundStyle(card.accent)
                        Text(card.domain)
                            .font(.system(size: 10 * scale, design: .monospaced))
                            .foregroundStyle(muted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .foregroundStyle(card.accent.opacity(0.85))
                }
                Rectangle().fill(card.accent.opacity(0.20)).frame(height: 1)
                switch card {
                case .wiki: wikiBody(card)
                case .sns: snsBody(card)
                case .youtube: youtubeBody(card)
                default: projectBody(card)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(LinearGradient(colors: [card.accent.opacity(lit ? 0.22 : 0.09), .black.opacity(0.85)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .stroke(lit ? Color(red: 1, green: 0.78, blue: 0.36) : card.accent.opacity(front ? 0.8 : 0.4), lineWidth: lit ? 2 : (front ? 1.4 : 1)))
            .shadow(color: lit ? Color(red: 1, green: 0.72, blue: 0.28).opacity(0.75) : .clear, radius: lit ? 14 : 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(Self.identifier(card))
    }

    private static func identifier(_ card: JarvisDeckCard) -> String {
        if let project = card.project { return "jarvis-project-" + project.rawValue }
        switch card {
        case .wiki: return "jarvis-wiki-room-open"
        case .sns: return "jarvis-channel-overview"
        default: return "jarvis-deck-youtube"
        }
    }

    private func line(_ text: String, _ color: Color, size: CGFloat = 12, weight: Font.Weight = .medium) -> some View {
        Text(text).font(.system(size: size * scale, weight: weight)).foregroundStyle(color).lineLimit(1)
    }

    private func footer(dot: Color, _ left: String, _ right: String?) -> some View {
        HStack(spacing: 6) {
            Circle().fill(dot).frame(width: 7, height: 7)
            Text(left)
            Spacer(minLength: 0)
            if let right { Text(right) }
        }
        .font(.system(size: 10 * scale, design: .monospaced))
        .foregroundStyle(muted)
        .lineLimit(1)
    }

    /// 사이트 카드 4장: 기존 왼쪽 카드와 같은 내용 (JarvisSitePulse 실제 상태)
    @ViewBuilder
    private func projectBody(_ card: JarvisDeckCard) -> some View {
        if let project = card.project {
            if project == .dev {
                HStack {
                    Text("KNOWLEDGE").font(.system(size: 11 * scale, weight: .medium, design: .monospaced))
                    Spacer()
                    Text(agentBay.knowledgePilot == nil ? "시범 실행 준비" : agentBay.knowledgePilotLabel)
                        .font(.system(size: 10 * scale))
                }
                .foregroundStyle(card.accent)
                line("00:00–01:00 KST  /  검토 등록 목표 3편", muted, size: 10, weight: .regular)
                line("오늘 검토 등록 \(agentBay.knowledgeDailyStaged)편 · " +
                     (JarvisKnowledgeDailyBudget.usesSeparateRepairs()
                      ? "신규 \(agentBay.knowledgeDailyStarts)/3 · 복구 \(agentBay.knowledgeDailyRepairs)/3"
                      : "기존 실행 \(agentBay.knowledgeDailyStarts)/3"), card.accent, size: 11)
            } else if let pulse = sitePulse.pulses[project] {
                if let detail = pulse.detail { line(detail, pulse.detailWarning ? .orange : card.accent) }
                if let note = pulse.note { line(note, .white.opacity(0.72), size: 11, weight: .regular) }
                if let commit = pulse.commitLabel {
                    Label(commit, systemImage: "arrow.triangle.branch")
                        .font(.system(size: 11 * scale)).foregroundStyle(muted).lineLimit(1)
                }
            } else {
                line("사이트 상태 확인 중…", muted, weight: .regular)
            }
            Spacer(minLength: 0)
            if let pulse = sitePulse.pulses[project] {
                footer(dot: pulse.siteOK == true ? mint : (pulse.siteOK == false ? .orange : muted),
                       "사이트 " + pulse.siteLabel,
                       pulse.checkedAt.map { $0.formatted(date: .omitted, time: .shortened) + " 확인" })
            }
        }
    }

    /// WIKI: 맥 DB 스냅샷 (JarvisWikiStore)
    @ViewBuilder
    private func wikiBody(_ card: JarvisDeckCard) -> some View {
        let wiki = wikiStore
        line(wiki.articles.isEmpty ? "지식 지도 불러오는 중…" : "글 \(wiki.articles.count)편 · 연결 \(wiki.links.count)개",
             card.accent)
        if let next = wiki.nextTopics.first {
            line("다음 주제 · " + next.title, .white.opacity(0.72), size: 11, weight: .regular)
        }
        line("01:00 집필 · 02:00 검증 · 21:30 발행", muted, size: 11, weight: .regular)
        Spacer(minLength: 0)
        let down = [wiki.database, wiki.studio, wiki.site].contains(.down)
        let ok = [wiki.database, wiki.studio, wiki.site].allSatisfy { $0 == .ok }
        footer(dot: down ? .orange : (ok ? mint : muted),
               "DB·스튜디오·사이트 " + (down ? "점검 필요" : (ok ? "정상" : "확인 중")),
               wiki.exportedAt.map { "MAC · " + $0.formatted(date: .omitted, time: .shortened) })
    }

    /// SNS: 성장 기록(매시간) + 오늘 인스타 게시 상태
    @ViewBuilder
    private func snsBody(_ card: JarvisDeckCard) -> some View {
        line("팔로워  IG \(metric("igFollowers")) · Threads \(metric("threadsFollowers")) · FB \(metric("facebookFollowers"))",
             card.accent)
        line("게시물  IG \(metric("igPosts")) · Threads \(metric("threadsPosts"))", .white.opacity(0.72), size: 11, weight: .regular)
        let today = igToday
        line("오늘 인스타 · " + today.text, today.warning ? .orange : muted, size: 11, weight: .regular)
        Spacer(minLength: 0)
        footer(dot: growth.lastSample == nil ? muted : mint, "CLAUDE CODE 운영",
               growth.lastSample.map { $0.formatted(date: .omitted, time: .shortened) + " 기록" })
    }

    /// YOUTUBE: YouTube API 요약 + 오늘 늘어난 구독자
    @ViewBuilder
    private func youtubeBody(_ card: JarvisDeckCard) -> some View {
        let reply = model.youtubeSummary
        let data = reply?.connected == true ? reply?.data : nil
        line("구독자 \(data?.subscriberCount ?? (reply == nil ? "…" : "—"))" + delta("youtubeSubscribers"), card.accent)
        line("영상 \(data?.videoCount ?? "—") · 총 조회수 \(Self.grouped(data?.channelViews))",
             .white.opacity(0.72), size: 11, weight: .regular)
        if let video = data?.recentVideos?.first {
            line("최근 · " + video.title, muted, size: 11, weight: .regular)
        }
        Spacer(minLength: 0)
        footer(dot: data != nil ? mint : (reply == nil ? muted : .orange),
               data != nil ? "채널 연결됨" : (reply == nil ? "확인 중" : "연결 확인 필요"),
               reply?.data.map { _ in "국내 · 한국어" })
    }

    private func metric(_ key: String) -> String {
        growth.series(key, days: 1).last.flatMap { $0 }.map(String.init) ?? "—"
    }

    /// 어제 같은 지표와 비교한 증감 (" +9"), 기록이 없거나 변화가 없으면 빈 문자열
    private func delta(_ key: String) -> String {
        let pair = growth.series(key, days: 2)
        guard pair.count == 2, let before = pair[0], let now = pair[1], now != before else { return "" }
        return now > before ? "  +\(now - before) 오늘" : "  \(now - before) 오늘"
    }

    private static func grouped(_ value: String?) -> String {
        guard let value, let number = Int(value) else { return value ?? "—" }
        return number.formatted(.number.grouping(.automatic))
    }

    /// 오늘(KST) 인스타 게시 기록: 게시됨 / 실패 사유 / 22:00 예정
    private static func instagramToday() -> (text: String, warning: Bool) {
        let f = DateFormatter()
        f.timeZone = TimeZone(identifier: "Asia/Seoul")
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd"
        let today = f.string(from: Date())
        let runs = JarvisInstagramPublisher.runs()
        if let record = runs.lazy.compactMap({ JarvisInstagramPublisher.record($0) }).first(where: { $0["day"] as? String == today }) {
            switch record["result"] as? String {
            case "posted": return ("게시됨", false)
            case "publishing": return ("게시 중", false)
            default: return ("게시 안 됨 · " + ((record["error"] as? String) ?? "확인 필요"), true)
            }
        }
        if runs.contains(where: { JarvisInstagramPublisher.status(of: $0) == "approved" }) { return ("22:00 게시 예정", false) }
        return ("승인된 캐러셀 없음", false)
    }
}

/// 대시보드가 처음 열릴 때 보이는 카드만 "그려지듯" 나타난다. 이후 돌면서 들어오는 카드는 바로 보인다.
/// enabled는 그 카드가 처음 만들어질 때 한 번만 정해진다 (@State 초기값).
private struct JarvisDeckIntroDrawIn: ViewModifier {
    @State private var enabled: Bool
    let delay: Double
    let accent: Color
    init(enabled: Bool, delay: Double, accent: Color) {
        _enabled = State(initialValue: enabled)
        self.delay = delay
        self.accent = accent
    }
    func body(content: Content) -> some View {
        if enabled { content.jarvisDrawIn(delay: delay, accent: accent) } else { content }
    }
}
