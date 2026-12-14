import Foundation

/// 2026-12-14 아침 브리핑 뉴스: 공개 RSS를 모아 Claude API로 5개 고르고 말로 쓴다 (EidisMorning).
/// - 출처: SBS 속보 · MBC · 경향신문 · 뉴시스. 연합뉴스는 RSS에 "AI 학습 및 활용 금지"가 붙어 있어 넣지 않는다.
/// - 기사 본문은 가져오지 않는다. RSS의 제목·요약 한두 줄만 쓰고, 그 안에 없는 말은 만들지 않는다.
/// - 브리핑은 DECHIVE 한 사람에게 말로만 들려주고 어디에도 올리지 않는다.
enum EidisMorningNews {
    struct Item: Codable, Hashable {
        let source: String
        let title: String
        let summary: String
        let link: String
        let published: Date?
    }

    nonisolated static let feeds: [(String, String)] = [
        ("SBS", "https://news.sbs.co.kr/news/newsflashRssFeed.do?plink=RSSREADER"),
        ("MBC", "https://imnews.imbc.com/rss/google_news/narrativeNews.rss"),
        ("경향신문", "https://www.khan.co.kr/rss/rssdata/total_news.xml"),
        ("뉴시스", "https://www.newsis.com/RSS/sokbo.xml")
    ]

    nonisolated static func fetchAll(now: Date = Date()) async -> [Item] {
        await withTaskGroup(of: [Item].self) { group in
            for (name, url) in feeds { group.addTask { await fetch(name, url) } }
            var all: [Item] = []
            for await list in group { all += list }
            // 지난 14시간 기사만 · 같은 제목은 하나
            let since = now.addingTimeInterval(-14 * 3600)
            var seen = Set<String>()
            return all.filter { ($0.published ?? now) >= since }
                .sorted { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) }
                .filter { seen.insert(String($0.title.filter { !$0.isWhitespace }.prefix(24))).inserted }
        }
    }

    nonisolated private static func fetch(_ source: String, _ address: String) async -> [Item] {
        guard let url = URL(string: address) else { return [] }
        var req = URLRequest(url: url); req.timeoutInterval = 12
        req.setValue("Mozilla/5.0 (Macintosh) EIDIS-morning", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200, data.count < 3_000_000 else { return [] }
        return RSSReader.parse(data).map {
            Item(source: source, title: clean($0.title), summary: String(clean($0.summary).prefix(220)),
                 link: $0.link, published: $0.date)
        }.filter { !$0.title.isEmpty && $0.link.hasPrefix("http") }
    }

    nonisolated static func clean(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        for (a, b) in [("&quot;", "\""), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&#39;", "'"), ("&nbsp;", " "), ("&middot;", "·")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        return t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 언론사를 섞어 최신 5개 (API가 안 될 때)
    nonisolated static func fallback(_ items: [Item]) -> [Item] {
        var out: [Item] = []; var used: [String: Int] = [:]
        for item in items where (used[item.source] ?? 0) < 2 && out.count < 5 {
            out.append(item); used[item.source, default: 0] += 1
        }
        return out
    }

    struct Picked { let lines: [String]; let links: [String]; let model: String }

    nonisolated static let rules = """
    너는 EIDIS다. 주인님(DECHIVE)에게 아침 6시에 말로 들려줄 한국 뉴스 브리핑을 만든다.
    아래 목록은 오늘 아침 RSS에서 가져온 기사 제목과 짧은 요약이다. 목록에 없는 기사·사실·숫자는 절대 만들지 않는다.

    고르기:
    - 오늘 하루 알아두면 좋은 중요한 뉴스 5개를 고른다. 정치·경제·사회·국제·과학기술이 한쪽으로 몰리지 않게.
    - 사건사고 하나로만 채우지 않는다. 연예·스포츠 가십, 광고성 기사, 같은 사건의 중복은 뺀다.
    - 주식 시세·증시 기사는 넣지 않는다.

    쓰기:
    - 각 뉴스는 귀로 듣기 좋은 한국어 1~2문장, 90자 안쪽, "~했어요/~래요" 말투.
    - 제목과 요약에 있는 내용만 말한다. 추측·의견·평가를 붙이지 않는다.
    - 기호·괄호·영문 약어는 되도록 풀어서 말한다.

    출력: JSON 하나만. {"news":[{"say":"...","link":"목록에 있던 링크 그대로"}]} — 정확히 5개.
    """

    nonisolated static func pick(_ items: [Item]) async -> Picked? {
        guard items.count >= 5 else { return nil }
        let list = items.prefix(90).enumerated().map { i, it in
            "\(i + 1). [\(it.source)] \(it.title)\n   요약: \(it.summary)\n   링크: \(it.link)"
        }.joined(separator: "\n")
        let f = DateFormatter(); f.locale = Locale(identifier: "ko_KR"); f.timeZone = TimeZone(identifier: "Asia/Seoul")
        f.dateFormat = "yyyy년 M월 d일 EEEE"
        guard let answer = await EidisClaudeChat.ask(stable: rules, dynamic: "오늘은 \(f.string(from: Date()))이다.",
                                                     history: [], text: list, image: nil) else { return nil }
        return parse(answer.text, allowed: Set(items.map(\.link)), model: answer.model)
    }

    /// 답에서 JSON을 꺼내 목록에 있던 링크만 남긴다 (테스트용으로 따로)
    nonisolated static func parse(_ text: String, allowed: Set<String>, model: String) -> Picked? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"),
              let data = String(text[start...end]).data(using: .utf8),
              let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let news = o["news"] as? [[String: Any]] else { return nil }
        var lines: [String] = []; var links: [String] = []
        for n in news {
            guard let say = (n["say"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !say.isEmpty,
                  let link = n["link"] as? String, allowed.contains(link), !links.contains(link) else { continue }
            lines.append(String(say.prefix(160))); links.append(link)
        }
        guard lines.count >= 3 else { return nil }
        return Picked(lines: Array(lines.prefix(5)), links: Array(links.prefix(5)), model: model)
    }
}

/// 아주 작은 RSS 읽개 (item의 title · description · link · pubDate)
final class RSSReader: NSObject, XMLParserDelegate {
    struct Entry { var title = ""; var summary = ""; var link = ""; var date: Date? }
    private var entries: [Entry] = []
    private var current: Entry?
    private var text = ""
    private var dateText = ""

    static func parse(_ data: Data) -> [Entry] {
        let reader = RSSReader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        parser.parse()
        return reader.entries
    }

    static func date(_ s: String) -> Date? {
        let raw = s.trimmingCharacters(in: .whitespacesAndNewlines)
        for format in ["EEE, dd MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm:ss Z", "yyyy-MM-dd'T'HH:mm:ssZZZZZ",
                       "yyyy-MM-dd HH:mm:ss", "EEE, dd MMM yyyy HH:mm:ss zzz"] {
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "Asia/Seoul"); f.dateFormat = format
            if let d = f.date(from: raw) { return d }
        }
        return nil
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        if name == "item" { current = Entry() }
        text = ""
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    func parser(_ parser: XMLParser, foundCDATA block: Data) { text += String(decoding: block, as: UTF8.self) }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard current != nil else { return }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "title": current?.title = value
        case "description": current?.summary = value
        case "link": if current?.link.isEmpty == true { current?.link = value }
        case "pubDate", "dc:date": current?.date = Self.date(value)
        case "item": if let c = current { entries.append(c) }; current = nil
        default: break
        }
        text = ""
    }
}
