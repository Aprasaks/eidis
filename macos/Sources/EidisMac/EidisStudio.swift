import Foundation

/// 2026-12-08 DECHIVE: 작업실 — 새 공간 ("우리가 지금 알고 있는 코드에 있는 작업실이 아니야. 새로운 공간이야. 현 체제만 기억하고 기존 작업실 전부 폐기해").
///  1. 수집실에서 수집을 끝내면 정리된 자료가 작업실로 넘어간다 (방 장면: 수집실 → eidis.studio.arrive)
///  2. 작업실에서는 정리된 자료를 칸별로 본다: AI Update · Knowledge · 라디오 후보 · 블로그 재료 · 우리 쪽 영향 (제외는 숫자만)
///  3. 이디스는 방에서 바로 수집실로도("수집 시작"), 작업실로도("작업실 가자" · 책상 모니터 누르기) 갈 수 있다.
/// 자료는 수집기가 쓴 수신함(~/.jarvis-lab/collector/inbox/*.jsonl)에서만 읽는다. 없으면 비워 두고 지어내지 않는다.
@MainActor
final class EidisStudio {
    static let shared = EidisStudio()
    var isOpen = false { didSet { isOpen ? startLive() : stopLive() } }   // 방 장면이 작업실을 띄우고 있다고 앱이 아는 것
    private var liveTimer: Timer?
    private var lastLive = ""

