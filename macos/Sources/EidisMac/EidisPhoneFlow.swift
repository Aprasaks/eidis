import Foundation

/// 2026-12-09 DECHIVE: 아이폰 "이디스의 하루"에 워크플로우 설계를 n8n처럼 — 노드가 선으로 이어지고, 맥에서 도는 칸이 살아 움직이게.
///
/// 한 줄(수집 한 번) = 수집 → AI Update → Knowledge → 레터 → 위키 초안 → 위키 검증 → 폰 승인 → 발행.
/// 옆 가지: 오류함 (다시 → 고쳐서 다시 → 넘김).
/// 모두 실제 상태(실행 중 플래그·줄 기록·오류함)에서 읽는다. 모르면 "wait"로 두고 추정하지 않는다.
/// 상태: run(지금 도는 중) · done · wait · fail · retry(오류함이 다시/고치는 중) · skip
@MainActor
enum EidisPhoneFlow {
    struct Node {
        var id: String
        var title: String
        var engine: String       // 누가 하나 (Codex · claude -p · 맥 · 폰)
        var state: String
        var detail: String
        var dict: [String: String] { ["id": id, "title": title, "engine": engine, "state": state, "detail": detail] }
    }

    static func payload(log: [String], waiting: Int) -> [String: Any] {
        let line = EidisNightChain.line()
        let day = EidisNightChain.lineDay()
        let box = EidisErrorBox.read()
        let open = box.filter { ($0["state"] as? String) != "resolved" }

        func boxState(_ area: String) -> String? {
            let mine = open.filter { ($0["area"] as? String) == area }
            if mine.contains(where: { ($0["state"] as? String) == "escalated" }) { return "fail" }
            if !mine.isEmpty { return "retry" }
            return nil
        }

        let collectRun = JarvisCollector.shared.running
        let aiRun = EidisAIUpdateDesk.shared.running
        let knRun = EidisKnowledgeDesk.shared.running
        let letterRec = JarvisLetterDaily.record(day)
        let wikiRec = JarvisWikiNightShift.record(day)
        let letterState = letterRec["state"] as? String
        let draftState = wikiRec["draft"] as? String
        let verifyState = wikiRec["verify"] as? String

        // 줄 안에서 어디까지 왔나: 뒤 단계가 시작했으면 앞 단계는 끝난 것
        let letterStarted = letterState != nil
        let deskAfter = letterStarted || draftState != nil

        var nodes: [Node] = []
        let f = DateFormatter(); f.timeZone = TimeZone(identifier: "Asia/Seoul"); f.dateFormat = "HH:mm"
        let next = JarvisCollector.nextSlot(now: Date(), times: JarvisCollector.times())
        nodes.append(Node(id: "trigger", title: "정해진 시각", engine: "맥 시계",
                          state: "done", detail: JarvisCollector.times().joined(separator: " · ") + " · 다음 " + next))

        let collectDetail = collectRun ? "뉴스·공식 원문 모으는 중"
            : line.map { "이번 줄 " + f.string(from: $0.startedAt) + " 시작 · " + $0.key } ?? "아직 줄 없음"
        nodes.append(Node(id: "collect", title: "수집", engine: "맥",
                          state: collectRun ? "run" : (line == nil ? "wait" : "done"), detail: collectDetail))

        func deskState(running: Bool, area: String, later: Bool) -> String {
            if running { return "run" }
            if let b = boxState(area) { return b }
            if line == nil || collectRun { return "wait" }
            return later ? "done" : "wait"
        }
        let aiState = deskState(running: aiRun, area: "AI Update", later: knRun || deskAfter)
        nodes.append(Node(id: "aiupdate", title: "AI Update", engine: "claude -p",
                          state: aiState, detail: aiRun ? "공식 원문 확인 · 초안 · 사이트·레터 올리기" : "소식 → 사이트·레터 초안"))
        let knState = deskState(running: knRun, area: "Knowledge", later: deskAfter)
        nodes.append(Node(id: "knowledge", title: "Knowledge", engine: "Codex",
                          state: knState, detail: knRun ? "글·그림 만들고 승인 대기로" : "주제 → 글·그림 → 승인 탭"))

        let letterNode: String = {
            if EidisNightChain.running(.letter) { return "run" }
            switch letterState {
            case "done": return "done"
            case "failed": return boxState("레터") ?? "fail"
            case "retry", "interrupted": return "retry"
            default: return "wait"
            }
        }()
        let letterDetail = (letterRec["summary"] as? String).map { JarvisKnowledgeStats.short($0, 60) } ?? "기사 초안 3~5편 + 짧은 소식"
        nodes.append(Node(id: "letter", title: "레터", engine: "claude -p", state: letterNode, detail: letterDetail))

        let draftNode: String = {
            if EidisNightChain.running(.wikiDraft) { return "run" }
            switch draftState {
            case "drafted": return "done"
            case "failed": return boxState("위키") ?? "fail"
            case "noTopic": return "skip"
            case "interrupted": return "retry"
            default: return "wait"
            }
        }()
        let topic = (wikiRec["title"] as? String).map { "「\($0)」" } ?? "꼬리 무는 다음 주제"
        nodes.append(Node(id: "wikiDraft", title: "위키 초안", engine: "Codex", state: draftNode, detail: topic + " 집필·그림"))

        let verifyNode: String = {
            if EidisNightChain.running(.wikiVerify) { return "run" }
            switch verifyState {
            case "staged": return "done"
            case "failed": return boxState("위키") ?? "fail"
            default: return draftNode == "skip" ? "skip" : "wait"
            }
        }()
        nodes.append(Node(id: "wikiVerify", title: "위키 검증", engine: "claude -p", state: verifyNode, detail: "사실 확인 · 다음 주제 3개"))

        nodes.append(Node(id: "approve", title: "폰 승인", engine: "DECHIVE",
                          state: waiting > 0 ? "wait" : "done",
                          detail: waiting > 0 ? "승인 대기 \(waiting)건" : "기다리는 것 없음"))
        nodes.append(Node(id: "publish", title: "발행", engine: "맥",
                          state: waiting > 0 ? "wait" : "done", detail: "승인 즉시 · 실패해도 자동 재시도 안 함"))

        let escalated = open.filter { ($0["state"] as? String) == "escalated" }.count
        let boxNode = Node(id: "errorbox", title: "오류함", engine: "claude -p",
                           state: escalated > 0 ? "fail" : (open.isEmpty ? "done" : "retry"),
                           detail: open.isEmpty ? "열린 오류 없음" : "열림 \(open.count) · 넘김 \(escalated)")

        let running = nodes.first { $0.state == "run" }?.id ?? ""
        return [
            "line": line?.key ?? "",
            "running": running,
            "log": Array(log.suffix(3)),
            "nodes": nodes.map(\.dict),
            "errorbox": boxNode.dict,
            "ladder": ["다시 (10분~6시간)", "고쳐서 다시 (하루 3번)", "넘김 → 폰 오류함"]
        ]
    }
}
