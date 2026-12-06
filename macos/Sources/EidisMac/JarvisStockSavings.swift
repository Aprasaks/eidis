import Foundation

// MARK: 내 S&P500 적립 · 종목 기사 · 이디스 해설 (2026-12-03 DECHIVE)
//
// DECHIVE는 토스 앱 "주식 모으기"로 S&P500을 매일 5천 원씩 산다. 이디스는 사지 않는다.
// 토스증권 Open API의 계좌·보유 주식·거래내역을 "조회만" 해서 그래프로 보여 준다.
// 해설은 기사 제목에 근거한 "왜 움직였는지" 요약이며, 사라·팔라 같은 권유는 쓰지 않는다.

struct StockAccount: Decodable { let accountSeq: Int64; let accountType: String? }
struct StockHoldingValue: Decodable { let purchaseAmount: String?; let amount: String? }
struct StockHoldingRate: Decodable { let amount: String?; let rate: String? }
struct StockHoldingItem: Decodable {
    let symbol: String; let name: String?; let currency: String?; let quantity: String
    let lastPrice: String?; let averagePurchasePrice: String?
    let marketValue: StockHoldingValue?; let profitLoss: StockHoldingRate?; let dailyProfitLoss: StockHoldingRate?
}
struct StockHoldings: Decodable { let items: [StockHoldingItem] }
struct StockTransaction: Decodable {
    let transactionType: String; let symbol: String?; let quantity: String?; let amount: String?
    let settlementDate: String; let settled: Bool; let isCancellation: Bool?
}
struct StockTransactionPage: Decodable { let transactions: [StockTransaction]; let nextCursor: String?; let hasNext: Bool }

/// 화면에 그대로 쓰는 적립 요약. 값은 모두 토스증권에서 읽은 것만.
struct StockSavings {
    var symbol = "", name = "", currency = "KRW"
    var days = 0, streak = 0
    var invested: Double?, value: Double?, rate: Double?, dailyRate: Double?, average: Double?, quantity: Double?
    var lastBuy = ""
    var series: [[Any]] = []          // [날짜, 넣은 돈 누계, 그날 가치]
    var problem: String?
    var checkedAt = Date()
}

struct StockNews { let title: String; let source: String; let when: String; let link: String }
struct StockInsight { var note: String; var news: [StockNews] }

enum StockSavingsMath {
    static let sp500Tickers: Set<String> = ["VOO", "IVV", "SPY", "SPLG", "SPYM"]

    /// 따로 정한 종목이 없으면 보유 종목 중 S&P500을 따라가는 것을 찾는다.
    static func pick(_ items: [StockHoldingItem], preferred: String?) -> StockHoldingItem? {
        if let preferred, let hit = items.first(where: { $0.symbol == preferred }) { return hit }
        return items.first { item in
            let name = (item.name ?? "").uppercased().replacingOccurrences(of: " ", with: "")
            return sp500Tickers.contains(item.symbol.uppercased()) || name.contains("S&P500")
        }
    }

    /// 결제일별 매수 묶음: [날짜: (금액, 수량)]. 취소 내역은 빼 준다.
    static func buys(_ list: [StockTransaction], symbol: String) -> [String: (Double, Double)] {
        var out: [String: (Double, Double)] = [:]
        for t in list where t.transactionType == "BUY" && t.symbol == symbol {
            let sign: Double = (t.isCancellation ?? false) ? -1 : 1
            let amount = Double(t.amount ?? "") ?? 0, qty = Double(t.quantity ?? "") ?? 0
            let day = String(t.settlementDate.prefix(10))
            let old = out[day] ?? (0, 0)
            out[day] = (old.0 + sign * amount, old.1 + sign * qty)
        }
        return out.filter { $0.value.0 > 0 }
    }

    /// 거래일(캔들 날짜) 위에 누계를 쌓는다. 연속 적립은 거래일 기준으로 끊기지 않은 날 수.
    static func series(buys: [String: (Double, Double)], closes: [(String, Double)]) -> (rows: [[Any]], streak: Int) {
        guard let first = buys.keys.min() else { return ([], 0) }
        let sortedBuys = buys.sorted { $0.key < $1.key }
        var rows: [[Any]] = [], inv = 0.0, qty = 0.0, k = 0
        for (day, close) in closes where day >= first {
            while k < sortedBuys.count, sortedBuys[k].key <= day {
                inv += sortedBuys[k].value.0; qty += sortedBuys[k].value.1; k += 1
            }
            rows.append([day, (inv * 100).rounded() / 100, (qty * close * 100).rounded() / 100])
        }
        let tradingDays = closes.map(\.0).filter { $0 >= first }
        var streak = 0
        if let last = buys.keys.max(), let end = tradingDays.lastIndex(where: { $0 <= last }) {
            for i in stride(from: end, through: 0, by: -1) {
                if buys[tradingDays[i]] != nil { streak += 1 } else { break }
            }
        }
        return (rows, streak)
    }

