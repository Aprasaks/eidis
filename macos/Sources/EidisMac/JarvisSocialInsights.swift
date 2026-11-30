import SwiftUI

/// SNS 작업실 인사이트 (2026-11-30, DECHIVE 요청 "API 붙일 수 있는 거 전부").
/// Instagram · Threads · Facebook 공식 API에서 최근 28일 계정 지표 · 일별 추이 · 게시물별 성과를 읽는다 (읽기 전용).
/// - 토큰은 이미 저장된 Keychain 항목만 쓰고, Authorization 헤더로만 보낸다. 로그·화면에 남기지 않는다.
/// - 지표마다 따로 요청해서 권한이 없는 지표는 "권한 필요 · <권한 이름>"으로만 표시하고 나머지는 보인다.
/// - 숫자를 지어내지 않는다: 응답에 없으면 "—".
struct JarvisInsightMetric: Identifiable, Sendable {
    let id: String        // API metric 이름
    let label: String
    let value: Int?
}

struct JarvisInsightPost: Identifiable, Sendable {
    let id: String
    let text: String
    let date: Date?
    let permalink: URL?
    let kind: String?
    let stats: [(String, Int)]   // (라벨, 값) 표시 순서대로
    var score: Int { stats.first?.1 ?? 0 }
}

struct JarvisPlatformInsights: Sendable {
    var metrics: [JarvisInsightMetric] = []
    var daily: [Int] = []
    var dailyLabel = ""
    var posts: [JarvisInsightPost] = []
    var notes: [String] = []      // 권한 없음·실패 이유 (중복 제거)
    var connected = false
    var checkedAt: Date?
}

@MainActor
final class JarvisSocialInsights: ObservableObject {
    static let shared = JarvisSocialInsights()
    @Published private(set) var instagram: JarvisPlatformInsights?
    @Published private(set) var threads: JarvisPlatformInsights?
    @Published private(set) var facebook: JarvisPlatformInsights?
    @Published private(set) var loading = false
    private var loadedAt: Date?

    func refresh(force: Bool = false) async {
        if loading { return }
        if !force, let loadedAt, Date().timeIntervalSince(loadedAt) < 600 { return }
        loading = true
        defer { loading = false }
        async let ig = Self.loadInstagram()
        async let th = Self.loadThreads()
        async let fb = Self.loadFacebook()
        let (i, t, f) = await (ig, th, fb)
        instagram = i; threads = t; facebook = f
        loadedAt = Date()
    }

    // MARK: HTTP

    private struct Reply { let status: Int; let json: [String: Any]? }

    nonisolated private static func get(_ base: String, _ query: [String: String], token: String) async -> Reply? {
        guard token.count >= 20, token.count <= 4096, !token.contains(where: { $0.isWhitespace }),
              var parts = URLComponents(string: base), parts.scheme == "https",
              ["graph.instagram.com", "graph.facebook.com", "graph.threads.net"].contains(parts.host ?? "") else { return nil }
        parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = parts.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        guard let (data, response) = try? await URLSession(configuration: config).data(for: request),
              let http = response as? HTTPURLResponse, data.count <= 400_000 else { return nil }
        return Reply(status: http.statusCode, json: (try? JSONSerialization.jsonObject(with: data)) as? [String: Any])
    }

    /// Meta 오류 → 사람이 읽을 이유 (응답 본문·토큰은 남기지 않는다)
    nonisolated private static func reason(_ reply: Reply?, permission: String) -> String {
        guard let reply else { return "네트워크 오류" }
        if reply.status == 200 { return "아직 데이터 없음 (새 계정·지표 미제공)" }
        let error = reply.json?["error"] as? [String: Any]
        let code = error?["code"] as? Int ?? 0
        switch code {
        case 10, 200, 3: return "권한 필요 · " + permission
        case 190: return "토큰 만료 · 다시 연결 필요"
        case 4, 17, 32, 613: return "호출 한도 · 잠시 후 다시"
        case 100:
            let message = (error?["message"] as? String) ?? ""
            if message.contains("100 followers") || message.contains("followers") { return "팔로워 100명 이상부터 제공" }
            return "지원 안 되는 지표"
        default: return "HTTP \(reply.status)"
        }
    }

    nonisolated private static func int(_ any: Any?) -> Int? {
        if let v = any as? Int { return v }
        if let v = any as? NSNumber { return v.intValue }
        if let v = any as? String { return Int(v) }
        return nil
    }

