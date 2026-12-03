import Foundation

/// 2026-12-03 DECHIVE: 유튜브 제목 실험을 이디스 안에서 — "제목 실험 보여 줘" → 실험 화면,
/// "두 번째 적용해" · "세 번째 되돌려" · "첫 번째 빼" → 로컬 서버(jarvis/youtube_editor.py)가 실행한다.
/// 안전장치(내 채널 영상만 · 제목만 · 확인한 제목 원문 · 되돌리기 조건)는 서버 쪽에 있고, 여기서는 말과 화면만 잇는다.
enum JarvisYouTubeExpIntent: Equatable {
    case show
    case apply(Int)
    case revert(Int)
    case reject(Int)
    case propose          // "제목 제안해 줘": 데이터 + Claude로 바꿔 볼 제목을 찾아 "제안"으로 올린다
    case scroll(Int)      // +1 아래로, -1 위로 (실험 화면이 떠 있을 때만)

    /// 0부터 센 번호. "첫 번째", "두번째", "3번" …
    static func ordinal(_ t: String) -> Int? {
        let words = ["첫", "두", "세", "네", "다섯", "여섯", "일곱", "여덟", "아홉", "열"]
        for (i, w) in words.enumerated().reversed() where t.contains(w + "번째") || t.contains(w + "째") { return i }
        if let m = t.range(of: #"(10|[1-9])번"#, options: .regularExpression), let n = Int(t[m].dropLast()) { return n - 1 }
        return nil
    }

    /// 0 → "첫 번째", 1 → "두 번째" … (말로 읽히는 그대로)
    static func word(_ i: Int) -> String {
        let w = ["첫", "두", "세", "네", "다섯", "여섯", "일곱", "여덟", "아홉", "열"]
        return (w.indices.contains(i) ? w[i] : String(i + 1)) + " 번째"
    }

    /// expOpen: 실험 화면이 떠 있을 때만 번호 명령을 받는다 (다른 보드의 "첫 번째 빼"와 섞이지 않게).
    static func parse(_ text: String, expOpen: Bool) -> Self? {
        let t = text.lowercased().filter { !$0.isWhitespace }
        if t.contains("제안") || t.contains("새제목") || t.contains("새로운제목"),
           ["찾아", "올려", "만들어", "제안해", "뽑아", "골라", "해줘"].contains(where: t.contains), !t.contains("보여") { return .propose }
        if t.contains("제안"), t.contains("보여") { return .show }
        if t.contains("실험"), ["보여", "보자", "열어", "어때", "결과", "어떻게돼", "띄워"].contains(where: t.contains) { return .show }
        if expOpen, ["스크롤", "내려", "올려", "아래로", "위로", "밑에", "더보여", "다음거"].contains(where: t.contains), ordinal(t) == nil {
            return ["올려", "위로", "처음", "맨위"].contains(where: t.contains) ? .scroll(-1) : .scroll(1)
        }
        guard expOpen, let n = ordinal(t) else { return nil }
        if ["되돌려", "돌려놔", "돌려줘", "원래제목"].contains(where: t.contains) { return .revert(n) }
        if ["빼", "취소", "안할래", "버려", "하지마"].contains(where: t.contains) { return .reject(n) }
        if ["적용", "바꿔", "바꾸자", "올려"].contains(where: t.contains) { return .apply(n) }
        return nil
    }
}

extension ISO8601DateFormatter {
    /// 파이썬 isoformat (소수점 초 · +00:00)
    static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
}

enum JarvisYouTubeExperiments {
    private static let base = URL(string: "http://127.0.0.1:8765/api/youtube/experiments")!

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 25      // 적용·되돌리기는 YouTube까지 다녀온다
        c.timeoutIntervalForResource = 30
        return URLSession(configuration: c)
    }()

