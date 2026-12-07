import Foundation

/// EIDIS 작업실 (2026-12-04 DECHIVE: "작업실에서 보여줘야 하는 건 지금 이디스가 하는 일 전부야").
/// 새벽에 "지금 뭐 해?"·"다 됐어?"를 묻지 않아도 되게, 이디스가 하는 일을 한 화면에 실시간으로 보여 준다.
///
/// - 지금: 실제로 돌고 있는 일 (밤 사슬 단계 · 게시 중 · 영상 작업 · Knowledge 작업 줄)
/// - 밤 사슬: 그날 00:00 발행 → ①~⑧ → 06:00 Threads·폰 알람. 끝났으면 결과 한 줄, 실패면 이유 한 줄
/// - 오늘 밤 예약: 승인된 위키·인스타·Threads가 언제 나가는지
/// - 승인 대기 · 늘 도는 일(마지막으로 돈 시각) · 문제
/// 모두 실제 기록 파일과 앱 상태에서 읽는다. 기록이 없으면 "대기"·"기록 없음"으로만 쓰고 추정하지 않는다.
@MainActor
enum EidisWorkroom {
    enum Tone: String { case run, done, fail, wait, skip, fixed }   // fixed: 오류였는데 고침 (2026-12-04)

    struct Row {
        var time: String
        var name: String
        var tone: Tone
        var detail: String
        var at: Date? = nil          // 늘 도는 일: 마지막으로 돈(오류 난) 시각
        var array: [String] { [time, name, tone.rawValue, detail] }
        /// 고침 기록·화면에서 쓰는 이름 (번호 뺀 것): "① Knowledge" → "Knowledge"
        var key: String {
            name.first.map { "①②③④⑤⑥⑦⑧".contains($0) } == true ? String(name.dropFirst()).trimmingCharacters(in: .whitespaces) : name
        }
    }

    struct Report {
        var now: [Row] = []          // 지금 도는 일 (time = 시작한 지)
        var chain: [Row] = []        // 그날 밤 사슬
        var tonight: [Row] = []      // 오늘 밤 예약
        var approvals: [[String]] = []   // [이름, 수]
        var workers: [Row] = []      // 늘 도는 일 (time = 마지막으로 돈 시각)
        var sns: [Row] = []          // @eidis.ai 스레드·인스타 운영실 (2026-12-05 · jarvis/sns_ops.py)
        var problems: [Row] { (chain + workers).filter { $0.tone == .fail } }
        var fixed: [Row] { (chain + workers).filter { $0.tone == .fixed } }
        var waiting: Int { approvals.reduce(0) { $0 + (Int($1[1]) ?? 0) } }
        var chainDone: Int
        var nextLine: String
        var log: [String] = []       // 지금 도는 단계가 실제로 하는 일 (몇 줄)
        var logTitle = ""
    }

    private static let home = FileManager.default.homeDirectoryForCurrentUser
    static let lab = home.appendingPathComponent(".jarvis-lab")

    // MARK: 모으기