    static func money(_ v: Double?, _ currency: String) -> String {
        guard let v, v.isFinite else { return "–" }
        if currency == "KRW" {
            let f = NumberFormatter(); f.numberStyle = .decimal; f.maximumFractionDigits = 0
            return (f.string(from: NSNumber(value: v)) ?? "\(Int(v))") + "원"
        }
        return String(format: "$%.2f", v)
    }
    static func pct(_ r: Double?) -> String {
        guard let r, r.isFinite else { return "–" }
        return String(format: "%+.2f%%", r * 100)
    }
}

/// 구글 뉴스 RSS (키 없음). 종목명만 보낸다.
final class StockNewsParser: NSObject, XMLParserDelegate {
    private(set) var items: [StockNews] = []
    private var inItem = false, field = "", title = "", link = "", date = "", source = ""
    static func parse(_ data: Data) -> [StockNews] {
        let p = StockNewsParser(); let x = XMLParser(data: data); x.delegate = p; x.parse(); return p.items
    }
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        if name == "item" { inItem = true; title = ""; link = ""; date = ""; source = "" }
        field = name
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inItem else { return }
        switch field {
        case "title": title += string
        case "link": link += string
        case "pubDate": date += string
        case "source": source += string
        default: break
        }
    }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "item" {
            inItem = false
            var t = title.trimmingCharacters(in: .whitespacesAndNewlines)
            let src = source.trimmingCharacters(in: .whitespacesAndNewlines)
            if !src.isEmpty, t.hasSuffix(" - " + src) { t = String(t.dropLast(src.count + 3)) }
            items.append(.init(title: t, source: src, when: Self.ago(date), link: link.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        field = ""
    }
    static func ago(_ rfc: String) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let d = f.date(from: rfc.trimmingCharacters(in: .whitespacesAndNewlines)) else { return "" }
        let m = Int(Date().timeIntervalSince(d) / 60)
        if m < 60 { return "\(max(1, m))분 전" }
        if m < 60 * 24 { return "\(m / 60)시간 전" }
        return "\(m / 1440)일 전"
    }
}

extension JarvisStockBoard {
    static let savingsSymbolKey = "eidis.stock.savings.symbol"
    private static var accountSeq: Int64?

    /// 화면이 열리거나 아이폰이 물을 때 부른다. 적립은 5분, 기사·해설은 30분마다만 다시 읽는다.
    func refreshExtrasInBackground() {
        let savingsStale = savings.map { Date().timeIntervalSince($0.checkedAt) > 300 } ?? true
        let insightsStale = insightsAt.map { Date().timeIntervalSince($0) > 1800 } ?? true
        if savingsStale, !savingsLoading { Task { await self.loadSavings() } }
        if insightsStale, !insightsLoading, !(topKR + topUS).isEmpty { Task { await self.loadInsights() } }
    }

