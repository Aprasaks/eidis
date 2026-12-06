import Foundation

/// 2026-12-03 DECHIVE: dechive.dev에서 이디스가 판단할 것.
/// 1) 지식(Knowledge)을 몇 개 썼는지 — 569개 지식 트리 기준
/// 2) 업데이트가 꾸준한지 — 마지막 글 이후 며칠, 이번 주 몇 편, AI Update 공백
/// 3) 트리에 더할 새 주제가 없는지 — 밤마다 한 번 찾아서 후보만 올리고, DECHIVE가 "추가해"라고 해야 트리에 들어간다
/// 읽기만 한다. 사이트·Sanity는 바꾸지 않는다. topics.json(569)도 건드리지 않고 승인된 주제는 additions.json에 따로 쌓는다.
struct JarvisKnowledgeStats {
    struct Post { let title: String; let slug: String; let date: Date }

    var total = 569
    var published = 0
    var additions = 0
    var categories: [(name: String, done: Int, total: Int)] = []
    var skipped: [(code: String, title: String)] = []
    var upcoming: [(code: String, title: String)] = []
    var recent: [Post] = []
    var lastDate: Date?
    var week = 0
    var daily: [(day: String, count: Int)] = []        // 첫 글부터 오늘까지 날마다
    var aiCount = 0
    var aiLast: Date?
    var aiMonthly: [(month: String, count: Int)] = []

    var daysSinceLast: Int? { lastDate.map { Self.dayGap(from: $0) } }
    var aiGap: Int? { aiLast.map { Self.dayGap(from: $0) } }

    nonisolated static let seoul = TimeZone(identifier: "Asia/Seoul")!

    /// 서울 날짜로 며칠 지났는지 (어제 밤 11시 글도 "1일 전")
    static func dayGap(from date: Date, to now: Date = Date()) -> Int {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = seoul
        return max(0, cal.dateComponents([.day], from: cal.startOfDay(for: date), to: cal.startOfDay(for: now)).day ?? 0)
    }

