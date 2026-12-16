import Foundation

/// 2026-12-08 DECHIVE: 작업실 현황 화면 — "실제로 터미널에서 코드가 어떻게 돌아가는지, 어떻게 이미지가 생성되는지 싹 보여줘야 돼".
/// 어두운 패널 다섯 칸에 진짜 기록만 넣는다 (지어내지 않는다 · 기록이 없으면 비워 둔다):
///  - mission  지금 하는 일 (위 긴 띠)
///  - preview  만들어지는 것 (가운데 큰 칸): 그림 · 쓰는 초안 · 수집 중인 곳들 · 고른 후보
///  - files    생긴 파일 (가운데 작은 칸)
///  - steps    흐름 (아래 띠): done · run · fail · wait · skip
///  - term     터미널 (오른쪽 세로 칸): 수집기 줄 · claude -p 동작 줄(EidisLive)
/// 무엇을 보여 주나: 수집 중이면 수집 → 다른 일이 돌면 그 일(EidisWorkroom 기록) → 아무것도 안 돌면 마지막 수집.
extension EidisStudio {
    /// 12-16 DECHIVE "집필실 계속 버벅된다": 900px 그림을 base64로 2초마다 만들어 넘기던 게 원인.
    /// 그림은 작업실(현황판)이 열려 있을 때만 쓴다 — 닫혀 있으면(사무실·집필실만 볼 때) 그림은 만들지도 넘기지도 않는다.
    private var liveThumb: (URL) -> String? { isOpen ? { EidisLive.thumb($0, maxSide: 900) } : { _ in nil } }
    func livePayload(now: Date = Date()) -> [String: Any] {
        let c = JarvisCollector.shared
        if c.running { return Self.collectorLive(c.events, running: true, started: c.startedAt, now: now) }
        // 2026-12-08 Knowledge 작업대: 돌고 있으면 그 일 (위 띠 "Dechive.dev - Knowledge")
        // 2026-12-08 AI Update 작업대 (위 띠 "Dechive.dev - AI Update") — 수집 → AI Update → Knowledge 순서로 같은 화면
        let a = EidisAIUpdateDesk.shared
        if a.running {
            var p = EidisAIUpdateDesk.live(a.events, running: true, started: a.startedAt, now: now, thumb: liveThumb)
            p["writing"] = Self.writingNow(under: EidisAIUpdateDesk.home.deletingLastPathComponent().appendingPathComponent("runs"), names: ["update.md"], since: a.startedAt)
            return p
        }
        let k = EidisKnowledgeDesk.shared
        if k.running {
            var p = EidisKnowledgeDesk.live(k.events, running: true, started: k.startedAt, now: now, thumb: liveThumb)
            p["writing"] = Self.writingNow(under: EidisKnowledgeDesk.home.appendingPathComponent("packages"), names: ["article.md"], since: k.startedAt)
            return p
        }
        let r = EidisWorkroom.report(video: nil, now: now)
        if !r.now.isEmpty { return Self.workLive(r, live: EidisWorkroom.livePayload(r, now: now)) }
        // 쉬는 중: 수집 · AI Update · Knowledge 중 가장 최근에 끝난 것
        let cAt = c.startedAt ?? Self.lastRunAt() ?? .distantPast
        let aAt = EidisAIUpdateDesk.lastRunAt() ?? .distantPast, kAt0 = EidisKnowledgeDesk.lastRunAt() ?? .distantPast
        if max(aAt, kAt0) > cAt {
            var p = aAt > kAt0
                ? EidisAIUpdateDesk.live(a.lastEvents(), running: false, started: aAt, now: now, thumb: liveThumb)
                : EidisKnowledgeDesk.live(k.lastEvents(), running: false, started: kAt0, now: now, thumb: liveThumb)
            var m = p["mission"] as? [String: Any] ?? [:]
            m["tone"] = "idle"
            m["sub"] = [(m["sub"] as? String) ?? "", "다음 수집 " + JarvisCollector.nextSlot(now: now, times: JarvisCollector.times())].joined(separator: " · ")
            p["mission"] = m
            return p
        }
        var p = Self.collectorLive(c.lastEvents(), running: false, started: c.startedAt ?? Self.lastRunAt(), now: now)
        var m = p["mission"] as? [String: Any] ?? [:]
        m["title"] = "쉬는 중"
        m["sub"] = ["마지막 일 · 자료 수집" + ((m["when"] as? String).map { " " + $0 } ?? ""),
                    "다음 수집 " + JarvisCollector.nextSlot(now: now, times: JarvisCollector.times())].joined(separator: " · ")
        m["tone"] = "idle"
        p["mission"] = m
        return p
    }

