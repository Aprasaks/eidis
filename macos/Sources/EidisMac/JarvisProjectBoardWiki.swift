import Foundation

/// "위키 열어 줘" 창유리 보드와 "상세정보 보여 줘" 위키 대시보드 (2026-12-03 DECHIVE).
/// 창문은 간단하게: 쌓인 지식 수 + 분야별 수. 상세에서 위키 자동화가 도는 모습·다음 주제·최근 발행을 본다.
/// SNS는 넣지 않는다 (위키 사이트만). 읽기만 한다.
extension JarvisProjectBoard {
    /// 사이트 분야 12개 (dechive.wiki/domains/…) — 순서는 화면에 늘어놓는 기본 순서
    nonisolated static let wikiDomains: [(key: String, name: String)] = [
        ("history", "역사"), ("philosophy", "철학"), ("science", "과학"), ("technology", "기술"),
        ("earth", "지구"), ("space", "우주"), ("life", "생명"), ("health", "건강"),
        ("humanities", "인문"), ("society", "사회"), ("economics", "경제"), ("arts-culture", "예술·문화"),
    ]

    struct WikiFacts {
        var total = 0
        var counts: [String: Int] = [:]
        var week = 0
        var recent: [(title: String, day: String)] = []   // 발행 반영 커밋 (yyyy-MM-dd)
        var night: [String: Any] = [:]                     // 가장 최근 밤 기록
        var item: JarvisWikiApprovals.Item?                // 그 밤의 글
        var waiting = 0
        var nextTopics: [[String: Any]] = []

        var started: Int { counts.values.filter { $0 > 0 }.count }
        var lead: (name: String, n: Int)? {
            JarvisProjectBoard.wikiDomains.compactMap { d in counts[d.key].map { (d.name, $0) } }.max { $0.1 < $1.1 }
        }
    }

