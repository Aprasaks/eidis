import AppKit
import SwiftUI

/// DECHIVE.WIKI 작업실 (2026-11-29, AWS → 맥 이전).
///
/// 위키는 이제 이 맥에서 돈다:
///   - DB: Postgres.app 18, 127.0.0.1:54329 (LaunchAgent dev.dechive.wiki.postgres)
///   - 편집실: AWS와 같은 빌드, https://localhost:43122/studio (dev.dechive.wiki.studio / .https-proxy)
///   - 공개 사이트: ~/Desktop/dechive-wiki-site (스냅샷 파일을 읽는 Next.js, Vercel 배포 예정)
/// 이 방은 실제 데이터만 보여 준다. 그래프는 발행된 글 본문의 /knowledge/ 링크로 그리고,
/// 아직 안 쓴 다음 주제는 ~/.jarvis-lab/wiki/next-topics.json 에서 읽는다.
@MainActor
final class JarvisWikiStore: ObservableObject {
    static let shared = JarvisWikiStore()

    struct Article: Identifiable, Equatable {
        let id: String
        let title: String
        let summary: String
        let domain: String
        let version: Int
        let evidenceCount: Int
    }
    struct NextTopic: Identifiable, Equatable, Codable {
        var id: String { title }
        let title: String
        let from: [String]      // 이어지는 기존 글 entity_id
        let note: String?
    }
    enum Health: Equatable { case unknown, ok, down }

    @Published private(set) var articles: [Article] = []
    @Published private(set) var links: [(String, String)] = []
    @Published private(set) var nextTopics: [NextTopic] = []
    @Published private(set) var database: Health = .unknown
    @Published private(set) var studio: Health = .unknown
    @Published private(set) var site: Health = .unknown
    @Published private(set) var exportedAt: Date?
    @Published private(set) var notice: String?
    @Published private(set) var refreshing = false

