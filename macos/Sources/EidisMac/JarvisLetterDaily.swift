import Foundation

/// DECHIVE LETTER 일일 자동 편집 (2026-12-02 DECHIVE 합의, 모두 KST).
///
/// - 2026-12-04 밤 사슬: 12-08부터 AI Update·Knowledge 작업대 다음, 위키보다 먼저 하루 한 번 (00:10~09:00, 마감 없음).
/// - 전용 클론 ~/.jarvis-lab/letter/DECHIVE-LETTER 를 origin/main으로 맞춘 뒤
///   automation/local/run-daily.sh 실행 → Claude가 automation/DAILY_EDITOR.md대로
///   기사 3~5편(실제 사진 + 모자라면 Codex 보충 이미지)을 초안으로 쓰고 main에 푸시 (공개 안 됨).
///   DECHIVE가 아이폰에서 승인한 초안만 JarvisLetterPhone이 게시한다.
/// - 발행호·이메일 발송은 하지 않는다. DECHIVE가 요청할 때만 따로 한다.
/// - 잘 끝나면 따로 울리지 않고 06:00 아침 알람에 레터 초안 수가 들어간다. 실패만 바로 알린다. 실패해도 그날 다시 돌리지 않는다(앱 재시작으로 끊긴 경우만 한 번 더).
/// - 기록: ~/.jarvis-lab/letter/runs/<날짜>.json · 로그: ~/.jarvis-lab/letter/logs/<날짜>.log
@MainActor
final class JarvisLetterDaily {
    static let shared = JarvisLetterDaily()

    nonisolated static let window = EidisNightChain.chainWindow
    nonisolated static let timeLimit: TimeInterval = 100 * 60
    /// 시작 직후(2분 안) 실패 = 네트워크가 아직 없거나 git이 막힌 경우. 15분 뒤 다시, 하루 최대 8번 더.
    nonisolated static let quickFailure: TimeInterval = 120
    nonisolated static let retryDelay: TimeInterval = 15 * 60
    nonisolated static let quickRetries = 8
    nonisolated static let repoURL = "https://github.com/Aprasaks/DECHIVE-LETTER.git"
    nonisolated static let home = FileManager.default.homeDirectoryForCurrentUser
    nonisolated static let lab = home.appendingPathComponent(".jarvis-lab/letter")
    nonisolated static let work = lab.appendingPathComponent("DECHIVE-LETTER")
    nonisolated static let runs = lab.appendingPathComponent("runs")
    nonisolated static let logs = lab.appendingPathComponent("logs")

    private(set) var running = false
    private var loop: Task<Void, Never>?
    private var process: Process?
    private var watchdog: Task<Void, Never>?

    func start() {
        guard loop == nil else { return }
        recoverInterrupted()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
        NSLog("EIDIS LETTER daily editor active (night chain step 4, KST 00:10-06:00, once a day)")
    }

    private func tick() {
        // 밤 사슬: AI Update·Knowledge 작업대 다음, 위키보다 먼저 (EidisNightChain)
        guard EidisNightChain.mayStart(.letter), !running else { return }
        // 2026-12-08 AI Update 작업대도 레터 저장소에 초안을 올린다 → 끝날 때까지 기다린다 (같은 저장소를 동시에 만지지 않게)
        guard !EidisAIUpdateDesk.shared.running else { return }
        guard !JarvisCarouselRunner.shared.isRunning, !JarvisWikiNightShift.shared.drafting else { return }
        let day = JarvisWikiNightShift.dayKey()
        let record = Self.record(day)
        let state = record["state"] as? String
        let attempts = record["attempts"] as? Int ?? 0
        // 네트워크·git 오류로 바로 끝난 날은 15분마다 다시 시도한다 (06:00까지, 최대 Self.quickRetries번)
        let retryDue = state == "retry" && attempts < Self.quickRetries + 1
            && Date().timeIntervalSince1970 >= (record["retryAt"] as? Double ?? 0)
        guard state == nil || (state == "interrupted" && attempts < 2) || retryDue else { return }
        launch(day: day, attempts: attempts + 1)
    }

    // MARK: 기록

    nonisolated static func recordURL(_ day: String) -> URL { runs.appendingPathComponent(day + ".json") }
    nonisolated static func streamURL(_ day: String) -> URL { logs.appendingPathComponent(day + "-stream.jsonl") }

    nonisolated static func record(_ day: String) -> [String: Any] {
        guard let data = try? Data(contentsOf: recordURL(day)),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }

    nonisolated static func updateRecord(_ day: String, _ values: [String: Any]) {
        var current = record(day)
        for (key, value) in values { current[key] = value }
        try? FileManager.default.createDirectory(at: runs, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if let data = try? JSONSerialization.data(withJSONObject: current, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: recordURL(day))
        }
    }

    /// 앱이 편집 도중 재시작되면 Claude도 같이 끝난다. "running"은 끊긴 것으로 표시하고 한 번 더 기회를 준다.
    private func recoverInterrupted() {
        let day = JarvisWikiNightShift.dayKey()
        if Self.record(day)["state"] as? String == "running" {
            Self.updateRecord(day, ["state": "interrupted"])
        }
    }

    // MARK: 실행