    /// 2026-12-08 현황 화면: 작업실이 떠 있는 동안 2초마다 진짜 기록을 넘긴다 (같으면 안 보낸다)
    private func startLive() {
        guard liveTimer == nil else { return }
        lastLive = ""
        pushLive()
        liveTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            Task { @MainActor in EidisStudio.shared.pushLive() }
        }
    }
    private func stopLive() { liveTimer?.invalidate(); liveTimer = nil }

    /// 2026-12-16 마법 관청 집필실: 작업대(AI Update · Knowledge)가 도는 동안은 작업실이 닫혀 있어도 2초마다 진짜 기록을 넘긴다.
    /// 사무실 화면의 집필실이 이 기록에서 새로 생긴 줄만 깃펜으로 받아 적는다. 작업대가 다 멈추면 마지막 한 번 보내고 멈춘다.
    private var workTimer: Timer?
    func watchWork() {
        guard workTimer == nil else { return }
        lastLive = ""
        pushLive()
        workTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            Task { @MainActor in
                let s = EidisStudio.shared
                s.pushLive()
                if !EidisAIUpdateDesk.shared.running, !EidisKnowledgeDesk.shared.running, !s.isOpen {
                    s.workTimer?.invalidate(); s.workTimer = nil
                }
            }
        }
    }
    func pushLive() {
        let js = Self.json(livePayload())
        guard js != lastLive else { return }
        lastLive = js
        JarvisRoomScene.Bridge.run("eidis.studio && eidis.studio.live && eidis.studio.live(\(js))")
    }
    /// 현황 화면으로 바로 (시험 · jarvis-mac://board?name=live)
    func openLive(reason: String) {
        open(reason: reason)
        JarvisRoomScene.Bridge.run("eidis.studio && eidis.studio.view && eidis.studio.view(\"live\")")
    }

    enum Intent: Equatable { case show, hide }

    /// "작업실 가자", "작업실 보여 줘", "작업실 닫아" — 수집실 말("수집 …")은 아니다
    nonisolated static func intent(_ text: String) -> Intent? {
        let t = text.lowercased().filter { !$0.isWhitespace && !$0.isPunctuation }
        guard t.contains("작업실"), !t.contains("수집") else { return nil }
        if ["보여주지마", "열지마", "가지마", "띄우지마"].contains(where: t.contains) { return nil }
        if ["닫아", "꺼줘", "치워", "숨겨", "접어", "나가", "나와", "그만"].contains(where: t.contains) { return .hide }
        return .show
    }

    func answer(_ intent: Intent) -> String {
        switch intent {
        case .show:
            open(reason: "voice")
            let n = Self.total(Self.payload())
            return n > 0 ? "네, 작업실로 갈게요. 정리된 자료 \(n)건이 있어요." : "네, 작업실로 갈게요. 아직 정리된 자료는 없어요."
        case .hide:
            close()
            return "작업실에서 나왔어요."
        }
    }

    func open(reason: String) {
        guard !JarvisCollector.shared.running else { return }   // 수집하는 동안은 수집실이 먼저
        isOpen = true
        NSLog("EIDIS studio: open (%@)", reason)
        JarvisRoomScene.Bridge.run("eidis.studio && eidis.studio.open(\(Self.json(Self.payload())), \"room\")")
    }

    func close() {
        isOpen = false
        JarvisRoomScene.Bridge.run("eidis.studio && eidis.studio.close()")
    }

    /// 수집이 끝나면 자료를 미리 넘겨 둔다 — 수집실 장면이 끝날 때 작업실로 넘어가며 그린다
    func preload() {
        isOpen = true
        JarvisRoomScene.Bridge.run("eidis.studio && eidis.studio.load(\(Self.json(Self.payload())))")
    }

    // MARK: 자료

    nonisolated static let lanes: [(key: String, name: String, sub: String)] = [
        ("ai_update", "AI Update", "레터 · dechive.dev"), ("knowledge", "Knowledge", "기본 개념"),
        ("radio", "라디오 후보", "AI Update에서"), ("blog", "블로그 재료", "직접 해볼 것"), ("impact", "우리 쪽 영향", "모델·가격·API"),
    ]
    nonisolated static let perLane = 60

    nonisolated static func rows(_ url: URL) -> [[String: Any]] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { line in
            (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
        }
    }

    /// 한 줄 → 카드. 대표 칸 줄 · 떼어 낸 줄(knowledge·radio) · 이디스 제안 줄 모양이 다르다.
    nonisolated static func card(_ r: [String: Any], lane: String, latest: String) -> [String: Any] {
        func s(_ k: String) -> String { (r[k] as? String) ?? "" }
        let proposed = (r["proposed"] as? Bool) == true
        var title = s("title"), sub = "", why = s("why")
        if proposed {
            sub = s("ref_title").isEmpty ? "" : "근거 · " + s("ref_title")
        } else if lane == "knowledge" || lane == "radio", let d = r[lane] as? String, !d.isEmpty {
            title = lane == "knowledge" ? d : title
            sub = lane == "knowledge" ? "← " + s("title") : d
            why = lane == "radio" ? d : why
        }
        let at = s("at")
        return ["t": title, "s": sub, "src": s("name").isEmpty ? s("source") : s("name"), "url": s("url"),
                "date": niceDate(s("date")), "v": s("verdict"), "note": s("note"), "why": why, "p": proposed,
                "at": at.count >= 16 ? String(at.dropFirst(5).prefix(11)).replacingOccurrences(of: "T", with: " ") : at,
                "fresh": !latest.isEmpty && at == latest, "_at": at]
    }

    /// "Tue, 24 Nov 2026 …" · "2026-11-23T21:34…" · "2026.12.03" → "11월 24일" (못 읽으면 앞부분 그대로)
    nonisolated static func niceDate(_ v: String) -> String {
        let t = v.trimmingCharacters(in: .whitespaces)
        if let m = t.range(of: #"(\d{4})[-./](\d{1,2})[-./](\d{1,2})"#, options: .regularExpression) {
            let p = t[m].split(whereSeparator: { "-./".contains($0) }).compactMap { Int($0) }
            if p.count == 3 { return "\(p[1])월 \(p[2])일" }
        }
        let mons = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        if let m = t.range(of: #"(\d{1,2}) ([A-Za-z]{3})[a-z]* (\d{4})"#, options: .regularExpression) {
            let p = t[m].split(separator: " ")
            if p.count == 3, let d = Int(p[0]), let i = mons.firstIndex(of: String(p[1].prefix(3)).lowercased()) { return "\(i + 1)월 \(d)일" }
        }
        return String(t.prefix(12))
    }

    nonisolated static func payload(home: URL = JarvisCollector.home, now: Date = Date()) -> [String: Any] {
        let inbox = home.appendingPathComponent("inbox")
        var all: [String: [[String: Any]]] = [:]
        var latest = ""
        for l in lanes.map(\.key) + ["drop"] {
            let r = rows(inbox.appendingPathComponent(l + ".jsonl"))
            all[l] = r
            for x in r { if let a = x["at"] as? String, a > latest { latest = a } }
        }
        let cal = JarvisCollector.kst
        let f = DateFormatter(); f.calendar = cal; f.timeZone = cal.timeZone; f.dateFormat = "yyyy-MM-dd"
        let today = f.string(from: now)
        var outLanes: [[String: Any]] = [], todayN = 0, hold = 0, proposed = 0
        for l in lanes {
            let cards = (all[l.key] ?? []).map { card($0, lane: l.key, latest: latest) }
                .sorted { ($0["_at"] as? String ?? "") > ($1["_at"] as? String ?? "") }
            todayN += cards.filter { ($0["_at"] as? String ?? "").hasPrefix(today) }.count
            hold += cards.filter { $0["v"] as? String == "hold" }.count
            proposed += cards.filter { $0["p"] as? Bool == true }.count
            outLanes.append(["key": l.key, "name": l.name, "sub": l.sub, "count": cards.count,
                             "items": cards.prefix(perLane).map { c in c.filter { $0.key != "_at" } }])
        }
        let times = JarvisCollector.times()
        var last = "—"
        if latest.count >= 16 {   // "2026-12-07T23:45:26+09:00" → "12월 7일 23:45"
            let p = latest.prefix(16)
            let mo = Int(p.dropFirst(5).prefix(2)) ?? 0, d = Int(p.dropFirst(8).prefix(2)) ?? 0
            last = (p.hasPrefix(today) ? "오늘 " : "\(mo)월 \(d)일 ") + String(p.suffix(5))
        }
        return ["lanes": outLanes, "drop": (all["drop"] ?? []).count, "today": todayN, "hold": hold, "proposed": proposed,
                "last": last, "next": JarvisCollector.nextSlot(now: now, times: times), "times": times, "latest": latest]
    }

    nonisolated static func total(_ p: [String: Any]) -> Int {
        ((p["lanes"] as? [[String: Any]]) ?? []).reduce(0) { $0 + (($1["count"] as? Int) ?? 0) }
    }

    nonisolated static func json(_ o: Any) -> String {
        // 12-08: 글자 하나(자막)도 넘길 수 있게 fragmentsAllowed — 없으면 ObjC 예외가 Swift 작업을 망가뜨려 앱이 죽었다
        // 키 순서를 고정해야 같은 기록을 같은 글로 안다 (아니면 현황이 2초마다 다시 그려져 깜빡인다)
        guard JSONSerialization.isValidJSONObject(o) || o is String || o is NSNumber,
              let d = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .fragmentsAllowed]), let s = String(data: d, encoding: .utf8) else { return "null" }
        return s
    }
}
