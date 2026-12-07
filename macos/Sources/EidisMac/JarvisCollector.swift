import Foundation

/// 2026-12-07 DECHIVE: 수집실 — "여기서 맥에서 직접 돌아가는 걸 다 보여줄거야".
/// LETTER 레이더 수집기(36곳)를 이 Mac에서 직접 돌리고, 한 곳 끝날 때마다 방 장면(eidis.collect.event)에 넘긴다.
/// 방은 그 줄을 받아 E가 수집실로 걸어 들어가 한 곳씩 확인하는 모습을 보여준다.
///  - 실행: Resources/run_collect.py → 이어서 sort_review.py (거르기·분배·검수, claude -p 두 번: 분배와 채점을 따로)
///  - 수집 결과: ~/.jarvis-lab/collector/radar (레터 복사본은 읽기만 — GitHub 수집과 파일이 부딪히지 않게)
///  - 기록: ~/.jarvis-lab/collector/last-run.json
///  - 부르기: 말 "수집 시작" · jarvis-mac://collect
@MainActor
final class JarvisCollector {
    static let shared = JarvisCollector()
    private(set) var running = false
    private var process: Process?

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
        NSLog("EIDIS collector: start (%@)", reason)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: python)
        // forget: 시험용 — 지난 기록에서 몇 곳의 항목을 잊어 새 후보처럼 다시 나오게 한다 (jarvis-mac://collect?forget=8)
        p.arguments = ["-u", script.path] + (forget > 0 ? ["--forget", String(forget)] : [])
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
        JarvisRoomScene.Bridge.run("eidis.collect && eidis.collect.event(\(line))")
    }

    private func record(code: Int32, seconds: Double, reason: String, lines: [String]) {
        let finish = lines.last(where: { $0.contains("\"finish\"") }) ?? ""
        let summary: [String: Any] = [
            "at": ISO8601DateFormatter().string(from: Date()), "reason": reason, "exit": Int(code),
            "seconds": (seconds * 10).rounded() / 10, "finish": finish,
        ]
        try? FileManager.default.createDirectory(at: Self.home, withIntermediateDirectories: true)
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
