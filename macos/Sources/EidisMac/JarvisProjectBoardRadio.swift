import AppKit
import Foundation

/// 2026-12-03 DECHIVE AI RADIO 보드 — "라디오 보여 줘".
/// DECHIVE: "매일 돌아다니면서 든 생각을 하나씩 올려. 그래서 아무것도 안 한 날이 골때리지."
/// → 생각은 아무 때나 "라디오 메모, …"(음성·폰)로 창고에 넣는다.
/// 2026-12-04 DECHIVE: 주제 추천·대본 초안·영상 만들기는 EIDIS에서 뺐다 — Claude 앱에서 DECHIVE와 직접. 이 보드는 숫자·메모만.
/// 재료는 로컬 서버 GET /api/radio (jarvis/radio.py) 하나.
enum JarvisRadioIntent: Equatable {
    case memo(String)     // 어디서든: "라디오 메모, 편의점 키오스크가 먼저 말을 걸었다"
    case choose(Int)      // 라디오 보드에서: "두 번째로 하자", "1번으로 대본 써 줘"
    case recommend        // 라디오 보드에서: "추천 다시 해 줘", "주제 새로 골라 줘"
    case openDraft        // 라디오 보드에서: "대본 열어 줘"

    /// "라디오 메모" 뒤의 말. 메모만 있고 내용이 없으면 빈 문자열.
    static func memo(in text: String) -> String? {
        let squashed = text.lowercased().filter { !$0.isWhitespace }
        guard squashed.hasPrefix("라디오메모") || squashed.hasPrefix("이디스라디오메모") || squashed.hasPrefix("이디스,라디오메모"),
              let r = text.range(of: "메모") else { return nil }
        var rest = String(text[r.upperBound...])
        for lead in ["해 줘", "해줘", "해 둬", "해둬", "할게", "추가", "넣어 줘", "넣어줘"] where rest.trimmingCharacters(in: .whitespaces).hasPrefix(lead) {
            rest = String(rest.trimmingCharacters(in: .whitespaces).dropFirst(lead.count))
        }
        return rest.trimmingCharacters(in: CharacterSet(charactersIn: " ,.:;·-—\n\t\"'“”"))
    }

    static func parse(_ text: String, radioOpen: Bool) -> Self? {
        if let m = memo(in: text) { return .memo(m) }
        guard radioOpen else { return nil }
        let t = text.lowercased().filter { !$0.isWhitespace }
        if t.contains("대본"), ["열어", "보여", "띄워"].contains(where: t.contains) { return .openDraft }
        if ["추천", "주제"].contains(where: t.contains), ["다시", "새로", "골라", "뽑아", "만들어", "해줘"].contains(where: t.contains),
           JarvisYouTubeExpIntent.ordinal(t) == nil { return .recommend }
        if let n = JarvisYouTubeExpIntent.ordinal(t), n < 3,
           ["하자", "할게", "로가", "으로가", "골라", "정해", "이걸로", "대본", "쓰자", "써줘", "로해", "으로해"].contains(where: t.contains) {
            return .choose(n)
        }
        return nil
    }
}

enum JarvisRadioDesk {
    static func status() async -> [String: Any]? { await JarvisYouTubeExperiments.request("/api/radio").json }

    static func addIdea(_ text: String, source: String) async -> (ok: Bool, error: String?) {
        let (reply, error) = await JarvisYouTubeExperiments.request("/api/radio/idea", ["text": text, "source": source])
        return (reply != nil, error)
    }

    /// 아이폰 유튜브 칠판의 줄들 → 창고 (칠판 한 줄 = 메모 하나, 순서 그대로)
    static func syncBoard(_ lines: [String]) async -> (count: Int?, error: String?) {
        let (reply, error) = await JarvisYouTubeExperiments.request("/api/radio/board", ["lines": lines])
        return (reply?["count"] as? Int, error)
    }

    static func draftPreview(_ path: String?, chars: Int = 520) -> String {
        guard let path, path.hasPrefix(NSHomeDirectory() + "/Desktop/dechive-radio/drafts/"),
              let text = try? String(contentsOfFile: path, encoding: .utf8) else { return "" }
        return String(text.prefix(chars))
    }
}