    private func launch(day: String, attempts: Int) {
        let fm = FileManager.default
        guard let claude = JarvisCarouselRunner.claudeExecutable() else {
            Self.updateRecord(day, ["state": "failed", "error": "claude CLI not found"])
            JarvisPushNotifier.shared.send(title: "LETTER 초안 만들기 실패", body: "Claude Code CLI를 찾지 못했어요.", page: "core")
            return
        }
        try? fm.createDirectory(at: Self.logs, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let log = Self.logs.appendingPathComponent(day + ".log")
        fm.createFile(atPath: log.path, contents: nil)

        // 전용 클론을 먼저 origin/main으로 맞춘 뒤 실행한다 (실행 중인 스크립트 파일이 바뀌지 않게).
        let work = Self.work.path
        let bootstrap = """
        set -e
        mkdir -p "\(Self.lab.path)"
        if [ ! -d "\(work)/.git" ]; then git clone -q \(Self.repoURL) "\(work)"; fi
        cd "\(work)"
        git fetch -q origin main
        git reset -q --hard origin/main
        exec /bin/bash automation/local/run-daily.sh
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", bootstrap]
        var env = ProcessInfo.processInfo.environment
        for key in Array(env.keys) where ["ANTHROPIC_API_KEY", "OPENAI_API_KEY", "SANITY", "VERCEL", "GEMINI",
                                          "ELEVENLABS", "META", "SECRET"].contains(where: { key.uppercased().contains($0) }) {
            env.removeValue(forKey: key)
        }
        let claudeDir = URL(fileURLWithPath: claude).deletingLastPathComponent().path
        env["PATH"] = [claudeDir, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"].joined(separator: ":")
        // 2026-12-05 작업실 라이브: claude-live 래퍼를 거쳐 동작 하나하나를 logs/<day>-stream.jsonl에 남긴다 (결과 글은 예전과 같다)
        EidisLive.installWrapper()
        let stream = Self.streamURL(day)
        fm.createFile(atPath: stream.path, contents: nil)
        env["LETTER_CLAUDE"] = EidisLive.wrapper.path
        env["EIDIS_REAL_CLAUDE"] = claude
        env["EIDIS_STREAM"] = stream.path
        env["LETTER_RESULT"] = Self.logs.appendingPathComponent(day + "-result.md").path
        env["NO_COLOR"] = "1"
        env["TZ"] = "Asia/Seoul"
        p.environment = env
        p.standardInput = FileHandle.nullDevice
        let handle = FileHandle(forWritingAtPath: log.path)
        p.standardOutput = handle ?? FileHandle.nullDevice
        p.standardError = handle ?? FileHandle.nullDevice
        p.terminationHandler = { proc in
            let code = proc.terminationStatus
            try? handle?.close()
            Task { @MainActor in JarvisLetterDaily.shared.finished(code: code, day: day) }
        }
        Self.updateRecord(day, ["state": "running", "attempts": attempts, "startedAt": Date().timeIntervalSince1970])
        do { try p.run() } catch {
            Self.updateRecord(day, ["state": "failed", "error": "bash did not start"])
            return
        }
        process = p
        running = true
        NSLog("EIDIS LETTER daily editor started (%@)", day)
        watchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.timeLimit))
            guard let self, let proc = self.process, proc.isRunning else { return }
            NSLog("EIDIS LETTER daily editor: time limit reached, stopping")
            proc.terminate()
        }
    }

    private func finished(code: Int32, day: String) {
        watchdog?.cancel()
        process = nil
        running = false
        let resultFile = Self.logs.appendingPathComponent(day + "-result.md")
        let result = (try? String(contentsOf: resultFile, encoding: .utf8)) ?? ""
        // Claude가 RESULT 줄 앞에 다른 말을 붙이기도 한다: RESULT: 줄을 찾아 쓴다.
        let lines = result.split(separator: "\n").map(String.init)
        let resultLine = lines.first { $0.trimmingCharacters(in: .whitespaces).hasPrefix("RESULT:") } ?? lines.first ?? ""
        let first = resultLine.replacingOccurrences(of: "RESULT:", with: "").trimmingCharacters(in: .whitespaces)
        let ok = code == 0 && !first.isEmpty
        let record = Self.record(day)
        let now = Date().timeIntervalSince1970
        let elapsed = now - (record["startedAt"] as? Double ?? now)
        let attempts = record["attempts"] as? Int ?? 1
        // 2026-12-03: 08:30에 맥이 막 깨어나 github.com을 못 찾아(코드 128) 그날 기사가 0편이었다 → 빨리 끝난 실패는 다시 시도
        if !ok, code != 0, elapsed < Self.quickFailure, attempts < Self.quickRetries + 1,
           Self.window.contains(JarvisWikiNightShift.minutes() + Int(Self.retryDelay / 60)) {
            Self.updateRecord(day, ["state": "retry", "exitCode": Int(code), "retryAt": now + Self.retryDelay, "finishedAt": now])
            NSLog("EIDIS LETTER daily editor: quick failure (code %d), retrying in 15 min", code)
            return
        }
        Self.updateRecord(day, ["state": ok ? "done" : "failed", "exitCode": Int(code), "summary": first,
                                "finishedAt": now])
        // 2026-12-03: 초안까지만 만든다. 게시는 DECHIVE가 아이폰 레터 탭에서 승인한 것만.
        // 2026-12-04: 잘 끝난 날은 새벽에 따로 울리지 않는다 → 06:00 아침 알람에 "레터 초안 N편" (EidisNightChain.letterLine).
        if !ok {
            JarvisPushNotifier.shared.send(title: "LETTER 초안 만들기 실패",
                                           body: "오늘 레터 초안을 만들지 못했어요 (코드 \(code)). 로그: ~/.jarvis-lab/letter/logs/\(day).log",
                                           page: "core")
        }
        NSLog("EIDIS LETTER daily editor finished (code %d): %@", code, first)
    }
}
