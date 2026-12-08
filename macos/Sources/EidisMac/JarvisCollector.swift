import Foundation

/// 2026-12-07 DECHIVE: 수집실 — "여기서 맥에서 직접 돌아가는 걸 다 보여줄거야".
/// LETTER 레이더 수집기(36곳)를 이 Mac에서 직접 돌리고, 한 곳 끝날 때마다 방 장면(eidis.collect.event)에 넘긴다.
/// 방은 그 줄을 받아 E가 수집실로 걸어 들어가 한 곳씩 확인하는 모습을 보여준다.
///  - 실행: Resources/run_collect.py → 이어서 sort_review.py (거르기·분배·검수, claude -p 두 번: 분배와 채점을 따로)
///  - 수집 결과: ~/.jarvis-lab/collector/radar (레터 복사본은 읽기만 — GitHub 수집과 파일이 부딪히지 않게)
///  - 기록: ~/.jarvis-lab/collector/last-run.json
///  - 부르기: 말 "수집 시작" · jarvis-mac://collect
///  - 2026-12-08 DECHIVE "기본적으로 하루 두 번 — 자정 12시 그리고 오후 12시": 정해진 시각(00:00 · 12:00)에 스스로 수집실로 간다.
///    시각은 ~/.jarvis-lab/collector/schedule.json {"times": ["00:00","12:00"]}. 맥이 잠들어 놓쳤으면 3시간 안에만 따라잡는다.
///    시각마다 하루 한 번 (schedule-done.json). 일시 정지(~/.jarvis-lab/hold) 중엔 안 돈다.
@MainActor
final class JarvisCollector {
    static let shared = JarvisCollector()
    private(set) var running = false
    private var process: Process?
    /// 2026-12-08 작업실 현황: 지금(또는 마지막) 수집의 진짜 줄들 · 시작한 때. 끝나면 last-events.jsonl에 남긴다.
    private(set) var events: [String] = []
    private(set) var startedAt: Date?
    nonisolated static var eventsFile: URL { home.appendingPathComponent("last-events.jsonl") }
    /// 앱을 다시 켠 뒤에도 마지막 수집을 보여 줄 수 있게 파일에서 읽는다
    func lastEvents() -> [String] {
        if !events.isEmpty { return events }
        let text = (try? String(contentsOf: Self.eventsFile, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").map(String.init).filter { $0.hasPrefix("{") }
    }
    private var ticker: Task<Void, Never>?
    /// 정해진 시각이 되면 부른다 (앱이 방을 띄우고 start를 부른다)
    var onDue: ((String) -> Void)?

    nonisolated static let defaultTimes = ["00:00", "12:00"]
    nonisolated static let catchUp: TimeInterval = 3 * 3600
    nonisolated static var kst: Calendar {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Seoul")!; return c
    }

    nonisolated static func times() -> [String] {
        let url = home.appendingPathComponent("schedule.json")
        guard let d = try? Data(contentsOf: url), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let t = o["times"] as? [String] else { return defaultTimes }
        let ok = t.filter { minutes($0) != nil }
        return ok.isEmpty ? defaultTimes : ok.sorted()
    }

    nonisolated static func minutes(_ hhmm: String) -> Int? {
        let p = hhmm.split(separator: ":").compactMap { Int($0) }
        guard p.count == 2, (0..<24).contains(p[0]), (0..<60).contains(p[1]) else { return nil }
        return p[0] * 60 + p[1]
    }

    /// 지금 돌아야 할 시각 키("2026-12-08 12:00"). 시각이 지났고 3시간 안이고 아직 안 돈 것만.
    nonisolated static func dueSlot(now: Date, times: [String], done: Set<String>) -> String? {
        let cal = kst, day = cal.startOfDay(for: now)
        let f = DateFormatter(); f.calendar = cal; f.timeZone = cal.timeZone; f.dateFormat = "yyyy-MM-dd"
        for t in times {
            guard let m = minutes(t) else { continue }
            let at = day.addingTimeInterval(TimeInterval(m * 60))
            let key = f.string(from: day) + " " + t
            if now >= at, now.timeIntervalSince(at) < catchUp, !done.contains(key) { return key }
        }
        return nil
    }

    /// 다음 수집 시각 ("12:00")
    nonisolated static func nextSlot(now: Date, times: [String]) -> String {
        let c = kst.dateComponents([.hour, .minute], from: now)
        let nowM = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        return times.first { (minutes($0) ?? 0) > nowM } ?? times.first ?? "00:00"
    }

    private var doneURL: URL { Self.home.appendingPathComponent("schedule-done.json") }
    private func doneSet() -> Set<String> {
        guard let d = try? Data(contentsOf: doneURL), let a = try? JSONSerialization.jsonObject(with: d) as? [String] else { return [] }
        return Set(a)
    }

    func startSchedule() {
        guard ticker == nil else { return }
        ticker = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .seconds(30))
            }
        }
        NSLog("EIDIS collector schedule: %@", Self.times().joined(separator: ", "))
    }

