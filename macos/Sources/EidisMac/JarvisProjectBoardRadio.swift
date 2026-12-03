import AppKit
import Foundation

/// 2026-12-03 DECHIVE AI RADIO 보드 — "라디오 보여 줘".
/// DECHIVE: "매일 돌아다니면서 든 생각을 하나씩 올려. 그래서 아무것도 안 한 날이 골때리지."
/// → 생각은 아무 때나 "라디오 메모, …"(음성·폰)로 창고에 넣고, 이디스가 매일 아침 9시 넘어 주제 3개를 고른다.
///   "두 번째로 하자" → Claude가 지난 대본 말투로 초안을 쓴다 (~/Desktop/dechive-radio/drafts). 음성(ElevenLabs)은 DECHIVE가.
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

        s.big = String(format: "EP.%03d", next)
        s.sub = "다음 회차 · 메모 \(memos)개"
        s.facts = [["창고 메모", "\(memos)개", memos == 0 ? "down" : ""],
                   ["오늘 추천", recommending ? "고르는 중" : (today && !picks.isEmpty ? "\(picks.count)개" : "아직"), ""]]
        if let last, let ep = last["ep"] as? Int {
            s.facts.append([String(format: "지난 회차 EP.%03d", ep), "\(last["views"] as? Int ?? 0)회", ""])
        }
        s.chips = picks.prefix(3).enumerated().map { ["\($0.offset + 1)", JarvisKnowledgeStats.short($0.element["title"] as? String ?? "", 16)] }

        // 이디스 판단 한 문장 + 다음 할 일
        if drafting {
            s.say = "고른 주제로 대본 초안을 쓰고 있어요."
            s.next = "초안 기다리기 (몇 분)"
        } else if let chosen, let draft, picks.indices.contains(chosen) {
            let checks = draft["checks"] as? Int ?? 0
            s.say = "‘" + JarvisKnowledgeStats.short(picks[chosen]["title"] as? String ?? "", 22) + "’ 초안이 나왔어요"
                + (checks > 0 ? ". 확인할 곳이 \(checks)군데예요." : ".")
            s.next = "대본 다듬고 ElevenLabs로"
        } else if today, !picks.isEmpty {
            s.say = "오늘 주제 후보 \(picks.count)개를 골라 뒀어요" + (picks.contains { ($0["source"] as? String) == "memo" } ? ". 1번은 DECHIVE 메모에서 왔어요." : ".")
            s.next = "번호 하나 고르기"
        } else if recommending {
            s.say = "메모·댓글·vidIQ·레터 기사를 보고 주제를 고르는 중이에요."
            s.next = "1, 2분 뒤 다시 보기"
        } else {
            s.say = memos == 0 ? "창고가 비었어요. 다니다 든 생각을 라디오 메모로 남겨 주세요." : "오늘 추천은 아침 9시 넘어 올라와요."
            s.next = "추천 다시 해 줘"
        }
        if let e = (state["drafting_error"] ?? state["recommending_error"]) as? String, !drafting, !recommending {
            s.say += " 지난번엔 " + e
        }
        s.insight = s.say
        for (i, p) in picks.prefix(3).enumerated() {
            s.rows.append(["\(i + 1)번", JarvisKnowledgeStats.short(p["title"] as? String ?? "", 26), p["hook"] as? String ?? "",
                           chosen == i ? "up" : ""])
        }

        // 이디스가 하는 말
        var talk = String(format: "DECHIVE, 라디오예요. 다음은 %d회차, 창고에 메모가 %d개 있어요.", next, memos)
        if today, !picks.isEmpty, chosen == nil, !drafting {
            let ord = ["첫 번째", "두 번째", "세 번째"]
            talk += " 오늘 후보는 " + picks.prefix(3).enumerated().map { "\(ord[$0.offset]), \($0.element["title"] as? String ?? "")" }.joined(separator: ". ")
            talk += ". 하나 골라서 몇 번째로 하자라고 해 주세요."
        } else {
            talk += " " + s.say
        }
        s.spoken = talk

        // 상세 대시보드 (kind "radio")
        // 2026-12-03 DECHIVE "줄 맞춰서": 창고 순서 그대로 (칠판 메모는 칠판 줄 순서) 위에서 아래로
        let ideas = (st["ideas"] as? [[String: Any]] ?? []).suffix(10).map {
            [String(($0["at"] as? String ?? "").prefix(10).suffix(5)).replacingOccurrences(of: "-", with: "/"),
             $0["text"] as? String ?? "",
             ["phone": "폰", "board": "칠판"][$0["source"] as? String ?? ""] ?? "말"]
        }
        s.radio = [
            "kind": "radio", "title": "DECHIVE AI RADIO",
            "when": (day?["date"] as? String).map { String($0.suffix(5)).replacingOccurrences(of: "-", with: "/") + " 추천" } ?? "추천 전",
            "say": s.say,
            "kpis": [["다음 회차", s.big, "", ""], ["창고 메모", "\(memos)", "", memos == 0 ? "down" : ""]]
                + (last.map { [[String(format: "EP.%03d", $0["ep"] as? Int ?? 0), "\($0["views"] as? Int ?? 0)", "회 · 하루 \($0["per_day"] ?? 0)", ""]] } ?? []),
            "picks": picks.prefix(3).enumerated().map { i, p in
                ["n": i + 1, "title": p["title"] ?? "", "hook": p["hook"] ?? "", "angle": p["angle"] ?? "",
                 "why": p["why"] ?? "", "source": sourceLabel(p["source"] as? String) + ((p["from"] as? String).map { $0.isEmpty ? "" : " · " + JarvisKnowledgeStats.short($0, 34) } ?? ""),
                 "chosen": chosen == i] as [String: Any]
            },
            "ideas": Array(ideas),
            "draft": draft.map { d in
                ["name": URL(fileURLWithPath: d["path"] as? String ?? "").lastPathComponent, "chars": d["chars"] ?? 0,
                 "checks": d["checks"] ?? 0, "preview": JarvisRadioDesk.draftPreview(d["path"] as? String)] as [String: Any]
            } ?? [:],
            "busy": drafting ? "대본 쓰는 중" : (recommending ? "추천 고르는 중" : ""),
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
        return "DECHIVE, 라디오 상세예요. 왼쪽은 오늘 후보 \(picks.count)개, 오른쪽은 창고에 쌓인 메모예요."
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
        case .recommend:
            let (reply, error) = await JarvisYouTubeExperiments.request("/api/radio/recommend", [:])
            guard let reply else { return "DECHIVE, 추천을 시작하지 못했어요. " + (error ?? "") }
            if (reply["started"] as? Bool) != true { return "DECHIVE, 이미 주제를 고르고 있어요." }
            return "DECHIVE, 창고 메모랑 댓글, vidIQ, 레터 기사를 보고 주제 세 개를 고를게요. 1, 2분 뒤에 라디오 보여 줘라고 해 주세요."
        case .choose(let n):
            let (reply, error) = await JarvisYouTubeExperiments.request("/api/radio/choose", ["index": n])
            guard let reply else { return "DECHIVE, " + (error ?? "그 번호로 시작하지 못했어요.") }
            if (reply["started"] as? Bool) != true { return "DECHIVE, 지금 다른 대본을 쓰고 있어요." }
            return "DECHIVE, \(JarvisYouTubeExpIntent.word(n))로 대본 초안을 쓸게요. 지난 대본 말투로 쓰고, 확인이 필요한 사실은 표시해 둘게요. 몇 분 걸려요."
        case .openDraft:
            let d = projectBoard.snapshot?.radio?["draft"] as? [String: Any] ?? [:]
            guard let name = d["name"] as? String, !name.isEmpty else { return "DECHIVE, 아직 쓴 대본이 없어요." }
            let url = URL(fileURLWithPath: NSHomeDirectory() + "/Desktop/dechive-radio/drafts/" + name)
            NSWorkspace.shared.open(url)
            return "DECHIVE, 대본 초안을 열었어요."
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
