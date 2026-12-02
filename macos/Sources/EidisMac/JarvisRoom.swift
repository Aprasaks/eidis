import SwiftUI
import AppKit
import WebKit

/// EIDIS의 방 (2026-12-02, DECHIVE 결정): "디스플레이에 보이는 모든 게 이디스다."
/// "모니터 너머에 실제로 존재하는 또 하나의 공간." 하루 종일 켜 두면 그 방에도 시간이 흐른다.
/// v2 — 실시간 장면 (Resources/EIDISRoom/eidis-room.html, WebGL):
/// - 서울의 실제 해 높이로 낮 → 황금빛 → 노을 → 밤 그림이 끊김 없이 섞인다 (영상 교체가 아니다)
/// - 구름이 흐르고, 잎·찻잔 김·강물이 움직이고, 해가 지면 도시 불빛이 하나씩 켜진다
/// - 궤도 가운데 EIDIS 글자를 고리가 뚫고 돌고, 별이 궤도를 따라 돈다
/// - "Hey EIDIS": 방 조명이 밝아지고 시선이 창으로 살짝 다가가며 별이 깨어난다 (eidis.wake())
/// - 대화와 보드가 모두 끝나고 조용해지면 천천히 처음 시선으로 돌아간다 (eidis.release())
/// 재료는 tools/room/eidis_room_v2_{base,prep,text}.py 가 GPT 그림(모니터 책상)에서 만든다.
/// 끄려면: defaults write dev.dechive.eidis eidis.room.enabled -bool false (예전 금빛 코어로 돌아간다)
enum JarvisRoom {
    static var enabled: Bool {
        UserDefaults.standard.object(forKey: "eidis.room.enabled") as? Bool ?? true
    }
    /// 조용해진 뒤 창 앞에서 처음 시선으로 돌아가기까지 (초)
    static let returnAfterSeconds: Double = 25
    /// 초당 프레임 (평소엔 느린 움직임뿐이라 30이면 충분하다)
    static let fps = 30

    static var sceneDirectory: URL? {
        Bundle.main.url(forResource: "EIDISRoom", withExtension: nil)
    }

    /// WebGL이 뜨기 전(또는 못 뜰 때) 깔아 두는 정지 그림: 지금 해 높이에 맞는 한 장
    static func fallbackImage(at date: Date = Date()) -> NSImage? {
        let alt = sunAltitude(at: date)
        let name = alt > 10 ? "room_day" : alt > 2 ? "room_golden" : alt > -6 ? "room_dusk" : "room_night"
        return sceneDirectory.flatMap { NSImage(contentsOf: $0.appendingPathComponent("\(name).jpg")) }
    }

    /// 해 높이 (suncalc 방식, eidis-room.html · tools/room/eidis_room_day.py와 같은 계산). 서울 기본.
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
    @State private var fallback: NSImage? = JarvisRoom.fallbackImage()
    @State private var command: JarvisRoomScene.Command?
    @State private var focused = false
    @State private var releaseTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            if let fallback {
                Image(nsImage: fallback)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            }
            if JarvisRoom.sceneDirectory != nil {
                JarvisRoomScene(command: command)
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityIdentifier("eidis-room")
        .onChange(of: wakeToken) { _, _ in
            releaseTask?.cancel()
            focused = true
            command = .init(js: "eidis.wake()")
            scheduleRelease()
        }
        .onChange(of: engaged) { _, _ in scheduleRelease() }
    }

    /// 조용해지면(대화·보드 없음) 잠시 뒤 처음 시선으로 돌아간다. 다시 말을 걸면 취소된다.
    private func scheduleRelease() {
        releaseTask?.cancel()
        guard focused, !engaged else { return }
        releaseTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(JarvisRoom.returnAfterSeconds))
            guard !Task.isCancelled, !engaged else { return }
            focused = false
            command = .init(js: "eidis.release()")
        }
    }
}

/// 실시간 장면을 띄우는 웹뷰. 같은 출처에서 그림을 읽어야 WebGL이 쓸 수 있어서
/// file:// 대신 eidis-room:// 스킴으로 번들 폴더를 내준다.
struct JarvisRoomScene: NSViewRepresentable {
    struct Command: Equatable {
        let id = UUID()
        let js: String
    }
    let command: Command?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(context.coordinator, forURLScheme: "eidis-room")
        config.suppressesIncrementalRendering = true
        let web = WKWebView(frame: .zero, configuration: config)
        web.setValue(false, forKey: "drawsBackground")      // 뜨기 전 하얀 번쩍임 없이 정지 그림이 보이게
        web.load(URLRequest(url: URL(string: "eidis-room://scene/eidis-room.html?fps=\(JarvisRoom.fps)")!))
        return web
    }

    func updateNSView(_ web: WKWebView, context: Context) {
        guard let command, command != context.coordinator.lastCommand else { return }
        context.coordinator.lastCommand = command
        web.evaluateJavaScript("window.eidis && \(command.js)")
    }

    final class Coordinator: NSObject, WKURLSchemeHandler {
        var lastCommand: Command?

        func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
            guard let dir = JarvisRoom.sceneDirectory, let url = task.request.url else {
                task.didFailWithError(URLError(.fileDoesNotExist)); return
            }
            let file = dir.appendingPathComponent((url.path as NSString).lastPathComponent)
            guard let data = try? Data(contentsOf: file) else {
                task.didFailWithError(URLError(.fileDoesNotExist)); return
            }
            let mime: String
            switch file.pathExtension.lowercased() {
            case "html": mime = "text/html"
            case "jpg", "jpeg": mime = "image/jpeg"
            case "png": mime = "image/png"
            default: mime = "application/octet-stream"
            }
            task.didReceive(URLResponse(url: url, mimeType: mime, expectedContentLength: data.count,
                                        textEncodingName: mime == "text/html" ? "utf-8" : nil))
            task.didReceive(data)
            task.didFinish()
        }

        func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
    }
}
