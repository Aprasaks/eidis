import SwiftUI
import Charts

/// 방의 유튜브 액자를 누르면 여는 화면 (2026-12-03 DECHIVE).
/// 위: 지금 YouTube 구독자 수 (맥 이디스 성장 기록의 오늘 값, 어제보다 몇 명 늘었는지).
/// 아래: 하루 조회수 막대 (2026-12-06 DECHIVE: 칠판 대신). 확정(YouTube 분석) + 잠정(맥 성장 기록, 연한 색).
struct JARVISYouTubeView: View {
    @ObservedObject var nearby: JARVISMobileNearbyCalendar
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Spacer()
                Button { openURL(JARVISHomeView.youtubeStudio) } label: {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(JARVISPalette.white)
                        .frame(width: 43, height: 43)
                        .roomGlass(Circle())
                }
                .accessibilityLabel("YouTube 스튜디오 열기")
            }
            .padding(.top, 22)

            subscribers
            JARVISYouTubeDailyChart(days: daily)
        }
        .onAppear { nearby.refreshSocial() }
        .onChange(of: nearby.socialSnapshot?.summary?.youtubeDaily?.count) { _, _ in
            if let days = nearby.socialSnapshot?.summary?.youtubeDaily, !days.isEmpty { JARVISYouTubeDay.save(days) }
        }
        // 받은 값은 이 아이폰에 남겨 둔다 (맥과 끊겨도 마지막 값을 보여 주려고)
        .onChange(of: nearby.socialSnapshot?.checkedAt) { _, _ in
            if nearby.socialSnapshot?.summary?.youtubeSubscribers != nil { stats?.save() }
        }
    }

    private var daily: [JARVISYouTubeDay] {
        if let days = nearby.socialSnapshot?.summary?.youtubeDaily, !days.isEmpty { return days }
        return JARVISYouTubeDay.load()
    }

    private var stats: JARVISYouTubeStats? {
        if let summary = nearby.socialSnapshot?.summary, let subs = summary.youtubeSubscribers {
            return JARVISYouTubeStats(subscribers: subs, yesterday: summary.youtubeYesterday,
                                      views: summary.youtubeViews, videos: summary.youtubeVideos, at: Date())
        }
        return JARVISYouTubeStats.load()
    }

    /// 구독자 카드: 방의 유리와 같은 결. 큰 숫자 하나, 나머지는 작고 조용하게.
    private var subscribers: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color(red: 1, green: 0.2, blue: 0.17))
                        .frame(width: 20, height: 14)
                    Image(systemName: "play.fill")
                        .font(.system(size: 6.5))
                        .foregroundStyle(.white)
                }
                Text("YouTube")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(JARVISPalette.white.opacity(0.9))
                Spacer()
                if let delta = stats?.delta, delta != 0 {
                    Text(delta > 0 ? "+\(delta) 어제보다" : "\(delta) 어제보다")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(delta > 0 ? Color(red: 0.62, green: 0.93, blue: 0.7) : Color(red: 1, green: 0.68, blue: 0.62))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.1)))
                }
            }

            if let stats {
                Text(stats.subscribers.formatted())
                    .font(.system(size: 58, weight: .thin, design: .rounded))
                    .monospacedDigit()
                    .tracking(-1)
                    .contentTransition(.numericText())
                    .padding(.top, 14)
                Text("구독자")
                    .font(.system(size: 12))
                    .foregroundStyle(JARVISPalette.white.opacity(0.55))

                Rectangle()
                    .fill(Color.white.opacity(0.14))
                    .frame(height: 0.6)
                    .padding(.vertical, 16)

                HStack(alignment: .firstTextBaseline) {
                    if let views = stats.views { stat("총 조회수", views) }
                    Spacer()
                    if let videos = stats.videos { stat("영상", videos) }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(stats.at.formatted(.dateTime.hour().minute()))
                            .font(.system(size: 15, weight: .regular, design: .rounded))
                            .monospacedDigit()
                        Text(nearby.socialSnapshot?.summary?.youtubeSubscribers == nil ? "마지막 확인" : "방금 확인")
                            .font(.system(size: 10))
                            .foregroundStyle(JARVISPalette.white.opacity(0.5))
                    }
                }
            } else {
                Text(nearby.socialLoading ? "맥에서 받아오는 중…" : "맥북이 연결되면 구독자 수를 받아올게요.")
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

    private func stat(_ label: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value.formatted())
                .font(.system(size: 15, weight: .regular, design: .rounded))
                .monospacedDigit()
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(JARVISPalette.white.opacity(0.5))
        }
    }
}

