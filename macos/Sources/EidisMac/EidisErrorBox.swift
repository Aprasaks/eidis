import Foundation

/// 이디스 오류함 — 맥 쪽 기록기 (2026-12-09 DECHIVE "전부 싹 고쳐").
/// jarvis/errorbox.py와 같은 파일(~/.jarvis-lab/errors.json)·같은 모양으로 쓴다.
/// 작업실 줄(레터·위키·AI Update 사슬·로컬 서버 …)의 실패는 EidisRepair가 여기로 적는다:
///   실패가 두 번 보이면 '실패' → 그냥 한 번 더면 '다시' → 수리공이면 '고치기'(서버가 적음)
///   → 작업실에서 실패가 사라지면 '해결' · 수리공이 못 고치면 '넘김'(서버가 적음 + 이디스가 말함).
/// Knowledge·AI Update 글 올리기는 작업대(파이썬)가 직접 적는다 — 여기서는 겹치지 않게 건너뛴다.
enum EidisErrorBox {
    nonisolated static let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-lab/errors.json")
    nonisolated static let keepResolvedDays: Double = 14

    /// 작업실 줄 이름 → 오류함 칸 (errorbox.area_of와 같게)
    nonisolated static func area(_ name: String) -> String {
        if name.hasPrefix("위키") { return "위키" }
        if name.hasPrefix("레터") { return "레터" }
        if name.hasPrefix("AI Update") { return "AI Update" }
        if name.hasPrefix("Knowledge") { return "Knowledge" }
        return "작업실"
    }

    nonisolated static func key(_ name: String, day: String) -> String { name + ":" + day }

    nonisolated static func classify(_ reason: String) -> String {
        let pattern = #"ECONNRESET|ECONNREFUSED|ETIMEDOUT|ENOTFOUND|EAI_AGAIN|EPIPE|socket hang up|fetch failed|network|timed? ?out|timeout|시간 초과|안에 끝나지 않았|\b5\d\d\b|\b429\b|rate limit|Service Unavailable|Bad Gateway|Gateway Timeout|Internal Server Error|temporar|연결|응답"#
        return reason.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil ? "transient" : "content"
    }

    // MARK: 읽기·쓰기

    nonisolated static func read() -> [[String: Any]] {
        (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? []
    }

    nonisolated static func get(_ area: String, _ key: String) -> [String: Any]? {
        read().first { $0["id"] as? String == area + ":" + key }
    }

    private nonisolated static func stamp() -> String {
        let f = ISO8601DateFormatter()
        f.timeZone = TimeZone(identifier: "Asia/Seoul")
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: Date())
    }

    private nonisolated static func date(_ s: String?) -> Date? {
        guard let s else { return nil }
        return ISO8601DateFormatter().date(from: s)
    }

    @discardableResult
    nonisolated static func update(_ area: String, _ key: String, ev: String, text: String, fields: [String: Any] = [:]) -> [String: Any] {
        var items = read()
        let id = area + ":" + key
        var idx = items.firstIndex { $0["id"] as? String == id }
        if let i = idx, items[i]["state"] as? String == "resolved", let st = fields["state"] as? String, st != "resolved" {
            items.remove(at: i); idx = nil                       // 해결된 뒤 다시 나면 새 항목
        }
        let t = stamp()
        var item: [String: Any] = idx.map { items[$0] } ?? [
            "id": id, "area": area, "key": key, "title": "", "dir": "", "kind": "", "state": "retrying", "reason": "",
            "attempts": 0, "fixes": 0, "next": "", "opened": t, "history": [[String: Any]]()]
        for (k, v) in fields { item[k] = v }
        var history = (item["history"] as? [[String: Any]]) ?? []
        history.append(["at": t, "ev": ev, "text": String(text.prefix(400))])
        item["history"] = Array(history.suffix(30))
        item["updated"] = t
        if let i = idx { items[i] = item } else { items.append(item) }
        let cutoff = Date().addingTimeInterval(-keepResolvedDays * 86400)
        items = items.filter { $0["state"] as? String != "resolved" || (date($0["updated"] as? String) ?? .distantFuture) >= cutoff }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: items, options: [.prettyPrinted]) { try? data.write(to: file, options: .atomic) }
        return item
    }

    /// 실패 한 번 (작업실에서 두 번 연속 보인 실패)
    @discardableResult
    nonisolated static func fail(name: String, day: String, reason: String) -> [String: Any] {
        let a = area(name), k = key(name, day: day)
        var old = get(a, k) ?? [:]
        if old["state"] as? String == "resolved" { old = [:] }
        let kind = classify(reason)
        let title = "\(name) · \(day.dropFirst(4).prefix(2))/\(day.suffix(2))"
        return update(a, k, ev: "실패", text: reason, fields: [
            "title": title, "kind": kind, "reason": reason, "attempts": ((old["attempts"] as? Int) ?? 0) + 1,
            "state": kind == "transient" ? "retrying" : "fixing", "next": ""])
    }

    nonisolated static func note(name: String, day: String, ev: String, text: String, state: String? = nil) {
        var f: [String: Any] = [:]
        if let state { f["state"] = state }
        update(area(name), key(name, day: day), ev: ev, text: text, fields: f)
    }

    /// 이디스가 말할 한 줄 (jarvis/notices.py와 같은 notices.jsonl · 같은 key는 한 번만)
    nonisolated static func speak(text: String, key: String) {
        let path = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-lab/notices.jsonl")
        let lines = ((try? String(contentsOf: path, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        let items = lines.compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] }
        guard !items.contains(where: { $0["key"] as? String == key }) else { return }
        let seq = ((items.last?["seq"] as? Int) ?? 0) + 1
        let at = ISO8601DateFormatter().string(from: Date())
        let item: [String: Any] = ["seq": seq, "at": at, "area": "errors", "key": key, "text": String(text.prefix(300))]
        guard let d = try? JSONSerialization.data(withJSONObject: item), let line = String(data: d, encoding: .utf8) else { return }
        let all = (lines + [line]).suffix(200).joined(separator: "\n") + "\n"
        try? all.write(to: path, atomically: true, encoding: .utf8)
    }

    nonisolated static func escalate(name: String, day: String, why: String) {
        update(area(name), key(name, day: day), ev: "넘김", text: why, fields: ["state": "escalated", "next": ""])
    }

    /// 작업실 줄로 적힌 열린 항목 중 지금 실패 목록에 없는 것 → 해결 (다시 해서 됨 · 수리 뒤 됨)
    nonisolated static func resolveGone(stillFailing: Set<String>, day: String) {
        for item in read() {
            guard let a = item["area"] as? String, let k = item["key"] as? String,
                  ["retrying", "fixing"].contains(item["state"] as? String ?? ""),
                  let colon = k.lastIndex(of: ":") else { continue }
            let name = String(k[..<colon]), itemDay = String(k[k.index(after: colon)...])
            // 작업대가 직접 적는 항목(slug:site 등)은 건드리지 않는다 — 작업실 줄 항목만 (key = 줄이름:yyyyMMdd)
            guard itemDay.count == 8, itemDay.allSatisfy(\.isNumber), itemDay == day, !stillFailing.contains(name) else { continue }
            let fixed = ((item["fixes"] as? Int) ?? 0) > 0
            update(a, k, ev: "해결", text: fixed ? "고친 뒤 다시 해서 됨" : "다시 해서 됨", fields: ["state": "resolved", "next": ""])
        }
    }
}