extension JarvisProjectBoard {
    nonisolated static func radio() async -> Snapshot {
        var s = Snapshot()
        guard let st = await JarvisRadioDesk.status() else {
            s.big = "–"; s.sub = "라디오 데스크를 읽지 못했어요"
            s.say = "로컬 서버에서 라디오 데스크를 읽지 못했어요."
            s.spoken = "DECHIVE, 라디오 데스크를 지금 읽지 못했어요."
            return s
        }
        let next = st["next_ep"] as? Int ?? 0
        let memos = st["idea_count"] as? Int ?? 0
        let day = st["picks"] as? [String: Any]
        let picks = day?["picks"] as? [[String: Any]] ?? []
        let today = (day?["date"] as? String) == todayKST()
        let chosen = day?["chosen"] as? Int
        let draft = day?["draft"] as? [String: Any]
        let last = st["last"] as? [String: Any]
        let recommending = st["recommending"] as? Bool ?? false, drafting = st["drafting"] as? Bool ?? false
        let state = st["state"] as? [String: Any] ?? [:]

        // 2026-12-04 DECHIVE: 라디오 만들기(주제 추천·대본 초안·영상)는 Claude 앱에서 직접 한다. 이 보드는 분석만.
        _ = (day, picks, today, chosen, draft, recommending, drafting, state)
        s.big = String(format: "EP.%03d", next)
        s.sub = "다음 회차 · 메모 \(memos)개"
        s.facts = [["창고 메모", "\(memos)개", ""]]
        if let last, let ep = last["ep"] as? Int {
            s.facts.append([String(format: "지난 회차 EP.%03d", ep), "\(last["views"] as? Int ?? 0)회", ""])
            s.say = String(format: "지난 회차 EP.%03d는 %d회, 하루 %@회 보고 있어요.", ep, last["views"] as? Int ?? 0, "\(last["per_day"] ?? 0)")
        } else {
            s.say = "라디오 회차 숫자를 아직 못 읽었어요."
        }
        s.next = "대본·영상은 Claude 앱에서"
        s.insight = s.say
        s.spoken = String(format: "DECHIVE, 라디오예요. 다음은 %d회차예요. ", next) + s.say

        // 상세 대시보드 (kind "radio") — 창고 메모는 Claude 앱에서 대본 만들 때 같이 본다
        let ideas = (st["ideas"] as? [[String: Any]] ?? []).suffix(10).map {
            [String(($0["at"] as? String ?? "").prefix(10).suffix(5)).replacingOccurrences(of: "-", with: "/"),
             $0["text"] as? String ?? "",
             ["phone": "폰", "board": "칠판"][$0["source"] as? String ?? ""] ?? "말"]
        }
        s.radio = [
            "kind": "radio", "title": "DECHIVE AI RADIO",
            "when": "분석",
            "say": s.say,
            "kpis": [["다음 회차", s.big, "", ""], ["창고 메모", "\(memos)", "", ""]]
                + (last.map { [[String(format: "EP.%03d", $0["ep"] as? Int ?? 0), "\($0["views"] as? Int ?? 0)", "회 · 하루 \($0["per_day"] ?? 0)", ""]] } ?? []),
            "picks": [[String: Any]](),
            "ideas": Array(ideas),
            "draft": [String: Any](),
            "busy": "",
        ]
        return s
    }

    nonisolated static func sourceLabel(_ s: String?) -> String {
        ["memo": "DECHIVE 메모", "comment": "시청자 댓글", "letter": "레터 기사", "vidiq": "vidIQ 검색"][s ?? ""] ?? "이디스"
    }

    nonisolated static func todayKST() -> String {
        let f = DateFormatter(); f.timeZone = TimeZone(identifier: "Asia/Seoul"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    func radioDetailSpoken() -> String {
        guard let d = snapshot?.radio else { return "" }
        let picks = d["picks"] as? [[String: Any]] ?? []
        let draft = d["draft"] as? [String: Any] ?? [:]
        if let name = draft["name"] as? String, !name.isEmpty {
            return "DECHIVE, 라디오 상세예요. 왼쪽은 오늘 후보, 오른쪽 위는 대본 초안 앞부분이에요. 전체는 대본 열어 줘라고 하시면 열어 드릴게요."
        }
        _ = picks
        return "DECHIVE, 라디오 상세예요. 지난 회차 숫자와 창고에 쌓인 메모예요."
    }
}

extension JarvisOverlayConversation {
    /// 라디오 메모 · 고르기 · 추천 다시 · 대본 열기
    func answerRadio(_ intent: JarvisRadioIntent, source: String = "voice") async -> String {
        switch intent {
        case .memo(let text):
            guard text.count >= 2 else { return "DECHIVE, 라디오 메모 뒤에 남길 생각을 이어서 말해 주세요." }
            let (ok, error) = await JarvisRadioDesk.addIdea(text, source: source)
            guard ok else { return "DECHIVE, 메모를 못 넣었어요. " + (error ?? "") }
            if projectBoard.project == .radio { await projectBoard.reload() }
            return "DECHIVE, 라디오 창고에 넣어 뒀어요."
        case .recommend, .choose, .openDraft:
            // 2026-12-04 DECHIVE: "라디오는 너랑 나 어플에서 직접 하는 걸로 하자" — 이디스는 분석만.
            return "DECHIVE, 라디오 주제랑 대본은 이제 Claude 앱에서 같이 만들기로 했어요. 저는 숫자랑 반응만 볼게요."
        }
    }
}

/// 아이폰 유튜브 화면의 칠판 → 라디오 창고 (2026-12-03 DECHIVE: "칠판에 메모를 적으면 메모 창고에 뜨게, 줄 맞춰서").
/// 폰: kind "radioBoardRequest" {lines: [String]} → "radioBoardReply" {ok, count}
enum JarvisRadioBoardRemote {
    static let requestKind = "radioBoardRequest"

    static func handle(_ request: [String: Any], requestID: String) async -> [String: Any] {
        guard let raw = request["lines"] as? [String], raw.count <= 200 else {
            return ["kind": "radioBoardReply", "requestID": requestID, "ok": false]
        }
        let lines = raw.map { String($0.prefix(1000)) }
        let (count, _) = await JarvisRadioDesk.syncBoard(lines)
        return ["kind": "radioBoardReply", "requestID": requestID, "ok": count != nil, "count": count ?? 0]
    }
}
