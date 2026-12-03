import SwiftUI
import CoreMotion
import CoreText

/// 2026-12-03 DECHIVE: 아이폰 이디스도 "공간"처럼 — 맥의 EIDIS의 방 그림을 화면 전체에 깔고,
/// 탭마다 방 안의 다른 자리를 본다. 좌우로 밀면 시선이 손가락보다 느리게 따라와 깊이가 생긴다.
/// 그림은 맥과 같은 4장 (macos/Resources/Art/EIDISRoom/room_*.jpg, 1672x941).
enum JARVISRoom {
    static let imageAspect: CGFloat = 1672.0 / 941.0

    /// 탭마다 바라보는 자리 (그림 폭 대비 시선 중심). 탭 순서와 같은 왼쪽→오른쪽.
    static func spot(for page: JARVISMobilePage) -> CGFloat {
        switch page {
        case .calendar, .alarm: 0.02   // 책장 쪽 (일정·알람 한 탭)
        case .letter: 0.17     // 책상 (레터를 쓰는 자리)
        case .core: 0.50       // 큰 창 가운데
        case .approval: 0.70   // 창밖 도시
        case .memory: 0.93     // 소파
        default: 0.50
        }
    }

    /// 탭 위에 손글씨로 쓰는 그 자리의 이름 (코어는 인사말이 대신한다)
    static func place(for page: JARVISMobilePage) -> String? {
        switch page {
        case .calendar, .alarm: "책장 옆, 하루를 맡아 둔 자리"
        case .letter: "책상 위, 오늘의 레터"
        case .approval: "창밖, 내보낼 것들"
        case .memory: "쉬어 가는 곳, 쌓인 기억"
        default: nil
        }
    }

    /// 낮 · 황금빛 · 노을 · 밤 그림을 해 높이에 맞춰 섞는 비율 (맥 JarvisRoom과 같은 서울 해 높이)
    static let slots = ["room_day", "room_golden", "room_dusk", "room_night"]
    static func weights(at date: Date) -> [Double] {
        let alt = sunAltitude(at: date)
        // 기준 높이: 낮 14° 이상, 황금빛 5°, 노을 -2°, 밤 -8° 이하. 사이는 부드럽게 섞는다.
        let anchors: [(Double, Int)] = [(14, 0), (5, 1), (-2, 2), (-8, 3)]
        var w = [0.0, 0.0, 0.0, 0.0]
        if alt >= anchors[0].0 { w[0] = 1; return w }
        if alt <= anchors[3].0 { w[3] = 1; return w }
        for i in 0..<3 where alt <= anchors[i].0 && alt >= anchors[i + 1].0 {
            let t = (anchors[i].0 - alt) / (anchors[i].0 - anchors[i + 1].0)
            w[anchors[i].1] = 1 - t
            w[anchors[i + 1].1] = t
            break
        }
        return w
    }

    /// 해 높이 (suncalc 방식, 맥 JarvisRoom.sunAltitude와 같은 계산). 서울 기본.
    static func sunAltitude(at date: Date, lat: Double = 37.5665, lng: Double = 126.978) -> Double {
        let rad = Double.pi / 180, e = rad * 23.4397
        let d = date.timeIntervalSince1970 / 86400 - 0.5 + 2440588 - 2451545
        let m = rad * (357.5291 + 0.98560028 * d)
        let c = rad * (1.9148 * sin(m) + 0.02 * sin(2 * m) + 0.0003 * sin(3 * m))
        let l = m + c + rad * 102.9372 + Double.pi
        let dec = asin(sin(e) * sin(l))
        let ra = atan2(sin(l) * cos(e), cos(l))
        let h = rad * (280.16 + 360.9856235 * d) + rad * lng - ra
        let phi = rad * lat
        return asin(sin(phi) * sin(dec) + cos(phi) * cos(dec) * cos(h)) / rad
    }

