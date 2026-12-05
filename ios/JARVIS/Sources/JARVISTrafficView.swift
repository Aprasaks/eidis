import SwiftUI

/// 방의 오른쪽 모니터를 누르면 여는 화면 (2026-12-05 DECHIVE): 내 사이트 전부의 방문자.
/// - dechive.dev · dechive.wiki · dechive.app · 레터 · 군산.com: 사이트마다 붙인 dechive.dev/t.js가
///   dechive.dev Supabase(traffic_hits)에 남기고, 여기서는 traffic_stats()만 읽는다 (합계만, 원본 줄은 못 읽음).
/// - 군산탁구.com: 그 사이트가 직접 세는 /api/stats/visits.
/// - 네이버 블로그: 네이버가 공개하는 최근 5일 방문자 수.
/// 맥 없이 아이폰이 바로 읽는다. 마지막 값은 이 아이폰에 둔다.
struct JARVISTrafficView: View {
    @Environment(\.openURL) private var openURL
    @State private var board: JARVISTrafficBoard? = JARVISTrafficBoard.load()
    @State private var loading = false
    @State private var open: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Spacer()
                Button { Task { await refresh() } } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(JARVISPalette.white)
                        .frame(width: 43, height: 43)
                        .roomGlass(Circle())
                }
                .disabled(loading)
                .accessibilityLabel("방문자 새로고침")
            }
            .padding(.top, 22)
            total
            if let board {
                VStack(spacing: 10) {
                    ForEach(board.sites) { site in row(site) }
                }
                Text("dechive.dev · wiki · app · 레터 · 군산.com은 12월 5일부터 세요. 네이버는 최근 5일만 공개돼요.")
                    .font(.system(size: 10))
                    .foregroundStyle(JARVISPalette.white.opacity(0.42))
                    .padding(.horizontal, 6)
            }
        }
        .task { await refresh() }
    }

    // MARK: 오늘 전체

    private var total: some View {
        let today = board?.sites.reduce(0) { $0 + $1.today } ?? 0
        let yesterday = board?.sites.reduce(0) { $0 + $1.yesterday } ?? 0
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "chart.bar.xaxis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(red: 1, green: 0.78, blue: 0.5))
                Text("내 사이트 전체")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(JARVISPalette.white.opacity(0.9))
                Spacer()
                if board != nil, today != yesterday {
                    let delta = today - yesterday
                    Text(delta > 0 ? "+\(delta) 어제보다" : "\(delta) 어제보다")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(delta > 0 ? Color(red: 0.62, green: 0.93, blue: 0.7) : Color(red: 1, green: 0.68, blue: 0.62))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.1)))
                }
            }
            if let board {
                Text(today.formatted())
                    .font(.system(size: 58, weight: .thin, design: .rounded))
                    .monospacedDigit()
                    .tracking(-1)
                    .contentTransition(.numericText())
                    .padding(.top, 14)
                HStack {
                    Text("오늘 방문자 · \(board.sites.count)곳 합계")
                    Spacer()
                    Text(board.at.formatted(.dateTime.hour().minute()) + (loading ? " · 확인 중…" : board.missing.isEmpty ? " 확인" : " · 못 읽은 곳 \(board.missing.count)"))
                        .monospacedDigit()
                }
                .font(.system(size: 12))
                .foregroundStyle(JARVISPalette.white.opacity(0.55))
            } else {
                Text(loading ? "사이트들에서 받아오는 중…" : "아직 방문 기록을 받지 못했어요.")
                    .font(.system(size: 13))
                    .foregroundStyle(JARVISPalette.white.opacity(0.7))
                    .padding(.top, 22)
                    .padding(.bottom, 6)
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .roomGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    // MARK: 사이트 한 줄 (누르면 펼쳐서 많이 본 곳 · 들어온 곳 · 사이트로 가기)

    private func row(_ site: JARVISTrafficBoard.Site) -> some View {
        let expanded = open == site.id
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.25)) { open = expanded ? nil : site.id }
            } label: {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(site.name)
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(1)
                        Text(board?.missing.contains(site.id) == true ? "이번엔 못 읽음 · 마지막 값" : "어제 \(site.yesterday)")
                            .font(.system(size: 11))
                            .foregroundStyle(JARVISPalette.white.opacity(0.5))
                    }
                    Spacer(minLength: 6)
                    spark(site.days)
                    Text(site.today.formatted())
                        .font(.system(size: 26, weight: .light, design: .rounded))
                        .monospacedDigit()
                        .frame(minWidth: 44, alignment: .trailing)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: 14) {
                    if let views = site.todayViews {
                        Text("오늘 페이지뷰 \(views)")
                            .font(.system(size: 12))
                            .foregroundStyle(JARVISPalette.white.opacity(0.6))
                    }
                    if !site.pages.isEmpty {
                        ranked("오늘 많이 본 곳", site.pages.map { (site.id == "tabletennis" ? JARVISTableTennisView.pageName($0.name) : $0.name, $0.count) })
                    }
                    if !site.referrers.isEmpty {
                        ranked("들어온 곳 · 7일", site.referrers.map { (JARVISTableTennisView.referrerName($0.name), $0.count) })
                    }
                    if site.pages.isEmpty, site.referrers.isEmpty, site.todayViews != nil {
                        Text("아직 오늘 기록이 없어요.")
                            .font(.system(size: 12))
                            .foregroundStyle(JARVISPalette.white.opacity(0.5))
                    }
                    if let url = URL(string: site.url) {
                        Button { openURL(url) } label: {
                            HStack {
                                Text("사이트로 가기").font(.system(size: 14, weight: .semibold))
                                Spacer()
                                Image(systemName: "arrow.up.right").font(.system(size: 14, weight: .medium))
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.1)))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(site.name + " 열기")
                    }
                }
                .padding(.top, 16)
                .transition(.opacity)
            }
        }
        .foregroundStyle(JARVISPalette.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .roomGlass(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    /// 최근 며칠 막대 (오늘이 맨 오른쪽, 오늘만 밝게)
    private func spark(_ days: [JARVISTrafficBoard.Day]) -> some View {
        let top = max(days.map(\.visitors).max() ?? 0, 1)
        return HStack(alignment: .bottom, spacing: 3) {
            ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(index == days.count - 1 ? Color(red: 1, green: 0.82, blue: 0.58) : Color.white.opacity(0.25))
                    .frame(width: 5, height: max(2, 26 * CGFloat(day.visitors) / CGFloat(top)))
            }
        }
        .frame(height: 26, alignment: .bottom)
        .accessibilityHidden(true)
    }

    private func ranked(_ title: String, _ items: [(String, Int)]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(JARVISPalette.white.opacity(0.5))
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack {
                    Text(item.0).font(.system(size: 13)).lineLimit(1)
                    Spacer()
                    Text("\(item.1)")
                        .font(.system(size: 13, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(JARVISPalette.white.opacity(0.7))
                }
            }
        }
    }

    // MARK: 받아오기 (세 곳을 한꺼번에, 못 읽은 곳은 마지막 값을 그대로)

    private func refresh() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        async let shared = Self.fetchShared()
        async let tennis = Self.fetchTableTennis()
        async let naver = Self.fetchNaver()
        let (s, t, n) = await (shared, tennis, naver)

        let old = Dictionary(uniqueKeysWithValues: (board?.sites ?? []).map { ($0.id, $0) })
        var sites: [JARVISTrafficBoard.Site] = []
        var missing: [String] = []
        for meta in JARVISTrafficBoard.order {
            let fresh: JARVISTrafficBoard.Site? = switch meta.id {
            case "tabletennis": t
            case "naver": n
            default: s?.first { $0.id == meta.id }
            }
            if let fresh { sites.append(fresh) }
            else if let last = old[meta.id] { sites.append(last); missing.append(meta.id) }
            else { missing.append(meta.id) }
        }
        guard !sites.isEmpty else { return }
        let next = JARVISTrafficBoard(sites: sites, missing: missing, at: Date())
        withAnimation(.easeOut(duration: 0.3)) { board = next }
        next.save()
    }

    private static func get(_ url: URL, method: String = "GET", headers: [String: String] = [:]) async -> Data? {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = method
        for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
        if method == "POST" { request.httpBody = Data("{}".utf8) }
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    /// dechive.dev Supabase traffic_stats(): 공개 키로 합계만 읽는다 (원본 줄은 RLS로 막힘)
    private static func fetchShared() async -> [JARVISTrafficBoard.Site]? {
        struct Reply: Decodable {
            struct S: Decodable { let site: String; let days: [JARVISTrafficBoard.Day]; let pages: [JARVISTrafficBoard.Item]; let referrers: [JARVISTrafficBoard.Item] }
            let sites: [S]
        }
        let key = "sb_publishable_l_wSycnldZk5Q_-9PZQegA_Gvx8ibSh"
        guard let url = URL(string: "https://pexoeftnkbcowauxhopf.supabase.co/rest/v1/rpc/traffic_stats"),
              let data = await get(url, method: "POST", headers: ["apikey": key, "Content-Type": "application/json"]),
              let reply = try? JSONDecoder().decode(Reply.self, from: data) else { return nil }
        return reply.sites.compactMap { s in
            guard let meta = JARVISTrafficBoard.order.first(where: { $0.id == s.site }) else { return nil }
            return .init(id: meta.id, name: meta.name, url: meta.url, days: s.days, pages: s.pages, referrers: s.referrers, hasViews: true)
        }
    }

    private static func fetchTableTennis() async -> JARVISTrafficBoard.Site? {
        guard let data = await get(JARVISTableTennisView.statsURL, headers: ["Accept": "application/json"]),
              let v = try? JSONDecoder().decode(JARVISSiteVisits.self, from: data) else { return nil }
        let meta = JARVISTrafficBoard.order.first { $0.id == "tabletennis" }!
        return .init(id: meta.id, name: meta.name, url: meta.url,
                     days: v.days.map { .init(day: $0.day, visitors: $0.visitors, views: $0.views) },
                     pages: v.pages.map { .init(name: $0.name, count: $0.count) },
                     referrers: v.referrers.map { .init(name: $0.name, count: $0.count) }, hasViews: true)
    }

    /// 네이버 블로그 공개 방문자 수 (최근 5일, <visitorcnt id="20261205" cnt="7" />)
    private static func fetchNaver() async -> JARVISTrafficBoard.Site? {
        guard let url = URL(string: "https://blog.naver.com/NVisitorgp4Ajax.naver?blogId=dechive-ai"),
              let data = await get(url, headers: ["User-Agent": "Mozilla/5.0 (iPhone) EIDIS"]) else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        guard let regex = try? NSRegularExpression(pattern: #"id="(\d{8})"\s+cnt="(\d+)""#) else { return nil }
        let days: [JARVISTrafficBoard.Day] = regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
            guard let r1 = Range(m.range(at: 1), in: text), let r2 = Range(m.range(at: 2), in: text) else { return nil }
            let d = String(text[r1])
            return .init(day: "\(d.prefix(4))-\(d.dropFirst(4).prefix(2))-\(d.suffix(2))", visitors: Int(text[r2]) ?? 0, views: nil)
        }.sorted { $0.day < $1.day }
        guard !days.isEmpty else { return nil }
        let meta = JARVISTrafficBoard.order.first { $0.id == "naver" }!
        return .init(id: meta.id, name: meta.name, url: meta.url, days: days, pages: [], referrers: [], hasViews: false)
    }
}

