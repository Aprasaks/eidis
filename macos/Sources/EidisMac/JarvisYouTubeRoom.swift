import SwiftUI

/// YouTube 작업실 (2026-11-30, SNS 작업실에서 분리 · DECHIVE 요청 "API 붙일 수 있는 거 전부").
/// 데이터: 로컬 서버 /api/youtube/detail (youtube.readonly · yt-analytics.readonly, 읽기 전용).
/// 28일 KPI · 일별 조회수/구독 · 유입 경로 · 쇼츠/일반 · 인기 영상 · 최근 업로드 성과 · 국가/기기/연령·성별.
/// 모든 숫자는 API 응답 그대로. 비어 있으면 "—", 실패한 칸은 이유를 보여 준다.
@MainActor
final class JarvisYouTubeDetailStore: ObservableObject {
    static let shared = JarvisYouTubeDetailStore()

    typealias Row = [String: Any]
    struct Video: Identifiable {
        let id: String
        let title: String
        let thumbnail: URL?
        let publishedAt: Date?
        let duration: String?
        let views: Int?
        let likes: Int?
        let comments: Int?
        let avgPercent: Double?
        let avgDuration: Int?
        let subscribersGained: Int?
    }
    struct Detail {
        var totals: Row?
        var daily: [Row] = []
        var traffic: [Row] = []
        var countries: [Row] = []
        var devices: [Row] = []
        var demographics: [Row] = []
        var contentTypes: [Row] = []
        var topVideos: [Video] = []
        var recentVideos: [Video] = []
        var errors: [String: String] = [:]
        var periodStart = ""
        var periodEnd = ""
        var checkedAt: Date?
    }

    @Published private(set) var detail: Detail?
    @Published private(set) var error: String?
    @Published private(set) var loading = false
    private var loadedAt: Date?

    func refresh(force: Bool = false) async {
        if loading { return }
        if !force, let loadedAt, Date().timeIntervalSince(loadedAt) < 300, detail != nil { return }
        loading = true
        defer { loading = false }
        guard let url = URL(string: "http://127.0.0.1:8765/api/youtube/detail") else { return }
        var request = URLRequest(url: url)
        request.timeoutInterval = 90   // 첫 조회는 보고서 9개를 차례로 받는다
        request.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (data, _) = try await URLSession(configuration: .ephemeral).data(for: request)
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                error = "응답을 읽지 못했어요"; return
            }
            guard root["connected"] as? Bool == true, let body = root["data"] as? [String: Any] else {
                error = (root["error"] as? String) ?? "YouTube 연결 필요"; return
            }
            detail = Self.parse(body)
            error = nil
            loadedAt = Date()
        } catch {
            self.error = "로컬 서버에 연결하지 못했어요"
        }
    }

    private static func parse(_ body: [String: Any]) -> Detail {
        func rows(_ key: String) -> [Row] { (body[key] as? [Row]) ?? [] }
        var d = Detail()
        d.totals = body["totals"] as? Row
        d.daily = rows("daily")
        d.traffic = rows("traffic")
        d.countries = rows("countries")
        d.devices = rows("devices")
        d.demographics = rows("demographics")
        d.contentTypes = rows("content_types")
        d.topVideos = rows("top_videos").compactMap(video)
        d.recentVideos = rows("recent_videos").compactMap(video)
        d.errors = (body["errors"] as? [String: String]) ?? [:]
        d.periodStart = (body["period_start"] as? String) ?? ""
        d.periodEnd = (body["period_end"] as? String) ?? ""
        d.checkedAt = (body["checked_at"] as? String).flatMap { ISO8601DateFormatter.flexible($0) }
        return d
    }

    private static func video(_ row: Row) -> Video? {
        guard let id = (row["id"] as? String) ?? (row["video"] as? String) else { return nil }
        let thumb = (row["thumbnail_url"] as? String).flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }
        return Video(id: id, title: (row["title"] as? String) ?? id, thumbnail: thumb,
                     publishedAt: (row["published_at"] as? String).flatMap { ISO8601DateFormatter.flexible($0) },
                     duration: row["duration"] as? String,
                     views: int(row["views"]), likes: int(row["likes"]), comments: int(row["comments"]),
                     avgPercent: double(row["averageViewPercentage"]), avgDuration: int(row["averageViewDuration"]),
                     subscribersGained: int(row["subscribersGained"]))
    }

    nonisolated static func int(_ value: Any?) -> Int? {
        if let v = value as? Int { return v }
        if let v = value as? Double { return Int(v.rounded()) }
        if let v = value as? NSNumber { return v.intValue }
        if let v = value as? String { return Int(v) }
        return nil
    }
    nonisolated static func double(_ value: Any?) -> Double? {
        if let v = value as? Double { return v }
        if let v = value as? Int { return Double(v) }
        if let v = value as? NSNumber { return v.doubleValue }
        return nil
    }
}

