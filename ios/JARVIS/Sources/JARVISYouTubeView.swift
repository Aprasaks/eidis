import SwiftUI

/// 방의 유튜브 액자를 누르면 여는 화면 (2026-12-03 DECHIVE).
/// 위: 지금 YouTube 구독자 수 (맥 이디스 성장 기록의 오늘 값, 어제보다 몇 명 늘었는지).
/// 아래: 칠판 메모장. 영상 아이디어·제목·할 일을 적고, 다 적으면(✓) 맥 라디오 메모 창고에 줄 단위로 올라간다.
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
            JARVISChalkboard(nearby: nearby)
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

/// 칠판 메모장 (2026-12-03 DECHIVE: 나무 틀 대신 방에 어울리는 짙은 슬레이트 칠판).
/// 분필 글씨로 적고, 적는 즉시 이 아이폰에 저장된다. 다 적으면 맥 라디오 메모 창고에 줄 단위로 올라간다.
struct JARVISChalkboard: View {
    @ObservedObject var nearby: JARVISMobileNearbyCalendar
    @AppStorage("jarvis.youtube.memo") private var memo = ""
    @FocusState private var focused: Bool

    private static let chalk = Color(red: 0.94, green: 0.95, blue: 0.91)
    private let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("MEMO")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .tracking(3)
                    .foregroundStyle(Self.chalk.opacity(0.45))
                if !focused, !memo.isEmpty {
                    // 맥 라디오 메모 창고에 올라갔는지
                    Text(nearby.radioBoardSending ? "창고에 올리는 중…" : nearby.radioBoardSynced == memo ? "라디오 창고에 있음" : "맥에 연결되면 창고로")
                        .font(.system(size: 10))
                        .foregroundStyle(Self.chalk.opacity(0.35))
                        .padding(.leading, 6)
                }
                Spacer()
                if focused {
                    Button { focused = false } label: {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Self.chalk.opacity(0.85))
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(Color.white.opacity(0.1)))
                    }
                    .accessibilityLabel("다 적었어")
                } else if !memo.isEmpty {
                    Button { focused = true } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Self.chalk.opacity(0.6))
                            .frame(width: 30, height: 30)
                    }
                    .accessibilityLabel("메모 적기")
                }
            }
            .frame(height: 30)
            .padding(.horizontal, 20)
            .padding(.top, 14)

            ZStack(alignment: .topLeading) {
                if memo.isEmpty {
                    Text("영상 아이디어, 제목, 할 일…")
                        .font(JARVISRoom.hand(25))
                        .foregroundStyle(Self.chalk.opacity(0.28))
                        .padding(.horizontal, 21)
                        .padding(.top, 8)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $memo)
                    .font(JARVISRoom.hand(25))
                    .foregroundStyle(Self.chalk.opacity(0.9))
                    .shadow(color: Self.chalk.opacity(0.25), radius: 1.2)   // 분필 번짐
                    .tint(Self.chalk)
                    .scrollContentBackground(.hidden)
                    .focused($focused)
                    .frame(maxWidth: .infinity, minHeight: 226, alignment: .topLeading)   // 칠판 어디를 눌러도 적힌다
                    .padding(.horizontal, 16)
                    .accessibilityLabel("유튜브 칠판 메모")
            }
            // 안 쓰고 있을 때는 칠판 어디를 눌러도 바로 분필을 든다 (쓰는 중에는 글자 사이를 누를 수 있게 비킨다)
            .overlay {
                if !focused {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { focused = true }
                }
            }
            .padding(.bottom, 14)
        }
        .background {
            ZStack {
                // 짙은 슬레이트: 아주 어두운 초록빛 먹색, 살짝 비친다
                LinearGradient(colors: [Color(red: 0.11, green: 0.16, blue: 0.145), Color(red: 0.06, green: 0.09, blue: 0.085)],
                               startPoint: .top, endPoint: .bottom)
                    .opacity(0.9)
                // 지운 자국처럼 옅은 분필 먼지
                RadialGradient(colors: [Color.white.opacity(0.06), .clear], center: UnitPoint(x: 0.28, y: 0.3),
                               startRadius: 0, endRadius: 200)
                RadialGradient(colors: [Color.white.opacity(0.035), .clear], center: UnitPoint(x: 0.82, y: 0.78),
                               startRadius: 0, endRadius: 150)
            }
            .clipShape(shape)
        }
        .overlay(shape.stroke(LinearGradient(colors: [Color.white.opacity(0.22), Color.white.opacity(0.06)],
                                             startPoint: .top, endPoint: .bottom), lineWidth: 0.7))
        .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
        // 다 적으면(✓·화면 나감) 맥 라디오 메모 창고로: 칠판 한 줄 = 메모 하나, 순서 그대로
        .onChange(of: focused) { _, now in if !now { nearby.syncRadioBoard(memo) } }
        .onAppear { nearby.syncRadioBoard(memo) }
        .onDisappear { nearby.syncRadioBoard(memo) }
    }
}