    /// 2026-12-16 DECHIVE "지금 진행하고 있는 걸 써줘야 되는데 검수 검토중만 나오자나":
    /// 작업대가 이번에 쓰고 있는 진짜 원고(article.md · update.md) 본문. 이번 작업 시작 뒤에 바뀐 파일만 · 없으면 nil (지어내지 않는다).
    nonisolated static func writingNow(under root: URL, names: Set<String>, since: Date?) -> [String: Any]? {
        guard let since else { return nil }
        let fm = FileManager.default
        guard let walk = fm.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else { return nil }
        var best: (URL, Date)?
        for case let f as URL in walk {
            if walk.level > 4 { walk.skipDescendants(); continue }
            guard names.contains(f.lastPathComponent),
                  let m = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, m >= since.addingTimeInterval(-5) else { continue }
            if best == nil || m > best!.1 { best = (f, m) }
        }
        guard let (f, _) = best, var text = try? String(contentsOf: f, encoding: .utf8) else { return nil }
        var title = ""
        if text.hasPrefix("---"), let end = text.range(of: "\n---", range: text.index(text.startIndex, offsetBy: 3)..<text.endIndex) {
            let front = String(text[..<end.lowerBound])
            for line in front.split(separator: "\n") where line.hasPrefix("title:") {
                title = line.dropFirst(6).trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            }
            text = String(text[end.upperBound...])
        }
        return ["file": f.deletingLastPathComponent().lastPathComponent + "/" + f.lastPathComponent, "title": title,
                "text": String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(6000))]
    }

    nonisolated static func lastRunAt() -> Date? {
        guard let d = try? Data(contentsOf: JarvisCollector.home.appendingPathComponent("last-run.json")),
              let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], let at = o["at"] as? String else { return nil }
        return ISO8601DateFormatter().date(from: at)
    }

    nonisolated static func when(_ d: Date?, now: Date) -> String? {
        guard let d else { return nil }
        let cal = JarvisCollector.kst
        let f = DateFormatter(); f.calendar = cal; f.timeZone = cal.timeZone
        f.dateFormat = cal.isDate(d, inSameDayAs: now) ? "'오늘' HH:mm" : "M월 d일 HH:mm"
        return f.string(from: d)
    }

    // MARK: 수집 (run_collect.py · sort_review.py가 한 줄씩 내는 기록)

    nonisolated static let collectSteps = ["수집", "거르기", "칸 나누기", "검사", "검토", "다시 찾기", "칸에 넣기", "제안"]
    nonisolated static let laneName: [String: String] = ["ai_update": "AI Update", "knowledge": "Knowledge", "radio": "라디오",
                                                       "blog": "블로그", "impact": "영향", "drop": "제외"]

    nonisolated static func collectorLive(_ lines: [String], running: Bool, started: Date?, now: Date) -> [String: Any] {
        let ev: [[String: Any]] = lines.compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] }
        func n(_ v: Any?) -> Int { (v as? Int) ?? Int((v as? Double) ?? 0) }
        var names: [String: String] = [:], order: [String] = [], srcState: [String: String] = [:]
        var term: [[String: String]] = [], done = Set<Int>(), cur = -1, failed = false, total = 0, next = ""
        var items: [[String: Any]] = [], laneOf: [String: String] = [:], verdictOf: [String: String] = [:]
        var lanesWritten: [String: Int] = [:], proposed: [[String: Any]] = []
        func say(_ k: String, _ t: String) { term.append(["k": k, "t": t]) }
        for e in ev {
            switch e["event"] as? String ?? "" {
            case "begin":
                cur = max(cur, 0); total = n(e["total"]); next = e["next"] as? String ?? ""
                for s in (e["sources"] as? [[String: Any]]) ?? [] {
                    let id = s["id"] as? String ?? ""; names[id] = s["name"] as? String ?? id; order.append(id); srcState[id] = "wait"
                }
                say("cmd", "$ python3 run_collect.py" + (next.isEmpty ? "" : " --next \(next)"))
                say("info", "\(total)곳에서 모으기 시작")
            case "start":
                if let id = e["id"] as? String { srcState[id] = "run" }
            case "done":
                let id = e["id"] as? String ?? "", ok = (e["status"] as? String ?? "") == "ok"
                srcState[id] = ok ? "ok" : "fail"
                let ms = n(e["ms"])
                say(ok ? "ok" : "fail", (ok ? "[OK] " : "[FAIL] ") + (names[id] ?? id)
                    + (ok ? " · \(n(e["count"]))건" : " · " + (e["status"] as? String ?? "")) + (ms > 0 ? String(format: " · %.1fs", Double(ms) / 1000) : ""))
            case "finish":
                done.formUnion([0, 1]); cur = max(cur, 2)
                let cands = (e["candidates"] as? [[String: Any]]) ?? [], junk = (e["junk"] as? [[String: Any]]) ?? []
                say("ok", "[OK] \(n(e["ok"]))/\(n(e["total"]))곳 · 새 후보 \(cands.count)건 · 걸러냄 \(junk.count)건"
                    + ((e["seconds"] as? Double).map { String(format: " · %.1f초", $0) } ?? ""))
                for j in junk.prefix(6) { say("dim", "  걸러냄 · " + (names[j["source"] as? String ?? ""] ?? (j["source"] as? String ?? "")) + " · " + (j["title"] as? String ?? "")) }
            case "items":
                cur = max(cur, 2); items = (e["items"] as? [[String: Any]]) ?? []
                say("cmd", "$ python3 sort_review.py  # claude -p 칸 나누기")
                say("info", "칸 나누기 · \(items.count)건")
            case "sorted":
                done.insert(2); cur = max(cur, 3)
                var count: [String: Int] = [:]
                for r in (e["results"] as? [[String: Any]]) ?? [] {
                    let lane = r["lane"] as? String ?? ""; laneOf[r["id"] as? String ?? ""] = lane; count[lane, default: 0] += 1
                }
                say("ok", "[OK] 칸 나눔 · " + count.sorted { $0.key < $1.key }.map { "\(laneName[$0.key] ?? $0.key) \($0.value)" }.joined(separator: " · "))
            case "checked":
                cur = max(cur, 3)
                let ch = (e["checks"] as? [String: Any]) ?? [:]
                let mark = [("link", "링크"), ("official", "공식"), ("dated", "날짜"), ("fresh", "최근")].map { k, v in
                    v + (ch[k] == nil ? "–" : (Self.passed(ch[k]) ? "✓" : "✗"))
                }.joined(separator: " ")
                let id = e["id"] as? String ?? ""
                let title = (items.first { $0["id"] as? String == id }?["title"] as? String) ?? id
                say("info", "검사 · " + String(title.prefix(22)) + " · " + mark)
            case "reviewed":
                done.formUnion([3, 4]); cur = max(cur, 5)
                var v: [String: Int] = [:]
                for r in (e["results"] as? [[String: Any]]) ?? [] {
                    let id = r["id"] as? String ?? "", verdict = r["verdict"] as? String ?? ""
                    verdictOf[id] = verdict; v[verdict, default: 0] += 1
                    if let lane = r["lane"] as? String { laneOf[id] = lane }
                }
                say("cmd", "$ claude -p  # 형법당 검토 (따로 채점)")
                say("ok", "[OK] 검토 · 통과 \(v["pass"] ?? 0) · 확인 필요 \(v["hold"] ?? 0) · 반려 \(v["reject"] ?? 0)")
            case "refind_start":
                cur = max(cur, 5)
                say("cmd", "$ claude -p --allowedTools WebSearch WebFetch  # 확인 필요 \(((e["ids"] as? [Any]) ?? []).count)건 공식 원문 다시 찾기")
            case "refind":
                done.insert(5); cur = max(cur, 6)
                for r in (e["results"] as? [[String: Any]]) ?? [] {
                    let id = r["id"] as? String ?? ""
                    let title = (items.first { $0["id"] as? String == id }?["title"] as? String) ?? id
                    let ok = (r["solved"] as? Bool) == true
                    if ok { verdictOf[id] = "pass" }
                    say(ok ? "ok" : "dim", (ok ? "[찾음] " : "[못 찾음] ") + String(title.prefix(26)) + " · " + String((r["note"] as? String ?? "").prefix(70)))
                }
            case "distributed":
                done.formUnion([5, 6]); cur = max(cur, 7)
                lanesWritten = ((e["lanes"] as? [String: Any]) ?? [:]).mapValues { n($0) }
                say("ok", "[OK] 수신함에 씀 · " + lanesWritten.sorted { $0.key < $1.key }.map { "\($0.key).jsonl +\($0.value)" }.joined(separator: " "))
            case "proposed":
                done.insert(7); cur = 8
                proposed = (e["results"] as? [[String: Any]]) ?? []
                say("ok", "[OK] 이디스 제안 \(proposed.count)건")
                for p in proposed.prefix(4) { say("dim", "  + \(laneName[p["lane"] as? String ?? ""] ?? "") · \(p["title"] as? String ?? "")") }
            case "fail":
                failed = true; say("fail", "[FAIL] 수집이 멈췄어요")
            default: break
            }
        }
        if !running, !ev.isEmpty, !failed { say("dim", "— 끝") }

        let steps: [[String: String]] = collectSteps.enumerated().map { i, name in
            let st: String
            if done.contains(i) { st = "done" }
            else if running && i == max(cur, 0) { st = "run" }
            else if failed && i == max(cur, 0) { st = "fail" }
            else if !running && !ev.isEmpty && i < cur { st = "skip" }
            else { st = "wait" }
            return ["name": name, "st": st]
        }

        // 가운데 큰 칸: 모으는 중이면 곳마다 상태, 그다음은 고른 후보
        var preview: [String: Any] = ["kind": "empty", "text": ev.isEmpty ? "아직 수집 기록이 없어요" : "새로 들어온 후보가 없어요"]
        if cur <= 1, !order.isEmpty, running {
            preview = ["kind": "sources", "items": order.map { ["name": names[$0] ?? $0, "st": srcState[$0] ?? "wait"] }]
        } else if !items.isEmpty || !proposed.isEmpty {
            var rows: [[String: String]] = items.map { it in
                let id = it["id"] as? String ?? ""
                return ["t": it["title"] as? String ?? "", "src": it["name"] as? String ?? (it["source"] as? String ?? ""),
                        "lane": laneName[laneOf[id] ?? ""] ?? "", "v": verdictOf[id] ?? ""]
            }
            rows += proposed.map { ["t": $0["title"] as? String ?? "", "src": "이디스 제안", "lane": laneName[$0["lane"] as? String ?? ""] ?? "",
                                    "v": $0["verdict"] as? String ?? ""] }
            preview = ["kind": "items", "items": rows]
        } else if !order.isEmpty {
            preview = ["kind": "sources", "items": order.map { ["name": names[$0] ?? $0, "st": srcState[$0] ?? "wait"] }]
        }

        // 가운데 작은 칸: 실제로 있는 파일만
        let fm = FileManager.default, home = JarvisCollector.home
        var files: [[String: String]] = []
        if done.contains(0) {
            for f in ["radar/latest.json", "radar/latest.md"] where fm.fileExists(atPath: home.appendingPathComponent(f).path) {
                files.append(["name": f, "note": "수집 결과"])
            }
        }
        for (lane, k) in lanesWritten.sorted(by: { $0.key < $1.key }) where fm.fileExists(atPath: home.appendingPathComponent("inbox/\(lane).jsonl").path) {
            files.append(["name": "inbox/\(lane).jsonl", "note": "+\(k)"])
        }

        let ok = srcState.values.filter { $0 == "ok" }.count
        var mission: [String: Any] = ["title": "자료 수집", "tone": failed ? "fail" : (running ? "run" : "done"), "job": "collect"]
        mission["when"] = when(started, now: now)
        mission["sub"] = running
            ? ([next.isEmpty ? nil : "\(next) 수집", total > 0 ? "\(ok)/\(total)곳" : nil].compactMap { $0 }.joined(separator: " · "))
            : ([when(started, now: now), total > 0 ? "\(ok)/\(total)곳" : nil].compactMap { $0 }.joined(separator: " · "))
        if let started { mission["since"] = Int(started.timeIntervalSince1970) }
        return ["mission": mission, "steps": steps, "term": Array(term.suffix(60)), "preview": preview, "files": files, "running": running]
    }

    /// 검사 값: true · "ok" · 200번대 숫자면 통과
    nonisolated static func passed(_ v: Any?) -> Bool {
        if let b = v as? Bool { return b }
        if let i = v as? Int { return (200..<400).contains(i) }
        if let s = v as? String { return ["ok", "200", "true", "yes"].contains(s.lowercased()) }
        return false
    }

    // MARK: 다른 일 (밤 사슬 · AI Update · 수리공 … EidisWorkroom 기록)

    static func workLive(_ r: EidisWorkroom.Report, live: [String: Any]) -> [String: Any] {
        let tone = live["tone"] as? String ?? "run"
        let mission: [String: Any] = ["title": live["head"] as? String ?? (r.now.first?.name ?? ""), "sub": live["sub"] as? String ?? "",
                                      "tone": tone == "idle" ? "idle" : (tone == "fail" ? "fail" : "run"), "job": "work"]
        func st(_ t: EidisWorkroom.Tone) -> String {
            switch t { case .run: return "run"; case .done, .fixed: return "done"; case .fail: return "fail"; case .skip: return "skip"; case .wait: return "wait" }
        }
        let chainRunning = r.chain.contains { $0.tone == .run }
        let steps = (chainRunning ? r.chain : r.now).map { ["name": $0.key, "st": st($0.tone)] }
        var term: [[String: String]] = r.logTitle.isEmpty ? [] : [["k": "cmd", "t": "# " + r.logTitle]]
        term += r.log.map { line in
            ["k": line.hasPrefix("✗") ? "fail" : (line.hasPrefix("✓") ? "ok" : (line.hasPrefix("▶") ? "cmd" : "info")), "t": line]
        }
        let made = (live["made"] as? [[String: String]]) ?? []
        var preview: [String: Any] = ["kind": "empty", "text": "만들어지는 것이 아직 없어요"]
        if let img = made.last(where: { !($0["img"] ?? "").isEmpty }) {
            preview = ["kind": "image", "img": img["img"] ?? "", "label": img["label"] ?? ""]
        } else if let doc = live["doc"] as? [String: String] {
            preview = ["kind": "doc", "title": doc["title"] ?? "", "text": doc["text"] ?? "", "file": doc["file"] ?? ""]
        } else if let hook = live["hook"] as? String {
            preview = ["kind": "doc", "title": "첫 줄", "text": hook, "file": "threads.txt"]
        }
        var files: [[String: String]] = made.map { ["name": ($0["label"] ?? $0["text"] ?? ""), "note": $0["img"] == nil ? "초안" : "그림", "img": $0["img"] ?? ""] }
        if let doc = live["doc"] as? [String: String], let f = doc["file"] { files.append(["name": f, "note": "초안"]) }
        return ["mission": mission, "steps": steps, "term": term, "preview": preview, "files": files, "running": true]
    }
}
