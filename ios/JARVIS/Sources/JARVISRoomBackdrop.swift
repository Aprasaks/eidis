import SwiftUI
import CoreMotion
import CoreText

/// 2026-12-03 DECHIVE: 아이폰 이디스의 첫 화면은 세로 방 그림 한 장 (room_portrait.jpg = room3, 941x1672, 고정).
/// 그림 위에 글씨나 덧그림은 얹지 않고, 그림 속 물건 자리에 보이지 않는 누르는 자리만 둔다.
/// 물건 자리는 그림 기준 비율(0~1)로 적어서 아이폰 화면 크기가 달라도 방의 같은 곳에 붙어 있다.
enum JARVISRoom {
    static let imageSize = CGSize(width: 941, height: 1672)

    /// 그림을 화면에 꽉 채웠을 때(가운데 기준) 그림이 놓이는 자리
    static func frame(in size: CGSize) -> CGRect {
        let scale = max(size.width / imageSize.width, size.height / imageSize.height)
        let w = imageSize.width * scale, h = imageSize.height * scale
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    /// 그림 기준 비율 좌표 → 화면 좌표
    static func point(_ u: CGFloat, _ v: CGFloat, in size: CGSize) -> CGPoint {
        let r = frame(in: size)
        return CGPoint(x: r.minX + u * r.width, y: r.minY + v * r.height)
    }

    static let image: UIImage? = {
        guard let url = Bundle.main.url(forResource: "room_portrait", withExtension: "jpg") else { return nil }
        return UIImage(contentsOfFile: url.path)
    }()

    /// 맥 하늘 보드와 같은 손글씨 (나눔손글씨 펜, SIL OFL 1.1 · NanumPenScript-OFL.txt)
    static let handFontName: String? = {
        guard let url = Bundle.main.url(forResource: "NanumPenScript", withExtension: "ttf") else { return nil }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor]
        return descriptors?.first.flatMap { CTFontDescriptorCopyAttribute($0, kCTFontNameAttribute) as? String }
    }()

    static func hand(_ size: CGFloat) -> Font {
        if let name = handFontName { return .custom(name, size: size) }
        return .system(size: size * 0.8, weight: .light)
    }
}

/// 폰을 기울이면 방이 살짝 움직인다 (화면이 켜져 있고 동작 줄이기가 꺼져 있을 때만).
@MainActor
final class JARVISRoomTilt: ObservableObject {
    @Published private(set) var x: CGFloat = 0
    private let motion = CMMotionManager()

    func run(_ on: Bool) {
        guard motion.isDeviceMotionAvailable else { return }
        if on, !motion.isDeviceMotionActive {
            motion.deviceMotionUpdateInterval = 1.0 / 30
            motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
                guard let self, let data else { return }
                // 좌우로 기울인 정도(roll)만 쓴다. 손떨림은 걸러서 부드럽게.
                let target = CGFloat(max(-0.5, min(0.5, data.attitude.roll))) * -16
                self.x += (target - self.x) * 0.12
            }
        } else if !on, motion.isDeviceMotionActive {
            motion.stopDeviceMotionUpdates()
            x = 0
        }
    }
}

/// 화면 전체를 채우는 EIDIS의 방. 첫 화면에서는 또렷하게, 다른 화면에서는 흐리고 어둡게 깐다.
struct JARVISRoomBackdrop: View {
    let page: JARVISMobilePage
    /// 첫 화면에서 대화를 펼쳤을 때도 흐리게
    var dimmed = false
    let active: Bool
    @StateObject private var tilt = JARVISRoomTilt()

    private var calm: Bool { page == .core && !dimmed }