    nonisolated static let home = FileManager.default.homeDirectoryForCurrentUser
    nonisolated static let wikiDir = home.appendingPathComponent(".jarvis-lab/wiki")
    nonisolated static let siteRepo = home.appendingPathComponent("Desktop/dechive-wiki-site")
    nonisolated static let studioURL = URL(string: "https://localhost:43122/studio")!
    nonisolated static let pgReady = "/Applications/Postgres.app/Contents/Versions/18/bin/pg_isready"

    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        async let db = Self.check(command: Self.pgReady, ["-q", "-h", "127.0.0.1", "-p", "54329"])
        async let st = Self.check(url: URL(string: "http://127.0.0.1:43123/studio/login")!)
        async let pub = Self.check(url: URL(string: "https://dechive.wiki/")!)
        database = await db ? .ok : .down
        studio = await st ? .ok : .down
        site = await pub ? .ok : .down
        if database == .ok {
            // 맥 DB의 공개 뷰(읽기 전용 역할)만 스냅샷으로 내보낸다. 실패해도 마지막 스냅샷은 그대로 쓴다.
            let ok = await Self.exportSnapshot()
            notice = ok ? nil : "스냅샷 내보내기 실패 — 마지막 파일로 표시 중"
        } else {
            notice = "위키 DB가 꺼져 있어 마지막 스냅샷으로 표시 중"
        }
        loadSnapshot()
        loadNextTopics()
    }

    private func loadSnapshot() {
        let file = Self.siteRepo.appendingPathComponent("content/snapshot.json")
        guard let data = try? Data(contentsOf: file),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["entries"] as? [[String: Any]] else {
            notice = "스냅샷 파일을 읽지 못했습니다"
            return
        }
        exportedAt = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        var parsed: [Article] = []
        var bodies: [String: String] = [:]
        for e in entries {
            guard let id = e["entity_id"] as? String, let body = e["body"] as? String else { continue }
            let title = (e["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? Self.firstLine(body)
            parsed.append(Article(id: id, title: title,
                                  summary: e["summary"] as? String ?? "",
                                  domain: e["primary_domain"] as? String ?? "",
                                  version: (e["version"] as? NSNumber)?.intValue ?? 0,
                                  evidenceCount: (e["evidence"] as? [Any])?.count ?? 0))
            bodies[id] = body
        }
        articles = parsed.sorted { $0.title < $1.title }
        links = Self.bodyLinks(bodies: bodies)
    }

    /// 글 본문의 /knowledge/<uuid> 링크를 무방향 간선으로 (자기 자신·없는 글 제외).
    nonisolated static func bodyLinks(bodies: [String: String]) -> [(String, String)] {
        let pattern = try! NSRegularExpression(pattern: "/knowledge/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})", options: .caseInsensitive)
        var seen = Set<String>()
        var result: [(String, String)] = []
        for (id, body) in bodies.sorted(by: { $0.key < $1.key }) {
            let range = NSRange(body.startIndex..., in: body)
            for match in pattern.matches(in: body, range: range) {
                guard let r = Range(match.range(at: 1), in: body) else { continue }
                let target = body[r].lowercased()
                guard target != id, bodies[target] != nil else { continue }
                let pair = id < target ? (id, target) : (target, id)
                if seen.insert(pair.0 + pair.1).inserted { result.append(pair) }
            }
        }
        return result
    }

    private func loadNextTopics() {
        let file = Self.wikiDir.appendingPathComponent("next-topics.json")
        if let data = try? Data(contentsOf: file),
           let topics = try? JSONDecoder().decode([NextTopic].self, from: data) {
            nextTopics = topics.filter { t in !t.from.isEmpty && t.from.allSatisfy { id in articles.contains { $0.id == id } } }
        }
    }

    private nonisolated static func firstLine(_ body: String) -> String {
        let line = body.split(separator: "\n").first.map(String.init) ?? "Knowledge record"
        return line.replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression)
    }

    private nonisolated static func check(command: String, _ args: [String]) async -> Bool {
        await withCheckedContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: command)
            p.arguments = args
            p.terminationHandler = { cont.resume(returning: $0.terminationStatus == 0) }
            do { try p.run() } catch { cont.resume(returning: false) }
        }
    }

    private nonisolated static func check(url: URL) async -> Bool {
        var request = URLRequest(url: url, timeoutInterval: 6)
        request.httpMethod = "GET"
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    /// scripts/export-snapshot.py 를 읽기 전용 PUBLIC_DATABASE_URL(reader.env)로 실행한다.
    private nonisolated static func exportSnapshot() async -> Bool {
        guard let env = try? String(contentsOf: wikiDir.appendingPathComponent("reader.env"), encoding: .utf8),
              let line = env.split(separator: "\n").first(where: { $0.hasPrefix("PUBLIC_DATABASE_URL=") }) else { return false }
        return await withCheckedContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            p.arguments = ["-I", siteRepo.appendingPathComponent("scripts/export-snapshot.py").path]
            p.environment = ["PUBLIC_DATABASE_URL": String(line.dropFirst("PUBLIC_DATABASE_URL=".count)),
                             "PATH": "/usr/bin:/bin"]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            p.terminationHandler = { cont.resume(returning: $0.terminationStatus == 0) }
            do { try p.run() } catch { cont.resume(returning: false) }
        }
    }
}

/// 분야 색: 위키 공개 사이트 범례와 같은 네 가지 + 그 외는 회색.
enum JarvisWikiPalette {
    static func color(_ domain: String) -> Color {
        switch domain {
        case "history": Color(red: 0.50, green: 0.47, blue: 0.87)
        case "earth": Color(red: 0.85, green: 0.35, blue: 0.19)
        case "technology": Color(red: 0.11, green: 0.62, blue: 0.46)
        case "philosophy": Color(red: 0.83, green: 0.33, blue: 0.49)
        case "science": Color(red: 0.22, green: 0.54, blue: 0.87)
        case "space": Color(red: 0.33, green: 0.29, blue: 0.72)
        default: Color(red: 0.62, green: 0.61, blue: 0.57)
        }
    }
    static let gold = Color(red: 0.94, green: 0.70, blue: 0.32)
    static let muted = Color(red: 0.64, green: 0.66, blue: 0.68)
    static let domainNames: [String: String] = [
        "science": "Science", "technology": "Technology", "humanities": "Humanities", "philosophy": "Philosophy",
        "history": "History", "society": "Society", "economics": "Economics", "health": "Health",
        "life": "Life", "space": "Space", "earth": "Earth", "arts-culture": "Arts & Culture",
    ]
}