    func loadSavings() async {
        guard !savingsLoading else { return }
        savingsLoading = true; defer { savingsLoading = false }
        var s = StockSavings()
        do {
            let bearer = try await auth()
            if Self.accountSeq == nil {
                let accounts: StockEnvelope<[StockAccount]> = try await request("/api/v1/accounts", bearer: bearer)
                Self.accountSeq = accounts.result.first(where: { $0.accountType == "BROKERAGE" })?.accountSeq ?? accounts.result.first?.accountSeq
            }
            guard let seq = Self.accountSeq else { s.problem = "토스증권 종합매매 계좌를 찾지 못했어요"; savings = s; return }
            let holdings: StockEnvelope<StockHoldings> = try await request("/api/v1/holdings", bearer: bearer, account: seq)
            guard let item = StockSavingsMath.pick(holdings.result.items, preferred: UserDefaults.standard.string(forKey: Self.savingsSymbolKey)) else {
                s.problem = "아직 S&P500 보유 기록이 없어요 · 토스 앱에서 주식 모으기를 켜면 여기 쌓여요"
                savings = s; return
            }
            s.symbol = item.symbol; s.name = item.name ?? item.symbol; s.currency = item.currency ?? "KRW"
            s.quantity = Double(item.quantity); s.average = item.averagePurchasePrice.flatMap(Double.init)
            s.invested = item.marketValue?.purchaseAmount.flatMap(Double.init)
            s.value = item.marketValue?.amount.flatMap(Double.init)
            s.rate = item.profitLoss?.rate.flatMap(Double.init)
            s.dailyRate = item.dailyProfitLoss?.rate.flatMap(Double.init)

            // 거래내역: 매수만, 최대 10쪽(1,000건)
            var list: [StockTransaction] = [], cursor: String?
            for _ in 0..<10 {
                var q: [URLQueryItem] = [.init(name: "transactionTypes", value: "BUY"), .init(name: "limit", value: "100")]
                if let cursor { q.append(.init(name: "cursor", value: cursor)) }
                let page: StockEnvelope<StockTransactionPage> = try await request("/api/v1/transactions", q, bearer: bearer, account: seq)
                list += page.result.transactions
                guard page.result.hasNext, let next = page.result.nextCursor else { break }
                cursor = next
            }
            let buys = StockSavingsMath.buys(list, symbol: item.symbol)
            s.days = buys.count; s.lastBuy = buys.keys.max() ?? ""

            let candles: StockEnvelope<StockCandlePage> = try await request("/api/v1/candles", [
                .init(name: "symbol", value: item.symbol), .init(name: "interval", value: "1d"), .init(name: "count", value: "200")
            ], bearer: bearer)
            let closes: [(String, Double)] = candles.result.candles.compactMap { c in
                guard let d = c.date, let v = c.close else { return nil }
                return (StockMarketCalendar.dayKey(d, market: s.currency == "USD" ? "US" : "KR"), v)
            }.sorted { $0.0 < $1.0 }
            let built = StockSavingsMath.series(buys: buys, closes: closes)
            s.series = built.rows; s.streak = built.streak
            if s.days == 0 { s.problem = "S&P500을 보유 중이지만 매수 기록을 읽지 못했어요" }
            savings = s
        } catch {
            if case StockError.http(401) = error { forgetToken() }
            if case StockError.http(403) = error {
                s.problem = "계좌 조회 권한이 없어요 · 토스증권 개발자 설정에서 계좌·자산 조회를 켜 주세요"
            } else {
                s.problem = (error as? StockError)?.localizedDescription ?? "적립 기록을 읽지 못했어요"
            }
            savings = s
        }
    }

    // MARK: 기사 + 해설

