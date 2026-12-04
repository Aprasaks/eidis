import Foundation

/// EIDIS 작업실 — "작업실 보여 줘", "이디스 지금 뭐 해?", "뭐 돌아가고 있어?"
/// 2026-12-04 DECHIVE: "작업실에서 보여줘야 하는 건 지금 이디스가 하는 일 전부야." → 밤 사슬·게시·승인 대기·늘 도는 일 (EidisWorkroom).
/// 2026-12-03에 만든 영상 작업(jarvis/workroom.py: 이디스가 Claude Code를 정해진 폴더 안에서 돌린다)은 이 작업실의 한 줄이다.
/// 예전 까만 관제실은 지웠으므로 "작업실" 한 단어도 이제 여기로 온다.
enum JarvisWorkroomIntent: Equatable {
    case show
    case hide
    case radioVideo     // "라디오 영상 만들어 줘"
    case cancel         // "작업 멈춰" (영상 작업)

    static func parse(_ text: String) -> Self? {
        let t = text.lowercased().filter { !$0.isWhitespace && !$0.isPunctuation }
        if t.contains("라디오"), t.contains("영상"), ["만들어", "뽑아", "렌더", "시작"].contains(where: t.contains) { return .radioVideo }
        if ["작업멈춰", "작업취소", "작업중지", "영상작업멈춰"].contains(where: t.contains) { return .cancel }
        let room = ["작업실", "운영실", "workroom"].contains(where: t.contains)
        if room {
            if ["보여주지마", "열지마", "띄우지마"].contains(where: t.contains) { return nil }
            if ["닫아", "꺼줘", "치워", "숨겨", "접어"].contains(where: t.contains) { return .hide }
            return .show
        }
        // "지금 뭐 해?", "이디스 뭐 하고 있어?", "뭐 돌아가고 있어?", "작업 어디까지 했어?"
        let asks = ["지금뭐해", "지금뭐하고", "뭐하고있어", "뭐하는중", "무슨일하고", "뭐돌아가", "뭐돌고있", "작업어디까지",
                    "작업진행", "영상어디까지", "다됐어", "다끝났어", "어디까지했어"]
        return asks.contains(where: t.contains) ? .show : nil
    }
}

extension JarvisProjectBoard {
    /// 2026-12-04 EIDIS 작업실: 이디스가 하는 일 전부 (EidisWorkroom). 영상 작업도 그 안의 한 줄이다.
    nonisolated static func workroom() async -> Snapshot {
        let video = await JarvisYouTubeExperiments.request("/api/workroom").json
        return await MainActor.run {
            let r = EidisWorkroom.report(video: video)
            var s = Snapshot()
            s.big = r.now.isEmpty ? "쉬는 중" : "작업 중"
            s.sub = r.now.first.map { $0.name + ($0.detail.isEmpty ? "" : " · " + JarvisKnowledgeStats.short($0.detail, 30)) } ?? r.nextLine
            s.say = EidisWorkroom.say(r)
            s.insight = s.say
            s.facts = [["지금 하는 일", "\(r.now.count)", r.now.isEmpty ? "" : "up"],
                       ["밤 사슬", "\(r.chainDone)/8", r.chainDone == 8 ? "up" : ""],
                       [r.problems.isEmpty ? "승인 대기" : "문제", r.problems.isEmpty ? "\(r.waiting)" : "\(r.problems.count)", r.problems.isEmpty ? "" : "down"]]
            s.next = r.nextLine
            s.rows = r.now.map { [$0.name, "도는 중", $0.detail, ""] } + r.problems.map { [$0.name, "문제", $0.detail, "down"] }
            s.workroom = EidisWorkroom.detailPayload(r)
            s.spoken = EidisWorkroom.spoken(r)
            return s
        }
    }
}

extension JarvisOverlayConversation {
    func answerWorkroom(_ intent: JarvisWorkroomIntent) async -> String {
        switch intent {
        case .show:
            showProjectPanelOnly()
            let talk = await projectBoard.open(.workroom)
            // 작업실은 상세 화면이 본체다: 열자마자 펼친다
            if projectBoard.project == .workroom { _ = openProjectDashboard() }
            return talk
        case .hide:
            projectBoard.hide()
            return "DECHIVE, 작업실을 닫았어요."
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