    nonisolated private static func date(_ raw: Any?) -> Date? {
        guard let raw = raw as? String else { return nil }
        let f = ISO8601DateFormatter()
        if let d = f.date(from: raw) { return d }
        f.formatOptions = [.withInternetDateTime]
        // Meta는 "2026-11-29T13:01:49+0000" 형식을 쓴다
        let fixed = raw.count > 5 ? String(raw.dropLast(2)) + ":" + String(raw.suffix(2)) : raw
        return f.date(from: fixed)
    }

    nonisolated private static func range() -> (since: String, until: String) {
        let now = Int(Date().timeIntervalSince1970)
        return (String(now - 28 * 86_400), String(now))
    }

    /// insights 응답의 data[] 하나에서 합계와 일별 값
    nonisolated private static func read(_ item: [String: Any]) -> (total: Int?, series: [Int]) {
        if let total = item["total_value"] as? [String: Any] { return (int(total["value"]), []) }
        let values = (item["values"] as? [[String: Any]]) ?? []
        let series = values.compactMap { int($0["value"]) }
        return (series.isEmpty ? nil : series.reduce(0, +), series)
    }

    // MARK: Instagram

    nonisolated private static func loadInstagram() async -> JarvisPlatformInsights {
        var out = JarvisPlatformInsights()
        guard let token = JarvisMetaInstagramService.readToken() else {
            out.notes = ["Instagram 토큰 연결 필요"]; return out
        }
        let business = JarvisMetaInstagramService.savedMode() == .facebookBusiness
        let host = business ? "https://graph.facebook.com/v27.0/" : "https://graph.instagram.com/v27.0/"
        let me = business ? JarvisMetaInstagramService.accountID : "me"
        let permission = business ? "instagram_manage_insights" : "instagram_business_manage_insights"
        let (since, until) = range()
        let catalog: [(String, String)] = [
            ("reach", "도달"), ("views", "조회"), ("profile_views", "프로필 방문"),
            ("accounts_engaged", "반응한 계정"), ("total_interactions", "전체 반응"),
            ("likes", "좋아요"), ("comments", "댓글"), ("shares", "공유"), ("saves", "저장"),
            ("follows_and_unfollows", "팔로우 증감"),
        ]
        var notes: [String] = []
        let metrics = await withTaskGroup(of: (Int, JarvisInsightMetric, String?).self) { group in
            for (index, (key, label)) in catalog.enumerated() {
                group.addTask {
                    let reply = await get(host + me + "/insights", ["metric": key, "period": "day",
                                                                    "metric_type": "total_value",
                                                                    "since": since, "until": until], token: token)
                    if reply?.status == 200, let first = (reply?.json?["data"] as? [[String: Any]])?.first {
                        return (index, JarvisInsightMetric(id: key, label: label, value: read(first).total), nil)
                    }
                    return (index, JarvisInsightMetric(id: key, label: label, value: nil), reason(reply, permission: permission))
                }
            }
            var collected: [(Int, JarvisInsightMetric)] = []
            for await (index, metric, note) in group {
                collected.append((index, metric))
                if let note { notes.append(note) }
            }
            return collected.sorted { $0.0 < $1.0 }.map(\.1)
        }
        out.metrics = metrics
        // 일별 도달 (시계열)
        let daily = await get(host + me + "/insights", ["metric": "reach", "period": "day",
                                                        "since": String(Int(Date().timeIntervalSince1970) - 27 * 86_400),
                                                        "until": until], token: token)
        if daily?.status == 200, let first = (daily?.json?["data"] as? [[String: Any]])?.first {
            out.daily = read(first).series
            out.dailyLabel = "일별 도달"
        }
        // 게시물별 성과 (최근 12개)
        let media = await get(host + me + "/media", ["fields": "id,caption,media_type,timestamp,permalink,like_count,comments_count",
                                                     "limit": "12"], token: token)
        if media?.status == 200, let items = media?.json?["data"] as? [[String: Any]] {
            out.connected = true
            out.posts = await withTaskGroup(of: (Int, JarvisInsightPost).self) { group in
                for (index, item) in items.enumerated() {
                    group.addTask {
                        let id = (item["id"] as? String) ?? ""
                        var stats: [(String, Int)] = []
                        let insight = await get(host + id + "/insights",
                                                ["metric": "reach,views,saved,shares,total_interactions"], token: token)
                        var values: [String: Int] = [:]
                        for row in (insight?.json?["data"] as? [[String: Any]]) ?? [] {
                            if let name = row["name"] as? String, let v = read(row).total { values[name] = v }
                        }
                        if let v = values["reach"] { stats.append(("도달", v)) }
                        if let v = values["views"] { stats.append(("조회", v)) }
                        if let v = int(item["like_count"]) { stats.append(("좋아요", v)) }
                        if let v = int(item["comments_count"]) { stats.append(("댓글", v)) }
                        if let v = values["saved"] { stats.append(("저장", v)) }
                        if let v = values["shares"] { stats.append(("공유", v)) }
                        return (index, JarvisInsightPost(id: id, text: (item["caption"] as? String) ?? "",
                                                         date: date(item["timestamp"]),
                                                         permalink: (item["permalink"] as? String).flatMap(URL.init(string:)),
                                                         kind: item["media_type"] as? String, stats: stats))
                    }
                }
                var posts: [(Int, JarvisInsightPost)] = []
                for await post in group { posts.append(post) }
                return posts.sorted { $0.0 < $1.0 }.map(\.1)
            }
            if out.posts.contains(where: { !$0.stats.contains(where: { $0.0 == "도달" }) }) {
                notes.append("권한 필요 · " + permission)
            }
        } else {
            notes.append("게시물 목록 · " + reason(media, permission: "instagram_business_basic"))
        }
        out.notes = Array(Set(notes)).sorted()
        out.checkedAt = Date()
        return out
    }

