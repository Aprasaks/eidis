import Foundation

/// 2026-12-03 EIDIS 영상 작업실 — "영상 작업실 보여 줘".
/// DECHIVE: "내 진짜 목표는 codex랑 claudecode를 아예 안 여는 거." → 이디스가 Claude Code를 정해진 폴더 안에서 돌린다 (jarvis/workroom.py).
/// 첫 작업 종류: 라디오 영상 (음성 + 대본 → 롱폼 · 쇼츠 2편). 다음 회차 음성이 들어오면 묻지 않고 시작하고, 끝나면 먼저 말한다.
/// "작업실" 한 단어는 예전 관제실(JarvisLiveDashboardIntent)이 쓰므로 "영상 작업실"·"이디스 작업실"로 부른다.
enum JarvisWorkroomIntent: Equatable {
    case show
    case radioVideo     // "라디오 영상 만들어 줘"
    case cancel         // "작업 멈춰"

    static func parse(_ text: String) -> Self? {
        let t = text.lowercased().filter { !$0.isWhitespace }
        let room = ["영상작업실", "이디스작업실", "에이디스작업실"].contains(where: t.contains)
        if room || ["작업어디까지", "작업진행", "영상작업어떻게", "영상어디까지"].contains(where: t.contains) {
            if ["멈춰", "취소", "그만해", "중지"].contains(where: t.contains) { return .cancel }
            if ["닫아", "꺼줘", "치워"].contains(where: t.contains) { return nil }       // 보드 닫기는 기존 길
            return .show
        }
        if t.contains("라디오"), t.contains("영상"), ["만들어", "뽑아", "렌더", "시작"].contains(where: t.contains) { return .radioVideo }
        if ["작업멈춰", "작업취소", "작업중지", "영상작업멈춰"].contains(where: t.contains) { return .cancel }
        return nil
    }
}

extension JarvisProjectBoard {
    nonisolated static func workroom() async -> Snapshot {
        var s = Snapshot()
        guard let st = await JarvisYouTubeExperiments.request("/api/workroom").json else {
            s.big = "–"; s.sub = "작업실을 읽지 못했어요"
            s.say = "로컬 서버에서 작업실을 읽지 못했어요."
            s.spoken = "DECHIVE, 작업실을 지금 읽지 못했어요."
            return s
        }
        let jobs = st["jobs"] as? [[String: Any]] ?? []
        let running = st["running"] as? String
        let job = jobs.first
        let state = job?["state"] as? String ?? ""
        let label = ["running": "작업 중", "done": "완료", "failed": "못 끝냄", "cancelled": "멈춤"][state] ?? "대기"
        s.big = running != nil ? "작업 중" : (job == nil ? "대기" : label)
        s.sub = job?["title"] as? String ?? "맡은 일 없음 · 다음 라디오 음성이 들어오면 시작해요"
        let started = (job?["started_at"] as? String).flatMap(ISO8601DateFormatter.fractional.date(from:))
        let ended = (job?["finished_at"] as? String).flatMap(ISO8601DateFormatter.fractional.date(from:))
        if let started {
            let minutes = Int((ended ?? Date()).timeIntervalSince(started) / 60)
            s.facts.append(["걸린 시간", minutes >= 60 ? "\(minutes / 60)시간 \(minutes % 60)분" : "\(minutes)분", ""])
        }
        if let job {
            s.facts.append(["생각한 횟수", "\(job["turns"] as? Int ?? 0)번", ""])
            s.facts.append(["손댄 일", "\(job["tools"] as? Int ?? 0)번", state == "failed" ? "down" : (state == "done" ? "up" : "")])
        }
        switch state {
        case "running":
            s.say = (job?["last"] as? String).map { "지금: " + JarvisKnowledgeStats.short($0, 60) } ?? "시작하는 중이에요."
            s.next = (job?["doing"] as? String).map { JarvisKnowledgeStats.short($0, 40) } ?? "끝나면 먼저 말씀드릴게요"
        case "done":
            s.say = JarvisKnowledgeStats.short(job?["summary"] as? String ?? "끝났어요.", 80)
            s.next = "결과 영상 확인하고 올리기"
        case "failed":
            s.say = "끝내지 못했어요. " + (job?["error"] as? String ?? "")
            s.next = "작업 폴더의 REPORT.md 보기"
        default:
            s.say = job == nil ? "아직 맡은 일이 없어요. 라디오 음성을 넣으면 제가 알아서 시작해요." : "멈춘 작업이에요."
            s.next = "라디오 영상 만들어 줘"
        }
        s.insight = s.say
        for j in jobs.prefix(4) {
            let st = ["running": "작업 중", "done": "완료", "failed": "못 끝냄", "cancelled": "멈춤"][j["state"] as? String ?? ""] ?? ""
            s.rows.append([j["title"] as? String ?? "", st, (j["started_at"] as? String).map { String($0.prefix(16)).replacingOccurrences(of: "T", with: " ") } ?? "",
                           (j["state"] as? String) == "failed" ? "down" : ""])
        }
        s.spoken = "DECHIVE, 영상 작업실이에요. " + (running != nil ? s.say : (job == nil ? s.say : "마지막 작업은 \(label)이에요. " + s.say))
        return s
    }
}

extension JarvisOverlayConversation {
    func answerWorkroom(_ intent: JarvisWorkroomIntent) async -> String {
        switch intent {
        case .show:
            showProjectPanelOnly()
            return await projectBoard.open(.workroom)
        case .cancel:
            let (reply, error) = await JarvisYouTubeExperiments.request("/api/workroom/cancel", [:])
            guard let reply else { return "DECHIVE, 작업을 멈추지 못했어요. " + (error ?? "") }
            return (reply["cancelled"] as? Bool) == true ? "DECHIVE, 작업을 멈추라고 했어요." : "DECHIVE, 지금 하는 작업이 없어요."
        case .radioVideo:
            guard let radio = await JarvisRadioDesk.status(), let ep = radio["next_ep"] as? Int else {
                return "DECHIVE, 라디오 회차를 읽지 못했어요."
            }
            let (reply, error) = await JarvisYouTubeExperiments.request("/api/workroom/radio", ["ep": ep])
            guard reply != nil else { return "DECHIVE, " + (error ?? "영상 작업을 시작하지 못했어요.") }
            if projectBoard.project == .workroom { await projectBoard.reload() }
            return "DECHIVE, 라디오 \(ep)회차 영상 만들기를 시작했어요. 한두 시간 걸리고, 끝나면 먼저 말씀드릴게요."
        }
    }
}
