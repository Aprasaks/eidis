import Foundation

/// Codex 사용 한도 (2026-12-05 DECHIVE: "코덱스 토큰 다 떨어졌네").
/// ① Knowledge · ② 위키 초안은 Codex로 쓴다. 한도에 걸린 밤에 그냥 돌리면 시작하자마자 실패하고,
/// Knowledge는 하루 한 번 잠금이 걸려 그날은 다시 못 한다. 그래서:
/// - 00:03~00:09에 한 번 Codex에 짧게 물어본다(probe). "usage limit … try again at Dec 6th, 2026 2:53 AM"이면 그 시각을 적어 둔다.
/// - 한도가 풀리는 시각이 05:00 전이면 ①·②를 그 뒤로 미룬다 (풀린 시각 + 5분부터 ① 1시간 → ②). 그 사이 레터·SNS 등은 먼저 돈다.
/// - 05:00 뒤에 풀리면 그날 ①·②는 건너뛴다. 어느 쪽이든 "다시 하기"·수리공을 부르지 않는다 (고칠 게 아니라 기다릴 일).
enum EidisCodexLimit {
    nonisolated static let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-lab/workroom/codex-limit.json")
    nonisolated static let codexKeys = ["Knowledge", "위키 초안"]
    private static let seoul = TimeZone(identifier: "Asia/Seoul")!

    /// 적어 둔 "풀리는 시각" (이미 지났어도) — 그 밤의 순서를 정하는 데 쓴다
    nonisolated static func storedUntil() -> Date? {
        guard let data = try? Data(contentsOf: file),
              let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let t = j["until"] as? Double else { return nil }
        return Date(timeIntervalSince1970: t)
    }

    /// 한도가 풀리는 시각 (아직 안 풀렸을 때만)
    nonisolated static func until(now: Date = Date()) -> Date? {
        storedUntil().flatMap { $0 > now ? $0 : nil }
    }

    nonisolated static func active(now: Date = Date()) -> Bool { until(now: now) != nil }

    private nonisolated static func tonight(_ now: Date) -> (minute: Int, sameDay: Bool)? {
        guard let u = storedUntil() else { return nil }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = seoul
        return (cal.component(.hour, from: u) * 60 + cal.component(.minute, from: u) + 5, cal.isDate(u, inSameDayAs: now))
    }

    /// 오늘 밤 ①을 시작할 분(하루 중). 한도가 오늘 05:00 전에 풀리면 풀린 시각 + 5분 (풀린 뒤에도 그 밤엔 그대로), 아니면 nil.
    nonisolated static func startMinute(now: Date = Date()) -> Int? {
        guard let t = tonight(now), t.sameDay, t.minute > 10, t.minute < 5 * 60 else { return nil }
        return t.minute
    }

    /// 오늘 밤 ①·②를 건너뛰나: 아직 한도에 걸려 있고 05:00 전에는 안 풀린다
    nonisolated static func skipTonight(now: Date = Date()) -> Bool {
        guard active(now: now), let t = tonight(now) else { return false }
        return !t.sameDay || t.minute >= 5 * 60
    }

    nonisolated static func record(until: Date?, raw: String) {
        var j: [String: Any] = ["checkedAt": Date().timeIntervalSince1970, "raw": String(raw.prefix(300))]
        if let until { j["until"] = until.timeIntervalSince1970 }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: j, options: [.prettyPrinted]) { try? data.write(to: file, options: .atomic) }
    }

    /// "try again at Dec 6th, 2026 2:53 AM" → 날짜 (맥의 시간대 기준으로 찍힌다)
    nonisolated static func parse(_ text: String) -> Date? {
        guard text.contains("usage limit"),
              let r = text.range(of: #"try again at ([A-Z][a-z]{2}) (\d{1,2})(?:st|nd|rd|th)?, (\d{4}) (\d{1,2}):(\d{2}) ?(AM|PM)"#, options: .regularExpression) else { return nil }
        let s = String(text[r]).replacingOccurrences(of: "try again at ", with: "")
            .replacingOccurrences(of: #"(\d)(st|nd|rd|th),"#, with: "$1,", options: .regularExpression)
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = .current
        f.dateFormat = "MMM d, yyyy h:mm a"
        return f.date(from: s)
    }

    /// Codex에 아주 짧게 물어 한도를 확인한다 (하루 한 번, 밤 사슬 직전).
    nonisolated static func probe() async {
        let codex = "/opt/homebrew/bin/codex"
        guard FileManager.default.isExecutableFile(atPath: codex) else { return }
        let out: String = await withCheckedContinuation { continuation in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: codex)
            p.arguments = ["-a", "never", "exec", "--skip-git-repo-check", "-m", "gpt-5.6-terra", "Reply with just: ok"]
            p.currentDirectoryURL = FileManager.default.temporaryDirectory
            let pipe = Pipe()
            p.standardOutput = pipe; p.standardError = pipe; p.standardInput = FileHandle.nullDevice
            do { try p.run() } catch { continuation.resume(returning: ""); return }
            DispatchQueue.global().asyncAfter(deadline: .now() + 90) { if p.isRunning { p.terminate() } }
            DispatchQueue.global().async {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                continuation.resume(returning: String(decoding: data, as: UTF8.self))
            }
        }
        let until = parse(out)
        // 한도 문구는 있는데 시각을 못 읽었거나, 아무 답도 못 받았으면 적어 둔 것을 그대로 둔다 (한도를 잘못 지우지 않게)
        // 2026-12-06: 결제 실패 같은 오류에도 "tokens used"의 "ok"가 들어 있어 한도를 지워 버렸다 → 답 줄이 정확히 "ok"일 때만 풀린 걸로 본다
        let okReply = out.split(whereSeparator: \.isNewline).contains { $0.trimmingCharacters(in: .whitespaces).lowercased() == "ok" }
        if until == nil, out.contains("usage limit") || !okReply { return }
        record(until: until, raw: until == nil ? "ok" : out)
        NSLog("EIDIS Codex limit probe: %@", until.map { "limited until \($0)" } ?? "ok")
    }
}