    // MARK: Threads

    nonisolated private static func loadThreads() async -> JarvisPlatformInsights {
        var out = JarvisPlatformInsights()
        guard let token = JarvisMetaChannels.threadsToken() else {
            out.notes = ["Threads 토큰 연결 필요"]; return out
        }
        let host = "https://graph.threads.net/v1.0/"
        let permission = "threads_manage_insights"
        let (since, until) = range()
        let catalog: [(String, String)] = [
            ("views", "조회"), ("likes", "좋아요"), ("replies", "답글"), ("reposts", "리포스트"),
            ("quotes", "인용"), ("clicks", "링크 클릭"), ("followers_count", "팔로워"),
        ]
        var notes: [String] = []
        var daily: [Int] = []
        var metrics: [JarvisInsightMetric] = []
        for (key, label) in catalog {
            var query = ["metric": key]
            if key != "followers_count" { query["since"] = since; query["until"] = until }
            let reply = await get(host + "me/threads_insights", query, token: token)
            if reply?.status == 200, let first = (reply?.json?["data"] as? [[String: Any]])?.first {
                let parsed = read(first)
                metrics.append(.init(id: key, label: label, value: parsed.total))
                if key == "views", !parsed.series.isEmpty { daily = parsed.series }
            } else {
                metrics.append(.init(id: key, label: label, value: nil))
                notes.append(reason(reply, permission: permission))
            }
        }
        out.metrics = metrics
        out.daily = daily
        out.dailyLabel = daily.isEmpty ? "" : "일별 조회"
        let list = await get(host + "me/threads", ["fields": "id,text,timestamp,permalink,media_type", "limit": "10"], token: token)
        if list?.status == 200, let items = list?.json?["data"] as? [[String: Any]] {
            out.connected = true
            out.posts = await withTaskGroup(of: (Int, JarvisInsightPost).self) { group in
                for (index, item) in items.enumerated() {
                    group.addTask {
                        let id = (item["id"] as? String) ?? ""
                        let insight = await get(host + id + "/insights",
                                                ["metric": "views,likes,replies,reposts,quotes,shares"], token: token)
                        var values: [String: Int] = [:]
                        for row in (insight?.json?["data"] as? [[String: Any]]) ?? [] {
                            if let name = row["name"] as? String, let v = read(row).total { values[name] = v }
                        }
                        let labels = [("views", "조회"), ("likes", "좋아요"), ("replies", "답글"),
                                      ("reposts", "리포스트"), ("quotes", "인용"), ("shares", "공유")]
                        let stats = labels.compactMap { key, label in values[key].map { (label, $0) } }
                        return (index, JarvisInsightPost(id: id, text: (item["text"] as? String) ?? "",
                                                         date: date(item["timestamp"]),
                                                         permalink: (item["permalink"] as? String).flatMap(URL.init(string:)),
                                                         kind: item["media_type"] as? String, stats: stats))
                    }
                }
                var posts: [(Int, JarvisInsightPost)] = []
                for await post in group { posts.append(post) }
                return posts.sorted { $0.0 < $1.0 }.map(\.1)
            }
        } else {
            notes.append("게시물 목록 · " + reason(list, permission: "threads_basic"))
        }
        out.notes = Array(Set(notes)).sorted()
        out.checkedAt = Date()
        return out
    }