    var body: some View {
        GeometryReader { geo in
            let r = JARVISRoom.frame(in: geo.size)
            Group {
                if let image = JARVISRoom.image {
                    Image(uiImage: image).resizable()
                } else {
                    Color.black
                }
            }
            .frame(width: r.width, height: r.height)
            .position(x: r.midX, y: r.midY)
            .scaleEffect(calm ? 1 : 1.06)
            .blur(radius: calm ? 0 : 4)
            .brightness(calm ? 0 : -0.12)
            .animation(.easeInOut(duration: 0.6), value: calm)
        }
        .overlay {
            // 글자가 잘 읽히게 위는 살짝, 맨 아래(코어 버튼)는 조금 어둡게
            LinearGradient(stops: [
                .init(color: .black.opacity(0.32), location: 0),
                .init(color: .clear, location: 0.16),
                .init(color: .clear, location: 0.80),
                .init(color: .black.opacity(calm ? 0.35 : 0.6), location: 1)
            ], startPoint: .top, endPoint: .bottom)
        }
        .background(Color.black)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 방 안에서 누를 수 있는 것들. 그림(room_portrait.jpg 941x1672)에 그려진 물건 위에
/// 보이지 않는 누르는 자리만 둔다 (2026-12-03 DECHIVE: 글씨·덧그림 없이 그림 그대로).
enum JARVISRoomSpot: String, CaseIterable, Identifiable {
    case calendar, clock, stocks, chat, traffic, approval, letter, book, tableTennis, youtube, social, tea
    var id: String { rawValue }

    /// 그림 픽셀 기준 누르는 자리 (x, y, 폭, 높이)
    var rect: CGRect {
        switch self {
        case .calendar: CGRect(x: 133, y: 650, width: 146, height: 152)     // 벽 달력 → 일정
        case .clock: CGRect(x: 318, y: 684, width: 94, height: 94)          // 벽시계 → 알람
        case .stocks: CGRect(x: 180, y: 806, width: 164, height: 108)       // 왼쪽 주식 모니터 → 주식
        case .chat: CGRect(x: 345, y: 812, width: 200, height: 102)         // 가운데 모니터 → 이디스 대화
        case .traffic: CGRect(x: 547, y: 812, width: 150, height: 98)       // 오른쪽 모니터 → 내 사이트 트래픽
        case .approval: CGRect(x: 800, y: 872, width: 72, height: 54)       // 창가 탭 → 승인
        case .letter: CGRect(x: 228, y: 1474, width: 160, height: 76)       // 책 위 편지 봉투 → 레터
        case .book: CGRect(x: 318, y: 1362, width: 300, height: 104)        // 편지 오른쪽 노을 표지 책 → 이디스의 하루
        case .tableTennis: CGRect(x: 336, y: 1218, width: 164, height: 72)  // 바닥의 탁구채 → 탁구
        case .youtube: CGRect(x: 105, y: 330, width: 160, height: 205)      // 유튜브 액자
        case .social: CGRect(x: 318, y: 405, width: 122, height: 173)       // SNS 액자
        case .tea: CGRect(x: 160, y: 1290, width: 145, height: 125)         // 탁자 위 찻잔 → 군산닷컴 답사 수첩
        }
    }

    var title: String {
        switch self {
        case .calendar: "일정"
        case .clock: "알람"
        case .stocks: "주식"
        case .chat: "이디스와 대화"
        case .approval: "승인"
        case .letter: "레터"
        case .book: "이디스의 하루"
        case .tableTennis: "탁구"
        case .traffic: "사이트 트래픽"
        case .youtube: "유튜브"
        case .social: "SNS"
        case .tea: "군산닷컴 답사"
        }
    }
}

/// 첫 화면: 그림 속 물건 위의 보이지 않는 누르는 자리. 빈 곳은 눌리지 않는다.
struct JARVISRoomScene: View {
    let open: (JARVISRoomSpot) -> Void

    var body: some View {
        GeometryReader { geo in
            let room = JARVISRoom.frame(in: geo.size)
            let k = room.width / JARVISRoom.imageSize.width
            ForEach(JARVISRoomSpot.allCases) { spot in
                let r = spot.rect
                Button { open(spot) } label: {
                    Color.clear
                        .frame(width: max(r.width * k, 44), height: max(r.height * k, 44))
                        .contentShape(Rectangle())
                }
                .buttonStyle(JARVISRoomPress())
                .accessibilityLabel(spot.title)
                .position(x: room.minX + r.midX * k, y: room.minY + r.midY * k)
            }
        }
        .ignoresSafeArea()
    }
}

/// 누르면 그 자리에 은은한 빛이 잠깐 번진다 (그림은 그대로)
struct JARVISRoomPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(red: 1, green: 0.88, blue: 0.65).opacity(configuration.isPressed ? 0.28 : 0))
                    .blur(radius: 8)
            )
            .animation(.easeOut(duration: 0.2), value: configuration.isPressed)
    }
}