/// 옵시디언 그래프 뷰처럼 움직이는 지식 지도. 순수 SwiftUI Canvas + 작은 힘 시뮬레이션.
final class JarvisWikiGraphSim {
    struct Node { let id: String; let label: String; let domain: String; let next: Bool; var p: CGPoint; var v: CGVector; var degree: Int }
    private(set) var nodes: [Node] = []
    private(set) var edges: [(Int, Int, Bool)] = []   // (a, b, 다음 주제 점선 여부)
    private var signature = ""
    private var alpha: CGFloat = 1
    var dragging: Int?

    func sync(articles: [JarvisWikiStore.Article], links: [(String, String)], topics: [JarvisWikiStore.NextTopic], size: CGSize) {
        let sig = articles.map(\.id).joined() + "|" + links.map { $0.0 + $0.1 }.joined() + "|" + topics.map(\.title).joined()
        guard sig != signature, size.width > 0 else { return }
        signature = sig
        let old = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
        var fresh: [Node] = []
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        for (i, a) in articles.enumerated() {
            let angle = Double(i) / Double(max(1, articles.count)) * 2 * .pi
            let spread = min(size.width, size.height) * 0.3
            let start = old[a.id]?.p ?? CGPoint(x: center.x + cos(angle) * spread, y: center.y + sin(angle) * spread)
            fresh.append(Node(id: a.id, label: Self.short(a.title), domain: a.domain, next: false, p: start, v: .zero, degree: 0))
        }
        for t in topics {
            let anchor = fresh.first { $0.id == t.from.first }?.p ?? center
            fresh.append(Node(id: "next:" + t.title, label: t.title, domain: "", next: true,
                              p: old["next:" + t.title]?.p ?? CGPoint(x: anchor.x + 40, y: anchor.y + 40), v: .zero, degree: 0))
        }
        let index = Dictionary(uniqueKeysWithValues: fresh.enumerated().map { ($1.id, $0) })
        var e: [(Int, Int, Bool)] = links.compactMap { l in
            guard let a = index[l.0], let b = index[l.1] else { return nil }
            return (a, b, false)
        }
        for t in topics { for f in t.from { if let a = index["next:" + t.title], let b = index[f] { e.append((a, b, true)) } } }
        for (a, b, _) in e { fresh[a].degree += 1; fresh[b].degree += 1 }
        nodes = fresh
        edges = e
        alpha = 1
    }

    func radius(_ n: Node, compact: Bool) -> CGFloat { n.next ? 6 : 5 + CGFloat(n.degree) * (compact ? 0.6 : 0.9) }

    func step(size: CGSize) {
        guard !nodes.isEmpty else { return }
        // 화면 크기에 맞춰 퍼지게: 큰 화면에서는 간선 길이와 반발력을 함께 키운다.
        let span = min(size.width, size.height)
        // 글끼리 링크가 촘촘해서(11편·35개) 스프링은 약하게, 반발은 강하게 해야 뭉치지 않는다.
        // (파이썬으로 같은 식을 돌려 가장 가까운 두 점 간격 ≈ 150pt 확인)
        let rest = max(72, min(220, span * 0.26))
        let repel = rest * rest * 0.9
        for i in nodes.indices { for j in nodes.indices where j > i {
            var dx = nodes[j].p.x - nodes[i].p.x, dy = nodes[j].p.y - nodes[i].p.y
            let d2 = dx * dx + dy * dy + 0.01, d = sqrt(d2), f = repel / d2 * alpha
            dx /= d; dy /= d
            nodes[i].v.dx -= dx * f; nodes[i].v.dy -= dy * f
            nodes[j].v.dx += dx * f; nodes[j].v.dy += dy * f
        } }
        for (a, b, dashed) in edges {
            var dx = nodes[b].p.x - nodes[a].p.x, dy = nodes[b].p.y - nodes[a].p.y
            let d = max(1, sqrt(dx * dx + dy * dy)), k = (d - (dashed ? rest * 0.6 : rest)) * (dashed ? 0.02 : 0.008) * alpha
            dx /= d; dy /= d
            nodes[a].v.dx += dx * k; nodes[a].v.dy += dy * k
            nodes[b].v.dx -= dx * k; nodes[b].v.dy -= dy * k
        }
        for i in nodes.indices {
            nodes[i].v.dx += (size.width / 2 - nodes[i].p.x) * 0.0015 * alpha
            nodes[i].v.dy += (size.height / 2 - nodes[i].p.y) * 0.0015 * alpha
            if i != dragging {
                nodes[i].p.x = min(size.width - 30, max(30, nodes[i].p.x + nodes[i].v.dx))
                nodes[i].p.y = min(size.height - 30, max(30, nodes[i].p.y + nodes[i].v.dy))
            }
            nodes[i].v.dx *= 0.82; nodes[i].v.dy *= 0.82
        }
        alpha = max(0.05, alpha * 0.995)
    }

