import SwiftUI
import CoreMotion
import CoreText

/// 2026-12-03 DECHIVE: 아이폰 이디스의 첫 화면은 세로 방 그림 한 장 (room_portrait.jpg, 941x1672, 고정).
/// 달력·시계·유튜브 액자는 그림에 그려 넣지 않고 따로 얹는다 → 진짜 날짜·시간을 보여 주고, 눌러서 넘어간다.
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

    /// 열린 화면 위에 손글씨로 쓰는 그 자리의 이름
    static func place(for page: JARVISMobilePage) -> String? {
        switch page {
        case .calendar, .alarm: "벽에 걸린 하루"
        case .letter: "차 한 잔, 오늘의 레터"
        case .approval: "불 켜진 것들, 내보낼 것들"
        case .memory: "책장, 쌓인 기억"
        default: nil
        }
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

/// 방 안에서 누를 수 있는 것들. 그림(room_portrait.jpg 941x1672)에 그려진 물건 위에 보이지 않는 누르는 자리를 둔다.
enum JARVISRoomSpot: String, CaseIterable, Identifiable {
    case calendar, clock, youtube, social, projects, tableTennis, memory, letter, chat, approval, stocks, sites
    var id: String { rawValue }

    /// 그림 픽셀 기준 누르는 자리 (x, y, 폭, 높이)
    var rect: CGRect {
        switch self {
        case .calendar: CGRect(x: 135, y: 652, width: 142, height: 148)    // 벽 달력
        case .clock: CGRect(x: 322, y: 688, width: 86, height: 86)         // 벽시계
        case .youtube: CGRect(x: 105, y: 330, width: 160, height: 205)     // 유튜브 액자
        case .social: CGRect(x: 318, y: 405, width: 122, height: 173)      // SNS 액자
        case .projects: CGRect(x: 180, y: 808, width: 520, height: 110)    // 모니터 3대
        case .tableTennis: CGRect(x: 340, y: 1210, width: 170, height: 90) // 바닥의 탁구채
        case .memory: CGRect(x: 95, y: 545, width: 190, height: 80)        // 책장
        case .letter: CGRect(x: 160, y: 1310, width: 140, height: 110)     // 찻잔
        case .chat: CGRect(x: 690, y: 880, width: 90, height: 65)          // 책상 위 노트북
        case .approval: CGRect(x: 805, y: 1175, width: 136, height: 180)   // 오른쪽 둥근 등
        case .stocks: CGRect(x: 770, y: 660, width: 171, height: 150)      // 창밖 도시
        case .sites: CGRect(x: 560, y: 280, width: 330, height: 220)       // 노을 진 하늘
        }
    }

    /// 이름표 자리 (그림 픽셀). nil이면 그림만으로 알아볼 수 있어 이름표를 달지 않는다.
    var tag: CGPoint? {
        switch self {
        case .calendar, .clock, .youtube, .social: nil
        case .projects: CGPoint(x: 445, y: 935)
        case .tableTennis: CGPoint(x: 430, y: 1195)
        case .memory: CGPoint(x: 250, y: 615)
        case .letter: CGPoint(x: 232, y: 1292)
        case .chat: CGPoint(x: 730, y: 868)
        case .approval: CGPoint(x: 860, y: 1160)
        case .stocks: CGPoint(x: 860, y: 648)
        case .sites: CGPoint(x: 720, y: 330)
        }
    }

    var title: String {
        switch self {
        case .calendar: "일정"
        case .clock: "알람"
        case .youtube: "유튜브"
        case .social: "SNS"
        case .projects: "프로젝트"
        case .tableTennis: "탁구"
        case .memory: "기억"
        case .letter: "레터"
        case .chat: "이디스와 대화"
        case .approval: "승인"
        case .stocks: "주식"
        case .sites: "사이트"
        }
    }
}

/// 첫 화면: 그림 속 물건 위의 누르는 자리 + 이름표, 그리고 달력·시계 위에 덮는 진짜 날짜·시간.
/// 빈 곳은 눌리지 않는다 (물건만 손가락을 받는다).
struct JARVISRoomScene: View {
    let open: (JARVISRoomSpot) -> Void

    var body: some View {
        GeometryReader { geo in
            let room = JARVISRoom.frame(in: geo.size)
            let k = room.width / JARVISRoom.imageSize.width
            ForEach(JARVISRoomSpot.allCases) { spot in
                let r = spot.rect
                let size = CGSize(width: r.width * k, height: r.height * k)
                Button { open(spot) } label: {
                    Group {
                        switch spot {
                        case .calendar: JARVISWallCalendar(size: size)
                        case .clock: JARVISWallClock(diameter: size.width)
                        default: Color.clear
                        }
                    }
                    .frame(width: size.width, height: size.height)
                    .contentShape(Rectangle())
                }
                .buttonStyle(JARVISRoomPress())
                .accessibilityLabel(spot.title)
                .position(x: room.minX + r.midX * k, y: room.minY + r.midY * k)

                if let t = spot.tag {
                    Button { open(spot) } label: { JARVISRoomTag(title: spot.title) }
                        .buttonStyle(JARVISRoomPress())
                        .accessibilityHidden(true)
                        .position(x: min(max(room.minX + t.x * k, 44), geo.size.width - 44), y: room.minY + t.y * k)
                }
            }
        }
        .ignoresSafeArea()
    }
}

/// 누르면 살짝 작아지고 밝아진다
struct JARVISRoomPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .brightness(configuration.isPressed ? 0.08 : 0)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// 방 안 물건에 붙은 이름표: 숨 쉬듯 깜빡이는 빛 점 + 손글씨
struct JARVISRoomTag: View {
    let title: String
    @State private var glow = false

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(Color(red: 1, green: 0.9, blue: 0.72))
                .frame(width: 6, height: 6)
                .shadow(color: Color(red: 1, green: 0.85, blue: 0.6), radius: glow ? 7 : 3)
                .opacity(glow ? 1 : 0.6)
            Text(title)
                .font(JARVISRoom.hand(19))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.75), radius: 4)
                .shadow(color: .black.opacity(0.4), radius: 10)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onAppear {
            withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) { glow = true }
        }
    }
}