    /// 결과 JSON, 실패하면 서버가 준 한국어 이유.
    static func request(_ action: String? = nil, _ payload: [String: Any]? = nil) async -> (json: [String: Any]?, error: String?) {
        // "/api/…"로 시작하면 그 경로 그대로 (제목 제안기), 아니면 실험 경로 아래 (apply · revert · reject)
        let url = action.map { $0.hasPrefix("/") ? URL(string: "http://127.0.0.1:8765" + $0)! : base.appendingPathComponent($0) } ?? base
        var r = URLRequest(url: url)
        r.cachePolicy = .reloadIgnoringLocalCacheData
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        if let payload {
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        }
        guard let (data, response) = try? await session.data(for: r) else { return (nil, "로컬 서버에 닿지 않았어요.") }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard (response as? HTTPURLResponse)?.statusCode == 200, let json else {
            return (nil, (json?["error"] as? String) ?? "서버가 거절했어요.")
        }
        return (json, nil)
    }

    /// 화면에 보이는 순서 = 말로 부르는 번호. 뺀(rejected) 실험은 보이지 않는다.
    nonisolated static func visible(_ status: [String: Any]) -> [[String: Any]] {
        ((status["experiments"] as? [[String: Any]]) ?? []).filter { ($0["status"] as? String) != "rejected" }
    }

    nonisolated static func number(_ n: Double?) -> String {
        guard let n else { return "–" }
        return n >= 10 || n == n.rounded() ? String(Int(n.rounded())) : String(format: "%.1f", n)
    }