    // MARK: Facebook

    nonisolated private static func loadFacebook() async -> JarvisPlatformInsights {
        var out = JarvisPlatformInsights()
        guard let (pageID, token) = JarvisMetaChannels.facebookPageCredentials() else {
            out.notes = ["Facebook 페이지 토큰 연결 필요"]; return out
        }
        let host = "https://graph.facebook.com/v27.0/"
        let permission = "read_insights"
        var notes: [String] = []
        var metrics: [JarvisInsightMetric] = []
        let page = await get(host + pageID, ["fields": "followers_count,fan_count"], token: token)
        if page?.status == 200 {
            out.connected = true
            metrics.append(.init(id: "followers_count", label: "팔로워", value: int(page?.json?["followers_count"])))
            metrics.append(.init(id: "fan_count", label: "좋아요(페이지)", value: int(page?.json?["fan_count"])))
        } else {
            notes.append(reason(page, permission: "pages_read_engagement"))
        }
        let catalog: [(String, String)] = [
            ("page_media_view", "콘텐츠 조회"), ("page_post_engagements", "게시물 반응"),
            ("page_follows", "팔로우 수"), ("page_views_total", "페이지 방문"),
        ]
        for (key, label) in catalog {
            let reply = await get(host + pageID + "/insights", ["metric": key, "period": "days_28"], token: token)
            if reply?.status == 200, let first = (reply?.json?["data"] as? [[String: Any]])?.first {
                let values = (first["values"] as? [[String: Any]]) ?? []
                metrics.append(.init(id: key, label: label, value: values.last.flatMap { int($0["value"]) }))
            } else {
                metrics.append(.init(id: key, label: label, value: nil))
                notes.append(reason(reply, permission: permission))
            }
        }
        let daily = await get(host + pageID + "/insights", ["metric": "page_post_engagements", "period": "day",
                                                            "since": range().since, "until": range().until], token: token)
        if daily?.status == 200, let first = (daily?.json?["data"] as? [[String: Any]])?.first {
            out.daily = read(first).series
            out.dailyLabel = out.daily.isEmpty ? "" : "일별 게시물 반응"
        }
        out.metrics = metrics
        let posts = await get(host + pageID + "/posts",
                              ["fields": "id,message,created_time,permalink_url,shares,reactions.summary(total_count).limit(0),comments.summary(total_count).limit(0)",
                               "limit": "8"], token: token)
        if posts?.status == 200, let items = posts?.json?["data"] as? [[String: Any]] {
            out.posts = items.map { item in
                var stats: [(String, Int)] = []
                if let v = int(((item["reactions"] as? [String: Any])?["summary"] as? [String: Any])?["total_count"]) { stats.append(("반응", v)) }
                if let v = int(((item["comments"] as? [String: Any])?["summary"] as? [String: Any])?["total_count"]) { stats.append(("댓글", v)) }
                if let v = int((item["shares"] as? [String: Any])?["count"]) { stats.append(("공유", v)) }
                return JarvisInsightPost(id: (item["id"] as? String) ?? UUID().uuidString,
                                         text: (item["message"] as? String) ?? "",
                                         date: date(item["created_time"]),
                                         permalink: (item["permalink_url"] as? String).flatMap(URL.init(string:)),
                                         kind: nil, stats: stats)
            }
        } else {
            notes.append("게시물 목록 · " + reason(posts, permission: "pages_read_engagement"))
        }
        out.notes = Array(Set(notes)).sorted()
        out.checkedAt = Date()
        return out
    }
}

/// SNS 작업실 왼쪽 아래: 플랫폼별 인사이트 (탭: Instagram / Threads / Facebook)
struct JarvisSocialInsightsPanel: View {
    let scale: CGFloat
    @ObservedObject private var store = JarvisSocialInsights.shared
    @State private var tab = 0

    private let amber = Color(red: 0.94, green: 0.67, blue: 0.30)
    private let muted = Color(red: 0.64, green: 0.66, blue: 0.68)
    private let mint = Color(red: 0.46, green: 0.84, blue: 0.69)

    private var current: JarvisPlatformInsights? { [store.instagram, store.threads, store.facebook][tab] }
    private var tint: Color { [Color.pink, Color.white, Color(red: 0.36, green: 0.55, blue: 0.98)][tab] }

