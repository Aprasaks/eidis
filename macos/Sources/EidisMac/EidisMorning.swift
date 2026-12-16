import AppKit
import AVFoundation
import Foundation
import IOKit.pwr_mgt
import SwiftUI

/// 2026-12-14 DECHIVE 아침 알람 · 아침 브리핑.
///
/// - 05:30 브리핑 준비: 뉴스 RSS(SBS·MBC·경향·뉴시스) + 군산 오늘 날씨(Open-Meteo) + 이디스 소식(승인 몇 개).
///   뉴스 고르기·말로 쓰기는 Claude API(Max 플랜 매달 $100 크레딧, EidisClaudeChat과 같은 장부) — DECHIVE 지정.
///   연합뉴스는 RSS에 "AI 학습 및 활용 금지"가 붙어 있어 쓰지 않는다. 주식은 넣지 않는다.
/// - 06:00 맥 알람: 방 화면 위에 "일어나세요, 주인님 · 6시에요" 창 + 저장된 루나 목소리(~/.jarvis-lab/alarm/luna_0600.caf).
///   2026-12-16 DECHIVE "폰 알림과 상관없이 6시에 딱 한 번만": 소리는 하루 한 번(다시 켜져도 또 울리지 않음).
///   창은 "확인"을 누를 때까지 남는다 (12:00이 지나면 조용히 닫는다).
/// - 창의 "확인"(또는 "일어났어 / 응 / 알아…") → 창 닫기 → 폰 예비 알람 취소(조용한 푸시) → "아침 브리핑 시작할게요" → 브리핑.
/// - 화면(방 그림)은 바꾸지 않는다 (DECHIVE 12-14).
@MainActor
final class EidisMorning {
    static let shared = EidisMorning()

