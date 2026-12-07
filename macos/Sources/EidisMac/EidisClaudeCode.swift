import Foundation

/// 2026-12-07 DECHIVE: "클로드 API는 채팅창에서만." 그 밖의 판단은 Claude Code(구독 로그인 claude -p)로 한다.
/// 한 번 묻고 글로 답을 받는다. 도구는 모두 끄고, API 키류는 환경에서 지워 유료 크레딧을 쓰지 않는다.
enum EidisClaudeCode {
    nonisolated static func ask(_ prompt: String, effort: String = "low", timeout: Double = 300) async -> String? {
        guard let claude = JarvisCarouselRunner.claudeExecutable() else { return nil }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("eidis-claude-code", isDirectory: true)
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        return await withCheckedContinuation { continuation in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: claude)
            p.currentDirectoryURL = work
            p.arguments = ["-p", prompt, "--effort", effort, "--max-turns", "1", "--output-format", "text",
                           "--disallowedTools", "Bash,Read,Write,Edit,Glob,Grep,WebFetch,WebSearch,NotebookEdit,Task",
                           "--no-session-persistence"]
            var env = ProcessInfo.processInfo.environment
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
            let collected = Collected()
            out.fileHandleForReading.readabilityHandler = { handle in collected.append(handle.availableData) }
            p.terminationHandler = { proc in
                out.fileHandleForReading.readabilityHandler = nil
                collected.append(out.fileHandleForReading.readDataToEndOfFile())
                let text = String(decoding: collected.value, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                continuation.resume(returning: proc.terminationStatus == 0 && !text.isEmpty ? text : nil)
            }
            do { try p.run() } catch { continuation.resume(returning: nil); return }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if p.isRunning { p.terminate() } }
        }
    }

    private final class Collected: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        func append(_ chunk: Data) { lock.lock(); data.append(chunk); lock.unlock() }
        var value: Data { lock.lock(); defer { lock.unlock() }; return data }
    }
}