    static let images: [String: UIImage] = {
        var out: [String: UIImage] = [:]
        for name in slots {
            if let url = Bundle.main.url(forResource: name, withExtension: "jpg"),
               let image = UIImage(contentsOfFile: url.path) { out[name] = image }
        }
        return out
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
                // 좌우로 기울인 정도(roll)만 쓴다. ±0.5rad → ±18pt, 손떨림은 걸러서 부드럽게.
                let target = CGFloat(max(-0.5, min(0.5, data.attitude.roll))) * -36
                self.x += (target - self.x) * 0.12
            }
        } else if !on, motion.isDeviceMotionActive {
            motion.stopDeviceMotionUpdates()
            x = 0
        }
    }
}

/// 화면 전체를 채우는 EIDIS의 방.
struct JARVISRoomBackdrop: View {
    let page: JARVISMobilePage
    /// 좌우로 미는 중인 손가락 거리. 방은 그 0.45배만 따라온다.
    let drag: CGFloat
    let active: Bool
    @StateObject private var tilt = JARVISRoomTilt()

    private var calm: Bool { page == .core }

    var body: some View {
        GeometryReader { geo in
            let height = geo.size.height
            let width = height * JARVISRoom.imageAspect
            let raw = geo.size.width / 2 - width * JARVISRoom.spot(for: page) + drag * 0.45 + tilt.x
            let low = geo.size.width - width
            // 끝 탭에서 더 밀면 고무줄처럼 조금만 따라온다
            let x = raw > 0 ? raw * 0.25 : raw < low ? low + (raw - low) * 0.25 : raw

            TimelineView(.periodic(from: .now, by: 60)) { context in
                let weights = JARVISRoom.weights(at: context.date)
                ZStack(alignment: .topLeading) {
                    ForEach(Array(JARVISRoom.slots.enumerated()), id: \.offset) { index, name in
                        if weights[index] > 0, let image = JARVISRoom.images[name] {
                            Image(uiImage: image)
                                .resizable()
                                .frame(width: width, height: height)
                                .opacity(weights[index])
                        }
                    }
                }
                .animation(.easeInOut(duration: 2), value: weights)
            }
            .frame(width: width, height: height)
            .scaleEffect(calm ? 1 : 1.06)
            .offset(x: x)
            .blur(radius: calm ? 0 : 3)
            .brightness(calm ? 0 : -0.07)
            .animation(drag == 0 ? .spring(response: 0.9, dampingFraction: 0.9) : nil, value: x)
            .animation(.easeInOut(duration: 0.9), value: calm)
        }
        .overlay {
            // 글자가 잘 읽히게 위는 살짝, 아래(카드·대화)는 더 어둡게
            LinearGradient(stops: [
                .init(color: .black.opacity(0.28), location: 0),
                .init(color: .clear, location: 0.22),
                .init(color: .clear, location: 0.40),
                .init(color: Color(red: 0.02, green: 0.03, blue: 0.07).opacity(0.55), location: 0.70),
                .init(color: Color(red: 0.02, green: 0.03, blue: 0.07).opacity(0.85), location: 1)
            ], startPoint: .top, endPoint: .bottom)
        }
        .background(Color.black)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { tilt.run(active) }
        .onChange(of: active) { _, on in tilt.run(on) }
    }
}

/// 맥 방의 궤도와 별 (금빛 코어 영상 대신 오른쪽 위에 작게)
struct JARVISRoomOrbit: View {
    let listening: Bool
    let active: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !active)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let angle = t.truncatingRemainder(dividingBy: 6) / 6 * 2 * .pi
            ZStack {
                Ellipse()
                    .stroke(Color(red: 1, green: 0.94, blue: 0.84).opacity(0.55), lineWidth: 1)
                    .frame(width: 44, height: 15)
                Circle()
                    .fill(RadialGradient(colors: [.white, Color(red: 1, green: 0.84, blue: 0.63).opacity(0.9), .clear],
                                         center: .center, startRadius: 0, endRadius: listening ? 9 : 6))
                    .frame(width: listening ? 18 : 12, height: listening ? 18 : 12)
                    .shadow(color: Color(red: 1, green: 0.88, blue: 0.7).opacity(0.9), radius: listening ? 10 : 6)
                    .offset(x: cos(angle) * 22, y: sin(angle) * 7.5)
            }
            .frame(width: 58, height: 58)
        }
        .accessibilityLabel(listening ? "이디스 · 듣는 중" : "이디스")
        .accessibilityAddTraits(.isImage)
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