    private func news(_ name: String) async -> [StockNews] {
        var c = URLComponents(string: "https://news.google.com/rss/search")!
        c.queryItems = [.init(name: "q", value: "\"\(name)\" 주가 when:2d"), .init(name: "hl", value: "ko"),
                        .init(name: "gl", value: "KR"), .init(name: "ceid", value: "KR:ko")]
        guard let url = c.url, let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return [] }
        return Array(StockNewsParser.parse(data).prefix(3))
    }

    func loadInsights() async {
        guard !insightsLoading else { return }
        insightsLoading = true; defer { insightsLoading = false }
        var rows: [(symbol: String, name: String, rate: String)] = (topKR + topUS).map {
            ($0.symbol, names[$0.symbol] ?? $0.symbol, StockSavingsMath.pct($0.price.changeRate.flatMap(Double.init)))
        }
        if let s = savings, !s.symbol.isEmpty, !rows.contains(where: { $0.symbol == s.symbol }) {
            rows.insert((s.symbol, s.name, StockSavingsMath.pct(s.dailyRate)), at: 0)
        }
        guard !rows.isEmpty else { return }
        var found: [String: [StockNews]] = [:]
        await withTaskGroup(of: (String, [StockNews]).self) { group in
            for r in rows { group.addTask { [name = r.name, symbol = r.symbol] in (symbol, await self.news(name)) } }
            for await (symbol, list) in group { found[symbol] = list }
        }
        // 한 번에 7종목씩: 21종목을 한꺼번에 물으면 답이 잘려 JSON이 깨진다
        let asks = rows.map { r in (r.symbol, r.name, r.rate, (found[r.symbol] ?? []).map(\.title)) }
        var notes: [String: String] = [:]
        for start in stride(from: 0, to: asks.count, by: 7) {
            let part = await Self.explain(Array(asks[start..<min(start + 7, asks.count)]))
            notes.merge(part) { $1 }
        }
        var out: [String: StockInsight] = [:]
        for r in rows {
            let list = found[r.symbol] ?? []
            out[r.symbol] = .init(note: notes[r.symbol] ?? (list.isEmpty ? "최근 이틀 기사를 찾지 못했어요" : "해설을 만들지 못했어요 · 기사를 확인하세요"),
                                  news: list)
        }
        insights = out; insightsAt = Date()
    }

    /// 로컬 Qwen 한 번으로 모든 종목의 "왜 움직였는지"를 만든다. 기사 제목이 근거.
    nonisolated static func explain(_ rows: [(String, String, String, [String])]) async -> [String: String] {
        let lines = rows.map { s, n, r, titles in
            "\(s) | \(n) | 오늘 \(r) | 기사: " + (titles.isEmpty ? "없음" : titles.prefix(3).joined(separator: " / "))
        }.joined(separator: "\n")
        let system = """
        너는 시장 해설가다. 종목마다 오늘 등락의 이유를 기사 제목에 근거해 한국어 한 문장(70자 이내)으로 쓴다.
        - 기사 제목에 등락 이유가 없으면 그 종목은 정확히 "기사에서 이유를 찾지 못했어요"만 쓴다. 제목을 다시 옮겨 적지 않고, 지어내지 않는다.
        - 사라, 팔라, 담아라, 매수·매도 추천, 목표가, 앞으로 오를지 내릴지 같은 전망·권유는 절대 쓰지 않는다.
        - 출력은 JSON 객체 하나: {"심볼": "문장", ...}. 다른 글은 쓰지 않는다.
        """
        var req = URLRequest(url: URL(string: "http://127.0.0.1:11434/api/chat")!)
        req.httpMethod = "POST"; req.timeoutInterval = 150
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: [
            "model": JarvisLocalModelConfiguration.selectedModel, "stream": false, "think": false, "format": "json",
            "keep_alive": JarvisLocalModelConfiguration.keepAlive,
            "options": ["num_ctx": JarvisLocalModelConfiguration.contextLength, "num_predict": 1400, "temperature": 0.2],
            "messages": [["role": "system", "content": system], ["role": "user", "content": lines]]
        ] as [String: Any])
        guard let (data, response) = try? await EidisLLM.data(for: req, tier: .haiku),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = (obj["message"] as? [String: Any])?["content"] as? String,
              let parsed = try? JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: Any]
        else { return [:] }
        var out: [String: String] = [:]
        for (k, v) in parsed { if let t = v as? String, !t.isEmpty { out[k] = clean(t) } }
        return out
    }

    /// 모델이 규칙을 어겨 권유 문구를 쓰면 그 문장을 버린다.
    nonisolated static func clean(_ t: String) -> String {
        let banned = ["매수", "매도", "사세요", "파세요", "사라", "팔라", "담아", "추천", "목표가", "오를 것", "내릴 것", "기회"]
        let text = String(t.trimmingCharacters(in: .whitespacesAndNewlines).prefix(90))
        return banned.contains(where: text.contains) ? "기사 제목을 직접 확인해 주세요" : text
    }

    // MARK: 화면용 묶음 (방 유리 상세 · 아이폰 공통)

    func savingsPayload() -> [String: Any] {
        guard let s = savings else { return ["problem": "적립 기록을 읽는 중이에요"] }
        if let problem = s.problem, s.symbol.isEmpty { return ["problem": problem] }
        var p: [String: Any] = ["symbol": s.symbol, "name": s.name, "currency": s.currency, "days": s.days, "streak": s.streak,
                                "invested": StockSavingsMath.money(s.invested, s.currency), "value": StockSavingsMath.money(s.value, s.currency),
                                "rate": StockSavingsMath.pct(s.rate), "daily": StockSavingsMath.pct(s.dailyRate),
                                "average": StockSavingsMath.money(s.average, s.currency), "lastBuy": s.lastBuy, "series": s.series]
        if let problem = s.problem { p["problem"] = problem }
        p["rateTone"] = (s.rate ?? 0) >= 0 ? "up" : "down"
        p["say"] = Self.savingsSay(s)
        return p
    }

    static func savingsSay(_ s: StockSavings) -> String {
        guard s.days > 0 else { return "S&P500 적립을 기다리는 중이에요." }
        var t = "S&P500 \(s.days)일째 모으는 중"
        if s.streak > 1 { t += " · \(s.streak)일 연속" }
        if let d = s.dailyRate, d < 0 { t += ". 오늘은 \(StockSavingsMath.pct(d)), 싸게 모은 날이에요." }
        else { t += "." }
        return t
    }

    func insightsPayload() -> [[String: Any]] {
        var order: [String] = []
        if let s = savings, !s.symbol.isEmpty { order.append(s.symbol) }
        order += (topKR + topUS).map(\.symbol)
        var seen = Set<String>()
        return order.filter { seen.insert($0).inserted }.compactMap { symbol in
            guard let i = insights[symbol] else { return nil }
            let rank = (topKR + topUS).first { $0.symbol == symbol }
            let rate = rank?.price.changeRate.flatMap(Double.init) ?? (symbol == savings?.symbol ? savings?.dailyRate : nil)
            return ["symbol": symbol, "name": names[symbol] ?? (symbol == savings?.symbol ? savings?.name ?? symbol : symbol),
                    "rate": StockSavingsMath.pct(rate), "tone": (rate ?? 0) >= 0 ? "up" : "down", "note": i.note,
                    "news": i.news.map { ["title": $0.title, "source": $0.source, "when": $0.when, "link": $0.link] }]
        }
    }
}