    func hit(_ point: CGPoint, compact: Bool) -> Int? {
        nodes.indices.first { i in
            let n = nodes[i], r = radius(n, compact: compact) + 12
            return pow(n.p.x - point.x, 2) + pow(n.p.y - point.y, 2) < r * r
        }
    }

    func move(_ i: Int, to point: CGPoint) { nodes[i].p = point; alpha = max(alpha, 0.3) }

    func neighbors(of i: Int) -> Set<Int> {
        Set(edges.compactMap { $0.0 == i ? $0.1 : ($0.1 == i ? $0.0 : nil) })
    }

    private static func short(_ title: String) -> String {
        String(title.split(separator: ":").first ?? Substring(title)).trimmingCharacters(in: .whitespaces)
    }
}

struct JarvisWikiGraphView: View {
    @ObservedObject var store: JarvisWikiStore
    @Binding var selected: String?
    @State private var sim = JarvisWikiGraphSim()
    @State private var dragStart: CGPoint?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let compact = min(geo.size.width, geo.size.height) < 520
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: false)) { _ in
                Canvas { ctx, size in
                    sim.sync(articles: store.articles, links: store.links, topics: store.nextTopics, size: size)
                    sim.step(size: size)
                    let sel = selected.flatMap { id in sim.nodes.firstIndex { $0.id == id } }
                    let lit = sel.map { sim.neighbors(of: $0) } ?? []
                    for (a, b, dashed) in sim.edges {
                        let on = sel != nil && (a == sel || b == sel)
                        var path = Path()
                        path.move(to: sim.nodes[a].p); path.addLine(to: sim.nodes[b].p)
                        let color = on ? (sim.nodes[sel!].next ? JarvisWikiPalette.gold : JarvisWikiPalette.color(sim.nodes[sel!].domain)) : JarvisWikiPalette.muted
                        ctx.stroke(path, with: .color(color.opacity(sel == nil ? 0.30 : (on ? 0.95 : 0.06))),
                                   style: StrokeStyle(lineWidth: on ? 1.8 : 0.8, dash: dashed ? [4, 4] : []))
                    }
                    for (i, n) in sim.nodes.enumerated() {
                        let dim = sel != nil && i != sel && !lit.contains(i)
                        let r = sim.radius(n, compact: compact)
                        let rect = CGRect(x: n.p.x - r, y: n.p.y - r, width: r * 2, height: r * 2)
                        ctx.opacity = dim ? 0.15 : 1
                        if n.next {
                            ctx.stroke(Path(ellipseIn: rect), with: .color(JarvisWikiPalette.gold.opacity(0.8)),
                                       style: StrokeStyle(lineWidth: 1.4, dash: [3, 3]))
                        } else {
                            if i == sel {
                                ctx.fill(Path(ellipseIn: rect.insetBy(dx: -5, dy: -5)), with: .color(JarvisWikiPalette.color(n.domain).opacity(0.22)))
                            }
                            ctx.fill(Path(ellipseIn: rect), with: .color(JarvisWikiPalette.color(n.domain)))
                        }
                        let label = Text(n.label)
                            .font(.system(size: compact ? 11 : 12, weight: i == sel ? .semibold : .regular))
                            .foregroundColor(n.next ? JarvisWikiPalette.gold.opacity(0.85) : .white.opacity(0.9))
                        ctx.draw(label, at: CGPoint(x: n.p.x, y: n.p.y + r + 10))
                        ctx.opacity = 1
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if dragStart == nil {
                            dragStart = value.startLocation
                            sim.dragging = sim.hit(value.startLocation, compact: compact)
                        }
                        if let i = sim.dragging, hypot(value.translation.width, value.translation.height) > 3 {
                            sim.move(i, to: value.location)
                        }
                    }
                    .onEnded { value in
                        defer { sim.dragging = nil; dragStart = nil }
                        guard hypot(value.translation.width, value.translation.height) <= 3 else { return }
                        if let i = sim.hit(value.location, compact: compact) {
                            let id = sim.nodes[i].id
                            selected = selected == id ? nil : id
                        } else {
                            selected = nil
                        }
                    }
            )
            .accessibilityElement()
            .accessibilityLabel("위키 지식 지도: 글 \(store.articles.count)편, 연결 \(store.links.count)개")
            .accessibilityIdentifier("jarvis-wiki-graph")
        }
    }
}

