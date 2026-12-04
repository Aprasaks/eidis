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
    enum Tone: String { case run, done, fail, wait, skip }

    struct Row {
        var time: String
        var name: String
        var tone: Tone
        var detail: String
        var array: [String] { [time, name, tone.rawValue, detail] }
    }

    struct Report {
        var now: [Row] = []          // 지금 도는 일 (time = 시작한 지)
        var chain: [Row] = []        // 그날 밤 사슬
        var tonight: [Row] = []      // 오늘 밤 예약
        var approvals: [[String]] = []   // [이름, 수]
        var workers: [Row] = []      // 늘 도는 일 (time = 마지막으로 돈 시각)
        var problems: [Row] { (chain + workers).filter { $0.tone == .fail } }
        var waiting: Int { approvals.reduce(0) { $0 + (Int($1[1]) ?? 0) } }
        var chainDone: Int
        var nextLine: String
    }

    private static let home = FileManager.default.homeDirectoryForCurrentUser
    private static let lab = home.appendingPathComponent(".jarvis-lab")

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
                       ["기억 후보", "\(JarvisPhoneLearning.shared.ranNight(iso) ? JarvisPhoneLearning.shared.lastNightCount : 0)"]]

        // ── 늘 도는 일
        r.workers = workers(video: video, now: now)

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
                         ["문제", "\(r.problems.count)", r.problems.isEmpty ? "없음" : "건", r.problems.isEmpty ? "up" : "down"]],
                "now": r.now.map(\.array), "chain": r.chain.map(\.array), "tonight": r.tonight.map(\.array),
                "approvals": r.approvals, "workers": r.workers.map(\.array), "problems": r.problems.map(\.array),
                "next": r.nextLine, "chainTitle": dayLabel + " 밤 사슬"]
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
            return "수집 → 판정 → 제안 → 라디오 추천 · " + (steps.isEmpty ? "시작" : steps.keys.sorted().joined(separator: "·") + " 끝")
        case .topicScout: return "레터 기사에서 새 주제 찾는 중 (Qwen)"
        case .phoneMemory: return "폰 대화에서 기억 후보 고르는 중 (Qwen)"
        }
    }

    static func stepRow(_ step: EidisNightChain.Step, day: String, iso: String, minute: Int) -> Row {
        let name = number(step) + " " + step.label
        let start = EidisNightChain.chainWindow.lowerBound
        if EidisNightChain.running(step) { return Row(time: "지금", name: name, tone: .run, detail: liveDetail(step)) }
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
            return Row(time: finished(s["finishedAt"]), name: name, tone: bad ? .fail : .done,
                       detail: "\(attempted)편 중 \(staged)편 검토 등록" + (reason.isEmpty ? "" : " · " + reason))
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
            return Row(time: finished(l["finishedAt"]), name: name, tone: ok ? .done : .fail,
                       detail: (l["summary"] as? String) ?? (l["state"] as? String ?? ""))
        case .sns:
            guard let meta = snsRun(day: day) else { return Row(time: "", name: name, tone: .skip, detail: "만들 글이 없었어요") }
            let status = meta["status"] as? String ?? ""
            let label = ["review": "승인 대기", "approved": "승인됨", "posted": "게시됨", "rejected": "반려", "staged": "준비됨"][status] ?? status
            return Row(time: "", name: name, tone: status == "failed" ? .fail : .done, detail: short(meta["title"] as? String ?? "", 40) + " · " + label)
        case .youtube:
            let y = json(lab.appendingPathComponent("youtube/night.json")) ?? [:]
            let steps = y["steps"] as? [String: String] ?? [:]
            let names = [("collect", "수집"), ("judge", "판정"), ("propose", "제안"), ("radio", "라디오")]
            let line = names.map { k, v in v + (steps[k] == "done" ? " ✓" : steps[k] == "failed" ? " ✗" : " –") }.joined(separator: " · ")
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
                        detail: ytErr.map { "오류 · " + short($0, 50) } ?? "6시간마다 가볍게 · 매일 밤 전체"))
        let judge = json(lab.appendingPathComponent("youtube/judge.json")) ?? [:]
        let judgeErr = (judge["last_error"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        rows.append(Row(time: date(judge["last_run_at"]).map { ago($0, now) } ?? "기록 없음", name: "유튜브 제목 판정", tone: judgeErr == nil ? .done : .fail,
                        detail: judgeErr.map { "오류 · " + short($0, 50) } ?? "제목 실험 적용·유지·되돌리기"))
        let radio = json(lab.appendingPathComponent("radio/state.json")) ?? [:]
        let radioErr = (radio["recommending_error"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        rows.append(Row(time: date(radio["recommending_at"]).map { ago($0, now) } ?? "기록 없음", name: "라디오 주제 추천", tone: radioErr == nil ? .done : .fail,
                        detail: radioErr.map { "오류 · " + short($0, 50) } ?? "하루 한 번 후보 3개"))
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
                            detail: ok ? "폰에 모아 둔 승인 받아 오기" : "안 됨 · " + (last["result"] as? String ?? "")))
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

    // MARK: 다음 예약

    private static func nextScheduled(minute: Int, now: Date) -> String {
        let marks: [(Int, String)] = [(23 * 60 + 56, "폰 깨우기"), (0, "위키 발행 · 인스타"), (10, "밤 사슬 시작"), (6 * 60, "Threads · 폰 알람")]
        let upcoming = marks.map { m, label -> (Int, String) in
            var wait = m - minute
            if wait <= 0 { wait += 24 * 60 }
            return (wait, label)
        }.min { $0.0 < $1.0 }!
        let h = upcoming.0 / 60, m = upcoming.0 % 60
        return "다음은 " + upcoming.1 + " (" + (h > 0 ? "\(h)시간 " : "") + "\(m)분 뒤)."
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

    private static func clock(_ minute: Int) -> String { String(format: "%02d:%02d", minute / 60, minute % 60) }

    static func ago(_ d: Date, _ now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(d)))
        if s < 60 { return "방금" }
        if s < 3600 { return "\(s / 60)분 전" }
        if s < 86_400 { return "\(s / 3600)시간 전" }
        return "\(s / 86_400)일 전"
    }

    private static func short(_ s: String, _ n: Int) -> String { JarvisKnowledgeStats.short(s, n) }
}