    /// video: 서버 /api/workroom 응답 (영상 작업실). 서버가 없으면 nil.
    static func report(video: [String: Any]?, now: Date = Date()) -> Report {
        let day = JarvisWikiNightShift.dayKey(now)              // yyyyMMdd
        let iso = JarvisKnowledgeDailyBudget.dayKey(at: now)    // yyyy-MM-dd
        let minute = JarvisWikiNightShift.minutes(now)
        var r = Report(chainDone: 0, nextLine: "")

        // ── 지금
        for step in EidisNightChain.Step.allCases where EidisNightChain.running(step) {
            r.now.append(Row(time: "", name: number(step) + " " + step.label, tone: .run, detail: liveDetail(step)))
        }
        if JarvisAgentTerminalBay.shared.isAnyRunning, !EidisNightChain.running(.knowledge) {
            r.now.append(Row(time: "", name: "Knowledge 작업 줄", tone: .run, detail: JarvisAgentTerminalBay.shared.nightShiftStatus))
        }
        if JarvisInstagramPublisher.shared.publishing { r.now.append(Row(time: "", name: "인스타 게시", tone: .run, detail: "슬라이드를 올리는 중")) }
        if JarvisThreadsPublisher.shared.publishing { r.now.append(Row(time: "", name: "Threads 게시", tone: .run, detail: "글을 올리는 중")) }
        if let job = (video?["jobs"] as? [[String: Any]])?.first, job["state"] as? String == "running" {
            let started = (job["started_at"] as? String).flatMap(ISO8601DateFormatter.fractional.date(from:))
            r.now.append(Row(time: started.map { ago($0, now) } ?? "", name: "영상 작업",
                             tone: .run, detail: (job["title"] as? String ?? "") + ((job["last"] as? String).map { " · " + short($0, 50) } ?? "")))
        }

        if let step = EidisNightChain.Step.allCases.first(where: { EidisNightChain.running($0) }) {
            r.logTitle = number(step) + " " + step.label
            r.log = activity(step, day: day, iso: iso)
        }
        // AI Update (낮 08~22시 · 2026-12-05부터 동작 줄이 days/<day>/stream.jsonl에 남는다)
        if JarvisAIUpdateDaily.shared.running {
            r.now.append(Row(time: "", name: "AI Update 초안", tone: .run, detail: "공식 원문 확인 · 그림 · 초안"))
            if r.logTitle.isEmpty {
                r.logTitle = "AI Update 초안"
                r.log = EidisLive.tail(JarvisAIUpdateDaily.days.appendingPathComponent(iso).appendingPathComponent("stream.jsonl"))
            }
        }
        // 이디스 수리공이 오류를 고치는 중 (2026-12-05 · EidisRepair → jarvis/repair.py)
        let repairs = EidisRepair.repairs()
        if let fixing = repairs.last(where: { $0["state"] as? String == "running" }) {
            let name = fixing["name"] as? String ?? ""
            r.now.append(Row(time: "", name: "🔧 \(name) 고치는 중", tone: .run, detail: fixing["doing"] as? String ?? "원인 찾는 중"))
            if r.logTitle.isEmpty {
                r.logTitle = "🔧 \(name) 오류 고치는 중"
                let steps = (fixing["log"] as? [String]) ?? []
                r.log = ["원래 오류: " + short(fixing["detail"] as? String ?? "", 90)] + (steps.isEmpty ? ["지금: " + (fixing["doing"] as? String ?? "원인 찾는 중")] : steps)
            }
        }

        // @eidis.ai SNS 운영실 (2026-12-05 DECHIVE: "이거 이디스에 넣을 거야, 이디스에서 확인할 수 있게")
        let ops = snsOps()
        if let job = ops.history.last(where: { $0["state"] as? String == "running" }) {
            let name = "📣 " + snsName(job)
            r.now.append(Row(time: date(job["at"]).map { ago($0, now) } ?? "", name: name, tone: .run, detail: job["doing"] as? String ?? "규칙 읽는 중"))
            if r.logTitle.isEmpty {
                r.logTitle = name
                r.log = snsActivity(job)
            }
        }
        r.sns = snsRows(ops: ops, minute: minute, now: now)

        // 드라이브 보관함 (2026-12-06 DECHIVE: "파일 지우는 중, 업로드 하는 걸 이디스에서도 볼 수 있게" · jarvis/archive.py)
        let arc = archiveStatus()
        if arc["state"] as? String == "running" {
            r.now.append(Row(time: date(arc["started_at"]).map { ago($0, now) } ?? "", name: "☁️ 드라이브 보관", tone: .run, detail: archiveLine(arc)))
            if r.logTitle.isEmpty {
                r.logTitle = "☁️ 드라이브 보관"
                r.log = Array(((arc["log"] as? [String]) ?? []).suffix(7))
            }
        }

        // ── 밤 사슬 (그날 00:00 ~ 06:00)
        r.chain.append(wikiPublishRow(day: day, minute: minute))
        r.chain.append(instagramRow(day: day, minute: minute))
        for step in EidisNightChain.Step.allCases {
            let row = stepRow(step, day: day, iso: iso, minute: minute)
            if row.tone == .done || row.tone == .skip { r.chainDone += 1 }
            r.chain.append(row)
        }
        r.chain.append(threadsRow(day: day, minute: minute))
        let alarmSent = UserDefaults.standard.bool(forKey: "eidis.nightChain.morning." + day)
        r.chain.append(Row(time: "06:00", name: "폰 알람", tone: alarmSent ? .done : .wait,
                           detail: alarmSent ? "밤새 한 일 + 승인 대기를 보냈어요" : "사슬이 끝나면 보내요"))

        // ── 오늘 밤 예약
        let approvedWiki = wikiDrafts().filter { ($0["approvedAt"] as? String) != nil && $0["published"] == nil && $0["dryRun"] as? Bool != true }
        r.tonight.append(Row(time: "00:00", name: "위키 발행", tone: approvedWiki.isEmpty ? .skip : .wait,
                             detail: approvedWiki.isEmpty ? "승인된 글 없음" : approvedWiki.compactMap { $0["title"] as? String }.joined(separator: ", ")))
        let ig = JarvisCarouselRunner.shared.approvalQueue().approvedTitle
        r.tonight.append(Row(time: "00:00", name: "인스타", tone: ig == nil ? .skip : .wait, detail: ig.map { short($0, 50) } ?? "승인된 캐러셀 없음"))
        let thread = nextThread()
        r.tonight.append(Row(time: "06:00", name: "Threads", tone: thread == nil ? .skip : .wait, detail: thread.map { short($0, 50) } ?? "승인된 글 없음"))
        r.tonight.append(Row(time: "00:10", name: "밤 사슬", tone: .wait, detail: "Knowledge부터 기억 후보까지 8단계"))

        // ── 승인 대기
        let letter = EidisNightChain.letterLine().pending
        r.approvals = [["Knowledge", "\(JarvisWikiNightShift.knowledgeWaitingCount())"],
                       ["위키", "\(JarvisWikiApprovals.waitingCount())"],
                       ["SNS", "\(JarvisCarouselRunner.shared.approvalQueue().waiting)"],
                       ["레터", "\(letter)"],
                       ["AI Update", "\(JarvisAIUpdateDaily.phoneReviews().count)"],   // 2026-12-05: 폰엔 2편 대기인데 작업실은 0이었다
                       ["기억 후보", "\(JarvisPhoneLearning.shared.ranNight(iso) ? JarvisPhoneLearning.shared.lastNightCount : 0)"]]

        // ── 늘 도는 일
        r.workers = workers(video: video, now: now)

        // ── 고친 오류 (DECHIVE: "오류 생긴 건 내가 항상 고칠 거니까 고쳐졌다고도 보여줘야지")
        applyFixes(&r, day: day)
        applyRetries(&r, day: day, ledger: EidisRetry.ledger())
        applyRepairs(&r, day: day, repairs: repairs)
        r.chainDone = r.chain.filter { row in row.key != row.name && [.done, .skip, .fixed].contains(row.tone) }.count

        // ── 다음
        r.nextLine = nextScheduled(minute: minute, now: now)
        return r
    }

    // MARK: 화면에 보낼 것

    static func detailPayload(_ r: Report, now: Date = Date()) -> [String: Any] {
        let f = DateFormatter(); f.locale = Locale(identifier: "ko_KR"); f.timeZone = TimeZone(identifier: "Asia/Seoul"); f.dateFormat = "M월 d일 HH:mm"
        let dayLabel: String = { let g = DateFormatter(); g.locale = Locale(identifier: "ko_KR"); g.timeZone = TimeZone(identifier: "Asia/Seoul"); g.dateFormat = "M월 d일"; return g.string(from: now) }()
        return ["kind": "workroom", "title": "EIDIS 작업실", "when": f.string(from: now), "say": say(r),
                "kpis": [["지금 하는 일", "\(r.now.count)", r.now.isEmpty ? "쉬는 중" : "개 도는 중", r.now.isEmpty ? "" : "up"],
                         ["밤 사슬", "\(r.chainDone)/8", dayLabel + " 새벽", r.chainDone == 8 ? "up" : ""],
                         ["승인 대기", "\(r.waiting)", "건", r.waiting > 0 ? "warn" : ""],
                         ["문제", "\(r.problems.count)", r.problems.isEmpty ? (r.fixed.isEmpty ? "없음" : "고침 \(r.fixed.count)건") : "건" + (r.fixed.isEmpty ? "" : " · 고침 \(r.fixed.count)"), r.problems.isEmpty ? "up" : "down"]],
                "now": r.now.map(\.array), "chain": r.chain.map(\.array), "tonight": r.tonight.map(\.array),
                "approvals": r.approvals, "workers": r.workers.map(\.array), "sns": r.sns.map(\.array), "problems": r.problems.map(\.array), "fixed": r.fixed.map(\.array),
                "next": r.nextLine, "chainTitle": dayLabel + " 밤 사슬",
                "log": r.log, "logTitle": r.logTitle, "live": livePayload(r, now: now), "rooms": roomsPayload(r), "flows": flowsPayload(r, now: now), "selected": selected ?? ""]
    }