/// 사이트별 방문자 (마지막 값은 이 아이폰에 둔다)
struct JARVISTrafficBoard: Codable {
    struct Day: Codable { var day: String; var visitors: Int; var views: Int? }
    struct Item: Codable { var name: String; var count: Int }
    struct Site: Codable, Identifiable {
        var id: String; var name: String; var url: String
        var days: [Day]; var pages: [Item]; var referrers: [Item]; var hasViews: Bool

        /// 오늘(서울) 값. 네이버처럼 오늘 칸이 아직 없으면 0.
        var today: Int { days.first { $0.day == JARVISTrafficBoard.day(0) }?.visitors ?? 0 }
        var yesterday: Int { days.first { $0.day == JARVISTrafficBoard.day(-1) }?.visitors ?? 0 }
        var todayViews: Int? { hasViews ? (days.first { $0.day == JARVISTrafficBoard.day(0) }?.views ?? 0) : nil }
    }

    /// 보여 주는 순서
    static let order: [(id: String, name: String, url: String)] = [
        ("dechive.dev", "dechive.dev", "https://dechive.dev"),
        ("dechive.wiki", "dechive.wiki", "https://dechive.wiki"),
        ("dechive.app", "dechive.app", "https://dechive.app"),
        ("letter", "DECHIVE LETTER", "https://letter.dechive.app"),
        ("gunsan.com", "군산.com", "https://xn--6e0b287a.com"),
        ("tabletennis", "군산탁구.com", "https://xn--2e0bh898lcfp.com"),
        ("naver", "네이버 블로그", "https://blog.naver.com/dechive-ai"),
    ]

    var sites: [Site]
    var missing: [String]
    var at: Date

    static func day(_ offset: Int) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Seoul")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date().addingTimeInterval(Double(offset) * 86_400))
    }

    private static let key = "jarvis.traffic.board"
    static func load() -> Self? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }
    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}