/// 그림 속 벽 달력 위에 덮는 종이: 진짜 이번 달과 오늘 날짜 (그림의 "JAN 23"은 가린다)
struct JARVISWallCalendar: View {
    let size: CGSize
    private static let korean = Locale(identifier: "ko_KR")

    var body: some View {
        TimelineView(.everyMinute) { context in
            let date = context.date
            VStack(spacing: 0) {
                Text(date.formatted(.dateTime.month(.wide).locale(Self.korean)))
                    .font(.system(size: size.height * 0.13, weight: .semibold))
                    .foregroundStyle(Color(red: 0.35, green: 0.27, blue: 0.2))
                    .padding(.top, size.height * 0.07)
                Text(date.formatted(.dateTime.day(.defaultDigits)).filter(\.isNumber))
                    .font(.system(size: size.height * 0.42, weight: .light, design: .serif))
                    .foregroundStyle(Color(red: 0.24, green: 0.18, blue: 0.13))
                    .overlay(Circle().stroke(Color(red: 0.8, green: 0.33, blue: 0.24).opacity(0.8), lineWidth: 1.2)
                        .frame(width: size.height * 0.5, height: size.height * 0.5))
                Text(date.formatted(.dateTime.weekday(.wide).locale(Self.korean)))
                    .font(.system(size: size.height * 0.11, weight: .medium))
                    .foregroundStyle(Color(red: 0.45, green: 0.36, blue: 0.28))
                Spacer(minLength: 0)
            }
            .frame(width: size.width, height: size.height)
            .background(LinearGradient(colors: [Color(red: 1, green: 0.97, blue: 0.92), Color(red: 0.95, green: 0.9, blue: 0.83)],
                                       startPoint: .top, endPoint: .bottom))
            .clipShape(RoundedRectangle(cornerRadius: 2))
            .shadow(color: Color(red: 1, green: 0.85, blue: 0.6).opacity(0.45), radius: 6)
        }
    }
}

/// 그림 속 벽시계 위에 덮는 판: 지금 시간으로 바늘이 돈다
struct JARVISWallClock: View {
    let diameter: CGFloat

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let c = Calendar.current.dateComponents([.hour, .minute, .second], from: context.date)
            let minute = Double(c.minute ?? 0) + Double(c.second ?? 0) / 60
            let hour = Double((c.hour ?? 0) % 12) + minute / 60
            let r = diameter / 2
            ZStack {
                Circle().fill(RadialGradient(colors: [Color(red: 1, green: 0.97, blue: 0.9), Color(red: 0.93, green: 0.86, blue: 0.74)],
                                             center: .center, startRadius: 0, endRadius: r))
                Circle().stroke(Color(red: 0.88, green: 0.74, blue: 0.5), lineWidth: max(1.5, r * 0.07))
                ForEach(0..<12, id: \.self) { i in
                    Capsule()
                        .fill(Color(red: 0.4, green: 0.32, blue: 0.24).opacity(i % 3 == 0 ? 0.9 : 0.45))
                        .frame(width: i % 3 == 0 ? 1.6 : 1, height: r * (i % 3 == 0 ? 0.22 : 0.14))
                        .offset(y: -r * 0.78)
                        .rotationEffect(.degrees(Double(i) * 30))
                }
                hand(length: r * 0.5, width: 2.2, angle: hour * 30)
                hand(length: r * 0.74, width: 1.4, angle: minute * 6)
                Capsule()
                    .fill(Color(red: 0.8, green: 0.4, blue: 0.24))
                    .frame(width: 0.8, height: r * 0.85)
                    .offset(y: -r * 0.32)
                    .rotationEffect(.degrees(Double(c.second ?? 0) * 6))
                Circle().fill(Color(red: 0.3, green: 0.24, blue: 0.19)).frame(width: 3.5, height: 3.5)
            }
            .frame(width: diameter, height: diameter)
            .shadow(color: Color(red: 1, green: 0.85, blue: 0.6).opacity(0.5), radius: 6)
        }
    }

    private func hand(length: CGFloat, width: CGFloat, angle: Double) -> some View {
        Capsule()
            .fill(Color(red: 0.27, green: 0.21, blue: 0.16))
            .frame(width: width, height: length)
            .offset(y: -length / 2)
            .rotationEffect(.degrees(angle))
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