    // MARK: 실시간 작업 줄 (2026-12-04 DECHIVE: "실시간으로 작업 돌아가는 게 보이게")

    /// 지금 도는 단계가 실제로 하고 있는 일 몇 줄 (오래된 것 → 새 것). 기록이 없으면 빈 배열.
    static func activity(_ step: EidisNightChain.Step, day: String, iso: String, limit: Int = 7) -> [String] {
        switch step {
        case .knowledge:
            let logs = JarvisAgentTerminalBay.shared.lane(.codex).logs
            return Array(logs.compactMap(humanize).suffix(limit))
        case .wikiDraft:
            return tail(lab.appendingPathComponent("wiki/night/\(day)-codex.log"), limit: limit, map: humanize)
        case .wikiVerify, .sns:
            guard let dir = latestRun() else { return [] }
            return tail(dir.appendingPathComponent("run.log"), limit: limit) { line in
                let t = line.trimmingCharacters(in: .whitespaces)
                return t.isEmpty ? nil : short(t, 110)
            }
        case .letter:
            // 2026-12-05: claude-live 래퍼가 남긴 동작 줄이 있으면 그걸 보여 준다
            let stream = EidisLive.tail(JarvisLetterDaily.streamURL(day), limit: limit)
            if !stream.isEmpty { return stream }
            // 레터는 끝날 때만 결과를 쓴다 → 오늘 편집 폴더에 생기는 파일로 진행을 보여 준다
            let dir = JarvisLetterDaily.work.appendingPathComponent("editorial/daily/\(iso)")
            let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
                .filter { !$0.hasDirectoryPath }
                .sorted { (modified($0) ?? .distantPast) < (modified($1) ?? .distantPast) }
            return files.suffix(limit).map { f in
                let name = f.lastPathComponent
                let what = name.hasSuffix(".ko.md") ? "기사 초안" : name.hasSuffix(".images.json") ? "사진 고르기" :
                    name == "briefs.json" ? "짧은 소식" : name == "drafts.json" ? "초안 목록" : "파일"
                return (modified(f).map { clockTime($0) + "  " } ?? "") + what + " · " + name
            }
        case .youtube:
            let steps = (json(lab.appendingPathComponent("youtube/night.json"))?["steps"] as? [String: String]) ?? [:]
            let parts: [(String, String)] = [("collect", "하루 숫자 모으기"), ("judge", "제목 판정"), ("propose", "제목 제안"), ("radio", "라디오 주제 추천")]
            return parts.map { (k: String, v: String) -> String in
                guard let st = steps[k] else { return "… " + v }
                return "✓ " + v + (st == "done" ? "" : " · " + st)
            }
        case .topicScout, .phoneMemory:
            return [liveDetail(step)]
        }
    }