extension ISO8601DateFormatter {
    /// "2026-11-29T10:00:00Z" 와 "...00.123+00:00" 둘 다 읽는다
    static func flexible(_ raw: String) -> Date? {
        let plain = ISO8601DateFormatter()
        if let date = plain.date(from: raw) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: raw)
    }
}

struct JarvisYouTubeRoomView: View {
    @ObservedObject var model: JarvisLiveDashboard
    @ObservedObject var dialogue: JarvisOverlayConversation
    let close: () -> Void
    @ObservedObject private var store = JarvisYouTubeDetailStore.shared
    @ObservedObject private var growth = JarvisGrowthLog.shared

    private let red = Color(red: 0.97, green: 0.38, blue: 0.34)
    private let amber = Color(red: 0.94, green: 0.67, blue: 0.30)
    private let mint = Color(red: 0.46, green: 0.84, blue: 0.69)
    private let muted = Color(red: 0.64, green: 0.66, blue: 0.68)
    private let sky = Color(red: 0.42, green: 0.72, blue: 0.95)

    var body: some View {
        GeometryReader { geo in
            let scale = min(1.45, max(0.85, geo.size.width / 1460))
            VStack(alignment: .leading, spacing: 12 * scale) {
                header(scale)
                Rectangle().fill(LinearGradient(colors: [red.opacity(0.7), amber.opacity(0.4), .clear],
                                                startPoint: .leading, endPoint: .trailing)).frame(height: 1)
                if let detail = store.detail {
                    kpiStrip(detail, scale)
                    HStack(alignment: .top, spacing: 14 * scale) {
                        dailyPanel(detail, scale).frame(maxWidth: .infinity)
                        VStack(spacing: 14 * scale) {
                            formatPanel(detail, scale)
                            trafficPanel(detail, scale)
                        }
                        .frame(width: geo.size.width * 0.33)
                    }
                    .frame(height: geo.size.height * 0.36)
                    HStack(alignment: .top, spacing: 14 * scale) {
                        videoPanel("인기 영상 · 28일 조회수 순", symbol: "flame", videos: detail.topVideos,
                                   error: detail.errors["top_videos"], top: true, scale: scale)
                        videoPanel("최근 업로드 · 누적 성과", symbol: "clock.arrow.circlepath", videos: detail.recentVideos,
                                   error: detail.errors["recent_videos"], top: false, scale: scale)
                        audiencePanel(detail, scale).frame(width: geo.size.width * 0.26)
                    }
                    .frame(maxHeight: .infinity)
                } else {
                    placeholder(scale)
                }
            }
            .padding(22)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(red: 0.034, green: 0.026, blue: 0.028).opacity(0.98), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(red.opacity(0.55), lineWidth: 1.2))
        }
        .preferredColorScheme(.dark)
        .accessibilityIdentifier("jarvis-youtube-workroom")
        .task {
            // 열려 있는 동안 5분마다 다시 읽는다 (서버도 10분 캐시)
            while !Task.isCancelled {
                await store.refresh()
                do { try await Task.sleep(for: .seconds(300)) } catch { return }
            }
        }
    }

    // MARK: Header

    private func header(_ scale: CGFloat) -> some View {
        let summary = model.youtubeSummary?.connected == true ? model.youtubeSummary?.data : nil
        return HStack(spacing: 14 * scale) {
            AsyncImage(url: summary?.thumbnailUrl.flatMap(URL.init(string:))) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Image(systemName: "play.rectangle.fill").foregroundStyle(red)
            }
            .frame(width: 46 * scale, height: 46 * scale)
            .clipShape(Circle())
            .overlay(Circle().stroke(red.opacity(0.6), lineWidth: 1))
            VStack(alignment: .leading, spacing: 3) {
                Text("YOUTUBE / CHANNEL STUDIO")
                    .font(.system(size: 20 * scale, weight: .semibold, design: .monospaced))
                    .foregroundStyle(red)
                Text((summary?.channelTitle ?? "DECHIVE") + " · 국내 · 한국어 · 최근 28일 " +
                     (store.detail.map { $0.periodStart + " ~ " + $0.periodEnd } ?? ""))
                    .font(.system(size: 11 * scale, design: .monospaced))
                    .foregroundStyle(muted)
            }
            Spacer()
            if let at = store.detail?.checkedAt {
                Text("YouTube Analytics · " + at.formatted(date: .omitted, time: .shortened) + " 확인")
                    .font(.system(size: 10 * scale, design: .monospaced)).foregroundStyle(mint)
            }
            Button {
                Task { await store.refresh(force: true) }
            } label: {
                Label(store.loading ? "불러오는 중…" : "새로고침", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered).disabled(store.loading)
            Button { _ = dialogue.openSocialProfile(.youtube) } label: {
                Label("채널 열기", systemImage: "arrow.up.right.square")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("jarvis-social-open-youtube")
            Button(action: close) { Label("관제실 복귀", systemImage: "xmark") }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("jarvis-youtube-room-close")
        }
        .font(.system(size: 11 * scale))
    }

    private func placeholder(_ scale: CGFloat) -> some View {
        VStack(spacing: 12) {
            if store.loading || (store.detail == nil && store.error == nil) {
                ProgressView().controlSize(.large)
                Text("YouTube Analytics 보고서 9개를 받는 중…").foregroundStyle(muted)
            } else {
                Text(store.error ?? "YouTube 연결 필요").foregroundStyle(.orange)
                Button("Google 계정 연결") { Task { await model.connectYouTube() } }
                    .buttonStyle(.bordered)
                    .disabled(model.youtubeIsConnecting)
                    .accessibilityIdentifier("jarvis-youtube-google-connect")
            }
        }
        .font(.system(size: 13 * scale))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: KPI

    private func kpiStrip(_ d: JarvisYouTubeDetailStore.Detail, _ scale: CGFloat) -> some View {
        let t = d.totals ?? [:]
        let summary = model.youtubeSummary?.data
        let gained = JarvisYouTubeDetailStore.int(t["subscribersGained"])
        let lost = JarvisYouTubeDetailStore.int(t["subscribersLost"])
        let minutes = JarvisYouTubeDetailStore.double(t["estimatedMinutesWatched"])
        return HStack(spacing: 10 * scale) {
            tile("구독자", summary?.subscriberCount ?? "—",
                 gained.map { g in "28일 +\(g) / −\(lost ?? 0) · 순 \(g - (lost ?? 0) >= 0 ? "+" : "")\(g - (lost ?? 0))" } ?? "—",
                 tint: red, trend: growth.series("youtubeSubscribers"), scale: scale)
            tile("조회수", number(t["views"]), "총 " + Self.grouped(summary?.channelViews), tint: amber,
                 trend: growth.series("youtubeViews"), scale: scale)
            tile("시청 시간", minutes.map { String(format: "%.1f시간", $0 / 60) } ?? "—", "28일 합계", tint: sky, scale: scale)
            tile("평균 시청", Self.clock(JarvisYouTubeDetailStore.int(t["averageViewDuration"])),
                 JarvisYouTubeDetailStore.double(t["averageViewPercentage"]).map { String(format: "평균 시청률 %.1f%%", $0) } ?? "—",
                 tint: mint, scale: scale)
            tile("좋아요", number(t["likes"]), "28일", tint: .pink, scale: scale)
            tile("댓글", number(t["comments"]), "28일", tint: .purple, scale: scale)
            tile("공유", number(t["shares"]), "28일", tint: .teal, scale: scale)
            tile("영상", summary?.videoCount ?? "—", "업로드 누적", tint: muted, trend: growth.series("youtubeVideos"), scale: scale)
        }
        .accessibilityIdentifier("jarvis-youtube-kpi-strip")
    }

    private func tile(_ title: String, _ value: String, _ note: String, tint: Color,
                      trend: [Int?] = [], scale: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 5 * scale) {
            Text(title).font(.system(size: 10 * scale, weight: .medium)).foregroundStyle(tint)
            Text(value).font(.system(size: 22 * scale, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
            Text(note).font(.system(size: 9 * scale)).foregroundStyle(muted).lineLimit(1).minimumScaleFactor(0.7)
            // 추이선이 없는 칸도 같은 높이로 (타일 높이를 맞춘다)
            Group {
                if trend.compactMap({ $0 }).count >= 2 { sparkline(trend.compactMap { $0 }, tint: tint) } else { Color.clear }
            }
            .frame(height: 16 * scale)
        }
        .padding(10 * scale)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(tint.opacity(0.35), lineWidth: 1))
    }

    private func sparkline(_ values: [Int], tint: Color) -> some View {
        GeometryReader { geo in
            let lo = Double(values.min() ?? 0), hi = Double(values.max() ?? 1)
            let span = max(1, hi - lo)
            Path { path in
                for (i, v) in values.enumerated() {
                    let x = geo.size.width * CGFloat(i) / CGFloat(max(1, values.count - 1))
                    let y = geo.size.height * (1 - CGFloat((Double(v) - lo) / span))
                    i == 0 ? path.move(to: CGPoint(x: x, y: y)) : path.addLine(to: CGPoint(x: x, y: y))
                }
            }
            .stroke(tint, lineWidth: 1.4)
        }
    }

    // MARK: Panels

    private func panel<Content: View>(_ title: String, symbol: String, scale: CGFloat, error: String? = nil,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8 * scale) {
            HStack(spacing: 7) {
                Image(systemName: symbol).foregroundStyle(red)
                Text(title).font(.system(size: 11 * scale, weight: .semibold, design: .monospaced)).foregroundStyle(red)
                Spacer()
            }
            if let error {
                Text(error).font(.system(size: 10 * scale)).foregroundStyle(.orange)
            }
            content()
        }
        .padding(12 * scale)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.white.opacity(0.025), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(red.opacity(0.28), lineWidth: 1))
    }

    /// 일별 조회수(막대) + 구독 증가(점) — 28일
    private func dailyPanel(_ d: JarvisYouTubeDetailStore.Detail, _ scale: CGFloat) -> some View {
        let views = d.daily.map { JarvisYouTubeDetailStore.int($0["views"]) ?? 0 }
        let subs = d.daily.map { JarvisYouTubeDetailStore.int($0["subscribersGained"]) ?? 0 }
        let days = d.daily.map { ($0["day"] as? String) ?? "" }
        let peak = views.max() ?? 0
        let peakDay = views.firstIndex(of: peak).map { days[$0] } ?? ""
        return panel("일별 조회수 · 구독 증가", symbol: "chart.bar.xaxis", scale: scale, error: d.errors["daily"]) {
            HStack(spacing: 14 * scale) {
                legend("조회수", amber, scale)
                legend("구독 +", mint, scale)
                Spacer()
                if peak > 0 {
                    Text("최고 \(peak.formatted())회 · \(Self.shortDay(peakDay))")
                        .font(.system(size: 10 * scale, design: .monospaced)).foregroundStyle(muted)
                }
            }
            GeometryReader { geo in
                let count = max(1, views.count)
                let barWidth = max(2, geo.size.width / CGFloat(count) - 3)
                let maxSubs = max(1, subs.max() ?? 1)
                ZStack(alignment: .bottomLeading) {
                    HStack(alignment: .bottom, spacing: 3) {
                        ForEach(Array(views.enumerated()), id: \.offset) { index, value in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(amber.opacity(value == peak ? 0.95 : 0.55))
                                .frame(width: barWidth,
                                       height: max(1, (geo.size.height - 16) * CGFloat(value) / CGFloat(max(1, peak))))
                                .help("\(Self.shortDay(days[index])) · 조회 \(value) · 구독 +\(subs[index])")
                        }
                    }
                    ForEach(Array(subs.enumerated()), id: \.offset) { index, value in
                        if value > 0 {
                            Circle().fill(mint)
                                .frame(width: 6, height: 6)
                                .offset(x: CGFloat(index) * (barWidth + 3) + barWidth / 2 - 3,
                                        y: -(geo.size.height - 16) * CGFloat(value) / CGFloat(maxSubs) + 3)
                        }
                    }
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
            HStack {
                Text(Self.shortDay(days.first ?? ""))
                Spacer()
                Text(Self.shortDay(days.last ?? ""))
            }
            .font(.system(size: 9 * scale, design: .monospaced)).foregroundStyle(muted)
        }
    }

    private func legend(_ text: String, _ color: Color, _ scale: CGFloat) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.system(size: 10 * scale)).foregroundStyle(muted)
        }
    }

    /// 쇼츠 vs 일반 영상
    private func formatPanel(_ d: JarvisYouTubeDetailStore.Detail, _ scale: CGFloat) -> some View {
        let total = max(1, d.contentTypes.reduce(0) { $0 + (JarvisYouTubeDetailStore.int($1["views"]) ?? 0) })
        return panel("형식별 · 쇼츠 / 일반", symbol: "rectangle.split.2x1", scale: scale, error: d.errors["content_types"]) {
            ForEach(Array(d.contentTypes.enumerated()), id: \.offset) { _, row in
                let views = JarvisYouTubeDetailStore.int(row["views"]) ?? 0
                let kind = (row["creatorContentType"] as? String) ?? ""
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(Self.contentName(kind)).foregroundStyle(.white)
                        Spacer()
                        Text("\(views.formatted())회 · \(Int((Double(views) / Double(total) * 100).rounded()))%")
                            .foregroundStyle(amber)
                    }
                    bar(Double(views) / Double(total), tint: kind == "shorts" ? red : sky)
                    Text("평균 시청 \(Self.clock(JarvisYouTubeDetailStore.int(row["averageViewDuration"]))) · 시청 \(String(format: "%.1f", (JarvisYouTubeDetailStore.double(row["estimatedMinutesWatched"]) ?? 0) / 60))시간")
                        .font(.system(size: 9 * scale)).foregroundStyle(muted)
                }
                .font(.system(size: 11 * scale, design: .monospaced))
            }
        }
    }

    /// 유입 경로
    private func trafficPanel(_ d: JarvisYouTubeDetailStore.Detail, _ scale: CGFloat) -> some View {
        let maxViews = max(1, d.traffic.compactMap { JarvisYouTubeDetailStore.int($0["views"]) }.max() ?? 1)
        let total = max(1, d.traffic.reduce(0) { $0 + (JarvisYouTubeDetailStore.int($1["views"]) ?? 0) })
        return panel("유입 경로", symbol: "arrow.triangle.branch", scale: scale, error: d.errors["traffic"]) {
            ForEach(Array(d.traffic.prefix(6).enumerated()), id: \.offset) { _, row in
                let views = JarvisYouTubeDetailStore.int(row["views"]) ?? 0
                HStack(spacing: 8) {
                    Text(Self.trafficName((row["insightTrafficSourceType"] as? String) ?? ""))
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(width: 92 * scale, alignment: .leading)
                        .lineLimit(1)
                    bar(Double(views) / Double(maxViews), tint: amber)
                    Text("\(Int((Double(views) / Double(total) * 100).rounded()))%")
                        .foregroundStyle(muted).frame(width: 34 * scale, alignment: .trailing)
                }
                .font(.system(size: 10 * scale, design: .monospaced))
            }
        }
    }

    private func bar(_ fraction: Double, tint: Color) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.06))
                Capsule().fill(tint.opacity(0.85)).frame(width: max(2, geo.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: 7)
    }

    private func videoPanel(_ title: String, symbol: String, videos: [JarvisYouTubeDetailStore.Video],
                            error: String?, top: Bool, scale: CGFloat) -> some View {
        panel(title, symbol: symbol, scale: scale, error: error) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 8 * scale) {
                    ForEach(Array(videos.enumerated()), id: \.element.id) { index, video in
                        videoRow(video, rank: top ? index + 1 : nil, scale: scale)
                    }
                    if videos.isEmpty && error == nil {
                        Text("영상 자료 없음").foregroundStyle(muted).font(.system(size: 10 * scale))
                    }
                }
            }
            .scrollIndicators(.visible)
        }
        .accessibilityIdentifier(top ? "jarvis-youtube-top-videos" : "jarvis-workroom-youtube-recent-and-analytics")
    }

    private func videoRow(_ video: JarvisYouTubeDetailStore.Video, rank: Int?, scale: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 9 * scale) {
            if let rank {
                Text("\(rank)").font(.system(size: 12 * scale, weight: .semibold, design: .monospaced))
                    .foregroundStyle(rank <= 3 ? amber : muted).frame(width: 16 * scale)
            }
            ZStack(alignment: .bottomTrailing) {
                AsyncImage(url: video.thumbnail) { image in image.resizable().scaledToFill() }
                    placeholder: { Color.white.opacity(0.06) }
                    .frame(width: 96 * scale, height: 54 * scale)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                if let duration = Self.duration(video.duration) {
                    Text(duration).font(.system(size: 8 * scale, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 3))
                        .padding(3)
                }
            }
            VStack(alignment: .leading, spacing: 3 * scale) {
                Text(video.title).font(.system(size: 11 * scale, weight: .medium)).foregroundStyle(.white)
                    .lineLimit(2)
                HStack(spacing: 8 * scale) {
                    stat("eye", video.views)
                    stat("hand.thumbsup", video.likes)
                    stat("text.bubble", video.comments)
                    if let gained = video.subscribersGained, gained > 0 { stat("person.badge.plus", gained) }
                }
                .font(.system(size: 9 * scale, design: .monospaced)).foregroundStyle(muted)
                if let percent = video.avgPercent {
                    Text(String(format: "평균 시청률 %.0f%% · 평균 %@", percent, Self.clock(video.avgDuration)))
                        .font(.system(size: 9 * scale, design: .monospaced)).foregroundStyle(mint)
                } else if let date = video.publishedAt {
                    Text(date.formatted(date: .abbreviated, time: .omitted) + " 업로드")
                        .font(.system(size: 9 * scale, design: .monospaced)).foregroundStyle(muted)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func stat(_ symbol: String, _ value: Int?) -> some View {
        Label(value.map { $0.formatted() } ?? "—", systemImage: symbol).labelStyle(.titleAndIcon)
    }

    /// 시청자: 국가 · 기기 · 연령/성별
    private func audiencePanel(_ d: JarvisYouTubeDetailStore.Detail, _ scale: CGFloat) -> some View {
        panel("시청자", symbol: "person.3", scale: scale) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 10 * scale) {
                    subheading("국가", d.errors["countries"], scale)
                    shareRows(d.countries, key: "country", name: Self.countryName, tint: sky, scale: scale)
                    subheading("기기", d.errors["devices"], scale)
                    shareRows(d.devices, key: "deviceType", name: Self.deviceName, tint: amber, scale: scale)
                    subheading("연령 · 성별 (로그인 시청자 %)", d.errors["demographics"], scale)
                    demographics(d.demographics, scale: scale)
                }
            }
            .scrollIndicators(.visible)
        }
    }

    private func subheading(_ text: String, _ error: String?, _ scale: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(text).font(.system(size: 10 * scale, weight: .semibold)).foregroundStyle(red.opacity(0.9))
            if let error { Text(error).font(.system(size: 9 * scale)).foregroundStyle(.orange) }
        }
    }

    private func shareRows(_ rows: [JarvisYouTubeDetailStore.Row], key: String, name: @escaping (String) -> String,
                           tint: Color, scale: CGFloat) -> some View {
        let total = max(1, rows.reduce(0) { $0 + (JarvisYouTubeDetailStore.int($1["views"]) ?? 0) })
        return VStack(spacing: 4 * scale) {
            ForEach(Array(rows.prefix(6).enumerated()), id: \.offset) { _, row in
                let views = JarvisYouTubeDetailStore.int(row["views"]) ?? 0
                HStack(spacing: 8) {
                    Text(name((row[key] as? String) ?? "")).foregroundStyle(.white.opacity(0.9))
                        .frame(width: 70 * scale, alignment: .leading).lineLimit(1)
                    bar(Double(views) / Double(total), tint: tint)
                    Text("\(Int((Double(views) / Double(total) * 100).rounded()))%").foregroundStyle(muted)
                        .frame(width: 34 * scale, alignment: .trailing)
                }
                .font(.system(size: 10 * scale, design: .monospaced))
            }
        }
    }

    private func demographics(_ rows: [JarvisYouTubeDetailStore.Row], scale: CGFloat) -> some View {
        var byAge: [String: Double] = [:]
        var byGender: [String: Double] = [:]
        for row in rows {
            let pct = JarvisYouTubeDetailStore.double(row["viewerPercentage"]) ?? 0
            byAge[(row["ageGroup"] as? String) ?? "?", default: 0] += pct
            byGender[(row["gender"] as? String) ?? "?", default: 0] += pct
        }
        let ages = byAge.keys.sorted()
        return VStack(alignment: .leading, spacing: 4 * scale) {
            ForEach(ages, id: \.self) { age in
                HStack(spacing: 8) {
                    Text(age.replacingOccurrences(of: "age", with: "").replacingOccurrences(of: "-", with: "–"))
                        .foregroundStyle(.white.opacity(0.9)).frame(width: 70 * scale, alignment: .leading)
                    bar((byAge[age] ?? 0) / 100, tint: mint)
                    Text(String(format: "%.0f%%", byAge[age] ?? 0)).foregroundStyle(muted)
                        .frame(width: 34 * scale, alignment: .trailing)
                }
                .font(.system(size: 10 * scale, design: .monospaced))
            }
            if !byGender.isEmpty {
                Text(byGender.sorted { $0.value > $1.value }
                        .map { Self.genderName($0.key) + String(format: " %.0f%%", $0.value) }
                        .joined(separator: " · "))
                    .font(.system(size: 10 * scale, design: .monospaced)).foregroundStyle(mint)
            }
        }
    }

    // MARK: Formatting

    private func number(_ value: Any?) -> String {
        JarvisYouTubeDetailStore.int(value).map { $0.formatted() } ?? "—"
    }

    static func grouped(_ raw: String?) -> String {
        guard let raw, let n = Int(raw) else { return raw ?? "—" }
        return n.formatted()
    }

    static func clock(_ seconds: Int?) -> String {
        guard let seconds else { return "—" }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    static func shortDay(_ raw: String) -> String {
        let parts = raw.split(separator: "-")
        return parts.count == 3 ? "\(Int(parts[1]) ?? 0)/\(Int(parts[2]) ?? 0)" : raw
    }

    /// ISO 8601 길이 "PT1M5S" → "1:05"
    static func duration(_ raw: String?) -> String? {
        guard let raw, raw.hasPrefix("PT") else { return nil }
        var h = 0, m = 0, s = 0, digits = ""
        for ch in raw.dropFirst(2) {
            if ch.isNumber { digits.append(ch); continue }
            let v = Int(digits) ?? 0
            digits = ""
            switch ch { case "H": h = v; case "M": m = v; case "S": s = v; default: break }
        }
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    static func contentName(_ raw: String) -> String {
        switch raw {
        case "shorts": "쇼츠"
        case "videoOnDemand": "일반 영상"
        case "liveStream": "라이브"
        case "story": "스토리"
        default: raw.isEmpty ? "기타" : raw
        }
    }

    static func trafficName(_ raw: String) -> String {
        [
            "SUBSCRIBER": "구독 피드", "YT_SEARCH": "YouTube 검색", "SHORTS": "쇼츠 피드",
            "RELATED_VIDEO": "추천 영상", "ADVERTISING": "광고", "EXT_URL": "외부 링크",
            "NO_LINK_OTHER": "직접·기타", "YT_CHANNEL": "채널 페이지", "YT_OTHER_PAGE": "기타 YouTube",
            "PLAYLIST": "재생목록", "YT_PLAYLIST_PAGE": "재생목록 페이지", "NOTIFICATION": "알림",
            "END_SCREEN": "최종 화면", "HASHTAGS": "해시태그", "SOUND_PAGE": "사운드", "ANNOTATION": "카드·주석",
            "CAMPAIGN_CARD": "캠페인 카드", "LIVE_REDIRECT": "라이브 연결", "VIDEO_REMIXES": "리믹스",
        ][raw] ?? raw
    }

    static func deviceName(_ raw: String) -> String {
        ["MOBILE": "모바일", "DESKTOP": "데스크톱", "TABLET": "태블릿", "TV": "TV", "GAME_CONSOLE": "게임기"][raw] ?? raw
    }

    static func countryName(_ code: String) -> String {
        Locale(identifier: "ko_KR").localizedString(forRegionCode: code) ?? code
    }

    static func genderName(_ raw: String) -> String {
        ["female": "여성", "male": "남성", "user_specified": "기타"][raw] ?? raw
    }
}