    nonisolated static let prepareMinute = 5 * 60 + 30
    nonisolated static let alarmMinute = 6 * 60
    /// 06:00~06:27 사이에 맥이 켜져 있으면 한 번 울린다 (그 뒤에 켜지면 울리지 않는다)
    nonisolated static let lastRingMinute = 6 * 60 + 27
    /// 확인을 안 눌러도 창은 이때 닫는다 (아침 브리핑은 아침에만)
    nonisolated static let closeMinute = 12 * 60
    nonisolated static let phoneBackupMinute = 6 * 60 + 30
    nonisolated static let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-lab/morning")
    nonisolated static let alarmSound = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".jarvis-lab/alarm/luna_0600.caf")
    nonisolated static let alarmLine = "주인님 6시에요. 일어나실 시간이에요."

    /// 방 띄우기 · 듣기 · 브리핑 말하기 (JarvisAppLifecycle이 JarvisFullscreenOverlay에 잇는다)
    var showRoom: (() -> Void)?
    var listen: (() -> Void)?
    var stopListening: (() -> Void)?
    var speak: (([String]) -> Void)?

    private(set) var ringing = false
    private var rings = 0
    private var lastRingAt: Date?
    private var player: AVAudioPlayer?
    private var preparing = false
    private var timer: Task<Void, Never>?
    private var modal: NSPanel?
    private var savedVolume: Int?
    private var displayAssertion: IOPMAssertionID = 0

    // MARK: 시계

    func start() {
        guard timer == nil else { return }
        timer = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
            }
        }
        NSLog("EIDIS morning: 05:30 briefing · 06:00 alarm once · confirm button → briefing")
    }

    nonisolated static func minutes(_ date: Date = Date()) -> Int {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let c = cal.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    nonisolated static func dayKey(_ date: Date = Date()) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Seoul"); f.dateFormat = "yyyyMMdd"
        return f.string(from: date)
    }

    private var answeredKey: String { "eidis.morning.answered." + Self.dayKey() }
    private var gaveUpKey: String { "eidis.morning.gaveUp." + Self.dayKey() }
    private var rangKey: String { "eidis.morning.rang." + Self.dayKey() }
    var answeredToday: Bool { UserDefaults.standard.bool(forKey: answeredKey) }

    private func tick() async {
        let m = Self.minutes()
        if (Self.prepareMinute..<Self.lastRingMinute).contains(m), !preparing, Self.loadBriefing() == nil {
            await prepare()
        }
        guard !answeredToday, !UserDefaults.standard.bool(forKey: gaveUpKey) else { return }
        // 딱 한 번: 오늘 울렸으면(앱을 다시 켜도) 다시 울리지 않는다
        if (Self.alarmMinute..<Self.lastRingMinute).contains(m), !UserDefaults.standard.bool(forKey: rangKey) {
            ring()
        } else if m >= Self.closeMinute, ringing {
            giveUp()
        }
    }

    // MARK: 알람

    /// jarvis-mac://morning?do=ring 으로도 부른다 (시험)
    func ring() {
        UserDefaults.standard.set(true, forKey: rangKey)
        ringing = true
        rings += 1
        lastRingAt = Date()
        wakeDisplay()
        raiseVolume()
        showRoom?()
        showModal()
        stopListening?()          // 알람 소리를 받아 적지 않게
        player?.stop()
        if let p = try? AVAudioPlayer(contentsOf: Self.alarmSound) {
            p.volume = 0.8
            p.prepareToPlay(); p.play(); player = p
            NSLog("EIDIS morning: ring #\(rings) · luna_0600")
        } else {
            // 저장된 소리 파일이 없으면 같은 말을 이디스 목소리로
            speak?([Self.alarmLine])
            NSLog("EIDIS morning: ring #\(rings) · alarm file missing, spoke line")
        }
        let started = lastRingAt
        Task { [weak self] in
            // 소리가 끝나면 소리 크기만 되돌린다. 창은 확인을 누를 때까지 남는다 (다시 울리지 않음).
            for _ in 0..<60 {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, self.ringing, self.lastRingAt == started else { return }
                if self.player?.isPlaying != true { break }
            }
            guard let self, self.ringing, self.lastRingAt == started else { return }
            self.player = nil
            self.restoreVolume()
        }
    }

    /// 말("일어났어")이나 창의 단추로 깼을 때
    func answered(how: String) {
        guard ringing || !answeredToday else { return }
        UserDefaults.standard.set(true, forKey: answeredKey)
        let firstRing = lastRingAt
        stopRinging()
        log(["event": "awake", "how": how, "rings": rings, "at": ISO8601DateFormatter().string(from: Date()),
             "firstRingAgoSec": firstRing.map { Int(Date().timeIntervalSince($0)) } ?? -1])
        // 폰 06:30 예비 알람 취소 (조용한 푸시 · 폰이 못 받으면 예비 알람이 울린다 = 안전한 쪽)
        let day = Self.dayKey()
        Task { let r = await JarvisPushNotifier.shared.sendCancelMorningBackup(day: day); NSLog("EIDIS morning: cancel phone backup · \(r)") }
        Task { [weak self] in
            guard let self else { return }
            var briefing = Self.loadBriefing()
            if briefing == nil { await self.prepare(); briefing = Self.loadBriefing() }
            var lines = ["아침 브리핑 시작할게요."]
            lines += briefing?.lines ?? ["오늘 브리핑은 준비하지 못했어요. 미안해요, 주인님."]
            self.speak?(lines)
        }
    }

    private func giveUp() {
        UserDefaults.standard.set(true, forKey: gaveUpKey)
        log(["event": "noAnswer", "rings": rings, "at": ISO8601DateFormatter().string(from: Date())])
        NSLog("EIDIS morning: not confirmed by 12:00 · closing the alarm window")
        stopRinging()
    }

    private func stopRinging() {
        ringing = false
        player?.stop(); player = nil
        closeModal()
        restoreVolume()
        if displayAssertion != 0 { IOPMAssertionRelease(displayAssertion); displayAssertion = 0 }
    }

    /// "일어났어", "응", "알아" … (알람 말 "일어나실 시간"은 대답이 아니다)
    nonisolated static func isAwakeAnswer(_ raw: String) -> Bool {
        let s = raw.lowercased().filter { !$0.isWhitespace && !".,!?~…".contains($0) }
        guard !s.isEmpty, s.count <= 30 else { return false }
        if s.contains("일어나실") || s.contains("일어나세요") || s.contains("6시에요") { return false }
        let words = ["일어났", "일어났어", "일어날게", "일어났다", "깼어", "깼다", "깼어요", "깨어있", "일어나있",
                     "알았어", "알았다", "알겠어", "알아", "알아요", "알겠습니다", "응", "어", "네", "넹", "예", "그래", "오케이", "ok", "okay",
                     "기상", "일어남", "굿모닝", "좋은아침"]
        if words.contains(s) { return true }
        return ["일어났", "깼어", "깼다", "깼어요", "알았어", "알겠어", "일어날게", "일어나있", "깨어있"].contains { s.contains($0) }
    }

    // MARK: 화면 깨우기 · 소리 크기

    private func wakeDisplay() {
        var id: IOPMAssertionID = 0
        IOPMAssertionDeclareUserActivity("EIDIS morning alarm" as CFString, kIOPMUserActiveLocal, &id)
        if displayAssertion == 0 {
            IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                        IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                        "EIDIS morning alarm" as CFString, &displayAssertion)
        }
    }

    /// 알람 동안 소리가 너무 작거나 꺼져 있으면 50으로 올렸다가, 끝나면 되돌린다.
    private func raiseVolume() {
        guard savedVolume == nil else { return }
        let now = Self.osascript("output volume of (get volume settings) & \",\" & output muted of (get volume settings)")
        let parts = now.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let level = Int(parts.first ?? "") else { return }
        let muted = parts.count > 1 && parts[1] == "true"
        guard level < 50 || muted else { return }
        savedVolume = muted ? -level - 1 : level
        _ = Self.osascript("set volume output volume 50 without output muted")
    }

    private func restoreVolume() {
        guard let saved = savedVolume else { return }
        savedVolume = nil
        if saved < 0 { _ = Self.osascript("set volume output volume \(-saved - 1) with output muted") }
        else { _ = Self.osascript("set volume output volume \(saved)") }
    }

    nonisolated private static func osascript(_ script: String) -> String {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript"); p.arguments = ["-e", script]
        let out = Pipe(); p.standardOutput = out; p.standardError = Pipe()
        do { try p.run() } catch { return "" }
        p.waitUntilExit()
        return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: 모달

    private func showModal() {
        guard modal == nil, let screen = NSScreen.main else { return }
        let size = NSSize(width: 560, height: 300)
        let frame = NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.midY - size.height / 2,
                           width: size.width, height: size.height)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = NSHostingView(rootView: EidisMorningModalView { [weak self] in self?.answered(how: "button") })
        panel.orderFrontRegardless()
        modal = panel
    }

    private func closeModal() {
        modal?.orderOut(nil)
        modal = nil
    }

    // MARK: 브리핑 준비

    struct Briefing: Codable {
        let day: String
        let made: String
        let weather: String
        let news: [String]
        let sources: [String]
        let eidis: String
        let model: String
        var lines: [String] {
            var out = ["좋은 아침이에요, 주인님.", weather]
            if !news.isEmpty { out.append("오늘 아침 뉴스예요."); out += news }
            if !eidis.isEmpty { out.append(eidis) }
            out.append("더 궁금한 거 있으시면 말씀하세요.")
            return out
        }
    }

    nonisolated static func briefingFile(_ day: String = dayKey()) -> URL { dir.appendingPathComponent(day + ".json") }

    nonisolated static func loadBriefing(_ day: String = dayKey()) -> Briefing? {
        guard let data = try? Data(contentsOf: briefingFile(day)) else { return nil }
        return try? JSONDecoder().decode(Briefing.self, from: data)
    }

    /// jarvis-mac://morning?do=prepare 로도 부른다 (시험 · 오늘 파일을 새로 만든다)
    func prepare() async {
        guard !preparing else { return }
        preparing = true
        defer { preparing = false }
        let day = Self.dayKey()
        async let weather = Self.gunsanWeather()
        async let items = EidisMorningNews.fetchAll()
        let eidis = Self.eidisNews()
        let (w, list) = await (weather, items)
        var news: [String] = []
        var sources: [String] = []
        var model = "none"
        if let picked = await EidisMorningNews.pick(list) {
            news = picked.lines; sources = picked.links; model = picked.model
        } else if !list.isEmpty {
            // API가 안 되면 제목만 (언론사를 섞어 최신 5개)
            let top = EidisMorningNews.fallback(list)
            news = top.map { "\($0.source) 소식이에요. \($0.title)" }; sources = top.map(\.link); model = "fallback-titles"
        }
        let b = Briefing(day: day, made: ISO8601DateFormatter().string(from: Date()),
                         weather: w ?? "군산 날씨는 지금 가져오지 못했어요.",
                         news: news.isEmpty ? ["오늘 아침 뉴스는 가져오지 못했어요."] : news,
                         sources: sources, eidis: eidis, model: model)
        try? FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let data = try? enc.encode(b) { try? data.write(to: Self.briefingFile(day), options: .atomic) }
        log(["event": "prepared", "day": day, "news": news.count, "fetched": list.count, "model": model])
        NSLog("EIDIS morning: briefing ready · \(news.count) news · \(model)")
    }

    /// 이디스 소식은 짧게: 승인 기다리는 것 몇 개 + 만들다 실패한 것 (DECHIVE "간단한게 몇개 승인 이런것들만")
    func eidisNewsLine() -> String { Self.eidisNews() }

    private static func eidisNews() -> String {
        let knowledge = JarvisWikiNightShift.knowledgeWaitingCount()
        let wiki = JarvisWikiApprovals.waitingCount()
        let failed = JarvisWikiApprovals.failedCount()
        var parts: [String] = []
        if knowledge > 0 { parts.append("Knowledge \(knowledge)편") }
        if wiki > 0 { parts.append("위키 \(wiki)편") }
        var line = parts.isEmpty ? "이디스 소식은, 승인 기다리는 건 없어요."
            : "이디스 소식은, 승인 기다리는 게 " + parts.joined(separator: ", ") + " 있어요."
        if failed > 0 { line += " 만들다 실패한 것도 \(failed)건 있어요." }
        return line
    }

    nonisolated static func gunsanWeather() async -> String? {
        var u = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        u.queryItems = [.init(name: "latitude", value: "35.9675"), .init(name: "longitude", value: "126.7369"),
                        .init(name: "timezone", value: "Asia/Seoul"), .init(name: "forecast_days", value: "1"),
                        .init(name: "current", value: "temperature_2m,weather_code"),
                        .init(name: "daily", value: "temperature_2m_max,temperature_2m_min,precipitation_probability_max,weather_code")]
        guard let url = u.url, let (data, resp) = try? await URLSession.shared.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let cur = o["current"] as? [String: Any], let daily = o["daily"] as? [String: Any] else { return nil }
        func first(_ k: String) -> Double? { (daily[k] as? [Any])?.first as? Double ?? ((daily[k] as? [Any])?.first as? Int).map(Double.init) }
        func deg(_ v: Double?) -> String { v.map { "\(Int($0.rounded()))도" } ?? "확인 안 됨" }
        let now = cur["temperature_2m"] as? Double
        let code = (daily["weather_code"] as? [Any])?.first as? Int ?? cur["weather_code"] as? Int
        var s = "군산 오늘 날씨는 \(Self.ieyo(WeatherPayload.description(code))). 지금 \(deg(now)), 최저 \(deg(first("temperature_2m_min"))), 최고 \(deg(first("temperature_2m_max")))."
        if let rain = first("precipitation_probability_max") {
            s += rain >= 50 ? " 비나 눈 올 확률이 \(Int(rain))%라 우산 챙기세요." : " 비 올 확률은 \(Int(rain))%예요."
        }
        return s
    }

    /// "맑음이에요" · "이슬비예요" (받침 따라)
    nonisolated static func ieyo(_ word: String) -> String {
        guard let last = word.unicodeScalars.last, (0xAC00...0xD7A3).contains(last.value) else { return word + "이에요" }
        return (last.value - 0xAC00) % 28 == 0 ? word + "예요" : word + "이에요"
    }

    // MARK: 기록

    private func log(_ object: [String: Any]) {
        try? FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true)
        let file = Self.dir.appendingPathComponent("log.jsonl")
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return }
        if let h = try? FileHandle(forWritingTo: file) { h.seekToEndOfFile(); h.write(data + Data("\n".utf8)); try? h.close() }
        else { try? (data + Data("\n".utf8)).write(to: file) }
    }
}

private extension Double { var float: Float { Float(self) } }

/// 방 화면 위 가운데에 뜨는 "일어나세요" 창
struct EidisMorningModalView: View {
    let awake: () -> Void
    var body: some View {
        VStack(spacing: 14) {
            Text("일어나세요, 주인님")
                .font(.eidis(size: 38, weight: .semibold))
                .foregroundStyle(.white)
            Text("6시에요")
                .font(.eidis(size: 64, weight: .light, design: .rounded))
                .foregroundStyle(.white.opacity(0.95))
            Text("확인을 누르면 아침 브리핑을 시작해요")
                .font(.eidis(size: 16))
                .foregroundStyle(.white.opacity(0.7))
            Button(action: awake) {
                Text("확인").font(.eidis(size: 17, weight: .medium))
                    .padding(.horizontal, 26).padding(.vertical, 9)
                    .background(Capsule().fill(Color.white.opacity(0.18)))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
        .frame(width: 560, height: 300)
        .background(RoundedRectangle(cornerRadius: 28).fill(.ultraThinMaterial).environment(\.colorScheme, .dark))
        .overlay(RoundedRectangle(cornerRadius: 28).stroke(Color.white.opacity(0.25), lineWidth: 1))
    }
}