    var body: some View {
        VStack(alignment: .leading, spacing: 9 * scale) {
            HStack(spacing: 7) {
                Image(systemName: "chart.xyaxis.line").foregroundStyle(amber)
                Text("INSIGHTS / 최근 28일").font(.system(size: 11 * scale, weight: .semibold, design: .monospaced))
                    .foregroundStyle(amber)
                Spacer()
                Button { Task { await store.refresh(force: true) } } label: {
                    Image(systemName: store.loading ? "hourglass" : "arrow.clockwise")
                }
                .buttonStyle(.borderless).disabled(store.loading)
                .help("인사이트 다시 읽기")
            }
            Picker("", selection: $tab) {
                Text("Instagram").tag(0)
                Text("Threads").tag(1)
                Text("Facebook").tag(2)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if let data = current {
                content(data)
            } else {
                HStack { ProgressView().controlSize(.small); Text("인사이트 읽는 중…").foregroundStyle(muted) }
                    .font(.system(size: 10 * scale))
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.white.opacity(0.025), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(amber.opacity(0.3), lineWidth: 1))
        .accessibilityIdentifier("jarvis-sns-insights")
        .task { await store.refresh() }
    }

    @ViewBuilder
    private func content(_ data: JarvisPlatformInsights) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6 * scale, alignment: .leading), count: 3)
        LazyVGrid(columns: columns, alignment: .leading, spacing: 6 * scale) {
            ForEach(data.metrics) { metric in
                VStack(alignment: .leading, spacing: 1) {
                    Text(metric.label).font(.system(size: 9 * scale)).foregroundStyle(muted).lineLimit(1)
                    Text(metric.value.map { $0.formatted() } ?? "—")
                        .font(.system(size: 14 * scale, weight: .semibold, design: .monospaced))
                        .foregroundStyle(metric.value == nil ? muted : .white)
                }
            }
        }
        if data.daily.count >= 2 {
            VStack(alignment: .leading, spacing: 3) {
                Text(data.dailyLabel + " · 최고 \((data.daily.max() ?? 0).formatted())")
                    .font(.system(size: 9 * scale, design: .monospaced)).foregroundStyle(muted)
                bars(data.daily).frame(height: 34 * scale)
            }
        }
        if !data.notes.isEmpty {
            Text(data.notes.joined(separator: " · "))
                .font(.system(size: 9 * scale)).foregroundStyle(.orange).lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        Rectangle().fill(amber.opacity(0.17)).frame(height: 1)
        Text("게시물별 성과 · 높은 순").font(.system(size: 10 * scale, weight: .medium)).foregroundStyle(amber)
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 8 * scale) {
                ForEach(data.posts.sorted { $0.score > $1.score }) { post in
                    postRow(post)
                }
                if data.posts.isEmpty {
                    Text("게시물 자료 없음").font(.system(size: 10 * scale)).foregroundStyle(muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.visible)
        if let at = data.checkedAt {
            Text("공식 API · " + at.formatted(date: .omitted, time: .shortened) + " 확인")
                .font(.system(size: 9 * scale)).foregroundStyle(mint)
        }
    }

    private func bars(_ values: [Int]) -> some View {
        GeometryReader { geo in
            let peak = max(1, values.max() ?? 1)
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(Array(values.enumerated()), id: \.offset) { _, v in
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(tint.opacity(v == peak ? 0.95 : 0.5))
                        .frame(height: max(1, geo.size.height * CGFloat(v) / CGFloat(peak)))
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }

    private func postRow(_ post: JarvisInsightPost) -> some View {
        Button {
            if let url = post.permalink { NSWorkspace.shared.open(url) }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(post.text.isEmpty ? "(본문 없음)" : post.text.replacingOccurrences(of: "\n", with: " "))
                    .font(.system(size: 10 * scale)).foregroundStyle(.white.opacity(0.9)).lineLimit(2)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 8) {
                    if let date = post.date {
                        Text(date.formatted(.dateTime.month().day())).foregroundStyle(muted)
                    }
                    Text(post.stats.isEmpty ? "지표 없음"
                         : post.stats.map { "\($0.0) \($0.1.formatted())" }.joined(separator: " · "))
                        .foregroundStyle(tint.opacity(0.9))
                        .lineLimit(1)
                }
                .font(.system(size: 9 * scale, design: .monospaced))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(post.permalink == nil)
        .help(post.permalink == nil ? "" : "원본 게시물 열기")
    }
}
