import SwiftUI
import AppKit

/// EIDIS의 방 (2026-12-02, DECHIVE 결정): "디스플레이에 보이는 모든 게 이디스다."
/// 금빛 코어 대신 블렌더로 만든 하얀 방(tools/blender/eidis_home.py)이 화면 전체다.
/// - 평소: 지금 시각(서울의 실제 해 높이)에 맞는 방 그림 — 낮 · 노을 · 밤
/// - "Hey EIDIS": 시선(카메라)이 책상 앞에서 창 쪽으로 다가가고 궤도 별이 깨어나는 영상
///   (tools/blender/eidis_home_wake.py, 4.8초). 끝나면 마지막 장면(창 앞)에 머물며 듣는다.
/// - 대화와 보드가 모두 끝나고 조용해지면 천천히 처음 방으로 돌아간다.
/// 평소엔 정지 그림이라 CPU를 거의 쓰지 않는다. 영상은 부를 때 한 번만 재생한다.
/// 끄려면: defaults write dev.dechive.eidis eidis.room.enabled -bool false (예전 금빛 코어로 돌아간다)
enum JarvisRoom {
    static var enabled: Bool {
        UserDefaults.standard.object(forKey: "eidis.room.enabled") as? Bool ?? true
    }
    /// 조용해진 뒤 창 앞에서 처음 방으로 돌아가기까지 (초)
    static let returnAfterSeconds: Double = 25

    enum Slot: String, CaseIterable {
        case day = "Day", sunset = "Sunset", night = "Night"
    }

    /// 서울의 해 높이(도)로 장면을 고른다: 10° 위는 낮, -6°~10°는 노을(아침놀 포함), 그 아래는 밤.
    static func slot(at date: Date = Date()) -> Slot {
        let alt = sunAltitude(at: date)
        if alt > 10 { return .day }
        if alt > -6 { return .sunset }
        return .night
    }

    static func wakeClip(_ slot: Slot) -> URL? {
        Bundle.main.url(forResource: "EIDIS_Room_\(slot.rawValue)_Wake", withExtension: "mp4")
            ?? Bundle.main.url(forResource: "EIDIS_Room_Sunset_Wake", withExtension: "mp4")
    }

    static func idleImage(_ slot: Slot) -> NSImage? {
        let url = Bundle.main.url(forResource: "EIDIS_Room_\(slot.rawValue)_Idle", withExtension: "jpg")
            ?? Bundle.main.url(forResource: "EIDIS_Room_Sunset_Idle", withExtension: "jpg")
        return url.flatMap { NSImage(contentsOf: $0) }
    }

    /// 해 높이 (suncalc 방식, tools/room/eidis_room_day.py와 같은 계산). 서울 기본.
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
}

/// 화면 전체를 채우는 EIDIS의 방.
struct JarvisRoomBackdrop: View {
    /// 부를 때마다 1씩 오른다 (JarvisOverlayConversation.formReplay)
    let wakeToken: Int
    /// 듣기 · 생각 · 말하기 중이거나 보드가 열려 있으면 창 앞에 머문다
    let engaged: Bool
    @State private var slot = JarvisRoom.slot()
    @State private var idle: NSImage? = JarvisRoom.idleImage(JarvisRoom.slot())
    @State private var focused = false
    @State private var clipID = 0
    @State private var releaseTask: Task<Void, Never>?
    private let clock = Timer.publish(every: 300, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            if let idle {
                Image(nsImage: idle)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            }
            // 부르면: 창으로 다가가는 영상. 끝나면 마지막 장면(창 앞)에 멈춰 있다.
            if focused, let url = JarvisRoom.wakeClip(slot) {
                JarvisCinematicClip(url: url, holdLastFrame: true)
                    .id(clipID)
                    .transition(.opacity)
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityIdentifier("eidis-room")
        .onChange(of: wakeToken) { _, _ in
            releaseTask?.cancel()
            refreshSlot()
            clipID += 1
            focused = true
            scheduleRelease()
        }
        .onChange(of: engaged) { _, _ in scheduleRelease() }
        .onReceive(clock) { _ in if !focused { refreshSlot() } }
    }

    private func refreshSlot() {
        let now = JarvisRoom.slot()
        guard now != slot || idle == nil else { return }
        slot = now
        idle = JarvisRoom.idleImage(now)
    }

    /// 조용해지면(대화·보드 없음) 잠시 뒤 처음 방으로 돌아간다. 다시 말을 걸면 취소된다.
    private func scheduleRelease() {
        releaseTask?.cancel()
        guard focused, !engaged else { return }
        releaseTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(JarvisRoom.returnAfterSeconds))
            guard !Task.isCancelled, !engaged else { return }
            withAnimation(.easeInOut(duration: 1.6)) { focused = false }
        }
    }
}