    /// 실험 화면 (방 HTML renderYouTubeExpDash가 그린다) + 이디스가 할 말.
    nonisolated static func payload(_ status: [String: Any]) -> (detail: [String: Any], spoken: String) {
        let list = visible(status)
        var items: [[String: Any]] = []
        var applied = 0, proposed = 0, compared = 0, better = 0
        var ratios: [Double] = []
        for (i, e) in list.enumerated() {
            let n = i + 1, st = e["status"] as? String ?? ""
            let before = e["per_day_before"] as? Double ?? (e["per_day_before"] as? Int).map(Double.init)
            let after = e["per_day_after"] as? Double ?? (e["per_day_after"] as? Int).map(Double.init)
            let atApply = e["views_at_apply"] as? Int, now = e["views_now"] as? Int
            var line = "", tone = "", hint = ""
            switch st {
            case "applied":
                applied += 1
                line = "적용 때 \(atApply.map(String.init) ?? "–")회 → 지금 \(now.map(String.init) ?? "–")회"
                hint = JarvisYouTubeExpIntent.word(i) + " 되돌려"
            case "proposed":
                proposed += 1
                line = (e["hold_why"] as? String).map { "보류 · " + $0 } ?? "아직 안 바꿨어요"
                hint = JarvisYouTubeExpIntent.word(i) + " 적용해 · " + JarvisYouTubeExpIntent.word(i) + " 빼"
            case "reverted":
                line = "되돌림 · 적용 때 \(atApply.map(String.init) ?? "–")회 → 되돌릴 때 \((e["views_at_revert"] as? Int).map(String.init) ?? "–")회"
            default: break
            }
            if let before, let after, st != "proposed" {
                line += " · 하루 \(number(before)) → \(number(after))회"
                compared += 1
                if before > 0 { ratios.append(after / before) }
                if after > before * 1.2 { tone = "up"; better += 1 } else if after < before * 0.8 { tone = "down" }
            } else if st == "applied" {
                line += " · 비교는 반나절 뒤부터"
            }
            // 판정기 기록: 7일 판정 결과 · 누가 바꿨는지
            if let v = e["verdict"] as? String {
                line += " · " + (["win": "판정: 유지 (효과 있음)", "flat": "판정: 유지 (차이 없음)", "revert": "판정: 되돌림"][v] ?? v)
            } else if st == "applied", (e["applied_by"] as? String) == "EIDIS 판정기" {
                line += " · 이디스가 적용"
            }
            items.append(["n": n, "id": e["id"] as? String ?? "", "status": st,
                          "label": st == "proposed" && e["hold_why"] != nil ? "보류"
                            : (["applied": e["verdict"] != nil ? "유지" : "적용 중", "proposed": "제안", "reverted": "되돌림"][st] ?? st),
                          "before": e["before"] as? String ?? "", "after": e["after"] as? String ?? "",
                          "reason": e["reason"] as? String ?? "", "line": line, "tone": tone, "hint": hint])
        }
        let avg = ratios.isEmpty ? nil : ratios.reduce(0, +) / Double(ratios.count)
        let change = avg.map { ($0 >= 1 ? "+" : "") + String(Int((($0 - 1) * 100).rounded())) + "%" } ?? "–"
        var say: String
        if list.isEmpty {
            say = "DECHIVE, 아직 제목 실험이 없어요. 제목 제안해 줘라고 하시면 Claude랑 바꿔 볼 제목을 찾아 올려 둘게요."
        } else {
            say = "DECHIVE, 제목 실험 \(list.count)개예요."
            say += applied == list.count ? " 모두 적용돼 있어요." : " 적용 중 \(applied)개, 제안 \(proposed)개예요."
            if compared > 0 { say += " 비교된 \(compared)개 중 \(better)개가 적용 전보다 하루 조회수가 늘었어요." }
            else if proposed == 0, applied > 0 { say += " 결과는 적용하고 반나절이 지나야 비교할 수 있어요." }
            let held = list.filter { ($0["status"] as? String) == "proposed" && $0["hold_why"] != nil }.count
            if held > 0 { say += " 보류 \(held)개는 다른 실험 결과를 보고 이디스가 다시 판정해요." }
            if proposed > held, let first = list.firstIndex(where: { ($0["status"] as? String) == "proposed" && $0["hold_why"] == nil }) {
                say += " 새 제안은 \(JarvisYouTubeExpIntent.word(first))부터예요. 바꾸려면 \(JarvisYouTubeExpIntent.word(first)) 적용해처럼 말해 주세요."
            } else if applied > 0 { say += " 되돌리려면 몇 번째 되돌려라고 말해 주세요." }
        }
        // 판정기가 오늘 한 일
        let judge = status["judge"] as? [String: Any] ?? [:]
        if (judge["running"] as? Bool) == true { say += " 지금 이디스가 제안과 결과를 판정하는 중이에요." }
        else if let acts = judge["last_actions"] as? [[String: Any]], !acts.isEmpty,
                let at = judge["last_run_at"] as? String, let when = ISO8601DateFormatter.fractional.date(from: at) ?? ISO8601DateFormatter().date(from: at),
                Date().timeIntervalSince(when) < 86400 {
            func n(_ k: String) -> Int { acts.filter { ($0["action"] as? String) == k }.count }
            var done: [String] = []
            if n("applied") > 0 { done.append("\(n("applied"))개 적용") }
            if n("reverted") > 0 { done.append("\(n("reverted"))개 되돌림") }
            if n("rejected") > 0 { done.append("\(n("rejected"))개 뺌") }
            if n("kept-win") + n("kept-flat") > 0 { done.append("\(n("kept-win") + n("kept-flat"))개 유지 확정") }
            if !done.isEmpty { say += " 오늘 이디스가 " + done.joined(separator: ", ") + "했어요." }
        }
        let proposer = status["proposer"] as? [String: Any] ?? [:]
        let searching = (proposer["running"] as? Bool) == true
        if searching { say += " 지금 Claude가 바꿔 볼 제목을 찾는 중이에요." }
        else if let err = proposer["last_error"] as? String, !err.isEmpty { say += " 지난번 제목 찾기는 실패했어요: " + err }
        let detail: [String: Any] = [
            "kind": "ytexp", "title": "DECHIVE YOUTUBE · 제목 실험", "say": say,
            "kpis": [["적용 중", "\(applied)", "개", ""], ["제안", "\(proposed)", searching ? "찾는 중" : "개", ""],
                     ["하루 조회수 변화", change, compared > 0 ? "\(compared)개 비교" : "반나절 뒤부터",
                      (avg ?? 1) > 1.2 ? "up" : ((avg ?? 1) < 0.8 ? "down" : "")],
                     ["쓰기 권한", (status["can_edit"] as? Bool) == true ? "있음" : "없음", "", (status["can_edit"] as? Bool) == true ? "" : "down"]],
            "items": items
        ]
        return (detail, say)
    }
}