/// 마지막으로 받은 구독자 수 (맥과 끊겨도 보이게 이 아이폰에 둔다)
struct JARVISYouTubeStats: Codable {
    var subscribers: Int
    var yesterday: Int?
    var views: Int?
    var videos: Int?
    var at: Date

    var delta: Int? { yesterday.map { subscribers - $0 } }

    private static let key = "jarvis.youtube.stats"
    static func load() -> Self? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }
    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}

/// 하루 조회수 한 칸 (Mac EidisYouTubeDaily.series)
struct JARVISYouTubeDay: Codable, Identifiable {
    let day: String        // yyyy-MM-dd
    let views: Int
    let state: String      // final · provisional · today
    var id: String { day }
    var final: Bool { state == "final" }
    var date: Date {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.date(from: day) ?? Date()
    }

    private static let key = "jarvis.youtube.daily"
    static func load() -> [Self] {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([Self].self, from: $0) } ?? []
    }
    static func save(_ days: [Self]) {
        if let data = try? JSONEncoder().encode(days) { UserDefaults.standard.set(data, forKey: key) }
    }
}

/// 2026-12-06 DECHIVE: 칠판 자리의 하루 조회수 막대. 7일/28일, 막대를 누르면 그날 숫자.
struct JARVISYouTubeDailyChart: View {
    let days: [JARVISYouTubeDay]
    @State private var range = 28
    @State private var picked: Date?

    private var shown: [JARVISYouTubeDay] { Array(days.suffix(range)) }
    private let gold = Color(red: 1, green: 0.84, blue: 0.59)

    private var pickedDay: JARVISYouTubeDay? {
        guard let picked else { return nil }
        return shown.first { Calendar.current.isDate($0.date, inSameDayAs: picked) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("하루 조회수")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(JARVISPalette.white.opacity(0.9))
                Spacer()
                Picker("기간", selection: $range) {
                    Text("7일").tag(7)
                    Text("28일").tag(28)
                }
                .pickerStyle(.segmented)
                .frame(width: 120)
            }

            Text(headline)
                .font(.system(size: 22, weight: .light, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(JARVISPalette.white)
            Text(subline)
                .font(.system(size: 11))
                .foregroundStyle(JARVISPalette.white.opacity(0.6))

            if shown.isEmpty {
                Text("맥북이 연결되면 조회수 기록을 받아올게요.")
                    .font(.system(size: 13))
                    .foregroundStyle(JARVISPalette.white.opacity(0.7))
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                Chart(shown) { day in
                    BarMark(x: .value("날짜", day.date, unit: .day), y: .value("조회수", day.views))
                        .foregroundStyle(gold.opacity(pickedDay.map { $0.day == day.day ? 1 : 0.35 } ?? (day.final ? 0.95 : 0.4)))
                        .cornerRadius(3)
                }
                .chartXSelection(value: $picked)
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day, count: range == 7 ? 1 : 7)) { _ in
                        AxisValueLabel(format: .dateTime.month(.defaultDigits).day(), centered: true)
                            .foregroundStyle(JARVISPalette.white.opacity(0.55))
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                        AxisGridLine().foregroundStyle(Color.white.opacity(0.12))
                        AxisValueLabel().foregroundStyle(JARVISPalette.white.opacity(0.55))
                    }
                }
                .frame(height: 180)

                HStack(spacing: 14) {
                    legend(opacity: 0.95, "확정 (YouTube 분석)")
                    legend(opacity: 0.4, "잠정 (맥 기록)")
                }
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .roomGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private var headline: String {
        if let day = pickedDay {
            return "\(day.views.formatted())회"
        }
        return "\(shown.reduce(0) { $0 + $1.views }.formatted())회"
    }

    private var subline: String {
        if let day = pickedDay {
            let label = day.date.formatted(.dateTime.month().day().weekday())
            switch day.state {
            case "today": return label + " · 오늘, 아직 쌓이는 중"
            case "provisional": return label + " · 잠정 (YouTube 확정 전)"
            default: return label + " · 확정"
            }
        }
        var line = "최근 \(min(range, shown.count))일 합계"
        if range == 7, days.count >= 14 {
            let previous = days.dropLast(7).suffix(7).reduce(0) { $0 + $1.views }
            let now = shown.reduce(0) { $0 + $1.views }
            if previous > 0 {
                let change = Double(now) / Double(previous)
                line += change >= 1 ? String(format: " · 그 전 7일보다 %.1f배", change)
                                     : String(format: " · 그 전 7일의 %.0f%%", change * 100)
            }
        }
        return line + " · 막대를 누르면 그날 숫자"
    }

    private func legend(opacity: Double, _ text: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(gold.opacity(opacity)).frame(width: 9, height: 9)
            Text(text).font(.system(size: 10)).foregroundStyle(JARVISPalette.white.opacity(0.6))
        }
    }
}
