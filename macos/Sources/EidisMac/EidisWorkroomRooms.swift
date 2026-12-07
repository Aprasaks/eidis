import Foundation

/// 작업실 v4 — 방 카드 (2026-12-07 DECHIVE: "첫 화면에 몇 시 몇 편 이런 거 하지 말고, 누르거나 '상세정보 띄워 줘' 하면 보이게",
/// "이 안에서 돌아가는 작업실을 다 볼 수 있어야 하니까", "카드가 더 길면 대시보드 밑으로 스크롤해서 내려야 돼").
/// 첫 화면: 구역마다 방 이름 + 상태 점(초록 끝남 · 파랑 일하는 중 · 주황 확인 필요 · 회색 쉬는 중)만.
/// 상세(카드를 누르거나 말로): 그 방의 줄(시각·결과)·승인 대기·지금 하는 동작.
/// 줄은 report()가 이미 모은 것을 방마다 나눠 담을 뿐이다 — 새로 추정하지 않는다.
extension EidisWorkroom {
    struct Room: Sendable {
        let id: String
        let zone: String
        let name: String
        let words: [String]          // 말로 부를 때 알아듣는 이름
    }

    nonisolated static let rooms: [Room] = [
        Room(id: "knowledge", zone: "사이트", name: "Knowledge", words: ["knowledge", "지식", "날리지"]),
        Room(id: "wiki", zone: "사이트", name: "위키", words: ["위키", "wiki"]),
        Room(id: "aiUpdate", zone: "사이트", name: "AI Update", words: ["aiupdate", "ai업데이트", "에이아이업데이트", "업데이트"]),
        Room(id: "threads", zone: "SNS", name: "스레드", words: ["스레드", "threads"]),
        Room(id: "insta", zone: "SNS", name: "인스타", words: ["인스타", "instagram"]),
        Room(id: "dechiveWiki", zone: "SNS", name: "dechive.wiki", words: ["dechive.wiki", "데카이브위키", "캐러셀"]),
        Room(id: "naver", zone: "SNS", name: "네이버 블로그", words: ["네이버", "블로그"]),
        Room(id: "letter", zone: "레터 · 유튜브 · 기억", name: "레터", words: ["레터", "letter"]),
        Room(id: "youtube", zone: "레터 · 유튜브 · 기억", name: "유튜브", words: ["유튜브", "youtube"]),
        Room(id: "memory", zone: "레터 · 유튜브 · 기억", name: "새 주제 · 기억", words: ["새주제", "기억", "주제"]),
        Room(id: "drive", zone: "관리", name: "드라이브 보관", words: ["드라이브", "보관"]),
        Room(id: "repair", zone: "관리", name: "수리공", words: ["수리", "고친", "오류"]),
        Room(id: "alarm", zone: "관리", name: "폰 알람", words: ["알람", "폰"]),
        Room(id: "server", zone: "관리", name: "로컬 서버", words: ["서버", "영상작업"]),
    ]

    /// 지금 펼친 방 (카드를 누르거나 말로 고른 것). 그 방만 결과물 미리보기·동작 줄을 실어 보낸다 (그림이 무거워서).
    static var selected: String?

    /// 줄 이름 → 방. 순서가 중요하다 (더 좁은 이름 먼저).
    nonisolated static func roomID(for name: String) -> String? {
        let n = name
        if n.contains("드라이브") { return "drive" }
        if n.contains("고치는 중") || n.hasPrefix("🔧") { return "repair" }
        if n.contains("AI Update") { return "aiUpdate" }
        if n.contains("Knowledge") { return "knowledge" }
        if n.contains("위키") { return "wiki" }
        if n.contains("@eidis.ai 스레드") || n.contains("📣 스레드") { return "threads" }
        if n.contains("@eidis.ai 인스타") || n.contains("📣 인스타") { return "insta" }
        if n.contains("네이버") { return "naver" }
        if n.contains("SNS") || n.contains("인스타") || n.contains("Threads") { return "dechiveWiki" }
        if n.contains("레터") { return "letter" }
        if n.contains("유튜브") { return "youtube" }
        if n.contains("새 주제") || n.contains("기억") { return "memory" }
        if n.contains("폰") { return "alarm" }
        if n.contains("서버") || n.contains("영상") { return "server" }
        return nil
    }

    private static let approvalRoom = ["Knowledge": "knowledge", "위키": "wiki", "SNS": "dechiveWiki", "레터": "letter",
                                       "AI Update": "aiUpdate", "기억 후보": "memory"]

