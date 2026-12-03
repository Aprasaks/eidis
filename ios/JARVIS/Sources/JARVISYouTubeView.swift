import SwiftUI

/// 방의 유튜브 액자를 누르면 여는 화면 (2026-12-03 DECHIVE).
/// 위: 지금 YouTube 구독자 수 (맥 이디스 성장 기록의 오늘 값, 어제보다 몇 명 늘었는지).
/// 아래: 칠판 메모장. 영상 아이디어·제목·할 일을 적어 두는 곳이고, 이 아이폰 안에만 저장한다.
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
            JARVISChalkboard()
        }
        .onAppear { nearby.refreshSocial() }
        // 받은 값은 이 아이폰에 남겨 둔다 (맥과 끊겨도 마지막 값을 보여 주려고)
        .onChange(of: nearby.socialSnapshot?.checkedAt) { _, _ in
            if nearby.socialSnapshot?.summary?.youtubeSubscribers != nil { stats?.save() }
        }
    }

    private var stats: JARVISYouTubeStats? {
        if let summary = nearby.socialSnapshot?.summary, let subs = summary.youtubeSubscribers {
            return JARVISYouTubeStats(subscribers: subs, yesterday: summary.youtubeYesterday,
                                      views: summary.youtubeViews, videos: summary.youtubeVideos, at: Date())
        }
        return JARVISYouTubeStats.load()
    }

    private var subscribers: some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color(red: 0.93, green: 0.13, blue: 0.11))
                    .frame(width: 44, height: 31)
                Image(systemName: "play.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.white)
            }
            if let stats {
                Text(stats.subscribers.formatted())
                    .font(.system(size: 64, weight: .light, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text("구독자")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(JARVISPalette.white.opacity(0.7))
                if let delta = stats.delta, delta != 0 {
                    Text(delta > 0 ? "어제보다 +\(delta)" : "어제보다 \(delta)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(delta > 0 ? Color(red: 0.55, green: 0.9, blue: 0.62) : Color(red: 1, green: 0.6, blue: 0.55))
                }
                HStack(spacing: 18) {
                    if let views = stats.views { stat("조회수", views) }
                    if let videos = stats.videos { stat("영상", videos) }
                }
                .padding(.top, 4)
                if nearby.socialSnapshot?.summary?.youtubeSubscribers == nil {
                    Text("\(stats.at.formatted(.dateTime.month().day().hour().minute())) 기준")
                        .font(.system(size: 10))
                        .foregroundStyle(JARVISPalette.muted)
                }
            } else {
                Text(nearby.socialLoading ? "맥에서 받아오는 중…" : "맥북이 연결되면 구독자 수를 받아올게요.")
                    .font(.system(size: 13))
                    .foregroundStyle(JARVISPalette.white.opacity(0.75))
                    .padding(.vertical, 18)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
        .roomGlass(RoundedRectangle(cornerRadius: 22))
    }

    private func stat(_ label: String, _ value: Int) -> some View {
        VStack(spacing: 2) {
            Text(value.formatted())
                .font(.system(size: 15, weight: .medium, design: .rounded))
                .monospacedDigit()
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(JARVISPalette.white.opacity(0.6))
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

/// 칠판 메모장: 초록 칠판 + 나무 틀 + 분필 글씨. 적는 즉시 이 아이폰에 저장된다.
struct JARVISChalkboard: View {
    @AppStorage("jarvis.youtube.memo") private var memo = ""
    @FocusState private var focused: Bool

    private static let chalk = Color(red: 0.95, green: 0.95, blue: 0.9)

    var body: some View {
        ZStack(alignment: .topLeading) {
            if memo.isEmpty {
                Text("영상 아이디어, 제목, 할 일…")
                    .font(JARVISRoom.hand(24))
                    .foregroundStyle(Self.chalk.opacity(0.35))
                    .padding(.horizontal, 22)
                    .padding(.top, 20)
                    .allowsHitTesting(false)
            }
            TextEditor(text: $memo)
                .font(JARVISRoom.hand(24))
                .foregroundStyle(Self.chalk.opacity(0.92))
                .tint(Self.chalk)
                .scrollContentBackground(.hidden)
                .focused($focused)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .accessibilityLabel("유튜브 칠판 메모")
        }
        .frame(minHeight: 300)
        .background {
            // 칠판 면: 짙은 초록에 분필 가루가 남은 듯한 얼룩
            ZStack {
                LinearGradient(colors: [Color(red: 0.16, green: 0.27, blue: 0.22), Color(red: 0.11, green: 0.2, blue: 0.16)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [Color.white.opacity(0.07), .clear], center: UnitPoint(x: 0.3, y: 0.35),
                               startRadius: 0, endRadius: 220)
                RadialGradient(colors: [Color.white.opacity(0.05), .clear], center: UnitPoint(x: 0.8, y: 0.75),
                               startRadius: 0, endRadius: 160)
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .padding(10)
        .background(
            // 나무 틀
            RoundedRectangle(cornerRadius: 10)
                .fill(LinearGradient(colors: [Color(red: 0.55, green: 0.38, blue: 0.22), Color(red: 0.38, green: 0.25, blue: 0.14)],
                                     startPoint: .top, endPoint: .bottom))
        )
        .overlay(alignment: .bottom) {
            // 분필 받침과 분필 두 개
            HStack(spacing: 8) {
                Capsule().fill(Self.chalk).frame(width: 26, height: 5)
                Capsule().fill(Color(red: 1, green: 0.85, blue: 0.75)).frame(width: 18, height: 5)
                Spacer()
                if focused {
                    Button("다 적었어") { focused = false }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Self.chalk)
                }
            }
            .padding(.horizontal, 24)
            .offset(y: -2)
        }
        .shadow(color: .black.opacity(0.45), radius: 12, y: 6)
    }
}