    /// Codex --json 한 줄 → 사람이 읽는 한 줄. 의미 없는 줄은 nil.
    nonisolated static func humanize(_ line: String) -> String? {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        guard t.hasPrefix("{"), let j = (try? JSONSerialization.jsonObject(with: Data(t.utf8))) as? [String: Any] else {
            return String(t.prefix(110))
        }
        if let event = j["event"] as? String {           // Sanity 등록 스크립트
            let names = ["LOCAL_VALIDATED": "검사 통과", "CATEGORY_CONFIRMED": "분류 확인", "ASSET_UPLOADED": "그림 올림",
                         "STAGED_READBACK_OK": "검토 등록 · 다시 읽기 확인"]
            return "Sanity · " + (names[event] ?? event) + ((j["name"] as? String).map { " " + $0 } ?? "")
        }
        let type = j["type"] as? String ?? ""
        let item = j["item"] as? [String: Any] ?? [:]
        switch (type, item["type"] as? String ?? "") {
        case ("item.started", "command_execution"):
            var cmd = item["command"] as? String ?? ""
            if let r = cmd.range(of: "-lc ") { cmd = String(cmd[r.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")) }
            return "▸ " + String(cmd.replacingOccurrences(of: "\\\"", with: "\"").prefix(100))
        case ("item.completed", "agent_message"):
            let text = (item["text"] as? String ?? "").split(separator: "\n").first.map(String.init) ?? ""
            return text.isEmpty ? nil : "💬 " + String(text.prefix(100))
        case ("item.completed", "file_change"):
            let paths = (item["changes"] as? [[String: Any]] ?? []).compactMap { ($0["path"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent } }
            return paths.isEmpty ? nil : "✎ " + paths.joined(separator: ", ")
        case ("item.completed", "web_search"), ("item.started", "web_search"):
            return (item["query"] as? String).map { "🔎 " + String($0.prefix(90)) }
        case ("turn.completed", _):
            return "✓ 한 차례 끝"
        default:
            return nil
        }
    }

    private static func tail(_ url: URL, limit: Int, map: (String) -> String?) -> [String] {
        guard let h = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size > 60_000 ? size - 60_000 : 0)
        let text = String(decoding: h.readDataToEndOfFile(), as: UTF8.self)
        return Array(text.split(separator: "\n").compactMap { map(String($0)) }.suffix(limit))
    }

    private static func latestRun() -> URL? {
        JarvisInstagramPublisher.runs().max { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func clockTime(_ d: Date) -> String {
        let f = DateFormatter(); f.timeZone = TimeZone(identifier: "Asia/Seoul"); f.dateFormat = "HH:mm:ss"
        return f.string(from: d)
    }

    static func say(_ r: Report) -> String {
        if let first = r.now.first {
            return "지금 " + first.name + "을 하고 있어요" + (first.detail.isEmpty ? "." : " — " + short(first.detail, 40))
        }
        if let p = r.problems.first { return "지금은 쉬는 중이에요. " + p.name + "에서 문제가 하나 있어요." }
        return "지금은 쉬는 중이에요. " + r.nextLine
    }

    static func spoken(_ r: Report) -> String {
        var talk = "DECHIVE, 작업실이에요. "
        if r.now.isEmpty { talk += "지금 도는 일은 없어요. " } else { talk += "지금 " + r.now.map(\.name).joined(separator: ", ") + "을 하고 있어요. " }
        talk += "오늘 새벽 밤 사슬은 8단계 중 \(r.chainDone)단계 끝났어요."
        if !r.problems.isEmpty { talk += " 문제는 " + r.problems.map(\.name).joined(separator: ", ") + "이에요." }
        if !r.fixed.isEmpty { talk += " " + r.fixed.map(\.name).joined(separator: ", ") + " 오류는 고쳐졌어요." }
        if r.waiting > 0 { talk += " 승인 기다리는 게 \(r.waiting)건 있어요." }
        return talk
    }

    // MARK: 밤 사슬 한 줄씩

    private static func number(_ step: EidisNightChain.Step) -> String {
        ["①", "②", "③", "④", "⑤", "⑥", "⑦", "⑧"][step.rawValue]
    }

    private static func liveDetail(_ step: EidisNightChain.Step) -> String {
        switch step {
        case .knowledge: return JarvisAgentTerminalBay.shared.nightShiftStatus
        case .wikiDraft: return "위키 초안을 쓰는 중 (Codex)"
        case .wikiVerify: return "사실 확인 · 그림 · 다음 주제 (Claude)"
        case .letter: return "기사 고르고 초안 쓰는 중 (Claude)"
        case .sns: return "캐러셀·Threads 만드는 중 (Claude)"
        case .youtube:
            let steps = (json(lab.appendingPathComponent("youtube/night.json"))?["steps"] as? [String: String]) ?? [:]
            return "수집 → 판정 → 제안 · " + (steps.isEmpty ? "시작" : steps.keys.sorted().joined(separator: "·") + " 끝")
        case .topicScout: return "레터 기사에서 새 주제 찾는 중 (Claude Code)"
        case .phoneMemory: return "폰 대화에서 기억 후보 고르는 중 (Claude Code)"
        }
    }

    static func stepRow(_ step: EidisNightChain.Step, day: String, iso: String, minute: Int) -> Row {
        let name = number(step) + " " + step.label
        let start = EidisNightChain.chainWindow.lowerBound
        if EidisNightChain.running(step) { return Row(time: "지금", name: name, tone: .run, detail: liveDetail(step)) }
        // 2026-12-05 Codex 한도: 실패가 아니라 기다리는 것 (다시 하기·수리공을 부르지 않는다)
        if step.usesCodex, !EidisNightChain.done(step) {
            if EidisCodexLimit.skipTonight() {
                return Row(time: "", name: name, tone: .skip, detail: "Codex 한도 · 오늘 밤엔 못 풀려서 건너뛰어요")
            }
            if let u = EidisCodexLimit.until() {
                let f = DateFormatter(); f.timeZone = TimeZone(identifier: "Asia/Seoul"); f.dateFormat = "HH:mm"
                return Row(time: "", name: name, tone: .wait, detail: "Codex 한도 · " + f.string(from: u) + "에 풀리면 시작해요")
            }
        }
        guard EidisNightChain.done(step) else {
            if minute >= step.giveUpMinute {
                return Row(time: clock(step.giveUpMinute), name: name, tone: .fail, detail: "시작하지 못하고 마감이 지났어요")
            }
            return Row(time: minute < start ? clock(start) + "~" : "", name: name, tone: .wait, detail: "앞 단계가 끝나면 시작해요")
        }
        switch step {
        case .knowledge:
            let s = json(JarvisKnowledgeCatalog.root.appendingPathComponent("night-shifts/\(iso)/summary.json")) ?? [:]
            let staged = (s["staged"] as? String ?? "").split(separator: ",").count
            let attempted = (s["attempted"] as? String ?? "").split(separator: ",").count
            let reason = s["reason"] as? String ?? ""
            let bad = reason.contains("실패") || (attempted > 0 && staged < attempted)
            let line = "\(attempted)편 중 \(staged)편 검토 등록" + (reason.isEmpty ? "" : " · " + reason)
            // 밤에 못 한 글이 나중에 검토 등록됐으면(손으로 고쳐서) 고친 것으로 본다
            let codes = (s["attempted"] as? String ?? "").split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
            if bad, !codes.isEmpty, codes.allSatisfy(knowledgeStaged) {
                return Row(time: finished(s["finishedAt"]), name: name, tone: .fixed, detail: "고침 · 나중에 \(codes.count)편 모두 검토 등록 — 원래: " + line)
            }
            return Row(time: finished(s["finishedAt"]), name: name, tone: bad ? .fail : .done, detail: line)
        case .wikiDraft, .wikiVerify:
            let w = JarvisWikiNightShift.record(day)
            let title = w["title"] as? String ?? ""
            if step == .wikiDraft {
                let ok = (w["draft"] as? String) == "drafted"
                return Row(time: "", name: name, tone: ok ? .done : .fail, detail: ok ? title + " 초안" : "초안 실패 · " + (w["draft"] as? String ?? ""))
            }
            let verify = w["verify"] as? String ?? ""
            let fact = (w["factcheck"] as? String ?? "").replacingOccurrences(of: "FACTCHECK: ", with: "사실 확인 ")
            if verify.isEmpty { return Row(time: "", name: name, tone: .skip, detail: "검증할 초안이 없었어요") }
            return Row(time: finished(w["finishedAt"]), name: name, tone: verify == "staged" ? .done : .fail,
                       detail: title + " · " + fact + (verify == "staged" ? " · 승인 대기" : " · " + verify))
        case .letter:
            let l = JarvisLetterDaily.record(day)
            let ok = l["state"] as? String == "done"
            // 2026-12-05: 위키 줄처럼 "승인 대기"를 붙인다 — 줄만 보면 다 끝난 줄 알고 레터 승인을 놓쳤다.
            let waiting = EidisNightChain.letterLine().pending
            return Row(time: finished(l["finishedAt"]), name: name, tone: ok ? .done : .fail,
                       detail: ((l["summary"] as? String) ?? (l["state"] as? String ?? "")) + (ok && waiting > 0 ? " · 승인 대기 (레터 탭)" : ""))
        case .sns:
            guard let meta = snsRun(day: day) else { return Row(time: "", name: name, tone: .skip, detail: "만들 글이 없었어요") }
            let status = meta["status"] as? String ?? ""
            let label = ["review": "승인 대기", "approved": "승인됨", "posted": "게시됨", "rejected": "반려", "staged": "준비됨"][status] ?? status
            return Row(time: "", name: name, tone: status == "failed" ? .fail : .done, detail: short(meta["title"] as? String ?? "", 40) + " · " + label)
        case .youtube:
            let y = json(lab.appendingPathComponent("youtube/night.json")) ?? [:]
            let steps = y["steps"] as? [String: String] ?? [:]
            // 라디오는 2026-12-04 EIDIS에서 뺐다. 제안은 며칠에 한 번이라 "not due"면 "오늘 차례 아님"으로 보여 준다.
            let names = [("collect", "수집"), ("judge", "판정"), ("propose", "제안")]
            let line = names.map { k, v in v + (steps[k] == "done" ? " ✓" : steps[k] == "failed" ? " ✗" : steps[k] == "not due" ? " (오늘 차례 아님)" : " –") }.joined(separator: " · ")
            let state = y["state"] as? String ?? ""
            return Row(time: finished(y["finished_epoch"]), name: name, tone: state == "failed" ? .fail : (state == "skipped" ? .skip : .done),
                       detail: state == "failed" ? "실패 · " + (y["error"] as? String ?? "") : (state == "skipped" ? (y["reason"] as? String ?? "건너뜀") : line))
        case .topicScout:
            let n = JarvisTopicScout.load(iso)?.candidates.count ?? 0
            return Row(time: "", name: name, tone: .done, detail: n == 0 ? "새로 넣을 주제 없음" : "새 주제 후보 \(n)개")
        case .phoneMemory:
            let n = JarvisPhoneLearning.shared.lastNightCount
            return Row(time: "", name: name, tone: .done, detail: n == 0 ? "새 후보 없음" : "기억 후보 \(n)개")
        }
    }

    private static func wikiPublishRow(day: String, minute: Int) -> Row {
        let done = wikiDrafts().filter { $0["publishedDay"] as? String == day }
        let failed = wikiDrafts().filter { $0["publishFailed"] as? Bool == true && $0["publishAttemptDay"] as? String == day }
        if !failed.isEmpty {
            return Row(time: "00:00", name: "위키 발행", tone: .fail,
                       detail: failed.compactMap { $0["title"] as? String }.joined(separator: ", ") + " · " + (failed.first?["failure"] as? String ?? "발행 실패"))
        }
        if !done.isEmpty { return Row(time: "00:00", name: "위키 발행", tone: .done, detail: done.compactMap { $0["title"] as? String }.joined(separator: ", ") + " 발행") }
        return Row(time: "00:00", name: "위키 발행", tone: minute < EidisNightChain.publishWindow.upperBound ? .wait : .skip, detail: "발행할 승인 글이 없었어요")
    }

    private static func instagramRow(day: String, minute: Int) -> Row {
        for dir in JarvisInstagramPublisher.runs() {
            guard let p = json(dir.appendingPathComponent("publish.json")), p["day"] as? String == day else { continue }
            let ok = p["result"] as? String == "posted"
            return Row(time: finished(p["at"]), name: "인스타", tone: ok ? .done : .fail,
                       detail: ok ? "게시됨 · " + title(of: dir) : "안 됨 · " + (p["error"] as? String ?? p["result"] as? String ?? ""))
        }
        return Row(time: "00:00", name: "인스타", tone: EidisNightChain.instagramWindow.contains(minute) ? .wait : .skip, detail: "올릴 승인 캐러셀이 없었어요")
    }

    private static func threadsRow(day: String, minute: Int) -> Row {
        for dir in JarvisInstagramPublisher.runs() {
            guard let p = json(dir.appendingPathComponent("threads-publish.json")), p["day"] as? String == day else { continue }
            let ok = p["result"] as? String == "posted"
            return Row(time: finished(p["at"]), name: "Threads", tone: ok ? .done : .fail,
                       detail: ok ? "게시됨 · " + title(of: dir) : "안 됨 · " + (p["error"] as? String ?? p["result"] as? String ?? ""))
        }
        let window = EidisNightChain.threadsWindow
        return Row(time: "06:00", name: "Threads", tone: minute < window.upperBound ? .wait : .skip,
                   detail: minute < window.upperBound ? "06:00~08:00에 올려요" : "올릴 승인 글이 없었어요")
    }

    // MARK: 늘 도는 일

    private static func workers(video: [String: Any]?, now: Date) -> [Row] {
        var rows: [Row] = []
        let yt = json(lab.appendingPathComponent("youtube/state.json")) ?? [:]
        let ytErr = (yt["last_error"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let ytLast = [date(yt["last_light_at"]), date(yt["last_daily_at"])].compactMap { $0 }.max()
        rows.append(Row(time: ytLast.map { ago($0, now) } ?? "기록 없음", name: "유튜브 숫자 모으기", tone: ytErr == nil ? .done : .fail,
                        detail: ytErr.map { "오류 · " + short($0, 50) } ?? "6시간마다 가볍게 · 매일 밤 전체", at: ytLast))
        let judge = json(lab.appendingPathComponent("youtube/judge.json")) ?? [:]
        let judgeErr = (judge["last_error"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        rows.append(Row(time: date(judge["last_run_at"]).map { ago($0, now) } ?? "기록 없음", name: "유튜브 제목 판정", tone: judgeErr == nil ? .done : .fail,
                        detail: judgeErr.map { "오류 · " + short($0, 50) } ?? "제목 실험 적용·유지·되돌리기"))
        // 라디오 주제 추천은 2026-12-04에 EIDIS에서 뺐다 (라디오는 Claude 앱에서 DECHIVE와 직접). 더 이상 돌지 않으니 줄도 없다.
        let naver = json(lab.appendingPathComponent("naver-blog/state.json")) ?? [:]
        let naverErr = (naver["last_error"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        rows.append(Row(time: (naver["last_run_epoch"] as? Double).map { ago(Date(timeIntervalSince1970: $0), now) } ?? "기록 없음",
                        name: "네이버 블로그 방문자", tone: naverErr == nil ? .done : .fail, detail: naverErr.map { "오류 · " + short($0, 50) } ?? "3시간마다"))
        if let m = modified(lab.appendingPathComponent("growth/daily.json")) {
            rows.append(Row(time: ago(m, now), name: "SNS 팔로워 기록", tone: .done, detail: "인스타·Threads·페이스북 숫자"))
        }
        if let wake = (try? JSONSerialization.jsonObject(with: Data(contentsOf: EidisNightChain.phoneWakeLog))) as? [[String: Any]], let last = wake.last {
            let ok = (last["result"] as? String ?? "").hasPrefix("전송")
            rows.append(Row(time: date(last["at"]).map { ago($0, now) } ?? "", name: "폰 깨우기", tone: ok ? .done : .fail,
                            detail: ok ? "폰에 모아 둔 승인 받아 오기" : "안 됨 · " + (last["result"] as? String ?? ""), at: date(last["at"])))
        }
        // 2026-12-05: AI Update 초안 두 편이 등록에 실패했는데 작업실 어디에도 안 보였다.
        if let rec = json(JarvisAIUpdateDaily.days.appendingPathComponent("\(JarvisAIUpdateDaily.dayKey())/record.json")),
           let state = rec["state"] as? String, state != "running" {
            let failed = (rec["stageFailed"] as? [String]) ?? []
            let staged = (rec["staged"] as? [String]) ?? []
            let at = (rec["finishedAt"] as? Double).map { Date(timeIntervalSince1970: $0) }
            let bad = state == "failed" || !failed.isEmpty
            rows.append(Row(time: at.map { ago($0, now) } ?? "", name: "AI Update 초안", tone: bad ? .fail : .done,
                            detail: bad ? "등록 실패 \(failed.count)편 · " + short((rec["error"] as? String) ?? failed.joined(separator: ", "), 50)
                                        : (staged.isEmpty ? short(rec["summary"] as? String ?? "오늘 고른 소식 없음", 50) : "초안 \(staged.count)편 · 아이폰 승인 대기"), at: at))
        }
        // 드라이브 보관함: 마지막으로 돈 결과 (올린 양 · 맥에서 비운 양)
        let arc = archiveStatus()
        if let state = arc["state"] as? String, state != "running" {
            let today = arc["today"] as? [String: Any] ?? [:]
            let at = date(arc["finished_at"])
            let failed = (today["failed"] as? Int) ?? 0
            let bad = state == "failed" || failed > 0
            rows.append(Row(time: at.map { ago($0, now) } ?? "", name: "드라이브 보관", tone: bad ? .fail : .done,
                            detail: bad ? "안 됨 \(failed)개 · " + short((arc["error"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? ((arc["log"] as? [String])?.last ?? ""), 50)
                                        : "올림 " + bytes(today["uploaded"]) + " · 맥에서 비움 " + bytes(today["freed"]), at: at))
        }
        if video == nil {
            rows.append(Row(time: "", name: "로컬 서버", tone: .fail, detail: "127.0.0.1:8765가 응답하지 않아요"))
        } else if let job = (video?["jobs"] as? [[String: Any]])?.first, job["state"] as? String != "running" {
            let ended = (job["finished_at"] as? String).flatMap(ISO8601DateFormatter.fractional.date(from:))
            rows.append(Row(time: ended.map { ago($0, now) } ?? "", name: "영상 작업실", tone: job["state"] as? String == "failed" ? .fail : .done,
                            detail: (job["title"] as? String ?? "") + (job["state"] as? String == "failed" ? " · " + (job["error"] as? String ?? "못 끝냄") : " · 끝")))
        }
        return rows
    }

    // MARK: 드라이브 보관함 (jarvis/archive.py가 쓰는 status.json을 읽기만 한다)

    static func archiveStatus() -> [String: Any] {
        json(lab.appendingPathComponent("archive/status.json")) ?? [:]
    }

    /// "올리는 중 · 라디오 작업 · work_ep035 · 45% · 1.2GB / 2.6GB · 3/12"
    static func archiveLine(_ arc: [String: Any]) -> String {
        let cur = arc["current"] as? [String: Any] ?? [:]
        return [arc["phase"] as? String, cur["name"].map { "\(cur["kind"] ?? "") · \($0)" },
                (arc["progress"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                "\(arc["index"] ?? 0)/\(arc["total"] ?? 0)"]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    static func bytes(_ value: Any?) -> String {
        let n = (value as? Double) ?? Double((value as? Int) ?? 0)
        return n >= 1_073_741_824 ? String(format: "%.1fGB", n / 1_073_741_824) : String(format: "%.0fMB", n / 1_048_576)
    }

    // MARK: @eidis.ai SNS 운영실 (jarvis/sns_ops.py가 쓰는 기록을 읽기만 한다)

    nonisolated static let snsOpsRoot = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-lab/sns-ops")
    /// (채널, 칸, 시작 분) — jarvis/sns_ops.py SLOTS와 같다
    nonisolated static let snsSlots: [(String, String, Int)] = [("threads", "am", 510), ("threads", "noon", 750), ("instagram", "daily", 1140),
                                                                 ("threads", "pm", 1230), ("threads", "night", 1350)]

    struct SNSOps { var today: [String: [String: Any]]; var history: [[String: Any]] }

    static func snsOps(now: Date = Date()) -> SNSOps {
        let iso = JarvisKnowledgeDailyBudget.dayKey(at: now)
        let today = (json(snsOpsRoot.appendingPathComponent("days/\(iso).json")) as? [String: [String: Any]]) ?? [:]
        let history = (try? Data(contentsOf: snsOpsRoot.appendingPathComponent("history.json")))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? []
        return SNSOps(today: today, history: history)
    }

    static func snsName(_ job: [String: Any]) -> String {
        let channel = job["channel"] as? String ?? ""
        let slot = snsSlots.first { $0.0 == channel && $0.1 == job["slot"] as? String }
        return (channel == "threads" ? "스레드" : "인스타") + (slot.map { " " + clock($0.2) } ?? "")
    }

    /// 지금 도는 SNS 일의 실제 작업 줄: stream.jsonl 끝에서 도구 이름 몇 개
    private static func snsActivity(_ job: [String: Any]) -> [String] {
        guard let id = job["id"] as? String else { return [] }
        let url = snsOpsRoot.appendingPathComponent("runs/\(id)/stream.jsonl")
        return tail(url, limit: 7) { line in
            guard line.contains("\"tool_use\""), let data = line.data(using: .utf8),
                  let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let parts = (event["message"] as? [String: Any])?["content"] as? [[String: Any]] else { return nil }
            return parts.compactMap { part -> String? in
                guard part["type"] as? String == "tool_use", let name = part["name"] as? String else { return nil }
                let input = part["input"] as? [String: Any] ?? [:]
                let what = (input["url"] ?? input["command"] ?? input["file_path"] ?? input["query"] ?? input["action"]).map { " " + short("\($0)", 60) } ?? ""
                return name.replacingOccurrences(of: "mcp__claude-in-chrome__", with: "크롬 ") + what
            }.first
        }
    }

    /// 스레드 한 줄 + 인스타 한 줄: 오늘 칸마다 ✓ ! ● ○ – 와 마지막 결과
    static func snsRows(ops: SNSOps, minute: Int, now: Date) -> [Row] {
        func mark(_ channel: String, _ slot: String, _ start: Int) -> (String, Tone) {
            let state = ops.today["\(channel)-\(slot)"]?["state"] as? String
            switch state {
            case "done": return ("✓", .done)
            case "running": return ("●", .run)
            case "failed": return ("!", .fail)
            case "skipped": return ("–", .skip)
            default: return minute < start + 120 ? ("○", .wait) : ("–", .skip)
            }
        }
        var rows: [Row] = []
        for (channel, label) in [("threads", "@eidis.ai 스레드"), ("instagram", "@eidis.ai 인스타")] {
            let slots = snsSlots.filter { $0.0 == channel }
            let marks = slots.map { (clock($0.2), mark(channel, $0.1, $0.2)) }
            let tone: Tone = marks.contains { $0.1.1 == .run } ? .run : marks.contains { $0.1.1 == .fail } ? .fail
                : marks.contains { $0.1.1 == .done } ? .done : .wait
            let last = ops.history.last { $0["channel"] as? String == channel && $0["state"] as? String != "running" }
            var result = ""
            if let last {
                let posted = (last["posted"] as? [[String: Any]])?.compactMap { $0["title"] as? String } ?? []
                let problem = last["problem"] as? String ?? ""
                result = !posted.isEmpty ? "올림: " + posted.joined(separator: ", ") : (!problem.isEmpty ? problem : (last["say"] as? String ?? ""))
            }
            let line = marks.map { "\($0.0) \($0.1.0)" }.joined(separator: " · ")
            let at = date(last?["finished_at"])
            rows.append(Row(time: at.map { ago($0, now) } ?? "", name: label, tone: tone,
                            detail: line + (result.isEmpty ? "" : " — " + short(result, 40)), at: at))
        }
        return rows
    }

    // MARK: 다음 예약

    private static func nextScheduled(minute: Int, now: Date) -> String {
        let marks: [(Int, String)] = [(23 * 60 + 56, "폰 깨우기"), (0, "위키 발행 · 인스타"), (10, "밤 사슬 시작"), (6 * 60, "Threads · 폰 알람"),
                                      (510, "@eidis.ai 스레드"), (750, "@eidis.ai 스레드"), (1140, "@eidis.ai 인스타"),
                                      (1230, "@eidis.ai 스레드"), (1350, "@eidis.ai 스레드")]
        let upcoming = marks.map { m, label -> (Int, String) in
            var wait = m - minute
            if wait <= 0 { wait += 24 * 60 }
            return (wait, label)
        }.min { $0.0 < $1.0 }!
        let h = upcoming.0 / 60, m = upcoming.0 % 60
        return "다음은 " + upcoming.1 + " (" + (h > 0 ? "\(h)시간 " : "") + "\(m)분 뒤)."
    }

    // MARK: 고친 오류

    nonisolated static let fixesFile = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-lab/workroom/fixes.json")

    /// tools/workroom_fixed.py가 적은 기록: 밤 사슬은 같은 날·같은 이름, 늘 도는 일은 오류 난 시각 뒤에 적은 것.
    static func applyFixes(_ r: inout Report, day: String) {
        let list = ((try? Data(contentsOf: fixesFile)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] }) ?? []
        guard !list.isEmpty else { return }
        func fix(_ row: Row, chain: Bool) -> Row {
            guard row.tone == .fail || row.tone == .fixed,
                  let f = list.last(where: { ($0["name"] as? String) == row.key
                      && (chain ? ($0["day"] as? String) == day : (date($0["at"]) ?? .distantPast) >= (row.at ?? .distantFuture)) }) else { return row }
            var out = row
            let original = row.detail.components(separatedBy: " — 원래: ").last ?? row.detail
            let note = (f["note"] as? String ?? "").replacingOccurrences(of: "이디스가 고침 · ", with: "")
            // 2026-12-06: 밤 사슬은 코드를 고쳤어도 그날 결과가 여전히 실패면 "고침"이 아니다 (Knowledge 0편인데 고침으로 보였음).
            if chain, row.tone == .fail {
                out.detail = "오늘은 못 살림 · 코드는 고침(다음 밤부터) · " + note + " — 원래: " + original
                return out
            }
            out.tone = .fixed
            out.detail = "고침 · " + note + " — 원래: " + original
            return out
        }
        r.chain = r.chain.map { fix($0, chain: true) }
        r.workers = r.workers.map { fix($0, chain: false) }
    }

    /// 아직 오류인 줄에 수리공 상황을 붙인다: 고치는 중이면 "🔧 이디스가 고치는 중", 못 고쳤으면 "이디스가 못 고침 · 원인".
    /// 다시 하기(EidisRetry) 표시: 다시 하는 중이면 "🔁 다시 하는 중"(실패로 세지 않는다),
    /// 다시 해서 됐으면 "고침"처럼 파랗게 "다시 해서 됨", 다시 했는데도 실패면 그대로 실패(→ 수리공).
    static func applyRetries(_ r: inout Report, day: String, ledger: [[String: Any]], now: Date = Date()) {
        let today = ledger.filter { $0["day"] as? String == day }
        guard !today.isEmpty else { return }
        func mark(_ row: Row) -> Row {
            let mine = today.filter { $0["key"] as? String == row.key }
            guard let last = mine.last else { return row }
            var out = row
            let who = mine.contains { $0["by"] as? String == "repair" } ? "수리 뒤 다시 해서 됨" : "한 번 더 해서 됨"
            let first = mine.first?["detail"] as? String ?? ""
            switch row.tone {
            case .fail:
                let at = last["at"] as? Double ?? 0
                if now.timeIntervalSince1970 - at < EidisRetry.pendingWindow, last["detail"] as? String == row.detail {
                    out.tone = .wait
                    out.detail = "🔁 다시 하는 중 (\(mine.count)번째) — 원래: " + row.detail
                } else {
                    out.detail = "다시 했지만 실패 (\(mine.count)번) — " + row.detail
                }
            case .done:
                out.tone = .fixed
                out.detail = who + " · " + row.detail + (first.isEmpty ? "" : " — 원래: " + first)
            default: break
            }
            return out
        }
        r.chain = r.chain.map(mark)
        r.workers = r.workers.map(mark)
    }

    static func applyRepairs(_ r: inout Report, day: String, repairs: [[String: Any]]) {
        guard !repairs.isEmpty else { return }
        func mark(_ row: Row) -> Row {
            guard row.tone == .fail,
                  let j = repairs.last(where: { ($0["name"] as? String) == row.key && ($0["day"] as? String) == day }) else { return row }
            var out = row
            switch j["state"] as? String {
            case "running": out.detail = "🔧 이디스가 고치는 중 — 원래: " + row.detail
            case "failed": out.detail = "이디스가 못 고침 · " + (j["cause"] as? String ?? "") + " — 원래: " + row.detail
            default: break
            }
            return out
        }
        r.chain = r.chain.map(mark)
        r.workers = r.workers.map(mark)
    }

    private static func knowledgeStaged(_ code: String) -> Bool {
        let runs = JarvisKnowledgeCatalog.root.appendingPathComponent("runs")
        let dirs = (try? FileManager.default.contentsOfDirectory(atPath: runs.path)) ?? []
        return dirs.contains { $0.hasPrefix(code + "-")
            && FileManager.default.fileExists(atPath: runs.appendingPathComponent($0).appendingPathComponent("sanity-stage.json").path) }
    }

    // MARK: 도우미

    private static func wikiDrafts() -> [[String: Any]] {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: JarvisWikiApprovals.drafts, includingPropertiesForKeys: nil)) ?? []
        return dirs.compactMap { json($0.appendingPathComponent("state.json")) }
    }

    private static func snsRun(day: String) -> [String: Any]? {
        JarvisInstagramPublisher.runs()
            .filter { $0.lastPathComponent.hasPrefix(day) }
            .compactMap { json($0.appendingPathComponent("meta.json")) }
            .first { $0["trigger"] as? String == "sns" }
    }

    private static func nextThread() -> String? {
        JarvisInstagramPublisher.runs().reversed().first { dir in
            ["approved", "posted"].contains(JarvisInstagramPublisher.status(of: dir) ?? "")
                && FileManager.default.fileExists(atPath: dir.appendingPathComponent("threads.txt").path)
                && !FileManager.default.fileExists(atPath: dir.appendingPathComponent("threads-publish.json").path)
        }.map { title(of: $0) }
    }

    private static func title(of dir: URL) -> String {
        short(json(dir.appendingPathComponent("meta.json"))?["title"] as? String ?? dir.lastPathComponent, 40)
    }

    static func json(_ url: URL) -> [String: Any]? {
        (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    private static func modified(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// ISO 문자열·epoch 숫자·Apple 기준 시각(2001년부터 초) 무엇이든 날짜로
    private static func date(_ any: Any?) -> Date? {
        if let s = any as? String {
            return ISO8601DateFormatter.fractional.date(from: s) ?? ISO8601DateFormatter().date(from: s)
        }
        if let n = any as? Double { return n > 1_500_000_000 ? Date(timeIntervalSince1970: n) : Date(timeIntervalSinceReferenceDate: n) }
        return nil
    }

    private static func finished(_ any: Any?) -> String {
        guard let d = date(any) else { return "" }
        let f = DateFormatter(); f.timeZone = TimeZone(identifier: "Asia/Seoul"); f.dateFormat = "HH:mm"
        return f.string(from: d)
    }

    static func clock(_ minute: Int) -> String { String(format: "%02d:%02d", minute / 60, minute % 60) }

    static func ago(_ d: Date, _ now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(d)))
        if s < 60 { return "방금" }
        if s < 3600 { return "\(s / 60)분 전" }
        if s < 86_400 { return "\(s / 3600)시간 전" }
        return "\(s / 86_400)일 전"
    }

    static func short(_ s: String, _ n: Int) -> String { JarvisKnowledgeStats.short(s, n) }
}
