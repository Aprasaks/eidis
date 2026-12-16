import AppKit
import Foundation
import Network

/// EIDIS 밤 사슬 (2026-12-04 DECHIVE: "자정부터 아침 6시까지 돌아가는 걸로 싹 정리").
///
/// 맥은 00:00~09:00엔 켜져 있고, 09:00 뒤엔 꺼져 있을 수 있다. 그래서 자동화는 전부 이 안에서 끝낸다.
///
/// - 00:00 발행: 전날 폰으로 승인한 위키(JarvisWikiNightShift). (12-08부터 인스타·Threads·SNS 자동화 없음 — DECHIVE가 직접)
/// - 00:10~ 만들기 사슬. 고정 시각이 아니라 "앞 작업이 끝나면 다음". 한 번에 하나만 돈다.
///   2026-12-08: 00:00 수집 → AI Update → Knowledge(작업대) → ② 레터 → ③ 위키 초안(Codex) → ④ 위키 검증·그림·다음 주제(Claude)
///   → 유튜브(서버) → 폰 대화 기억 후보. ① Knowledge 목록 집필·⑤ SNS·⑦ 새 주제는 끝난 단계(늘 "끝").
/// - 앞 작업이 끝날 때까지 기다린다 (12-08 마감 없앰 · Codex 한도로 오늘 못 하는 위키 초안만 건너뜀).
/// - 2026-12-08: 한 줄 — 00:00 수집 → AI Update → Knowledge가 끝나야 레터부터 이어진다. 단계 마감 없음, 09:00 뒤엔 새로 시작하지 않는다.
/// - 06:00 폰 알람 하나("밤새 한 일 + 승인 대기", 사슬이 아직 돌면 끝난 뒤).
/// - 23:55~06:00엔 맥이 저절로 잠들지 않게 붙잡는다 (이미 잠든 맥을 깨우지는 못한다).
@MainActor
final class EidisNightChain {
    static let shared = EidisNightChain()

    // MARK: 시간표 (KST, 하루 중 분)
    nonisolated static let publishWindow = 0..<30            // 00:00 위키 발행 (+ 인스타는 위키가 발행된 뒤)
    nonisolated static let instagramWindow = 0..<60          // 00:00~01:00 인스타 (위키 발행 뒤에만)
    /// 2026-12-08 DECHIVE "SNS는 전부 삭제해, 내가 따로 관리할게": 사슬 ⑤ SNS는 늘 "끝" · 인스타·Threads 자동 게시 없음
    nonisolated static let snsRetired = true

    // MARK: 줄 (2026-12-08 DECHIVE "수집이 끝나는 즉시 작업대가 돌아가. ai update - knowledge - letter - wiki 순")
    /// 수집 한 번 = 줄 하나. 00:00 수집(06:00 전 시작) → "yyyyMMdd", 낮 수집(06:00 뒤 시작) → "yyyyMMdd-1200".
    /// 레터·위키 초안·위키 검증은 시각이 아니라 이 줄마다 한 번씩 돈다 (마감 없음).
    nonisolated static let lineFile = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-lab/line.json")

    nonisolated static func lineKey(startedAt: Date) -> String {
        let day = JarvisWikiNightShift.dayKey(startedAt)
        // 2026-12-09: 기준을 12:00 → 06:00로. 낮 수집이 12시 전에 시작해도(예: 11:30) 자정 줄과 이름이 겹치지 않게 —
        // 겹치면 레터·위키가 "이 줄은 이미 했다"며 점심 줄을 건너뛰었다.
        return JarvisWikiNightShift.minutes(startedAt) < 6 * 60 ? day : day + "-1200"
    }

    /// 지금 줄 (아직 수집이 한 번도 안 끝났으면 nil → 레터·위키는 기다린다)
    nonisolated static func line() -> (key: String, startedAt: Date)? {
        guard let data = try? Data(contentsOf: lineFile),
              let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let key = j["key"] as? String, let at = j["startedAt"] as? Double else { return nil }
        return (key, Date(timeIntervalSince1970: at))
    }