    static func dayKey(_ date: Date) -> String {
        let f = DateFormatter(); f.timeZone = seoul; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    /// 건너뛴 글을 가리는 기준선: 1번부터 n번까지 80% 이상 올라간 가장 먼 n.
    /// 순서를 건너뛰어 먼저 쓴 글 하나(K09-04 같은)가 기준선을 멀리 끌고 가지 않는다.
    static func frontier(_ done: Set<Int>, count: Int) -> Int {
        var front = 0, have = 0
        for n in 1...max(1, count) {
            if done.contains(n) { have += 1; if Double(have) / Double(n) >= 0.8 { front = n } }
        }
        return front
    }

    // MARK: 모으기

    static func fetch() async -> Self? {
        guard let catalog = try? JarvisKnowledgeCatalog.load() else { return nil }
        let groq = #"{"k":*[_type=="knowledge" && !(_id in path("drafts.**"))]|order(publishedAt asc){title,publishedAt,"slug":slug.current},"u":*[_type=="aiUpdate" && !(_id in path("drafts.**"))]|order(publishedAt asc){publishedAt}}"#
        var comps = URLComponents(string: "https://5e2ms6sb.apicdn.sanity.io/v2024-01-01/data/query/production")!
        comps.queryItems = [URLQueryItem(name: "query", value: groq)]
        guard let url = comps.url else { return nil }
        let (status, data, _) = await JarvisSitePulse.get(url)
        guard status == 200, let data,
              let r = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["result"] as? [String: Any] else { return nil }
        func date(_ any: Any?) -> Date? {
            guard let s = any as? String else { return nil }
            let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return f.date(from: s) ?? ISO8601DateFormatter().date(from: s)
        }
        let posts: [Post] = (r["k"] as? [[String: Any]] ?? []).compactMap { k in
            guard let slug = k["slug"] as? String, let d = date(k["publishedAt"]) else { return nil }
            return Post(title: k["title"] as? String ?? slug, slug: slug, date: d)
        }
        let updates = (r["u"] as? [[String: Any]] ?? []).compactMap { date($0["publishedAt"]) }
        return build(catalog: catalog, posts: posts, updates: updates, additions: JarvisTopicScout.approvedCount())
    }

    static func build(catalog: JarvisKnowledgeCatalog, posts: [Post], updates: [Date], additions: Int, now: Date = Date()) -> Self {
        var s = Self()
        let bySlug = Dictionary(catalog.topics.map { ($0.resolvedSlug, $0) }, uniquingKeysWith: { a, _ in a })
        let done = Set(posts.compactMap { bySlug[$0.slug]?.number })
        s.additions = additions
        s.total = catalog.topics.count + additions
        s.published = posts.count
        // 분야별: 카탈로그 순서 그대로 24개
        var order: [String] = [], tally: [String: (Int, Int)] = [:]
        for t in catalog.topics {
            if tally[t.category] == nil { order.append(t.category); tally[t.category] = (0, 0) }
            tally[t.category]!.1 += 1
            if done.contains(t.number) { tally[t.category]!.0 += 1 }
        }
        s.categories = order.map { ($0, tally[$0]!.0, tally[$0]!.1) }
        let front = frontier(done, count: catalog.topics.count)
        s.skipped = catalog.topics.filter { $0.number < front && !done.contains($0.number) }.map { ($0.code, $0.title) }
        // 다음 차례 = 밤 집필이 실제로 쓰는 순서 (앞 빈 글 → 승인된 새 주제 → 원래 순서)
        let postSlugs = Set(posts.map(\.slug))
        let night = catalog.nightOrder()
        s.upcoming = Array((night.holes + night.additions + night.forward)
            .filter { !postSlugs.contains($0.resolvedSlug) }.prefix(5).map { ($0.code, $0.title) })
        let sorted = posts.sorted { $0.date > $1.date }
        s.recent = Array(sorted.prefix(5))
        s.lastDate = sorted.first?.date
        s.week = posts.filter { dayGap(from: $0.date, to: now) < 7 }.count
        // 날마다 몇 편: 첫 글 날부터 오늘까지 빈 날도 0으로
        if let first = posts.map(\.date).min() {
            var cal = Calendar(identifier: .gregorian); cal.timeZone = seoul
            var counts: [String: Int] = [:]
            for p in posts { counts[dayKey(p.date), default: 0] += 1 }
            var day = cal.startOfDay(for: first)
            let end = cal.startOfDay(for: now)
            while day <= end {
                let k = dayKey(day); s.daily.append((k, counts[k] ?? 0))
                guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
            }
        }
        s.aiCount = updates.count
        s.aiLast = updates.max()
        var months: [String: Int] = [:], monthOrder: [String] = []
        for d in updates.sorted() {
            let m = String(dayKey(d).prefix(7))
            if months[m] == nil { monthOrder.append(m) }
            months[m, default: 0] += 1
        }
        // 마지막 글 이후 빈 달도 보여 준다 (멈춘 게 눈에 보이게)
        if let lastMonth = monthOrder.last {
            var cal = Calendar(identifier: .gregorian); cal.timeZone = seoul
            let f = DateFormatter(); f.timeZone = seoul; f.dateFormat = "yyyy-MM"
            var cursor = f.date(from: lastMonth)
            let thisMonth = String(dayKey(now).prefix(7))
            while let c = cursor, f.string(from: c) < thisMonth, let next = cal.date(byAdding: .month, value: 1, to: c) {
                let m = f.string(from: next); monthOrder.append(m); months[m] = 0; cursor = next
            }
        }
        s.aiMonthly = monthOrder.suffix(6).map { ($0, months[$0] ?? 0) }
        return s
    }

    /// 제목에서 "— 부제"를 떼어 짧게
    static func short(_ title: String, _ limit: Int = 26) -> String {
        let head = title.components(separatedBy: " — ").first ?? title
        return head.count > limit ? String(head.prefix(limit - 1)) + "…" : head
    }
}

// MARK: - 새 주제 찾기 (밤마다 한 번)

/// 레터가 매일 편집하는 실제 기사(와 AI Update가 다시 켜지면 그 글)를 읽고, 569 트리에 없는 개념이 있으면 0~3개 후보로 올린다.
/// 후보는 candidates/날짜.json에만 쓴다. "추가해"라고 해야 catalog/additions.json에 들어간다.
@MainActor
final class JarvisTopicScout {
    static let shared = JarvisTopicScout()