    /// 화면에 보낼 방 카드 [{id, zone, name, tone, lines, log, logTitle, approve}]
    static func roomsPayload(_ r: Report) -> [[String: Any]] {
        let mark: [Tone: String] = [.done: "✓", .fail: "!", .run: "●", .wait: "○", .skip: "–", .fixed: "✓"]
        var rows: [String: [(Row, String)]] = [:]       // (줄, 어디서 온 줄)
        for (list, from) in [(r.now, "지금"), (r.chain, "밤 사슬"), (r.sns, "운영"), (r.tonight, "오늘 밤"), (r.workers, "늘 도는 일")] {
            for row in list { if let id = roomID(for: row.key) { rows[id, default: []].append((row, from)) } }
        }
        var approve: [String: Int] = [:]
        for a in r.approvals where a.count == 2 { if let id = approvalRoom[a[0]], let c = Int(a[1]), c > 0 { approve[id, default: 0] += c } }
        let logRoom = r.logTitle.isEmpty ? nil : roomID(for: r.logTitle)
        let arc = archiveStatus()
        let paused = FileManager.default.fileExists(atPath: lab.appendingPathComponent("archive/paused").path)
        let repairs = EidisRepair.repairs()

        return rooms.map { room in
            let mine = rows[room.id] ?? []
            var lines = mine.map { row, from -> String in
                let time = row.time.isEmpty ? "" : row.time + " · "
                return "\(mark[row.tone] ?? "") \(from) · \(time)\(row.key) — \(row.detail)"
            }
            var tones = mine.map(\.0.tone)
            if let c = approve[room.id] { lines.insert("✎ 승인 대기 \(c)건 · 폰 승인 탭", at: 0) }
            switch room.id {
            case "drive":
                let today = arc["today"] as? [String: Any] ?? [:]
                if paused, arc["state"] as? String != "running" { lines.insert("⏸ 자동 보관 멈춤 스위치가 켜져 있어요", at: 0) }
                if !today.isEmpty { lines.append("오늘 (\(arc["today_day"] as? String ?? "")) 올림 " + bytes(today["uploaded"]) + " · 맥에서 비움 " + bytes(today["freed"])) }
                lines += ((arc["log"] as? [String]) ?? []).suffix(6)
                lines.append("규칙: 2026-12-06 이후 완성본만 · 만든 지 3일 지난 것")
                if paused, arc["state"] as? String != "running" { tones = [] }      // 멈춰 둔 건 문제가 아니다 → 회색
            case "repair":
                for rep in repairs.suffix(6).reversed() {
                    let st = rep["state"] as? String ?? ""
                    let m = st == "running" ? "●" : st == "fixed" || st == "done" ? "✓" : st == "failed" ? "!" : "·"
                    lines.append("\(m) \(rep["name"] as? String ?? "") — \(short(rep["detail"] as? String ?? (rep["doing"] as? String ?? ""), 80))")
                    if st == "running" { tones.append(.run) } else if st == "fixed" || st == "done" { tones.append(.fixed) }
                }
                for f in r.fixed { lines.append("✓ 고침 · \(f.key) — \(f.detail)") }
            default: break
            }
            let tone: String = tones.contains(.run) ? "run" : tones.contains(.fail) ? "fail"
                : (tones.contains(.done) || tones.contains(.fixed)) ? "done" : "idle"
            var out: [String: Any] = ["id": room.id, "zone": room.zone, "name": room.name, "tone": tone,
                                      "lines": lines.isEmpty ? ["기록이 아직 없어요"] : lines]
            if logRoom == room.id { out["log"] = r.log; out["logTitle"] = r.logTitle }
            if let c = approve[room.id] { out["approve"] = c }
            if selected == room.id { out["preview"] = roomPreview(room.id, r: r) }
            return out
        }
    }

    /// 말로 방 상세 열기: "드라이브 상세 띄워 줘" → "drive" · "상세정보 띄워 줘" → "" (일하는 중·확인 필요한 방부터) · 아니면 nil
    nonisolated static func roomFocus(_ prompt: String) -> String? {
        let t = prompt.lowercased().filter { !$0.isWhitespace }
        guard ["상세", "자세히", "자세하게", "열어", "띄워", "보여"].contains(where: t.contains) else { return nil }
        if let room = rooms.first(where: { $0.words.contains(where: t.contains) }) { return room.id }
        return t.contains("상세") || t.contains("자세") ? "" : nil
    }
}
