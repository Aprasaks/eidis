import CryptoKit
import Foundation

/// Threads 글 길이 검수 (2026-11-30: 573자·1162자 글이 승인돼 09시 게시가 실패한 뒤 추가).
///
/// 세 겹으로 막는다.
/// 1) 제작: Claude가 threads.txt를 쓴 직후 이디스가 직접 글자 수를 센다. 넘으면 줄이기 루프(최대 3번)를 돌려
///    승인 전에 고친다. Claude는 글자 수를 셀 수 없어서 "480자 이내" 규칙만으로는 지켜지지 않았다.
/// 2) 게시 전: 이미 승인됐는데 너무 긴 글은 미리 줄인 글(threads-fix.json)을 만들어 폰 승인 탭에 올린다.
///    원래 승인(인스타 슬라이드·캡션 digest)은 건드리지 않고, 줄인 Threads 글만 따로 승인받는다.
/// 2026-12-08: 2)·3)(게시 전 줄인 글 승인·게시)은 게시 코드와 함께 지웠다. 남은 건 1) 제작 때 글자 수 검수뿐.
enum JarvisThreadsLength {
    static let limit = 500      // Threads API 한도
    static let target = 460     // 줄일 때 목표 (여유)

    /// 보수적으로 유니코드 스칼라 수로 센다 (화면 글자 수보다 같거나 크다).
    static func count(_ text: String) -> Int {
        text.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count
    }

    static func fits(_ text: String) -> Bool {
        let n = count(text)
        return n > 0 && n <= limit
    }
}

enum JarvisThreadsShortener {
    /// Claude Code CLI(구독, API 키 제거)로 사실은 그대로 두고 줄인다. 매번 실제 글자 수를 다시 알려 주며 최대 3번.
    static func shorten(_ original: String, log: @escaping @MainActor (String) -> Void) async -> String? {
        var current = original.trimmingCharacters(in: .whitespacesAndNewlines)
        // 모델은 글자 수를 못 세지만 단어 수는 잘 지킨다 → 단어 예산으로 지시하고, 결과는 이디스가 직접 센다.
        var words = 65
        for attempt in 1...3 {
            let n = JarvisThreadsLength.count(current)
            let prompt = """
            Rewrite this Threads post in at most \(words) words total (hard limit: \(JarvisThreadsLength.target - 20) characters). The current post is \(n) characters, too long.
            Shape: one curious first sentence, a blank line, 2-3 short sentences, a blank line, then one question to the reader.
            Use only facts already in the post. Do not add any new fact, number, name or date. Keep every caveat attached to a number or claim (like "about", "including fragments", "as he thought"); drop a whole claim rather than its caveat. English plain text. No markdown, hashtags, URLs or emoji.
            Reply with the rewritten post only. No title, no quotes, no notes.

            POST:
            \(current)
            """
            guard let reply = await runClaude(prompt) else {
                await log("✂️ Threads 줄이기 \(attempt)차 실패 · Claude 응답 없음")
                continue
            }
            let text = clean(reply)
            let m = JarvisThreadsLength.count(text)
            await log("✂️ Threads 줄이기 \(attempt)차 · \(n)자 → \(m)자")
            if m >= 120 && m <= JarvisThreadsLength.limit - 10 { return text }
            words = max(35, Int(Double(words) * Double(JarvisThreadsLength.target - 40) / Double(max(m, 1))))
        }
        return nil
    }

    private static func clean(_ reply: String) -> String {
        var lines = reply.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        if let first = lines.first?.trimmingCharacters(in: .whitespaces), first.uppercased().hasPrefix("POST:") {
            lines.removeFirst()
        }
        var text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count > 2, text.hasPrefix("\""), text.hasSuffix("\"") { text = String(text.dropFirst().dropLast()) }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func runClaude(_ prompt: String) async -> String? {
        guard let claude = JarvisCarouselRunner.claudeExecutable() else { return nil }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("eidis-threads-fix", isDirectory: true)
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        return await withCheckedContinuation { continuation in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: claude)
            p.currentDirectoryURL = work
            p.arguments = ["-p", prompt, "--effort", "low", "--max-turns", "1", "--output-format", "text",
                           "--disallowedTools", "Bash,Read,Write,Edit,Glob,Grep,WebFetch,WebSearch,NotebookEdit,Task",
                           "--no-session-persistence"]
            var env = ProcessInfo.processInfo.environment
            // 유료 API 크레딧을 쓰지 않도록 키류를 지운다 (구독 로그인으로만 실행).
            for key in Array(env.keys) where ["ANTHROPIC_API_KEY", "OPENAI", "SANITY", "VERCEL", "GEMINI",
                                              "ELEVENLABS", "META", "TOKEN", "SECRET"].contains(where: { key.uppercased().contains($0) }) {
                env.removeValue(forKey: key)
            }
            env["PATH"] = [URL(fileURLWithPath: claude).deletingLastPathComponent().path,
                           "/opt/homebrew/bin", "/usr/bin", "/bin", env["PATH"] ?? ""].joined(separator: ":")
            env["NO_COLOR"] = "1"
            p.environment = env
            p.standardInput = FileHandle.nullDevice
            let out = Pipe()
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            let collected = LockedData()
            out.fileHandleForReading.readabilityHandler = { handle in collected.append(handle.availableData) }
            p.terminationHandler = { proc in
                out.fileHandleForReading.readabilityHandler = nil
                collected.append(out.fileHandleForReading.readDataToEndOfFile())
                let text = String(decoding: collected.value, as: UTF8.self)
                continuation.resume(returning: proc.terminationStatus == 0 && !text.isEmpty ? text : nil)
            }
            do { try p.run() } catch { continuation.resume(returning: nil); return }
            DispatchQueue.global().asyncAfter(deadline: .now() + 180) { if p.isRunning { p.terminate() } }
        }
    }

    private final class LockedData: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        func append(_ chunk: Data) { lock.lock(); data.append(chunk); lock.unlock() }
        var value: Data { lock.lock(); defer { lock.unlock() }; return data }
    }
}
