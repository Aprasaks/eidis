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
    case tidy             // 2026-12-07 "바꿀 거 찾아서 바꿔": Claude Code가 실험실을 진단하고 고칠 계획 → 이디스가 실행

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
        if (["바꿀거", "바꿀것", "고칠거", "고칠것"].contains(where: t.contains) && ["찾아", "바꿔", "고쳐"].contains(where: t.contains))
            || t.contains("실험실정비") || (t.contains("실험") && ["다시짜", "정비해", "정리해", "고쳐"].contains(where: t.contains))
            || (expOpen && t.contains("알아서") && ["바꿔", "고쳐", "정리", "정비"].contains(where: t.contains)) { return .tidy }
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
    /// 2026-12-07 DECHIVE "실험실을 확실하게 알게": '적용 전 평생 평균' 대비 -90% 같은 착시 대신
    /// 바꾼 뒤 실제로 늘어난 조회 · 안 바꾼 옛 영상과의 비교 · 조회가 실제로 간 곳 · 판정까지 남은 날 · Claude Code 작업을 보여 준다.
    nonisolated static func payload(_ status: [String: Any]) -> (detail: [String: Any], spoken: String) {
        let list = visible(status)
        let lab = status["lab"] as? [String: Any] ?? [:]
        var items: [[String: Any]] = []
        var applied = 0, proposed = 0, starved = 0
        for (i, e) in list.enumerated() {
            let n = i + 1, st = e["status"] as? String ?? ""
            func d(_ k: String) -> Double? { e[k] as? Double ?? (e[k] as? Int).map(Double.init) }
            let expected = d("per_day_expected"), after = d("per_day_after"), days = d("days_after")
            let atApply = e["views_at_apply"] as? Int, now = e["views_now"] as? Int
            var line = "", tone = "", hint = "", note = ""
            switch st {
            case "applied":
                applied += 1
                let gain = max(0, (now ?? 0) - (atApply ?? 0))
                line = "바꾼 뒤 +\(gain)회" + (days.map { " · \(number($0))일째" } ?? "")
                if let at = e["applied_at"] as? String, let t = ISO8601DateFormatter.fractional.date(from: at) ?? ISO8601DateFormatter().date(from: at),
                   e["verdict"] == nil {
                    let left = Int(ceil(t.addingTimeInterval(7 * 86400).timeIntervalSinceNow / 86400))
                    line += left > 0 ? " · 판정 D-\(left)" : " · 판정 대기"
                }
                if let v = e["verdict"] as? String {
                    note = ["win": "판정: 유지 (효과 있음)", "flat": "판정: 유지 (차이 없음)", "revert": "판정: 되돌림"][v] ?? v
                } else if let days, days >= 2, gain < 3 {
                    starved += 1; tone = "down"; note = "조회가 거의 없어 판정이 어려워요"
                } else if let expected, let after {
                    note = "안 바꿨으면 하루 \(number(expected)) · 실제 \(number(after))회"
                    if after > expected * 1.2 { tone = "up" } else if after < expected * 0.8 { tone = "down" }
                } else { note = "비교는 반나절 뒤부터" }
                hint = JarvisYouTubeExpIntent.word(i) + " 되돌려"
            case "proposed":
                proposed += 1
                line = e["hold_why"] != nil ? "보류" : "아직 안 바꿨어요"
                note = (e["hold_why"] as? String) ?? ""
                hint = JarvisYouTubeExpIntent.word(i) + " 적용해 · " + JarvisYouTubeExpIntent.word(i) + " 빼"
            case "reverted":
                line = "되돌림 · 적용 때 \(atApply.map(String.init) ?? "–")회 → 되돌릴 때 \((e["views_at_revert"] as? Int).map(String.init) ?? "–")회"
            default: break
            }
            items.append(["n": n, "id": e["id"] as? String ?? "", "status": st,
                          "label": st == "proposed" && e["hold_why"] != nil ? "보류"
                            : (["applied": e["verdict"] != nil ? "유지" : "적용 중", "proposed": "제안", "reverted": "되돌림"][st] ?? st),
                          "before": e["before"] as? String ?? "", "after": e["after"] as? String ?? "",
                          "reason": e["reason"] as? String ?? "", "line": line, "note": note, "tone": tone, "hint": hint])
        }
        let expGain = lab["exp_gain"] as? Int ?? 0, chGain = lab["channel_gain"] as? Int ?? 0
        let labDays = (lab["days"] as? Double).map(number) ?? "–"
        let expRate = lab["exp_per_video_day"] as? Double, oldRate = lab["old_per_video_day"] as? Double
        var verdictLeft: Int?
        if let nv = lab["next_verdict"] as? String, let t = ISO8601DateFormatter.fractional.date(from: nv) ?? ISO8601DateFormatter().date(from: nv) {
            verdictLeft = max(0, Int(ceil(t.timeIntervalSinceNow / 86400)))
        }
        var headline: String
        var say: String
        if list.isEmpty {
            headline = "아직 제목 실험이 없어요"
            say = "DECHIVE, 아직 제목 실험이 없어요. 바꿀 거 찾아서 바꿔라고 하시면 Claude Code가 실험실을 짜 드려요."
        } else if lab.isEmpty {
            headline = "제목 실험 \(list.count)개 · 적용 중 \(applied)개"
            say = "DECHIVE, 제목 실험 \(list.count)개예요. 적용 중 \(applied)개, 제안 \(proposed)개예요."
        } else {
            headline = "제목 바꾼 \(applied)개, \(labDays)일 동안 +\(expGain)회. 같은 기간 채널 전체는 +\(chGain.formatted())회예요."
            say = "DECHIVE, 제목을 바꾼 영상 \(applied)개가 \(labDays)일 동안 모두 합쳐 \(expGain)회 더 보였어요. 같은 기간 채널 전체는 \(chGain)회 늘었어요."
            if let top = (lab["top"] as? [[String: Any]])?.first, let title = top["title"] as? String {
                say += " 조회는 주로 \(JarvisKnowledgeStats.short(title, 24)) 같은 새 영상으로 갔어요."
            }
            if starved > 0 { say += " \(starved)개는 조회가 거의 없어서 판정이 어려울 것 같아요." }
            say += " 바꿀 거 찾아서 바꿔라고 하시면 Claude Code가 실험을 다시 짜요."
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
        let job = EidisYouTubeLab.last() ?? [:]
        let detail: [String: Any] = [
            "kind": "ytexp", "title": "DECHIVE YOUTUBE · 제목 실험실", "say": say, "headline": headline,
            "kpis": [["적용 중", "\(applied)", proposed > 0 ? "제안 \(proposed)개" : "개", ""],
                     ["바꾼 뒤 조회", "+\(expGain)", "\(labDays)일 · \(applied)개 합계", expGain < applied ? "down" : ""],
                     ["영상당 하루", expRate.map(number) ?? "–", oldRate.map { "안 바꾼 옛 영상 \(number($0))" } ?? "",
                      (expRate ?? 0) < (oldRate ?? 0) * 0.5 ? "down" : ""],
                     ["첫 판정", verdictLeft.map { $0 == 0 ? "오늘" : "D-\($0)" } ?? "–", "적용 7일 뒤", ""]],
            "how": ["옛 회차 제목을 바꿔요", "7일 뒤 ‘안 바꿨으면 기대되는 조회’와 비교", "±20% 넘게 차이 나면 유지 · 되돌림"],
            "top": (lab["top"] as? [[String: Any]] ?? []).map { ["title": $0["title"] as? String ?? "", "gain": $0["gain"] as? Int ?? 0,
                                                                  "exp": ($0["experiment"] as? Bool) == true] },
            "job": ["state": job["state"] as? String ?? "", "summary": job["summary"] as? String ?? job["error"] as? String ?? "",
                    "findings": job["findings"] as? [String] ?? [],
                    "actions": (job["actions"] as? [[String: Any]] ?? []).map {
                        ["op": ["new": "새 제목", "apply": "적용", "revert": "되돌림", "reject": "뺌"][$0["op"] as? String ?? ""] ?? "",
                         "title": $0["title"] as? String ?? "", "ok": ($0["ok"] as? Bool) == true, "why": $0["why"] as? String ?? ""] },
                    "at": job["finished_at"] as? String ?? job["started_at"] as? String ?? ""],
            "items": items
        ]
        return (detail, say)
    }
}
