import Foundation

/// 2026-12-07 DECHIVE: "바꿀 것을 찾아서 바꾸기 하면 저 안에서 클로드코드로 수정되게."
///
/// 제목 실험 화면에서 "바꿀 거 찾아서 바꿔"라고 하면:
/// 1. 지금 실험·조회수·실험실 요약을 ~/.jarvis-lab/youtube/lab/<시각>/data.json으로 내려 두고
/// 2. Claude Code(claude -p)가 그 폴더 안에서 읽고 판단해 plan.json에 할 일만 적는다 (파일 읽기·쓰기만, 명령·인터넷·YouTube 토큰 없음)
/// 3. 이디스가 plan.json을 확인해 로컬 서버(youtube_editor.py)로 실행한다: 새 제목 적용 · 되돌리기 · 제안 빼기.
///    제목만 바꾼다 (영상 삭제·업로드·공개 설정·댓글은 하지 않는다). 바꾼 것은 전부 원래 제목이 기록돼 되돌릴 수 있다.
/// 4. 끝나면 이디스가 먼저 말하고, 결과는 last.json에 남아 실험 화면 위쪽에 보인다.
@MainActor
final class EidisYouTubeLab {
    static let shared = EidisYouTubeLab()

    nonisolated static let root = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".jarvis-lab/youtube/lab")
    nonisolated static let maxActions = 8
    private static let timeLimit: Double = 15 * 60

    private(set) var running = false
    private var process: Process?
    private var watchdog: Task<Void, Never>?
    /// 끝나면 화면을 새로 그리게 대화 쪽이 넣어 준다
    var onFinished: (() -> Void)?

    // MARK: 기록

    /// 마지막 작업 (화면 위쪽 'Claude Code 작업' 줄)
    nonisolated static func last() -> [String: Any]? {
        guard let data = try? Data(contentsOf: root.appendingPathComponent("last.json")) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func writeLast(_ j: [String: Any]) {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if let data = try? JSONSerialization.data(withJSONObject: j, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: root.appendingPathComponent("last.json"), options: .atomic)
        }
    }

    // MARK: 시작

    /// 이미 돌고 있으면 false
    func start() async -> (started: Bool, error: String?) {
        guard !running else { return (false, nil) }
        guard let claude = JarvisCarouselRunner.claudeExecutable() else { return (false, "claude를 찾지 못했어요.") }
        let (status, err) = await JarvisYouTubeExperiments.request()
        guard let status else { return (false, err ?? "실험 목록을 못 읽었어요.") }
        let (videos, _) = await JarvisYouTubeExperiments.request("/api/youtube/videos")
        running = true

        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "Asia/Seoul")
        f.dateFormat = "yyyyMMdd_HHmmss"
        let dir = Self.root.appendingPathComponent(f.string(from: Date()))
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let data: [String: Any] = [
                "now": ISO8601DateFormatter().string(from: Date()),
                "lab": status["lab"] ?? [:],
                "experiments": Self.slim(status["experiments"] as? [[String: Any]] ?? []),
                "videos": Self.slimVideos(videos?["videos"] as? [[String: Any]] ?? []),
                "judge_recent": (status["judge"] as? [String: Any])?["last_actions"] ?? []
            ]
            try JSONSerialization.data(withJSONObject: data, options: [.prettyPrinted, .sortedKeys])
                .write(to: dir.appendingPathComponent("data.json"))
            try Self.brief.write(to: dir.appendingPathComponent("BRIEF.md"), atomically: true, encoding: .utf8)
            let vidiq = fm.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-lab/youtube/vidiq.md")
            if let memo = try? String(contentsOf: vidiq, encoding: .utf8) {
                try memo.write(to: dir.appendingPathComponent("vidiq.md"), atomically: true, encoding: .utf8)
            }
        } catch {
            running = false
            return (false, "작업 폴더를 만들지 못했어요.")
        }
        Self.writeLast(["state": "running", "started_at": ISO8601DateFormatter().string(from: Date()), "dir": dir.lastPathComponent])

        EidisLive.installWrapper()
        fm.createFile(atPath: dir.appendingPathComponent("stream.jsonl").path, contents: nil)
        let p = Process()
        p.executableURL = EidisLive.wrapper
        p.currentDirectoryURL = dir
        p.arguments = ["-p", "BRIEF.md를 처음부터 끝까지 읽고 그대로 따른다. 작업 폴더는 지금 폴더이고, 쓰는 파일은 plan.json 하나다.",
                       "--permission-mode", "acceptEdits",
                       "--allowedTools", "Read,Write,Glob,Grep",
                       "--disallowedTools", "Bash,WebFetch,WebSearch,NotebookEdit,Edit",
                       "--max-turns", "40",
                       "--output-format", "text",
                       "--no-session-persistence"]
        var env = ProcessInfo.processInfo.environment
        for key in Array(env.keys) where ["ANTHROPIC_API_KEY", "OPENAI_API_KEY", "GOOGLE", "YOUTUBE", "SECRET", "TOKEN"]
            .contains(where: { key.uppercased().contains($0) }) {
            env.removeValue(forKey: key)
        }
        let claudeDir = URL(fileURLWithPath: claude).deletingLastPathComponent().path
        env["PATH"] = [claudeDir, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"].joined(separator: ":")
        env["NO_COLOR"] = "1"
        env["TZ"] = "Asia/Seoul"
        env["EIDIS_REAL_CLAUDE"] = claude
        env["EIDIS_STREAM"] = dir.appendingPathComponent("stream.jsonl").path
        p.environment = env
        p.standardInput = FileHandle.nullDevice
        let out = dir.appendingPathComponent("result.md"), log = dir.appendingPathComponent("run.log")
        fm.createFile(atPath: out.path, contents: nil); fm.createFile(atPath: log.path, contents: nil)
        let o = FileHandle(forWritingAtPath: out.path), e = FileHandle(forWritingAtPath: log.path)
        p.standardOutput = o ?? FileHandle.nullDevice
        p.standardError = e ?? FileHandle.nullDevice
        p.terminationHandler = { proc in
            let code = proc.terminationStatus
            try? o?.close(); try? e?.close()
            Task { @MainActor in await EidisYouTubeLab.shared.finished(code: code, dir: dir) }
        }
        do { try p.run() } catch {
            running = false
            Self.writeLast(["state": "failed", "error": "claude가 시작되지 않았어요."])
            return (false, "claude가 시작되지 않았어요.")
        }
        process = p
        watchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.timeLimit))
            guard let self, let proc = self.process, proc.isRunning else { return }
            proc.terminate()
        }
        NSLog("EIDIS YouTube lab: Claude Code started (%@)", dir.lastPathComponent)
        return (true, nil)
    }

    // MARK: 끝 → 계획 실행

    private func finished(code: Int32, dir: URL) async {
        watchdog?.cancel(); watchdog = nil; process = nil
        defer { running = false; onFinished?() }
        let now = ISO8601DateFormatter().string(from: Date())
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("plan.json")),
              let plan = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            Self.writeLast(["state": "failed", "finished_at": now, "dir": dir.lastPathComponent,
                            "error": code == 0 ? "Claude Code가 계획(plan.json)을 남기지 않았어요." : "Claude Code가 중간에 멈췄어요 (\(code))."])
            JarvisCompletionNotices.shared.announce(agent: "유튜브 실험실", text: "DECHIVE, 실험실 정비가 계획 없이 끝났어요. 아무것도 바꾸지 않았어요.",
                                                    pushTitle: "EIDIS · 유튜브 실험실")
            return
        }
        let actions = Array((plan["actions"] as? [[String: Any]] ?? []).prefix(Self.maxActions))
        var done: [[String: Any]] = []
        for a in actions {
            var row: [String: Any] = ["op": a["op"] as? String ?? "", "why": a["why"] as? String ?? ""]
            let r = await Self.run(a)
            row["title"] = r.title
            row["ok"] = r.error == nil
            if let err = r.error { row["error"] = err }
            done.append(row)
        }
        let ok = done.filter { ($0["ok"] as? Bool) == true }.count
        Self.writeLast(["state": "done", "finished_at": now, "dir": dir.lastPathComponent,
                        "summary": plan["summary"] as? String ?? "", "findings": plan["findings"] as? [String] ?? [],
                        "actions": done])
        let say = actions.isEmpty ? "DECHIVE, 실험실을 살펴봤는데 지금은 바꿀 게 없대요. " + (plan["summary"] as? String ?? "")
            : "DECHIVE, Claude Code가 실험실을 정비했어요. \(actions.count)개 중 \(ok)개 실행했어요. " + (plan["summary"] as? String ?? "")
        JarvisCompletionNotices.shared.announce(agent: "유튜브 실험실", text: String(say.prefix(400)), pushTitle: "EIDIS · 유튜브 실험실")
    }

    /// 계획 한 줄 실행: new(새 제목 바로 적용) · apply(올라와 있는 제안 적용) · revert · reject. 그 밖의 일은 하지 않는다.
    nonisolated static func run(_ a: [String: Any]) async -> (title: String, error: String?) {
        let op = a["op"] as? String ?? ""
        switch op {
        case "new":
            guard let video = a["video"] as? String, let title = (a["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty, title.count <= 100 else { return ("", "영상 ID나 제목이 올바르지 않아요.") }
            let (p, err) = await JarvisYouTubeExperiments.request("propose", ["video": video, "title": title, "reason": a["why"] as? String ?? "Claude Code 실험실 정비"])
            guard let id = (p?["experiment"] as? [String: Any])?["id"] as? String else { return (title, err ?? "제안을 올리지 못했어요.") }
            let (_, aerr) = await JarvisYouTubeExperiments.request("apply", ["id": id, "confirm": true, "title": title])
            return (title, aerr)
        case "apply", "revert", "reject":
            guard let id = a["id"] as? String else { return ("", "실험 id가 없어요.") }
            let (status, _) = await JarvisYouTubeExperiments.request()
            guard let e = (status?["experiments"] as? [[String: Any]])?.first(where: { ($0["id"] as? String) == id }) else {
                return ("", "그 실험이 없어요.")
            }
            let title = e["after"] as? String ?? ""
            let payload: [String: Any] = op == "apply" ? ["id": id, "confirm": true, "title": title] : ["id": id]
            let (_, err) = await JarvisYouTubeExperiments.request(op, payload)
            return (title, err)
        default:
            return ("", "할 수 없는 일이에요 (\(op)).")
        }
    }

    // MARK: Claude Code에게 주는 것

    private static func slim(_ list: [[String: Any]]) -> [[String: Any]] {
        list.map { e in
            e.filter { ["id", "video", "before", "after", "reason", "status", "applied_at", "views_at_apply", "views_now",
                        "per_day_before", "per_day_expected", "per_day_after", "days_after", "verdict", "judge_why", "hold_why"].contains($0.key) }
        }
    }

    private static func slimVideos(_ list: [[String: Any]]) -> [[String: Any]] {
        list.map { v in
            v.filter { ["id", "title", "published_at", "views", "likes", "comments", "duration_seconds", "short",
                        "analytics", "privacy"].contains($0.key) }
        }
    }

    nonisolated static let brief = """
    # 유튜브 제목 실험실 정비 (Claude Code)

    너는 DECHIVE의 유튜브 채널 @dechive(매일 아침 AI 이야기 라디오 + 쇼츠)의 제목 실험실을 맡은 운영자다.
    DECHIVE는 실험 운영을 맡겼다: 묻지 말고 판단해서 계획을 세운다. 이디스가 그 계획을 그대로 실행한다.

    ## 읽을 것 (이 폴더 안만)
    - data.json
      - lab: 첫 적용 뒤 채널 전체 증가(channel_gain), 그중 제목 바꾼 영상 몫(exp_gain), 영상당 하루 조회
        (exp_per_video_day = 제목 바꾼 영상, old_per_video_day = 안 바꾼 옛 영상), 조회가 실제로 간 곳(top), 다음 판정일
      - experiments: 실험 목록. status = applied(적용 중) / proposed(제안) / reverted / rejected.
        per_day_expected = 제목을 안 바꿨다면 기대되는 하루 조회 (안 바꾼 옛 영상들의 감소율 반영), per_day_after = 실제.
        판정기는 적용 7일 뒤 이 둘을 비교해 ±20%이고 차이가 5회 이상이면 유지/되돌림을 정한다.
      - videos: 채널 영상 전부 (제목, 공개일, 조회수 …)
      - judge_recent: 판정기가 최근 한 일
    - vidiq.md (있으면): 키워드 메모

    ## 할 일
    1. 실험실이 지금 무엇을 배우고 있는지, 왜 결과가 안 나오는지 진단한다.
       예: 바꾼 영상이 거의 노출되지 않아 7일이 지나도 판정할 조회가 없다 → 그 실험은 배울 게 없다.
    2. 배울 수 있는 실험이 되도록 고친다. 고를 수 있는 일은 네 가지뿐이다:
       - new: 영상 하나에 새 제목을 바로 적용 (video, title, why)
       - apply: 이미 올라와 있는 제안(proposed)을 적용 (id, why)
       - revert: 적용 중인 실험을 원래 제목으로 되돌림 (id, why)
       - reject: 제안을 뺌 (id, why)
    3. 원칙
       - 판정할 수 있는 실험을 고른다: 지금도 하루 조회가 꾸준히(대략 하루 3회 이상) 들어오는 영상이어야 7일 안에 차이가 보인다.
       - 한 실험에는 한 가지만 바꾼다 (예: 앞에 ChatGPT를 붙이는가, 질문형인가, 숫자를 넣는가). why에 무엇을 시험하는지 적는다.
       - 같은 가설을 여러 영상에 동시에 걸지 말고, 서로 다른 가설을 고르게 건다.
       - 이미 잘 되고 있는 영상(최근 며칠 조회가 크게 늘고 있는 새 쇼츠·새 회차)은 건드리지 않는다. 터지는 중인 제목을 바꾸면 손해다.
       - 영어 음성 영상에는 한글 제목을 붙이지 않는다. 영상 내용에 없는 말·과장·낚시는 쓰지 않는다. 제목은 100자 이하.
       - 노출이 거의 없어 배울 게 없는 적용 중 실험은 원래 제목으로 되돌려 실험 수를 줄여도 된다 (적용 중은 10개 이하가 적당).
       - 한 번에 최대 \(maxActions)개. 바꿀 게 없으면 actions를 비워 둔다.
    4. 너는 YouTube를 직접 바꾸지 않는다. 명령 실행·인터넷도 쓰지 않는다. plan.json만 쓴다.

    ## plan.json (이 폴더에, 이 모양 그대로)
    {
      "summary": "DECHIVE에게 이디스가 읽어 줄 두세 문장 (해요체, 숫자는 정확히)",
      "findings": ["진단 한 줄", "진단 한 줄"],
      "actions": [
        {"op": "revert", "id": "t1c164133", "why": "4일간 조회 +0, 판정 불가"},
        {"op": "new", "video": "영상ID", "title": "새 제목", "why": "가설: …"}
      ]
    }
    마지막에 화면에 할 일 요약을 한두 줄로 쓰고 끝낸다.
    """
}