    private func tick() {
        guard !running, !EidisHold.active() else { return }
        var done = doneSet()
        guard let key = Self.dueSlot(now: Date(), times: Self.times(), done: done) else { return }
        done.insert(key)   // 시각마다 한 번 — 시작하기 전에 적는다
        try? FileManager.default.createDirectory(at: Self.home, withIntermediateDirectories: true)
        // 2026-12-09: suffix(60)은 ArraySlice라 JSON이 못 받는다 → 00:00 수집 때 예외로 앱이 꺼지고 수집이 안 돌았다. 배열로 바꿔 넘긴다.
        if let d = try? JSONSerialization.data(withJSONObject: Array(Array(done).sorted().suffix(60))) { try? d.write(to: doneURL) }
        onDue?("schedule " + key)
    }

    nonisolated static let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-lab/collector")

    /// "수집 시작", "수집해 줘", "수집기 돌려" — 시간 설정("수집 시간 …")은 아니다
    nonisolated static func isRunRequest(_ text: String) -> Bool {
        let t = text.replacingOccurrences(of: " ", with: "")
        guard t.contains("수집"), !t.contains("시간"), !t.contains("시에") else { return false }
        return t.range(of: #"수집(기|실)?(을|를|로|으로)?(시작|해|돌려|돌리|하자|가자|가|들어가|해줘|부탁)"#, options: .regularExpression) != nil
    }

    private var script: URL? {
        if let bundled = Bundle.main.url(forResource: "run_collect", withExtension: "py") { return bundled }
        let dev = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../tools/collector/run_collect.py").standardizedFileURL
        return FileManager.default.fileExists(atPath: dev.path) ? dev : nil
    }

    private var python: String {
        for p in ["/opt/homebrew/bin/python3", "/usr/local/bin/python3"] where FileManager.default.isExecutableFile(atPath: p) { return p }
        return "/usr/bin/python3"
    }

    /// 수집을 시작한다. 이미 돌고 있으면 false.
    @discardableResult
    func start(reason: String, forget: Int = 0) -> Bool {
        guard !running, let script else {
            if script == nil { NSLog("EIDIS collector: run_collect.py not found") }
            return false
        }
        running = true
        events = []
        startedAt = Date()
        EidisStudio.shared.isOpen = false   // 작업실에 있었으면 장면이 닫고 수집실로 간다
        NSLog("EIDIS collector: start (%@)", reason)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: python)
        // forget: 시험용 — 지난 기록에서 몇 곳의 항목을 잊어 새 후보처럼 다시 나오게 한다 (jarvis-mac://collect?forget=8)
        p.arguments = ["-u", script.path, "--next", Self.nextSlot(now: Date(), times: Self.times())]
            + (forget > 0 ? ["--forget", String(forget)] : [])
        var env = ProcessInfo.processInfo.environment
        env["PYTHONIOENCODING"] = "utf-8"
        env.removeValue(forKey: "GITHUB_TOKEN")
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        let started = Date()
        let reader = LineReader()
        out.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            for line in reader.feed(chunk) {
                Task { @MainActor in JarvisCollector.send(line) }
            }
        }
        err.fileHandleForReading.readabilityHandler = { handle in _ = handle.availableData }
        p.terminationHandler = { proc in
            out.fileHandleForReading.readabilityHandler = nil
            // 끝나는 순간 아직 안 읽은 마지막 줄(finish)이 남아 있을 수 있다
            for line in reader.feed(out.fileHandleForReading.readDataToEndOfFile()) {
                Task { @MainActor in JarvisCollector.send(line) }
            }
            err.fileHandleForReading.readabilityHandler = nil
            let code = proc.terminationStatus
            let lines = reader.all
            let seconds = Date().timeIntervalSince(started)
            Task { @MainActor in
                let shared = JarvisCollector.shared
                shared.running = false
                shared.process = nil
                if !lines.contains(where: { $0.contains(#""event": "finish""#) || $0.contains(#""event":"finish""#) }) {
                    JarvisCollector.send(#"{"event":"fail"}"#)
                }
                // 2026-12-08: 끝나면 정리된 자료를 작업실에 미리 넘긴다 — 수집실 장면이 끝나면 작업실로 넘어간다
                EidisStudio.shared.preload()
                // 2026-12-08: 수집 한 번 = 작업대 한 줄 (AI Update → Knowledge → 레터 → 위키)
                EidisNightChain.openLine(startedAt: started)
                // 2026-12-08 수집이 끝나면 같은 작업실에서 AI Update 작업대 → 끝나면 Knowledge 작업대 (승인 직전까지 · 일시 정지 중엔 안 함)
                //   소식은 빨라야 해서 AI Update가 먼저. 화면은 같은 다섯 칸이고 위 띠 제목만 바뀐다.
                if !EidisHold.active() {
                    let knowledge: @MainActor () -> Void = {
                        if !EidisHold.active(), EidisKnowledgeDesk.shared.start(reason: "after collect") {
                            JarvisRoomScene.Bridge.run("eidis.studio && eidis.studio.view && eidis.studio.view(\"live\")")
                        }
                    }
                    if EidisAIUpdateDesk.shared.start(reason: "after collect", then: knowledge) {
                        JarvisRoomScene.Bridge.run("eidis.studio && eidis.studio.view && eidis.studio.view(\"live\")")
                    } else {
                        knowledge()
                    }
                }
                NSLog("EIDIS collector: exit %d in %.1fs (%d lines)", code, seconds, lines.count)
                shared.record(code: code, seconds: seconds, reason: reason, lines: lines)
            }
        }
        do {
            try p.run()
            process = p
        } catch {
            running = false
            NSLog("EIDIS collector: launch failed %@", error.localizedDescription)
            return false
        }
        return true
    }

    private static func send(_ line: String) {
        shared.events.append(line)
        EidisMonologue.shared.feed(line)   // 2026-12-08 이디스 혼잣말 (큰 단계마다 한 줄 · ElevenLabs)
        JarvisRoomScene.Bridge.run("eidis.collect && eidis.collect.event(\(line))")
    }

    private func record(code: Int32, seconds: Double, reason: String, lines: [String]) {
        let finish = lines.last(where: { $0.contains("\"finish\"") }) ?? ""
        let summary: [String: Any] = [
            "at": ISO8601DateFormatter().string(from: Date()), "reason": reason, "exit": Int(code),
            "seconds": (seconds * 10).rounded() / 10, "finish": finish,
        ]
        try? FileManager.default.createDirectory(at: Self.home, withIntermediateDirectories: true)
        try? (events.joined(separator: "\n") + "\n").write(to: Self.eventsFile, atomically: true, encoding: .utf8)
        if let data = try? JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted]) {
            try? data.write(to: Self.home.appendingPathComponent("last-run.json"))
        }
    }
}

/// 수집기 출력에서 한 줄(JSON)씩 떼어 낸다 (파이프 읽기는 다른 스레드에서 온다)
private final class LineReader: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    private var lines: [String] = []
    var all: [String] { lock.lock(); defer { lock.unlock() }; return lines }
    func feed(_ chunk: Data) -> [String] {
        lock.lock(); defer { lock.unlock() }
        buffer.append(chunk)
        var out: [String] = []
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = String(decoding: buffer[buffer.startIndex..<nl], as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex...nl)
            if line.hasPrefix("{") { out.append(line) }
        }
        lines += out
        return out
    }
}
