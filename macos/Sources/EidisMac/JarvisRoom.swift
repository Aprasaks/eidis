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
    /// 2026-12-03: 까만 배경의 예전 대시보드(전체 현황 · 작업 패널 · 브리핑 · 보관함 · SNS · 앱 안 브라우저)는 지웠다.
    /// 그 화면을 여는 말이 오면 아무것도 띄우지 않고 이 말만 한다.
    static let legacyBoardRemoved = "DECHIVE, 그 화면은 예전 까만 대시보드라 지웠어요."
    static var enabled: Bool {
        UserDefaults.standard.object(forKey: "eidis.room.enabled") as? Bool ?? true
    }
    /// 2026-12-16 DECHIVE "메인 화면을 사무실로 교체": 방 그림 대신 마법 사무실(EIDISRoom/office)을 깐다.
    /// 보드·자막·수집 장면·작업실은 그 위에 그대로 뜬다. 노을 방으로 되돌리기:
    /// defaults write dev.dechive.eidis eidis.room.scene room
    /// 2026-12-18 DECHIVE "칩을 가운데 두고 빛나는 걸 · 이디스로 넘겨": 기본 화면을 DECHIVE 칩(EIDISRoom/chip)으로.
    /// 마법 사무실로 되돌리기: defaults write dev.dechive.eidis eidis.room.scene office
    static var sceneName: String {
        let s = UserDefaults.standard.string(forKey: "eidis.room.scene") ?? "chip"
        return ["office", "chip", "room"].contains(s) ? s : "chip"
    }
    /// 사무실·칩처럼 iframe 장면(office.* 통로)을 쓰는가
    static var office: Bool { sceneName != "room" }
    /// 조용해진 뒤 창 앞에서 처음 시선으로 돌아가기까지 (초)
    static let returnAfterSeconds: Double = 25
    /// 초당 프레임 (평소엔 느린 움직임뿐이라 30이면 충분하다)
    static let fps = 30

    static var sceneDirectory: URL? {
        Bundle.main.url(forResource: "EIDISRoom", withExtension: nil)
    }

    /// WebGL이 뜨기 전(또는 못 뜰 때) 깔아 두는 정지 그림: 지금 해 높이에 맞는 한 장
    static func fallbackImage(at date: Date = Date()) -> NSImage? {
        if sceneName == "chip" { return sceneDirectory.flatMap { NSImage(contentsOf: $0.appendingPathComponent("chip/plate.jpg")) } }
        if office { return sceneDirectory.flatMap { NSImage(contentsOf: $0.appendingPathComponent("office/gen/hq/web/01.jpg")) } }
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
    /// 이미 켜져 있을 때 다시 부르면 1씩 오른다 — 연출 없이 방의 E만 쳐다보고 손 흔든다 (2026-12-07)
    var rewakeToken: Int = 0
    /// 듣기 · 생각 · 말하기 중이거나 보드가 열려 있으면 창 앞에 머문다
    let engaged: Bool
    /// 창유리에 띄울 보드 (JarvisRoomBoards.payload). nil이면 보드를 접고 별이 궤도로 돌아간다
    var board: String? = nil
    /// 듣기 · 생각 · 말하기 상태 (JarvisRoomVoice.payload). 자막은 없다 (2026-12-16)
    var voice: String? = nil
    /// 듣는 동안의 마이크 크기 (0~1). 자막 고리와 궤도의 별이 목소리에 맞춰 커진다
    var level: () -> Double = { 0 }
    /// 책상 위 모니터를 누르면 (2026-12-06 DECHIVE: "모니터를 누르면 작업실 화면으로 넘어가게")
    var onMonitor: () -> Void = {}
    /// 2026-12-16 보드는 모달이 됐다: 모달 밖을 눌러 닫으면 앱의 보드 상태도 함께 닫는다 (같은 걸 다시 불러도 다시 뜨게)
    var onModalClosed: () -> Void = {}
    @State private var bridge = JarvisRoomScene.Bridge()
    @State private var fallback: NSImage? = JarvisRoom.fallbackImage()
    @State private var command: JarvisRoomScene.Command?
    @State private var focused = false
    @State private var releaseTask: Task<Void, Never>?

    var body: some View {
        // 2026-12-03: 채우기 그림은 배경으로만 깐다. ZStack 안에 두면 화면보다 넓어져서
        // 장면(웹뷰)도 같이 넓어지고, 화면 기준으로 맞추는 상세 대시보드의 양옆이 잘렸다.
        ZStack {
            Color.clear
            if JarvisRoom.sceneDirectory != nil {
                JarvisRoomScene(command: command, board: board, voice: voice, level: level, bridge: bridge)
            }
        }
        .background {
            if let fallback {
                Image(nsImage: fallback)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            }
        }
        .clipped()
        .allowsHitTesting(false)
        // 방은 누를 수 없지만, 빈 자리를 누르면 장면에 "여기 뭐가 있어?"를 묻는다 → 모니터면 작업실로 간다.
        // (위에 떠 있는 상세 창·위키 지도 같은 화면이 먼저 누름을 받는다)
        .overlay {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { point in
                    bridge.hit(point) { what in
                        if what == "monitor" { onMonitor() }
                        if what == "modal-closed" { onModalClosed() }
                        // 2026-12-08 새 작업실: 카드를 누르면 그 카드 상세 (장면이 직접 펼친다)
                    }
                }
        }
        .accessibilityIdentifier("eidis-room")
        .onChange(of: wakeToken) { _, _ in
            releaseTask?.cancel()
            focused = true
            command = .init(js: "eidis.wake()")
            scheduleRelease()
        }
        .onChange(of: rewakeToken) { _, _ in
            command = .init(js: "window.eidis && eidis.e && eidis.e.attend()")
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
    let board: String?
    var voice: String? = nil
    var level: () -> Double = { 0 }
    var bridge: Bridge? = nil

    /// 바깥(SwiftUI 누름)에서 장면 웹뷰에 묻는 통로
    /// 2026-12-09: 00:00 수집 때 MainActor.assumeIsolated 검사에서 앱이 연달아 꺼졌다 → 클래스 전체를 MainActor로 (런타임 검사 없음)
    @MainActor final class Bridge {
        weak var web: WKWebView? { didSet { if let web { Self.current = web } } }
        /// 2026-12-07: 작업실 상세(유리)는 마우스를 받지 않으니, 앱이 휠·말 명령을 이 통로로 장면에 넘긴다
        @MainActor static weak var current: WKWebView?
        @MainActor static func run(_ js: String, _ done: ((Any?) -> Void)? = nil) {
            guard let current else { done?(nil); return }
            current.evaluateJavaScript("window.eidis && " + js) { result, _ in done?(result) }
        }
        func hit(_ point: CGPoint, _ done: @escaping (String) -> Void) {
            guard let web else { return }
            web.evaluateJavaScript(String(format: "window.eidis && eidis.hit ? eidis.hit(%.1f, %.1f) : ''", point.x, point.y)) { result, _ in
                done(result as? String ?? "")
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(context.coordinator, forURLScheme: "eidis-room")
        config.suppressesIncrementalRendering = true
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.setValue(false, forKey: "drawsBackground")      // 뜨기 전 하얀 번쩍임 없이 정지 그림이 보이게
        web.load(URLRequest(url: URL(string: "eidis-room://scene/eidis-room.html?fps=\(JarvisRoom.fps)\(JarvisRoom.office ? "&scene=\(JarvisRoom.sceneName)" : "")")!))
        return web
    }

    func updateNSView(_ web: WKWebView, context: Context) {
        let c = context.coordinator
        c.board = board
        c.voice = voice
        c.level = level
        c.web = web
        bridge?.web = web
        if c.loaded { c.syncBoard(web); c.syncVoice(web) }
        guard let command, command != c.lastCommand else { return }
        c.lastCommand = command
        web.evaluateJavaScript("window.eidis && \(command.js)")
    }

    final class Coordinator: NSObject, WKURLSchemeHandler, WKNavigationDelegate {
        var lastCommand: Command?
        var board: String?
        var loaded = false
        private var sentBoard: String?
        var voice: String?
        var level: () -> Double = { 0 }
        weak var web: WKWebView?
        private var sentVoice: String?
        private var levelTimer: Timer?

        /// 자막: 상태나 글자가 바뀔 때만 보낸다. 듣는 동안에는 초당 15번 마이크 크기를 보낸다
        func syncVoice(_ web: WKWebView) {
            guard voice != sentVoice else { return }
            sentVoice = voice
            web.evaluateJavaScript("window.eidis && eidis.voice && eidis.voice(\(voice ?? #"{"state":"idle"}"#))")
            let listening = voice?.contains(#""state":"listen""#) == true
            if listening, levelTimer == nil {
                levelTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 15, repeats: true) { [weak self] _ in
                    guard let self, let web = self.web else { return }
                    let v = max(0, min(1, self.level()))
                    web.evaluateJavaScript("window.eidis && eidis.level && eidis.level(\(String(format: "%.3f", v)))")
                }
            } else if !listening {
                levelTimer?.invalidate(); levelTimer = nil
            }
        }

        deinit { levelTimer?.invalidate() }

        /// 보드 내용이 바뀌었을 때만 장면에 보낸다 (페이지가 뜨기 전에 온 것은 뜬 뒤에 보낸다)
        func syncBoard(_ web: WKWebView) {
            guard board != sentBoard else { return }
            sentBoard = board
            if let board {
                web.evaluateJavaScript("window.eidis && eidis.showBoard(\(board))")
            } else {
                web.evaluateJavaScript("window.eidis && eidis.hideBoard()")
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            loaded = true
            syncBoard(webView)
            syncVoice(webView)
        }

        func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
            guard let dir = JarvisRoom.sceneDirectory, let url = task.request.url else {
                task.didFailWithError(URLError(.fileDoesNotExist)); return
            }
            // 사무실 숫자: eidis-room://scene/office/data/<이름> → 이디스 서버 /api/office/<이름> (읽기 전용)
            if url.path.hasPrefix("/office/data/") || url.path.hasPrefix("/chip/data/") {
                proxyOffice(name: (url.path as NSString).lastPathComponent, task: task, url: url)
                return
            }
            // 사무실 파일은 하위 폴더(office/gen)까지, 그 밖은 예전처럼 맨 위 폴더만
            let file: URL
            if url.path.hasPrefix("/office/") || url.path.hasPrefix("/chip/") {
                let rel = url.path.dropFirst()   // "office/…" · "chip/…"
                guard !rel.split(separator: "/").contains("..") else { task.didFailWithError(URLError(.badURL)); return }
                file = dir.appendingPathComponent(String(rel))
            } else {
                file = dir.appendingPathComponent((url.path as NSString).lastPathComponent)
            }
            guard let data = try? Data(contentsOf: file) else {
                task.didFailWithError(URLError(.fileDoesNotExist)); return
            }
            let mime: String
            switch file.pathExtension.lowercased() {
            case "html": mime = "text/html"
            case "jpg", "jpeg": mime = "image/jpeg"
            case "png": mime = "image/png"
            case "ttf": mime = "font/ttf"   // 2026-12-02 손글씨 (나눔손글씨 펜, OFL)
            case "mov": mime = "video/quicktime"   // 2026-12-07 E 동작 (투명 HEVC)
            case "webm": mime = "video/webm"
            case "json": mime = "application/json"
            case "js": mime = "text/javascript"   // 2026-12-18 살아 있는 코어 (chip/core.js)
            default: mime = "application/octet-stream"
            }
            task.didReceive(URLResponse(url: url, mimeType: mime, expectedContentLength: data.count,
                                        textEncodingName: mime == "text/html" ? "utf-8" : nil))
            task.didReceive(data)
            task.didFinish()
        }

        func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) { stopped.insert(ObjectIdentifier(task)) }
        private var stopped = Set<ObjectIdentifier>()

        /// 사무실이 묻는 숫자를 이디스 로컬 서버에서 받아 넘긴다. 이름은 정해진 넷만.
        private func proxyOffice(name: String, task: WKURLSchemeTask, url: URL) {
            guard ["errors", "dashboard", "events", "usage", "hq"].contains(name),
                  let api = URL(string: "http://127.0.0.1:8765/api/office/\(name)") else {
                task.didFailWithError(URLError(.fileDoesNotExist)); return
            }
            var req = URLRequest(url: api, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
            req.setValue("127.0.0.1:8765", forHTTPHeaderField: "Host")
            let id = ObjectIdentifier(task)
            URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
                DispatchQueue.main.async {
                    guard let self, !self.stopped.contains(id) else { return }
                    guard let data, error == nil, (response as? HTTPURLResponse)?.statusCode == 200 else {
                        task.didFailWithError(error ?? URLError(.badServerResponse)); return
                    }
                    // 2026-12-18: HTTP 응답 모양으로 넘겨야 fetch()의 r.ok가 참이 된다 (그냥 URLResponse면 칩 화면이 숫자를 못 읽었다)
                    let head = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                               headerFields: ["Content-Type": "application/json; charset=utf-8",
                                                              "Content-Length": String(data.count), "Cache-Control": "no-store"])
                    task.didReceive(head ?? URLResponse(url: url, mimeType: "application/json", expectedContentLength: data.count,
                                                        textEncodingName: "utf-8"))
                    task.didReceive(data)
                    task.didFinish()
                }
            }.resume()
        }
    }
}

/// 이디스의 듣기·생각·말하기 상태만 장면에 넘긴다 (방의 별 밝기).
/// 2026-12-16 DECHIVE "자막 없애, 들으면 되니까": 듣는 말·답하는 말 글자는 화면에 보내지 않는다.
enum JarvisRoomVoice {
    static func payload(listening: Bool, thinking: Bool, speaking: Bool) -> String {
        let state = listening ? "listen" : thinking ? "think" : speaking ? "speak" : "idle"
        return #"{"state":""# + state + #""}"#
    }
}

/// 보드에 띄울 내용: 날씨 · 일정 · 주식 · 프로젝트. 2026-12-16부터 장면이 화면 가운데 모달로 그린다 (창유리 보드는 지웠다).
@MainActor enum JarvisRoomBoards {
    static func handles(calendar: JarvisMacCalendarStore, weather: JarvisWeatherCenter, stock: JarvisStockBoard) -> Bool {
        calendar.visible || weather.visible || stock.visible || JarvisProjectBoard.shared.visible
    }

    /// focus: 확대해서 앞으로 당겨 온 항목 번호 (0부터). nil이면 보드만.
    static func payload(calendar: JarvisMacCalendarStore, weather: JarvisWeatherCenter, stock: JarvisStockBoard,
                        focus: Int? = nil) -> String? {
        guard var p = content(calendar: calendar, weather: weather, stock: stock) else { return nil }
        let count = (p["items"] as? [[String: Any]])?.count ?? 0
        p["focus"] = focus.flatMap { $0 >= 0 && $0 < count ? $0 : nil } ?? NSNull()
        guard let data = try? JSONSerialization.data(withJSONObject: p),
              let json = String(data: data, encoding: .utf8) else { return nil }
        return json
    }

    static func content(calendar: JarvisMacCalendarStore, weather: JarvisWeatherCenter, stock: JarvisStockBoard) -> [String: Any]? {
        if JarvisProjectBoard.shared.visible { return JarvisProjectBoard.shared.payload() }
        if calendar.visible { return calendarPayload(calendar) }
        if weather.visible { return weatherPayload(weather) }
        if stock.visible { return stockPayload(stock) }
        return nil
    }

    /// "두 번째 일정 확대해 줘"에 답할 말. 항목이 없으면 nil.
    static func focusReply(_ index: Int, calendar: JarvisMacCalendarStore, weather: JarvisWeatherCenter,
                           stock: JarvisStockBoard) -> String? {
        guard let p = content(calendar: calendar, weather: weather, stock: stock),
              let items = p["items"] as? [[String: Any]], index >= 0, index < items.count else { return nil }
        let ord = ["첫 번째", "두 번째", "세 번째", "네 번째", "다섯 번째", "여섯 번째", "일곱 번째", "여덟 번째"]
        let kind = ["calendar": "일정", "weather": "시간", "stocks": "종목", "project": "항목"][p["kind"] as? String ?? ""] ?? "항목"
        let title = items[index]["title"] as? String ?? ""
        let big = items[index]["big"] as? String ?? ""
        let what = [title, big].filter { !$0.isEmpty }.joined(separator: ", ")
        return "DECHIVE, \(index < ord.count ? ord[index] : "\(index + 1)번째") \(kind)이에요. \(what)."
    }

    static func itemCount(calendar: JarvisMacCalendarStore, weather: JarvisWeatherCenter, stock: JarvisStockBoard) -> Int {
        (content(calendar: calendar, weather: weather, stock: stock)?["items"] as? [[String: Any]])?.count ?? 0
    }

    private static let ko = Locale(identifier: "ko_KR")
    private static func fmt(_ pattern: String, _ date: Date) -> String {
        let f = DateFormatter(); f.locale = ko; f.dateFormat = pattern; return f.string(from: date)
    }
    private static func deg(_ v: Double?) -> String { v.map { "\(Int($0.rounded()))°" } ?? "–" }

    static func glyph(_ code: Int?, night: Bool = false) -> String {
        switch code {
        case 0, 1: return night ? "☾" : "☀︎"
        case 2: return night ? "☾" : "⛅︎"
        case 3: return "☁︎"
        case 45, 48: return "≋"
        case 51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 80, 81, 82: return "☂︎"
        case 71, 73, 75, 77, 85, 86: return "❄︎"
        case 95, 96, 99: return "ϟ"
        default: return ""
        }
    }

    static func calendarPayload(_ cal: JarvisMacCalendarStore) -> [String: Any] {
        let now = Date(), day = Calendar.current
        let items = cal.entries.filter { ($0.endDate ?? $0.startDate ?? now) >= day.startOfDay(for: now) }.prefix(5)
        let rows: [[String]] = items.map { e in
            let when = e.startDate.map { day.isDateInToday($0) ? fmt("HH:mm", $0) : fmt("M/d HH:mm", $0) } ?? ""
            return [when, e.title, e.location]
        }
        let details: [[String: Any]] = items.map { e in
            var time = e.startDate.map { fmt("HH:mm", $0) } ?? ""
            if let end = e.endDate { time += " – " + fmt("HH:mm", end) }
            return ["title": e.title, "big": time,
                    "lines": [["날짜", e.startDate.map { fmt("M월 d일 EEEE", $0) } ?? ""], ["장소", e.location],
                              ["알림", e.reminderMinutes.map { "\($0)분 전" } ?? ""]],
                    "note": e.notes]
        }
        return ["kind": "calendar", "items": details, "eyebrow": "오늘 · " + fmt("M월 d일 EEEE", now),
                "big": items.isEmpty ? "" : "\(items.count)", "sub": items.isEmpty ? "" : "개의 일정이 있어요",
                "rows": rows, "empty": "남은 일정이 없어요"]
    }

    static func weatherPayload(_ w: JarvisWeatherCenter) -> [String: Any] {
        guard let d = w.snapshot?.data else {
            return ["kind": "weather", "eyebrow": "\(w.selected.name) · 지금", "big": "…", "sub": "날씨를 불러오는 중"]
        }
        let night = d.current.is_day == 0
        var metrics: [[String]] = []
        if !d.daily.time.isEmpty {
            metrics.append(["최고", deg(d.daily.temperature_2m_max.first ?? nil)])
            metrics.append(["최저", deg(d.daily.temperature_2m_min.first ?? nil)])
        }
        if let h = d.current.relative_humidity_2m { metrics.append(["습도", "\(Int(h.rounded()))%"]) }
        if let v = d.current.wind_speed_10m { metrics.append(["바람", "\(Int(v.rounded())) km/h"]) }
        // 지금 시각부터 여섯 시간
        let hourKey = String(d.current.time.prefix(13))
        let start = d.hourly.time.firstIndex { String($0.prefix(13)) > hourKey } ?? 0
        let hours = Array(start..<min(start + 6, d.hourly.time.count))
        let details: [[String: Any]] = hours.map { i in
            let hour = Int(d.hourly.time[i].dropFirst(11).prefix(2)) ?? 0
            return ["title": "\(w.selected.name) · \(hour)시", "big": deg(d.hourly.temperature_2m[i]),
                    "lines": [["날씨", WeatherPayload.description(d.hourly.weather_code[i])],
                              ["강수 확률", d.hourly.precipitation_probability[i].map { "\($0)%" } ?? ""]]]
        }
        let strip: [[String]] = hours.map { i in
            let t = d.hourly.time[i], hour = Int(t.dropFirst(11).prefix(2)) ?? 0
            return ["\(hour)시", glyph(d.hourly.weather_code[i], night: hour < 7 || hour >= 18), deg(d.hourly.temperature_2m[i])]
        }
        return ["kind": "weather", "items": details, "eyebrow": "\(w.selected.name) · 지금", "big": deg(d.current.temperature_2m),
                "glyph": glyph(d.current.weather_code, night: night),
                "sub": "\(WeatherPayload.description(d.current.weather_code)) · 체감 \(deg(d.current.apparent_temperature))",
                "metrics": metrics, "strip": strip]
    }

    static func stockPayload(_ s: JarvisStockBoard) -> [String: Any] {
        let metrics = s.indices.prefix(3).map { [$0.symbol, $0.lastPrice] }
        var rows: [[String]] = s.quotes.prefix(6).map { q in [q.symbol, s.names[q.symbol] ?? q.symbol, "\(q.lastPrice) \(q.currency)"] }
        var details: [[String: Any]] = s.quotes.prefix(6).map { q in
            ["title": s.names[q.symbol] ?? q.symbol, "big": "\(q.lastPrice) \(q.currency)",
             "lines": [["종목", q.symbol], ["시각", q.timestamp]]]
        }
        if rows.isEmpty {
            rows = s.topKR.prefix(6).map { r in
                let rate = r.price.changeRate ?? ""
                let tone = rate.hasPrefix("-") ? "down" : (rate.isEmpty ? "" : "up")
                return ["\(r.rank)", s.names[r.symbol] ?? r.symbol, "\(r.price.lastPrice)  \(rate)", tone]
            }
            details = s.topKR.prefix(6).map { r in
                ["title": s.names[r.symbol] ?? r.symbol, "big": "\(r.price.lastPrice) \(r.currency)",
                 "lines": [["종목", r.symbol], ["등락", r.price.changeRate ?? ""], ["거래량", r.tradingVolume ?? ""]]]
            }
        }
        var p: [String: Any] = ["kind": "stocks", "items": details, "eyebrow": "주식 · " + fmt("HH:mm", Date()), "metrics": metrics,
                                "rows": rows, "empty": s.notice]
        // 주식창(한·미 TOP10)을 열면 유리 상세에 내 S&P500 적립 · TOP10 · 기사와 이디스 해설을 함께 띄운다
        if s.isDualTop10 { p["detail"] = stockDetail(s) }
        return p
    }

    static func stockDetail(_ s: JarvisStockBoard) -> [String: Any] {
        let sav = s.savingsPayload()
        func top(_ list: [StockRank]) -> [[String]] {
            list.prefix(10).map { r in
                let rate = r.price.changeRate.flatMap(Double.init)
                let price = Double(r.price.lastPrice).map { r.currency == "KRW" ? StockSavingsMath.money($0, "KRW") : String(format: "$%.2f", $0) } ?? r.price.lastPrice
                return ["\(r.rank)", s.names[r.symbol] ?? r.symbol, price, StockSavingsMath.pct(rate), (rate ?? 0) >= 0 ? "up" : "down"]
            }
        }
        var kpis: [[String]] = []
        if sav["problem"] == nil || sav["symbol"] != nil {
            kpis = [["모은 날", "\(sav["days"] ?? 0)일", (sav["streak"] as? Int ?? 0) > 1 ? "\(sav["streak"]!)일 연속" : "결제일 기준", ""],
                    ["넣은 돈", sav["invested"] as? String ?? "–", "평균 " + (sav["average"] as? String ?? "–"), ""],
                    ["지금 가치", sav["value"] as? String ?? "–", sav["rate"] as? String ?? "", sav["rateTone"] as? String ?? ""],
                    ["오늘", sav["daily"] as? String ?? "–", "S&P500", (sav["daily"] as? String ?? "").hasPrefix("-") ? "down" : "up"]]
        }
        return ["kind": "stocks", "title": "주식", "when": fmt("M월 d일 HH:mm", Date()),
                "say": sav["say"] as? String ?? (sav["problem"] as? String ?? ""), "kpis": kpis, "savings": sav,
                "kr": top(s.topKR), "us": top(s.topUS), "metric": s.topMetric.label,
                "insights": s.insightsPayload(), "insightsBusy": s.insightsLoading,
                "foot": "토스증권 Open API · 조회 전용 · 해설은 기사 제목 요약이며 투자 권유가 아니에요"]
    }
}

/// "두 번째 일정 확대해 줘" · "마지막 거 자세히" · "원래대로" (창유리 보드가 떠 있을 때만 쓴다)
enum JarvisRoomFocusIntent: Equatable {
    case item(Int)      // 0부터. -1은 마지막
    case clear

    static func parse(_ text: String) -> Self? {
        let t = text.lowercased().filter { !$0.isWhitespace }
        if ["원래대로", "축소", "확대해제", "확대풀어", "확대그만", "전체보여", "다시전체", "제자리"].contains(where: t.contains) {
            return .clear
        }
        guard ["확대", "크게", "자세히", "키워", "열어", "보여", "띄워", "앞으로"].contains(where: t.contains) else { return nil }
        if t.contains("마지막") { return .item(-1) }
        let words = ["첫", "두", "세", "네", "다섯", "여섯", "일곱", "여덟"]
        for (i, w) in words.enumerated().reversed() where t.contains(w + "번째") || t.contains(w + "째") {
            return .item(i)
        }
        if let m = t.range(of: #"([1-8])번(째)?"#, options: .regularExpression),
           let n = Int(t[m].prefix(1)) {
            return .item(n - 1)
        }
        return nil
    }
}