    nonisolated static let root = JarvisKnowledgeCatalog.root
    nonisolated static let candidatesDir = root.appendingPathComponent("candidates", isDirectory: true)
    nonisolated static let additionsFile = root.appendingPathComponent("catalog/additions.json")
    nonisolated static let letterArticles = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".jarvis-lab/letter/DECHIVE-LETTER")
    /// 2026-12-04 밤 사슬 ⑥: 유튜브가 끝나면 하루 한 번 (00:10~06:00, EidisNightChain)
    nonisolated static let window = EidisNightChain.chainWindow

    struct Candidate: Codable, Equatable {
        var title: String
        var category: String
        var after: String          // 이 코드 다음에 끼우면 좋겠다 (예: K03-22)
        var reason: String
        var source: String         // 근거 기사 제목
        var sourcePath: String
        var status: String         // pending · approved · declined
    }
    struct Day: Codable {
        var date: String
        var checkedAt: String
        var sources: [String]
        var candidates: [Candidate]
        var concepts: [String]? = nil     // 기사마다 Qwen이 짚은 밑바탕 개념 (이미 트리에 있으면 "· 있음")
    }

    private var loop: Task<Void, Never>?
    private(set) var running = false

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
    }

    private func tick() async {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = JarvisKnowledgeStats.seoul
        let c = cal.dateComponents([.hour, .minute], from: Date())
        guard EidisNightChain.mayStart(.topicScout, minute: (c.hour ?? 0) * 60 + (c.minute ?? 0)) else { return }
        guard Self.load(JarvisKnowledgeStats.dayKey(Date())) == nil else { return }
        await run()
    }

    // MARK: 파일

    nonisolated static func file(_ day: String) -> URL { candidatesDir.appendingPathComponent(day + ".json") }

    nonisolated static func load(_ day: String) -> Day? {
        (try? Data(contentsOf: file(day))).flatMap { try? JSONDecoder().decode(Day.self, from: $0) }
    }

    nonisolated static func save(_ d: Day) {
        try? FileManager.default.createDirectory(at: candidatesDir, withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let data = try? enc.encode(d) { try? data.write(to: file(d.date), options: .atomic) }
    }

    /// 아직 답하지 않은 후보: 가장 최근에 찾은 날 기준 (오늘 밤 전이면 어젯밤 것)
    nonisolated static func latest() -> Day? {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: candidatesDir.path)) ?? []
        guard let last = files.filter({ $0.hasSuffix(".json") }).sorted().last else { return nil }
        return load(String(last.dropLast(5)))
    }

    nonisolated static func pending() -> [Candidate] {
        latest()?.candidates.filter { $0.status == "pending" } ?? []
    }

    nonisolated static func approved() -> [[String: Any]] {
        guard let data = try? Data(contentsOf: additionsFile),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        return root["additions"] as? [[String: Any]] ?? []
    }

    nonisolated static func approvedCount() -> Int { approved().count }

    /// "추가해" (DECHIVE 승인): 후보 번호들(0부터)을 트리 추가 목록에 넣는다. 넣은 제목을 돌려준다.
    nonisolated static func approve(_ indexes: [Int]) -> [String] {
        guard var day = latest() else { return [] }
        let open = day.candidates.indices.filter { day.candidates[$0].status == "pending" }
        let chosen = indexes.compactMap { $0 >= 0 && $0 < open.count ? open[$0] : nil }
        guard !chosen.isEmpty else { return [] }
        var list = approved()
        let stamp = ISO8601DateFormatter().string(from: Date())
        for i in chosen {
            let c = day.candidates[i]
            day.candidates[i].status = "approved"
            guard !list.contains(where: { ($0["title"] as? String) == c.title }) else { continue }
            var entry: [String: Any] = ["title": c.title, "category": c.category, "after": c.after, "reason": c.reason,
                                        "source": c.source, "approvedAt": stamp, "approvedBy": "DECHIVE (음성)"]
            // 밤 집필이 바로 쓸 수 있게 코드를 지금 정한다 (K03-81부터)
            if let catalog = try? JarvisKnowledgeCatalog.load(),
               let code = JarvisKnowledgeCatalog.newAdditionCode(category: c.category, catalog: catalog,
                                                                 taken: list.compactMap { $0["code"] as? String }) {
                entry["code"] = code
            }
            list.append(entry)
        }
        save(day)
        let root: [String: Any] = ["schemaVersion": 1,
                                   "note": "569 트리(topics.json) 밖에 DECHIVE가 승인한 새 주제. 코드는 승인할 때 정하고, 밤 집필이 앞 빈 글 다음 차례로 쓴다.",
                                   "additions": list]
        try? FileManager.default.createDirectory(at: additionsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
            try? data.write(to: additionsFile, options: .atomic)
        }
        return chosen.map { day.candidates[$0].title }
    }

    nonisolated static func decline(_ indexes: [Int]) -> Int {
        guard var day = latest() else { return 0 }
        let open = day.candidates.indices.filter { day.candidates[$0].status == "pending" }
        let chosen = indexes.compactMap { $0 >= 0 && $0 < open.count ? open[$0] : nil }
        for i in chosen { day.candidates[i].status = "declined" }
        save(day)
        return chosen.count
    }

    // MARK: 근거 기사

    struct Source { let title: String; let summary: String; let path: String }

    /// 레터가 최근 3일 동안 편집한 기사 제목·설명 (원문 마크다운 머리말에서)
    nonisolated static func recentSources(days: Int = 3) -> [Source] {
        let daily = letterArticles.appendingPathComponent("editorial/daily")
        let dirs = ((try? FileManager.default.contentsOfDirectory(atPath: daily.path)) ?? []).sorted().suffix(days)
        var out: [Source] = []
        for d in dirs {
            let dir = daily.appendingPathComponent(d)
            for name in ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted() where name.hasSuffix(".ko.md") {
                guard let text = try? String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8) else { continue }
                func field(_ key: String) -> String {
                    guard let r = text.range(of: "\n" + key + ": ") else { return "" }
                    let line = text[r.upperBound...].prefix(while: { $0 != "\n" })
                    return line.trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
                }
                let title = field("title")
                guard !title.isEmpty else { continue }
                out.append(Source(title: title, summary: String(field("description").prefix(220)), path: "editorial/daily/\(d)/\(name)"))
            }
        }
        return out
    }

    // MARK: 비슷한 제목 찾기 (글자쌍 겹침)

    nonisolated static func pairs(_ s: String) -> Set<String> {
        let c = Array(s.lowercased().filter { $0.isLetter || $0.isNumber })
        guard c.count >= 2 else { return [] }
        return Set((0..<(c.count - 1)).map { String(c[$0...($0 + 1)]) })
    }

    nonisolated static func similarity(_ a: Set<String>, _ b: Set<String>) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        return Double(a.intersection(b).count) / Double(min(a.count, b.count))
    }

    /// 트리에 이미 거의 같은 제목이 있으면 그 코드 (후보를 걸러 낸다)
    nonisolated static func covered(_ title: String, in topics: [JarvisKnowledgeTopic], extra: [String]) -> Bool {
        let p = pairs(JarvisKnowledgeStats.short(title, 80))
        return topics.contains { similarity(p, pairs(JarvisKnowledgeStats.short($0.title, 80))) >= 0.72 }
            || extra.contains { similarity(p, pairs($0)) >= 0.72 }
    }

    // MARK: 돌리기

    @discardableResult
    func run(force: Bool = false) async -> Day? {
        guard !running else { return nil }
        let today = JarvisKnowledgeStats.dayKey(Date())
        if !force, let done = Self.load(today) { return done }
        guard let catalog = try? JarvisKnowledgeCatalog.load() else { return nil }
        let sources = Array(Self.recentSources().suffix(10))     // 가장 최근 기사 10편
        var day = Day(date: today, checkedAt: ISO8601DateFormatter().string(from: Date()),
                      sources: sources.map(\.title), candidates: [])
        guard !sources.isEmpty else { Self.save(day); return day }
        let gate = UUID()
        guard JarvisLocalModelGate.acquire(gate) else { return nil }   // 대화 중이면 다음 차례에
        running = true
        defer { running = false; JarvisLocalModelGate.release(gate) }

        // 기사마다 트리에서 가장 비슷한 제목 4개를 같이 보여 줘서, 이미 있는 개념인지 Qwen이 판단하게 한다
        let topicPairs = catalog.topics.map { ($0, Self.pairs(JarvisKnowledgeStats.short($0.title, 80))) }
        var brief = ""
        for (i, src) in sources.enumerated() {
            let sp = Self.pairs(src.title + " " + src.summary)
            let near = topicPairs.map { ($0.0, Self.similarity(sp, $0.1)) }.sorted { $0.1 > $1.1 }.prefix(4)
            brief += "[기사 \(i + 1)] \(src.title)\n요약: \(src.summary.prefix(160))\n트리에 있는 비슷한 주제: "
                + near.map { "\($0.0.code) \(JarvisKnowledgeStats.short($0.0.title, 40))" }.joined(separator: " / ") + "\n\n"
        }
        let categories = Array(Set(catalog.topics.map(\.category))).sorted()
        // 2026-12-03 시험: "제안해라"만 하면 Qwen이 쉽게 빈 목록을 낸다. 기사마다 밑바탕 개념을 먼저 적고 트리에 있는지 따지게 한다.
        let system = """
        너는 DECHIVE의 AI 지식 사이트(dechive.dev Knowledge)의 주제 트리를 관리하는 편집자다.
        트리는 'X란 무엇인가'처럼 오래 두고 읽는 AI 개념 설명 글 569개다.
        할 일: 최근 뉴스 기사마다 그 밑에 깔린 일반 개념(제품 이름이 아닌 것)을 하나씩 적고, 그 개념이 '트리에 있는 비슷한 주제'에 이미 들어 있는지 판단한다.
        들어 있지 않고, 1년 뒤에도 설명할 가치가 있는 개념만 후보로 올린다. 최대 3개. 없으면 빈 목록. 지어내지 말 것.
        후보 title은 트리 말투: '…이란 무엇인가' 또는 '…은 어떻게 동작하는가'. category는 아래 목록 중 하나를 그대로.
        분야 목록: \(categories.joined(separator: ", "))
        JSON만 출력:
        {"checked":[{"source":기사번호,"concept":"개념","covered":true}],"candidates":[{"title":"","category":"","source":기사번호,"reason":"트리에 왜 필요한지 한 문장"}]}
        """
        var request = URLRequest(url: URL(string: "http://127.0.0.1:11434/api/chat")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 240
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "model": JarvisLocalModelConfiguration.selectedModel,
            "messages": [["role": "system", "content": system], ["role": "user", "content": String(brief.prefix(4_500))]],
            "stream": false, "think": false, "format": "json", "keep_alive": JarvisLocalModelConfiguration.keepAlive,
            "options": ["num_ctx": JarvisLocalModelConfiguration.contextLength, "num_predict": 1200, "temperature": 0.2]
        ] as [String: Any])
        guard let (data, response) = try? await EidisLLM.data(for: request, tier: .opusLow),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = (object["message"] as? [String: Any])?["content"] as? String,
              let parsed = (try? JSONSerialization.jsonObject(with: Data(content.utf8))) as? [String: Any] else {
            NSLog("EIDIS topic scout: model reply unreadable")
            return nil
        }
        day.concepts = (parsed["checked"] as? [[String: Any]] ?? []).compactMap { c in
            (c["concept"] as? String).map { $0 + ((c["covered"] as? Bool ?? true) ? " · 있음" : " · 없음") }
        }
        let earlier = Self.approved().compactMap { $0["title"] as? String }
            + (Self.latest()?.candidates.map(\.title) ?? [])
        for raw in (parsed["candidates"] as? [[String: Any]] ?? []).prefix(3) {
            let title = (raw["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard title.count >= 4, !Self.covered(title, in: catalog.topics, extra: earlier + day.candidates.map(\.title)) else { continue }
            let n = (raw["source"] as? Int) ?? Int("\(raw["source"] ?? "")") ?? 1
            let src = sources.indices.contains(n - 1) ? sources[n - 1] : sources[0]
            var category = raw["category"] as? String ?? ""
            if !categories.contains(category) {
                category = categories.first(where: { $0.contains(category) || category.contains($0.dropFirst(3)) }) ?? ""
            }
            // 같은 분야에서 가장 비슷한 주제 바로 다음 자리
            let tp = Self.pairs(title)
            let pool = catalog.topics.filter { category.isEmpty || $0.category == category }
            let anchor = pool.max { Self.similarity(tp, Self.pairs($0.title)) < Self.similarity(tp, Self.pairs($1.title)) }
            if category.isEmpty { category = anchor?.category ?? "" }
            day.candidates.append(Candidate(title: title, category: category, after: anchor?.code ?? "",
                                            reason: String((raw["reason"] as? String ?? "").prefix(120)),
                                            source: src.title, sourcePath: src.path, status: "pending"))
        }
        Self.save(day)
        NSLog("EIDIS topic scout: %d sources → %d candidates", sources.count, day.candidates.count)
        return day
    }
}