/// 방 안에 떠 있는 밝은 유리 (맥 창유리 보드와 같은 느낌)
struct JARVISGlass<S: Shape>: ViewModifier {
    let shape: S
    var tint: Color = .white
    func body(content: Content) -> some View {
        content
            .background {
                shape.fill(.ultraThinMaterial)
                    .overlay(shape.fill(LinearGradient(colors: [tint.opacity(0.20), tint.opacity(0.07)],
                                                       startPoint: .topLeading, endPoint: .bottomTrailing)))
            }
            .overlay(shape.stroke(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.18)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 0.7))
    }
}

extension View {
    func roomGlass<S: Shape>(_ shape: S, tint: Color = .white) -> some View {
        modifier(JARVISGlass(shape: shape, tint: tint))
    }
}

/// 방 안의 빛 (2026-12-04 DECHIVE): 아래 가운데 코어 버튼.
/// 그림 속 램프·노을과 같은 호박빛. 테두리·고리 없이 빛만, 촛불처럼 천천히 숨 쉰다.
/// awake: 이디스가 듣거나 생각하는 중이면 조금 더 밝고 빠르게.
struct JARVISHearthLight: View {
    let active: Bool
    var awake = false

    private static let amber = Color(red: 1.0, green: 0.66, blue: 0.30)
    private static let honey = Color(red: 1.0, green: 0.84, blue: 0.58)
    private static let cream = Color(red: 1.0, green: 0.96, blue: 0.88)

    var body: some View {
        TimelineView(.animation(paused: !active)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            // 느린 숨 + 아주 작은 흔들림 (촛불 결)
            let speed = awake ? 2.2 : 1.0
            let breath = 0.5 + 0.5 * sin(t * 0.9 * speed)
            let flicker = 0.04 * sin(t * 7.3) + 0.03 * sin(t * 11.1 + 1.7)
            let level = active ? min(1, max(0, (awake ? 0.75 : 0.45) + 0.3 * breath + flicker)) : 0.6

            ZStack {
                // 방에 번지는 빛 (작고 옅게)
                Circle()
                    .fill(RadialGradient(colors: [Self.amber.opacity(0.42 * level), Self.amber.opacity(0.12 * level), .clear],
                                         center: .center, startRadius: 0, endRadius: 34))
                    .frame(width: 72, height: 72)
                // 빛의 몸
                Circle()
                    .fill(RadialGradient(colors: [Self.cream, Self.honey.opacity(0.9), Self.amber.opacity(0.0)],
                                         center: .center, startRadius: 0, endRadius: 13 + 3 * level))
                    .frame(width: 32, height: 32)
                    .opacity(0.75 + 0.25 * level)
                // 가운데 심지
                Circle()
                    .fill(Self.cream)
                    .frame(width: 5 + 1.5 * level, height: 5 + 1.5 * level)
                    .blur(radius: 1.2)
            }
            .blendMode(.plusLighter)
            .animation(.easeInOut(duration: 0.6), value: awake)
        }
        .frame(width: 72, height: 72)
    }
}