struct JarvisWikiRoomView: View {
    @ObservedObject var store = JarvisWikiStore.shared
    let close: () -> Void
    @State private var selected: String?
    private let gold = JarvisWikiPalette.gold
    private let muted = JarvisWikiPalette.muted

    var body: some View {
        VStack(spacing: 10) {
            header
            HStack(alignment: .top, spacing: 14) {
                JarvisWikiGraphView(store: store, selected: $selected)
                    .background(Color(red: 0.025, green: 0.025, blue: 0.03), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(gold.opacity(0.28)))
                    .overlay(alignment: .topLeading) { legend.padding(12) }
                sidePanel
                    .frame(width: 320)
            }
        }
        .padding(16)
        // 뒤 대시보드가 비치지 않게 불투명 바탕 (SNS 방과 같은 층).
        .background(Color(red: 0.015, green: 0.015, blue: 0.02), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(gold.opacity(0.4)))
        .task {
            while !Task.isCancelled {
                await store.refresh()
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
        .accessibilityIdentifier("jarvis-wiki-room")
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "books.vertical").foregroundStyle(gold)
            Text("DECHIVE.WIKI").font(.system(size: 15, weight: .semibold, design: .monospaced)).foregroundStyle(gold)
            status("DB", store.database)
            status("편집실", store.studio)
            status("사이트", store.site)
            if let at = store.exportedAt {
                Text("스냅샷 " + at.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(muted)
            }
            if let notice = store.notice {
                Text(notice).font(.system(size: 11)).foregroundStyle(.orange).lineLimit(1)
            }
            Spacer()
            Button(action: close) {
                HStack(spacing: 6) {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .semibold))
                    Text("대시보드로 · esc").font(.system(size: 11, weight: .medium))
                }
                .padding(.horizontal, 11).frame(height: 26)
                .background(Color.white.opacity(0.08), in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.22)))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white.opacity(0.88))
            .accessibilityIdentifier("jarvis-wiki-room-close")
        }
    }

    private func status(_ label: String, _ health: JarvisWikiStore.Health) -> some View {
        HStack(spacing: 5) {
            Circle().fill(health == .ok ? Color(red: 0.46, green: 0.84, blue: 0.69) : (health == .down ? Color.orange : muted))
                .frame(width: 7, height: 7)
            Text(label)
        }
        .font(.system(size: 11, design: .monospaced))
        .foregroundStyle(.white.opacity(0.8))
    }

    private var legend: some View {
        let used = Set(store.articles.map(\.domain)).sorted()
        return HStack(spacing: 12) {
            ForEach(used, id: \.self) { d in
                HStack(spacing: 5) {
                    Circle().fill(JarvisWikiPalette.color(d)).frame(width: 8, height: 8)
                    Text(JarvisWikiPalette.domainNames[d] ?? d)
                }
            }
            HStack(spacing: 5) {
                Circle().stroke(gold.opacity(0.8), style: StrokeStyle(lineWidth: 1.2, dash: [2, 2])).frame(width: 8, height: 8)
                Text("다음 주제")
            }
        }
        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.72))
        .allowsHitTesting(false)
    }

    private var sidePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let id = selected, let article = store.articles.first(where: { $0.id == id }) {
                articleCard(article)
            } else if let id = selected, id.hasPrefix("next:"), let topic = store.nextTopics.first(where: { "next:" + $0.title == id }) {
                topicCard(topic)
            } else {
                overview
            }
            Spacer(minLength: 0)
            Button {
                NSWorkspace.shared.open(JarvisWikiStore.studioURL)
            } label: {
                Label("편집실 열기", systemImage: "square.and.pencil")
                    .frame(maxWidth: .infinity).frame(height: 34)
                    .background(gold.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(gold.opacity(0.55)))
            }
            .buttonStyle(.plain)
            .foregroundStyle(gold)
            .accessibilityIdentifier("jarvis-wiki-open-studio")
        }
        .padding(14)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(red: 0.03, green: 0.03, blue: 0.035), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(gold.opacity(0.22)))
    }

    private var overview: some View {
        let counts = Dictionary(grouping: store.articles, by: \.domain).mapValues(\.count)
        let empty = JarvisWikiPalette.domainNames.keys.filter { counts[$0] == nil }.count
        return VStack(alignment: .leading, spacing: 10) {
            Text("지식 지도").font(.system(size: 13, weight: .semibold)).foregroundStyle(gold)
            Text("글 \(store.articles.count)편 · 연결 \(store.links.count)개 · 빈 분야 \(empty)개")
                .font(.system(size: 12, design: .monospaced)).foregroundStyle(.white.opacity(0.85))
            ForEach(counts.sorted { $0.value > $1.value }, id: \.key) { d, n in
                HStack {
                    Circle().fill(JarvisWikiPalette.color(d)).frame(width: 8, height: 8)
                    Text(JarvisWikiPalette.domainNames[d] ?? d)
                    Spacer()
                    Text("\(n)").monospacedDigit()
                }
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.8))
            }
            if !store.nextTopics.isEmpty {
                Divider().overlay(gold.opacity(0.2))
                Text("다음 주제 후보").font(.system(size: 12, weight: .semibold)).foregroundStyle(gold)
                ForEach(store.nextTopics) { t in
                    Button { selected = "next:" + t.title } label: {
                        HStack { Text(t.title); Spacer(); Image(systemName: "chevron.right").font(.system(size: 10)) }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.8))
                }
            }
            Text("점을 누르면 연결된 글이 밝아지고, 끌어서 옮길 수 있어요.")
                .font(.system(size: 11)).foregroundStyle(muted)
        }
    }

    private func articleCard(_ a: JarvisWikiStore.Article) -> some View {
        let linked = store.links.compactMap { $0.0 == a.id ? $0.1 : ($0.1 == a.id ? $0.0 : nil) }
            .compactMap { id in store.articles.first { $0.id == id }?.title }
        return VStack(alignment: .leading, spacing: 9) {
            Text(JarvisWikiPalette.domainNames[a.domain] ?? a.domain)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(JarvisWikiPalette.color(a.domain))
            Text(a.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
            if !a.summary.isEmpty {
                Text(a.summary).font(.system(size: 12)).foregroundStyle(.white.opacity(0.78)).lineLimit(5)
            }
            Text("리비전 \(a.version) · 출처 확인 \(a.evidenceCount)건 · 연결 \(linked.count)개")
                .font(.system(size: 11, design: .monospaced)).foregroundStyle(muted)
            ForEach(linked.prefix(8), id: \.self) { t in
                Text("↔ " + t).font(.system(size: 11)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
            }
            Button {
                if let url = URL(string: "https://dechive.wiki/knowledge/" + a.id) { NSWorkspace.shared.open(url) }
            } label: { Label("사이트에서 보기", systemImage: "safari") }
                .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(gold)
        }
    }

    private func topicCard(_ t: JarvisWikiStore.NextTopic) -> some View {
        let from = t.from.compactMap { id in store.articles.first { $0.id == id }?.title }
        return VStack(alignment: .leading, spacing: 9) {
            Text("다음 주제 (아직 안 씀)").font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(gold)
            Text(t.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
            Text("이어지는 글: " + from.joined(separator: ", ")).font(.system(size: 12)).foregroundStyle(.white.opacity(0.8))
            if let note = t.note { Text(note).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)) }
            Text("야간 집필 연결은 다음 단계에서 붙어요.").font(.system(size: 11)).foregroundStyle(muted)
        }
    }
}