    /// 수집이 끝나면 새 줄을 연다 (JarvisCollector)
    nonisolated static func openLine(startedAt: Date) {
        var key = lineKey(startedAt: startedAt)
        // 2026-12-09 DECHIVE "칸 빗나가지 않게": 다른 수집(1시간 넘게 떨어진 시작)이 지금 줄과 같은 이름을 받으면
        // 레터·위키가 "이미 했다"며 건너뛴다 → 시작 시각(HHmm)을 붙여 새 줄로 연다. 같은 수집을 다시 여는 건 그대로.
        if let current = line(), current.key == key,
           abs(current.startedAt.timeIntervalSince(startedAt)) > 3600 {
            let f = DateFormatter(); f.timeZone = TimeZone(identifier: "Asia/Seoul"); f.dateFormat = "HHmm"
            key = JarvisWikiNightShift.dayKey(startedAt) + "-" + f.string(from: startedAt)
            NSLog("EIDIS line: 이름 겹침 피함 → %@", key)
        }
        let j: [String: Any] = ["key": key, "startedAt": startedAt.timeIntervalSince1970]
        try? FileManager.default.createDirectory(at: lineFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONSerialization.data(withJSONObject: j) { try? d.write(to: lineFile) }
    }

    /// 레터·위키가 쓰는 기록 이름 (줄이 없으면 오늘 날짜)
    nonisolated static func lineDay() -> String { line()?.key ?? JarvisWikiNightShift.dayKey() }

    nonisolated static let chainWindow = 10..<(9 * 60)       // 00:10~09:00 만들기 사슬 (12-08: 단계 마감 없음 · 맥이 켜져 있는 09:00까지)
    nonisolated static let threadsWindow = (6 * 60)..<(8 * 60)       // 06:00 Threads (미국 동부 저녁)
    nonisolated static let morningWindow = (6 * 60)..<(9 * 60)       // 06:00 폰 알람 하나
    nonisolated static let awakeFrom = 23 * 60 + 55                  // 23:55~06:00 잠자기 막기

    enum Step: Int, CaseIterable {
        // 2026-12-08 DECHIVE "자동화 워크플로우는 AI Update · Knowledge · 레터 · 위키": 레터가 위키보다 먼저 (위키는 수집과 따로, 꼬리 물기 주제)
        case knowledge, letter, wikiDraft, wikiVerify, sns, youtube, topicScout, phoneMemory

        var label: String {
            switch self {
            case .knowledge: return "Knowledge"
            case .wikiDraft: return "위키 초안"
            case .wikiVerify: return "위키 검증"
            case .letter: return "레터"
            case .sns: return "SNS"
            case .youtube: return "유튜브"
            case .topicScout: return "새 주제"
            case .phoneMemory: return "기억 후보"
            }
        }

        var usesCodex: Bool { self == .knowledge || self == .wikiDraft }
        /// 수집 줄마다 도는 단계 (시각 제한 없음)
        var onLine: Bool { self == .letter || self == .wikiDraft || self == .wikiVerify }

        /// 이 시각까지 시작도 기록도 없으면 사슬은 다음으로 넘어간다 (멈춤 방지).
        var giveUpMinute: Int {
            switch self {
            // 2026-12-05: Codex 한도로 미뤄진 밤엔 풀린 시각 + 5분부터 ① 1시간 → ② 1시간
            case .knowledge: return EidisCodexLimit.startMinute().map { $0 + 60 } ?? 70          // 01:10 (Knowledge 마감과 같다)
            case .wikiDraft: return EidisCodexLimit.startMinute().map { $0 + 120 } ?? 130        // 02:10
            case .wikiVerify: return 210        // 03:30
            case .letter: return 300            // 05:00
            case .sns: return 320               // 05:20
            case .youtube: return 330           // 05:30
            case .topicScout: return 345        // 05:45
            case .phoneMemory: return 360       // 06:00
            }
        }
    }

    private var loop: Task<Void, Never>?
    private var awake: NSObjectProtocol?
    private var youtubeRequestedDay = ""

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
            }
        }
        NSLog("EIDIS night chain active (KST 00:00 publish · 00:10-06:00 chain · 06:00 Threads + morning alarm)")
    }

    private func tick() async {
        guard !EidisHold.active() else { holdAwake(false); return }   // 2026-12-07 일시 정지
        let m = JarvisWikiNightShift.minutes()
        holdAwake(m >= Self.awakeFrom || m < Self.chainWindow.upperBound)
        await wakePhoneIfDue(m)
        if Self.mayStart(.youtube) { await startYouTubeNight() }
        if Self.morningWindow.contains(m) { morningAlarmIfDue() }
        await EidisRepair.shared.tick()          // 오류가 뜨면 이디스가 스스로 고친다 (2026-12-05)
        await EidisKnowledgeRestage.tick()       // 승인 탭에 못 올라간 Knowledge 다시 올리기 고리 (2026-12-09)
        EidisPatDone.tick()                       // 줄이 다 끝나면 폰에 "쓰담쓰담해 주세요" (2026-12-11)
        await probeCodexIfDue(m)
    }

    // MARK: - Codex 한도 확인 (2026-12-05: "코덱스 토큰 다 떨어졌네")

    /// 00:03~00:09에 하루 한 번 Codex에 짧게 물어본다. 한도면 ①·②를 풀린 뒤로 미루거나 건너뛴다 (EidisCodexLimit).
    private func probeCodexIfDue(_ minute: Int) async {
        guard (3..<10).contains(minute) else { return }
        let key = "eidis.codexProbe." + JarvisWikiNightShift.dayKey()
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        await EidisCodexLimit.probe()
    }

    // MARK: - 차례

    /// 이 단계가 지금 시작해도 되나: 사슬 시간 안 · 앞 단계가 모두 끝났거나 마감이 지났고 · 다른 단계가 돌고 있지 않다.
    static func mayStart(_ step: Step, minute: Int = JarvisWikiNightShift.minutes()) -> Bool {
        guard !EidisHold.active() else { return false }
        // 2026-12-08: 레터·위키는 수집이 끝나면 바로 (00:00·12:00 두 줄), 나머지(유튜브·기억 후보)는 예전처럼 밤에만
        if step.onLine { guard line() != nil else { return false } } else { guard chainWindow.contains(minute) else { return false } }
        if EidisRepair.repairRunning() { return false }      // 2026-12-05: 수리하는 동안은 기다린다
        // 2026-12-08 DECHIVE "한 줄로 돌면 돼": 00:00 수집 → AI Update → Knowledge가 다 끝나야 위키·레터·SNS 사슬이 이어진다
        if Self.deskLineBusy() { return false }
        // 2026-12-05 Codex 한도: ①·②는 풀릴 때까지 시작하지 않고(오늘 못 풀리면 건너뜀), 나머지는 기다리지 않고 먼저 돈다.
        if step.usesCodex, EidisCodexLimit.active() || EidisCodexLimit.skipTonight() { return false }
        for other in Step.allCases where other != step {
            if running(other) { return false }
            if step.onLine, !other.onLine, other != .knowledge { continue }   // 낮 줄은 밤 단계(SNS·유튜브…)를 기다리지 않는다
            // 2026-12-08 DECHIVE "마감 시간을 주지 마": 앞 단계가 끝날 때까지 기다린다 (Codex 한도로 오늘 못 하는 것만 건너뜀)
            if other.rawValue < step.rawValue, !done(other), !codexWaiting(other) { return false }
        }
        return true
    }

    /// 수집 → AI Update → Knowledge 줄이 아직 돌고 있나 (00:00 수집이 아직 시작 전인 00:00~00:10도 기다림)
    static func deskLineBusy(minute: Int = JarvisWikiNightShift.minutes()) -> Bool {
        JarvisCollector.shared.running || EidisAIUpdateDesk.shared.running || EidisKnowledgeDesk.shared.running
    }

    /// Codex 한도 때문에 ①·②가 미뤄져 있나 (그동안 뒤 단계는 기다리지 않는다)
    static func codexWaiting(_ step: Step) -> Bool {
        step.usesCodex && (EidisCodexLimit.active() || EidisCodexLimit.skipTonight())
    }

    static func running(_ step: Step) -> Bool {
        switch step {
        case .knowledge: return JarvisAgentTerminalBay.shared.nightShiftRunning
        case .wikiDraft: return JarvisWikiNightShift.shared.drafting
        case .wikiVerify: return JarvisCarouselRunner.shared.isRunning && !JarvisCarouselRunner.shared.snsRunning
        case .sns: return JarvisCarouselRunner.shared.snsRunning
        case .letter: return JarvisLetterDaily.shared.running
        case .youtube: return youtubeNight().running
        case .topicScout: return JarvisTopicScout.shared.running
        case .phoneMemory: return JarvisPhoneLearning.shared.running
        }
    }

    /// 오늘 밤 이 단계가 끝났나 (성공·실패·건너뜀 모두 "끝").
    static func done(_ step: Step, now: Date = Date()) -> Bool {
        let iso = JarvisKnowledgeDailyBudget.dayKey(at: now)    // yyyy-MM-dd
        switch step {
        case .knowledge:
            // 2026-12-08 DECHIVE "569개의 주제를 다 없애": 목록 순서 밤 집필은 끝냈다 → 늘 "끝"으로 보고 사슬이 기다리지 않는다.
            // Knowledge는 이제 수집실 Knowledge 칸 → EidisKnowledgeDesk (승인 직전까지)
            if EidisKnowledgeDesk.retiredNightWriting { return true }
            let lock = JarvisKnowledgeCatalog.root.appendingPathComponent("night-shifts/\(iso)/started.lock")
            return FileManager.default.fileExists(atPath: lock.path) && !running(.knowledge)
        case .wikiDraft:
            return JarvisWikiNightShift.record(lineDay())["draft"] != nil && !running(.wikiDraft)
        case .wikiVerify:
            return !running(.wikiVerify) && (JarvisCarouselRunner.shared.scheduledRunOnLine()
                || JarvisWikiNightShift.shared.draftReadyForVerification(day: lineDay()) == nil)
        case .letter:
            return JarvisLetterDaily.record(lineDay())["state"] != nil && !running(.letter)
        case .sns:
            if snsRetired { return true }
            return JarvisCarouselRunner.shared.snsDone(now)
        case .youtube:
            let y = youtubeNight()
            return y.day == iso && !y.running
        case .topicScout:
            if EidisKnowledgeDesk.retiredNightWriting { return true }   // 569 트리에 더할 새 주제 찾기도 끝 (2026-12-08)
            return JarvisTopicScout.load(iso) != nil && !running(.topicScout)
        case .phoneMemory:
            return JarvisPhoneLearning.shared.ranNight(iso)
        }
    }

    // MARK: - 유튜브 (서버가 돌린다)

    nonisolated static let youtubeNightFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".jarvis-lab/youtube/night.json")

    /// 서버의 밤 기록. 60분 넘게 "running"이면 서버가 끊긴 것으로 보고 끝난 것으로 친다.
    static func youtubeNight() -> (day: String, running: Bool, state: String) {
        guard let data = try? Data(contentsOf: youtubeNightFile),
              let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return ("", false, "") }
        let state = j["state"] as? String ?? ""
        let started = (j["started_epoch"] as? Double) ?? 0
        let fresh = Date().timeIntervalSince1970 - started < 60 * 60
        return (j["day"] as? String ?? "", state == "running" && fresh, state)
    }

    private func startYouTubeNight() async {
        let iso = JarvisKnowledgeDailyBudget.dayKey(at: Date())
        guard youtubeRequestedDay != iso, Self.youtubeNight().day != iso,
              let url = URL(string: "http://127.0.0.1:8765/api/youtube/night/run") else { return }
        youtubeRequestedDay = iso
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data("{}".utf8)
        // 2026-12-04: 서버가 404를 줘도 "보냄"으로 치고 다시 안 불러서 유튜브 차례가 통째로 빠졌다.
        // 200 + {"started": true}일 때만 보낸 것으로 친다. 아니면 30초 뒤 다시.
        let reply = try? await URLSession.shared.data(for: req)
        let ok = (reply?.1 as? HTTPURLResponse)?.statusCode == 200
        let started = reply.flatMap { (try? JSONSerialization.jsonObject(with: $0.0)) as? [String: Any] }?["started"] as? Bool
        if !ok || started != true {
            youtubeRequestedDay = ""
            NSLog("EIDIS YouTube night not started (HTTP %d)", (reply?.1 as? HTTPURLResponse)?.statusCode ?? 0)
        }
    }

    // MARK: - 06:00 폰 알람 하나

    private func morningAlarmIfDue() {
        let key = "eidis.nightChain.morning." + JarvisWikiNightShift.dayKey()
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        // 사슬이 아직 돌고 있으면 끝날 때까지 기다린다 (09:00까지)
        guard !Step.allCases.contains(where: { Self.running($0) }) else { return }
        UserDefaults.standard.set(true, forKey: key)
        let knowledge = JarvisWikiNightShift.knowledgeWaitingCount()
        let wiki = JarvisWikiApprovals.waitingCount()
        let failed = JarvisWikiApprovals.failedCount()
        let memory = JarvisPhoneLearning.shared.lastNightCount
        let sns = JarvisCarouselRunner.shared.approvalQueue().waiting
        let waiting = knowledge + wiki + memory + sns
        let letter = Self.letterLine()
        let steps = Step.allCases.map { ($0.label) + (Self.done($0) ? " ✓" : " –") }.joined(separator: " · ")
        var parts: [String] = []
        if knowledge > 0 { parts.append("Knowledge \(knowledge)편") }
        if wiki > 0 { parts.append("Wiki \(wiki)편") }
        if sns > 0 { parts.append("SNS \(sns)편") }
        if let part = letter.part { parts.append(part) }
        if memory > 0 { parts.append("기억 후보 \(memory)개") }
        if failed > 0 { parts.append("제작 실패 \(failed)건") }
        let title = parts.isEmpty ? "밤 근무 끝 · 승인할 것 없음" : "밤 근무 끝 · " + parts.joined(separator: " · ")
        var lines = [steps]
        // 위키·Knowledge는 다음 00:00에, 레터는 승인하는 대로 나간다 (2026-12-04)
        if waiting + failed > 0 { lines.append("승인 탭에서 승인하면 바로 올라가요.") }
        if let line = letter.line { lines.append(line) }
        let page = "approval"   // 12-08: 레터도 승인 탭에서
        JarvisPushNotifier.shared.send(title: title, body: lines.joined(separator: "\n"), page: page)
    }

    /// 06:00 알람의 레터 몫: 승인 대기 초안 수, 또는 초안 없음·실패.
    nonisolated static func letterLine(root: URL = JarvisLetterDaily.work,
                                       record: [String: Any] = JarvisLetterDaily.record(JarvisWikiNightShift.dayKey()))
        -> (part: String?, line: String?, pending: Int) {
        let waiting = JarvisLetterPhone.items(root: root).filter { $0.status == "pending" }
        let articles = waiting.filter { $0.type == "article" }.count
        let briefs = waiting.first { $0.type == "briefs" }.map { _ in 1 } ?? 0
        if articles + briefs > 0 {
            let what = [articles > 0 ? "기사 \(articles)편" : nil, briefs > 0 ? "짧은 소식" : nil].compactMap { $0 }.joined(separator: " + ")
            return ("레터 초안 \(articles > 0 ? "\(articles)편" : "짧은 소식")",
                    "레터: \(what) · 승인 탭 Letter에서 전부 결정하면 한꺼번에 게시돼요 (맥이 꺼져 있으면 맥이 켜질 때).", articles + briefs)
        }
        let summary = (record["summary"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        switch record["state"] as? String {
        case "failed": return ("레터 실패", "레터: 초안을 만들지 못했어요. 로그를 확인해 주세요.", 0)
        case "done" where summary.hasPrefix("초안 없음"): return (nil, "레터: 오늘은 " + summary, 0)
        default: return (nil, nil, 0)
        }
    }

    // MARK: - 폰 깨우기 (맥이 꺼져 있을 때 폰에 담아 둔 승인 받아 오기)

    /// 23:56 · 00:01 (발행 직전·직후) 한 번씩, 그리고 맥이 깨어났을 때 (20분에 한 번까지).
    nonisolated static let phoneWakeMinutes = [23 * 60 + 56, 1]
    private var lastWake = Date.distantPast
    private var wakeObserver: NSObjectProtocol?

    private func wakePhoneIfDue(_ m: Int) async {
        if wakeObserver == nil {
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
                Task { @MainActor in await EidisNightChain.shared.wakePhone(reason: "mac-wake") }
            }
            await wakePhone(reason: "app-start")
        }
        for slot in Self.phoneWakeMinutes where (slot..<(slot + 4)).contains(m) {
            let key = "eidis.nightChain.phoneWake.\(slot)." + JarvisWikiNightShift.dayKey()
            guard !UserDefaults.standard.bool(forKey: key) else { continue }
            UserDefaults.standard.set(true, forKey: key)
            lastWake = .distantPast
            await wakePhone(reason: "slot-\(slot)")
        }
    }

    func wakePhone(reason: String, deferred: Bool = false) async {
        guard Date().timeIntervalSince(lastWake) > 20 * 60 else { return }
        lastWake = Date()
        // 2026-12-11 12:37: 맥이 깨어난 뒤 1분 넘게 네트워크가 없어 다섯 번 모두 "실패(0)" (응답 없음).
        // → 먼저 네트워크가 붙을 때까지 최대 2분 기다리고, 그래도 응답이 없으면 5분 뒤 한 번 더 보낸다.
        await Self.waitForNetwork(timeout: 120)
        var result = await JarvisPushNotifier.shared.sendWake()
        // 12/04 09:35: 맥이 막 깨어나 네트워크가 아직 없어 "실패(0)" → 15초 간격으로 재시도.
        // 2026-12-07: 두 번으론 부족한 경우 확인 → 네 번으로 늘리고, 여러 기기 중 하나만 실패해도 재시도하게 고침(hasPrefix→contains).
        for _ in 0..<4 where result.contains("실패") {
            try? await Task.sleep(for: .seconds(15))
            result = await JarvisPushNotifier.shared.sendWake()
        }
        if result.contains("실패(0)"), !deferred {
            NSLog("EIDIS phone wake (%@): %@ · 5분 뒤 다시", reason, result)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(5 * 60))
                EidisNightChain.shared.lastWake = .distantPast
                await EidisNightChain.shared.wakePhone(reason: reason + "-retry", deferred: true)
            }
            return
        }
        NSLog("EIDIS phone wake (%@): %@", reason, result)
        // 밤에 실제로 갔는지 아침에 볼 수 있게 남긴다 (최근 20개)
        var log = (try? JSONSerialization.jsonObject(with: Data(contentsOf: Self.phoneWakeLog))) as? [[String: Any]] ?? []
        log.append(["at": ISO8601DateFormatter().string(from: Date()), "reason": reason, "result": result])
        if let data = try? JSONSerialization.data(withJSONObject: Array(log.suffix(20)), options: [.prettyPrinted]) {
            try? data.write(to: Self.phoneWakeLog, options: .atomic)
        }
    }

    /// 네트워크 경로가 "satisfied"가 되면 바로, 아니면 timeout초 뒤에 돌아온다.
    nonisolated static func waitForNetwork(timeout: TimeInterval) async {
        let monitor = NWPathMonitor()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let lock = NSLock()
            var finished = false
            func finish() {
                lock.lock(); defer { lock.unlock() }
                guard !finished else { return }
                finished = true
                monitor.cancel()
                done.resume()
            }
            monitor.pathUpdateHandler = { if $0.status == .satisfied { finish() } }
            monitor.start(queue: DispatchQueue(label: "eidis.phoneWake.net"))
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { finish() }
        }
    }

    nonisolated static let phoneWakeLog = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".jarvis-lab/conversation/phone-wake.json")

    // MARK: - 잠자기 막기

    private func holdAwake(_ on: Bool) {
        if on, awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled],
                                                          reason: "EIDIS 밤 사슬 (00:00~06:00)")
        } else if !on, let a = awake {
            ProcessInfo.processInfo.endActivity(a)
            awake = nil
        }
    }
}