    nonisolated static func wikiFacts() -> WikiFacts {
        var w = WikiFacts()
        let home = FileManager.default.homeDirectoryForCurrentUser
        let site = home.appendingPathComponent("Desktop/dechive-wiki-site")
        if let data = try? Data(contentsOf: site.appendingPathComponent("content/snapshot.json")),
           let snap = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let entries = snap["entries"] as? [[String: Any]] {
            w.total = entries.count
            for e in entries { w.counts[e["primary_domain"] as? String ?? "", default: 0] += 1 }
        }
        // 발행 날짜는 스냅샷에 없어서, 사이트 저장소의 "위키 발행 반영: 제목" 커밋으로 본다.
        let log = gitLog(site, ["log", "-40", "--date=short", "--format=%ad\t%s", "--grep=위키 발행 반영"])
        let weekAgo = JarvisWikiNightShift.dayKey(Date().addingTimeInterval(-6 * 86400))
        for line in log.split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
            guard parts.count == 2, let colon = parts[1].range(of: ": ") else { continue }
            let title = String(parts[1][colon.upperBound...])
            w.recent.append((title, parts[0]))
            if parts[0].replacingOccurrences(of: "-", with: "") >= weekAgo { w.week += 1 }
        }
        // 오늘 밤 기록(01:00 이전이면 어제 밤)과 그 글
        let today = JarvisWikiNightShift.dayKey()
        w.night = JarvisWikiNightShift.record(today)
        if w.night.isEmpty { w.night = JarvisWikiNightShift.record(JarvisWikiNightShift.dayKey(Date().addingTimeInterval(-86400))) }
        if let slug = w.night["slug"] as? String, JarvisWikiApprovals.validSlug(slug) { w.item = JarvisWikiApprovals.load(slug) }
        w.waiting = JarvisWikiApprovals.waitingCount()
        w.nextTopics = JarvisWikiApprovals.nextTopicsPayload()
        return w
    }

    nonisolated static func gitLog(_ repo: URL, _ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", repo.path] + args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return "" }
        let out = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: out, as: UTF8.self)
    }

    /// 오늘 위키 글이 어디까지 왔는지 한 줄 (창문 "다음 →" 자리)
    nonisolated static func wikiStatusLine(_ w: WikiFacts) -> String {
        let topic = (w.nextTopics.first?["title"] as? String).map { "다음 주제 " + $0 + " · 01:00" }
        guard let item = w.item else { return topic ?? "다음 주제 없음 · 후보를 골라 주세요" }
        let t = JarvisWikiNightShift.topicPart(of: item.title)
        switch item.status {
        case "ready": return t + " · 승인 대기"
        case "approved": return t + " · 승인됨, " + (item.publishDay == JarvisWikiNightShift.dayKey() ? "오늘" : "내일") + " 21:30 발행"
        case "published": return topic ?? (t + " · 발행됨")
        case "failed": return t + " · 발행 실패"
        case "makeFailed": return t + " · 제작 실패"
        case "rejected": return topic ?? (t + " · 보류")
        default: return t + " · 만드는 중"
        }
    }

    // MARK: 창문 (하늘 보드)

    nonisolated static func wiki() -> Snapshot {
        let w = wikiFacts()
        var s = Snapshot()
        s.big = "\(w.total)"; s.sub = "편의 지식"
        s.say = "지식 \(w.total)편이 쌓였어요"
        s.facts = [["축적된 지식", "\(w.total)", ""],
                   ["이번 주", "+\(w.week)", w.week > 0 ? "up" : ""],
                   ["분야", "\(w.started)/\(wikiDomains.count)", ""]]
        s.metrics = s.facts.map { [$0[0], $0[1]] }
        // 분야별 수: 많은 순, 빈 분야는 뒤에 흐리게
        s.chips = wikiDomains.map { [$0.name, "\(w.counts[$0.key] ?? 0)"] }
            .enumerated().sorted { (Int($0.element[1]) ?? 0, -$0.offset) > (Int($1.element[1]) ?? 0, -$1.offset) }.map(\.element)
        s.next = wikiStatusLine(w)
        s.insight = s.say
        s.rows.append(["오늘 위키", s.next, "", w.item?.status == "makeFailed" || w.item?.status == "failed" ? "down" : ""])
        s.wiki = wikiDetail(w)
        var talk = "DECHIVE, 위키에는 지식 \(w.total)편이 쌓였어요."
        if let lead = w.lead { talk += " \(lead.name)가 \(lead.n)편으로 가장 많고, 빈 분야가 \(wikiDomains.count - w.started)개예요." }
        if let item = w.item {
            let t = JarvisWikiNightShift.topicPart(of: item.title)
            switch item.status {
            case "ready": talk += " 오늘 글 \(t)이 승인을 기다려요."
            case "approved": talk += " 오늘 글 \(t)은 승인돼서 21시 반에 발행돼요."
            case "makeFailed": talk += " 오늘 \(t) 제작이 실패했어요. 상세정보에서 어디서 멈췄는지 볼 수 있어요."
            case "failed": talk += " \(t) 발행이 실패했어요."
            default: break
            }
        }
        s.spoken = talk
        return s
    }

    // MARK: 상세 대시보드

    nonisolated static func wikiDetail(_ w: WikiFacts) -> [String: Any] {
        let f = DateFormatter(); f.timeZone = JarvisWikiNightShift.seoul; f.dateFormat = "HH:mm"
        let short = { (day: String) -> String in   // 2026-12-02 → 12/2
            let p = day.split(separator: "-"); return p.count == 3 ? "\(Int(p[1]) ?? 0)/\(Int(p[2]) ?? 0)" : day
        }
        let last = w.recent.first.map { short($0.day) } ?? "–"
        let kpis: [[String]] = [
            ["축적된 지식", "\(w.total)", "편", ""],
            ["이번 주", "+\(w.week)", "편 발행", w.week > 0 ? "up" : ""],
            ["분야", "\(w.started)/\(wikiDomains.count)", "시작한 분야", ""],
            ["승인 대기", "\(w.waiting)", "마지막 발행 " + last, w.waiting > 0 ? "up" : ""],
        ]
        let max = Swift.max(1, w.counts.values.max() ?? 1)
        let cats: [[Any]] = wikiDomains.map { [$0.name, w.counts[$0.key] ?? 0, max] }
            .sorted { ($0[1] as? Int ?? 0) > ($1[1] as? Int ?? 0) }
        let topics: [[String]] = w.nextTopics.prefix(4).map {
            [$0["title"] as? String ?? "", $0["note"] as? String ?? "", ($0["fromTitle"] as? String).map { $0 + "에서" } ?? ""]
        }
        var say = "지식 \(w.total)편 · " + wikiStatusLine(w)
        if let item = w.item, item.status == "makeFailed" { say = "오늘 위키 제작이 멈췄어요 · " + (item.failure ?? "") }
        return ["kind": "wiki", "title": "DECHIVE.WIKI", "when": f.string(from: Date()), "say": say,
                "kpis": kpis, "categories": cats, "flow": wikiFlow(w),
                "topics": topics, "recent": w.recent.prefix(6).map { [$0.title, short($0.day)] }]
    }

    /// 위키 자동화 흐름 (SNS 없음). [아이콘, 단계, 누가, 언제, 결과, 상태(done·run·fail·idle·wait)]
    nonisolated static func wikiFlow(_ w: WikiFacts) -> [[String]] {
        let n = w.night
        let draft = n["draft"] as? String
        let check = (n["check"] as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:]
        let fact = n["factcheck"] as? String ?? ""
        let verify = n["verify"] as? String
        let status = w.item?.status
        let title = (n["title"] as? String).map { JarvisKnowledgeStats.short($0, 22) } ?? ""

        let s1: [String] = switch draft {
        case "drafted": ["완료 · " + title, "done"]
        case "running": ["쓰는 중 · " + title, "run"]
        case "noTopic": ["다음 주제 없음", "fail"]
        case nil: ["대기", "wait"]
        default: ["실패", "fail"]
        }
        let media = check["media"] as? Int ?? 0
        let s2: [String] = draft != "drafted" ? ["–", "idle"] : media > 0 ? ["사진 \(media)장 · 라이선스 확인", "done"] : ["이미지 없음", "fail"]
        let s3: [String] = fact.hasSuffix("PASS") ? ["PASS · 출처 대조", "done"] : fact.hasSuffix("FIXED") ? ["FIXED · 고쳐서 통과", "done"]
            : fact.hasSuffix("FAIL") ? ["FAIL", "fail"] : verify == "failed" ? ["실패", "fail"]
            : draft == "drafted" ? ["확인 중", "run"] : ["–", "idle"]
        let added = (n["nextTopics"] as? [String])?.count
        let s4: [String] = added.map { $0 > 0 ? ["\($0)개 추가", "done"] : ["새 후보 없음", "done"] } ?? (verify == "staged" ? ["–", "idle"] : ["–", "idle"])
        let s5: [String] = verify == "staged" ? ["검토 단계까지 올림", "done"] : verify == "failed" ? ["실패", "fail"] : ["–", "idle"]
        let approvedAt = w.item.flatMap { JarvisWikiApprovals.state($0.slug)["approvedAt"] as? String }
            .flatMap { ISO8601DateFormatter().date(from: $0) }
        let hm = DateFormatter(); hm.timeZone = JarvisWikiNightShift.seoul; hm.dateFormat = "HH:mm"
        let s6: [String] = switch status {
        case "ready": ["기다리는 중", "run"]
        case "approved", "published", "failed": ["승인 " + (approvedAt.map { hm.string(from: $0) } ?? ""), "done"]
        case "rejected": ["보류", "fail"]
        default: ["–", "idle"]
        }
        let s7: [String] = switch status {
        case "published": ["발행됨", "done"]
        case "approved": [(w.item?.publishDay == JarvisWikiNightShift.dayKey() ? "오늘" : "내일") + " 21:30 예정", "wait"]
        case "failed": ["발행 실패", "fail"]
        default: ["–", "idle"]
        }
        let s8: [String] = status == "published" ? ["dechive.wiki 반영", "done"] : ["–", "idle"]
        return [
            ["pen", "초안 쓰기", "Codex", "01:00", s1[0], s1[1]],
            ["camera", "이미지", "EIDIS · Wikimedia", "01:00", s2[0], s2[1]],
            ["check", "출처 확인", "Claude", "02:00", s3[0], s3[1]],
            ["spark", "다음 주제 3개", "Claude", "02:00", s4[0], s4[1]],
            ["radar", "편집실 올리기", "EIDIS", "02:00", s5[0], s5[1]],
            ["phone", "승인", "DECHIVE · 폰", "21:00까지", s6[0], s6[1]],
            ["rocket", "위키 발행", "EIDIS", "21:30", s7[0], s7[1]],
            ["globe", "사이트 반영", "Vercel", "발행 직후", s8[0], s8[1]],
        ]
    }

    /// "상세정보 보여 줘" 위키에서 이디스가 하는 말
    func wikiDetailSpoken() -> String {
        guard let d = snapshot?.wiki else { return "" }
        var talk = "DECHIVE, 위키 상세예요. 왼쪽은 분야별 지식, 가운데는 위키가 매일 도는 순서, 오른쪽은 다음 주제와 최근 발행이에요."
        if let flow = d["flow"] as? [[String]], let stuck = flow.first(where: { $0[5] == "fail" }) {
            talk += " 오늘은 \(stuck[1]) 단계가 \(stuck[4])예요."
        } else if let flow = d["flow"] as? [[String]], let now = flow.first(where: { $0[5] == "run" || $0[5] == "wait" }) {
            talk += " 지금은 \(now[1]) 단계예요."
        }
        if let first = (d["topics"] as? [[String]])?.first { talk += " 오늘 밤 쓸 주제는 \(first[0])예요." }
        return talk
    }
}