/// "추가해" · "첫 번째 추가해" · "둘 다 추가해" · "그건 빼" (dev 보드가 떠 있고 답 안 한 후보가 있을 때만)
enum JarvisTopicApprovalIntent: Equatable {
    case approve([Int]?)    // nil = 전부
    case decline([Int]?)

    static func parse(_ text: String, pending: Int) -> Self? {
        guard pending > 0 else { return nil }
        let t = text.lowercased().filter { !$0.isWhitespace }
        guard !["일정", "캘린더", "메모", "알람"].contains(where: t.contains) else { return nil }
        let words = ["첫", "두", "세"]
        var picked: [Int] = []
        for (i, w) in words.enumerated() where t.contains(w + "번째") || t.contains(w + "째") { picked.append(i) }
        if let m = t.range(of: #"([1-3])번"#, options: .regularExpression), let n = Int(t[m].prefix(1)) { picked.append(n - 1) }
        // 번호를 말하면 그것만, "다·전부"면 전부, 후보가 하나뿐이면 그것. 여러 개인데 번호가 없으면 []: 어느 것인지 되묻는다
        let all = ["다추가", "다넣", "전부", "모두", "둘다", "셋다"].contains(where: t.contains)
        let which: [Int]? = !picked.isEmpty ? Array(Set(picked)).sorted() : (all || pending == 1 ? nil : [])
        if ["추가하지마", "넣지마", "빼", "필요없", "버려"].contains(where: t.contains) { return .decline(which) }
        if ["추가해", "추가하자", "추가해줘", "넣어", "트리에넣", "승인"].contains(where: t.contains) { return .approve(which) }
        return nil
    }
}
