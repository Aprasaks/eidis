import Foundation

/// 2026-12-05 DECHIVE: 아이폰 방의 책 → "이디스의 하루" 시간표, 그리고 잠금화면(Live Activity).
/// "맥에서 뭔가 돌아가면 핸드폰에서 반영돼서 같이 돌아가는 게 보이게"
///
/// - 책: 폰이 펼쳐 둔 동안 몇 초마다 "workSnapshotRequest"를 보낸다 → 작업실과 같은 Report를 글자만 담아 돌려준다.
///   보내는 것: 지금 하는 일 한 줄, 밤 사슬·스레드/인스타 칸·늘 도는 일의 상태, 작업 줄 몇 줄. 그림·파일·토큰은 없다.
/// - 잠금화면: 폰이 Live Activity 토큰을 같은 인증 통로로 보낸다("liveActivityToken").
///   맥은 밤 사슬이 시작될 때(23:55~) 푸시로 잠금화면 활동을 켜고, 상태가 바뀔 때마다 고친다. 06:00 뒤 사슬이 끝나면 닫는다.
@MainActor
enum EidisPhoneWork {
    static let requestKind = "workSnapshotRequest"
    static let tokenKind = "liveActivityToken"

    /// kind "workSnapshotRequest" → "workSnapshot"
    static func snapshot(requestID: String) async -> [String: Any] {
        let video = await JarvisYouTubeExperiments.request("/api/workroom").json
        var out = payload(EidisWorkroom.report(video: video))
        out["kind"] = "workSnapshot"
        out["requestID"] = requestID
        return out
    }

    static func payload(_ r: EidisWorkroom.Report, now: Date = Date()) -> [String: Any] {
        let live = EidisWorkroom.livePayload(r, now: now)
        let ops = EidisWorkroom.snsOps(now: now)
        let minute = JarvisWikiNightShift.minutes(now)
        let slots: [[String: Any]] = EidisWorkroom.snsSlots.map { channel, slot, start in
            let state = ops.today["\(channel)-\(slot)"]?["state"] as? String
                ?? (minute < start + 120 ? "wait" : "skipped")
            return ["channel": channel, "slot": slot, "minute": start, "state": state]
        }
        var out: [String: Any] = [
            "checkedAt": ISO8601DateFormatter().string(from: now),
            "head": live["head"] as? String ?? "",
            "sub": live["sub"] as? String ?? "",
            "tone": live["tone"] as? String ?? "idle",
            "logTitle": r.logTitle,
            "log": Array(r.log.suffix(6)).map { JarvisKnowledgeStats.short($0, 120) },
            "now": r.now.map(\.array),
            "chain": r.chain.map(\.array),
            "sns": r.sns.map(\.array),
            "slots": slots,
            "workers": r.workers.map(\.array),
            "approvals": r.approvals,
            "waiting": r.waiting,
            "chainDone": r.chainDone,
            "next": r.nextLine,
            "liveActivity": EidisLiveActivity.shared.statusLine
        ]
        if let doc = live["doc"] as? [String: String], let title = doc["title"], !title.isEmpty { out["doc"] = title }
        let made = (live["made"] as? [[String: String]]) ?? []
        if !made.isEmpty { out["made"] = made.count }
        return out
    }

    /// kind "liveActivityToken" → "liveActivityTokenSaved"
    static func register(_ object: [String: Any], requestID: String) -> [String: Any] {
        let ok = EidisLiveActivity.shared.register(object)
        return ["kind": "liveActivityTokenSaved", "requestID": requestID, "status": ok ? "saved" : "invalid"]
    }
}

/// 잠금화면 "이디스 지금" (ActivityKit 푸시). 폰 쪽 이름: EidisWorkAttributes.
@MainActor
final class EidisLiveActivity {
    static let shared = EidisLiveActivity()

    struct Token: Codable { var token: String; var environment: String; var activityID: String; var at: Double }
    struct Store: Codable {
        var start: Token?
        var updates: [Token] = []
        var startedNight: String?       // 푸시로 켠 밤 (yyyyMMdd · 23:55면 다음 날)
        var startedAt: Double?
        var lastWake: Double?
    }

    private static let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-lab/push/live-activity.json")
    private var store = Store()
    private var loop: Task<Void, Never>?
    private var lastSent: [String: Any] = [:]
    private var lastSentAt = Date.distantPast
    private var idleSince: Date?
    private(set) var lastResult = ""

    var statusLine: String {
        if !store.updates.isEmpty { return "잠금화면에 떠 있어요" }
        return store.start == nil ? "폰 앱을 한 번 열면 연결돼요" : "밤 사슬이 시작되면 잠금화면에 떠요"
    }

    private init() {
        store = (try? Data(contentsOf: Self.file)).flatMap { try? JSONDecoder().decode(Store.self, from: $0) } ?? Store()
    }

    private func save() {
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(store) else { return }
        try? data.write(to: Self.file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path)
    }

    func register(_ object: [String: Any]) -> Bool {
        let type = object["type"] as? String ?? ""
        let env = object["environment"] as? String ?? "sandbox"
        let id = String((object["id"] as? String ?? "").prefix(80))
        guard ["sandbox", "production"].contains(env) else { return false }
        if type == "ended" {
            store.updates.removeAll { $0.activityID == id }
            save(); return true
        }
        guard let token = object["token"] as? String,
              token.range(of: "^[0-9a-f]{32,400}$", options: .regularExpression) != nil else { return false }
        let entry = Token(token: token, environment: env, activityID: id, at: Date().timeIntervalSince1970)
        switch type {
        case "start": store.start = entry
        case "update":
            store.updates.removeAll { $0.activityID == id || $0.token == token }
            store.updates.append(entry)
            store.updates = Array(store.updates.suffix(3))
            lastSent = [:]      // 새 활동에는 지금 상태를 바로 한 번 보낸다
        default: return false
        }
        save()
        return true
    }

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
            }
        }
    }

    // MARK: 매 15초

    private func tick() async {
        guard store.start != nil || !store.updates.isEmpty else { return }
        let now = Date()
        let video = await JarvisYouTubeExperiments.request("/api/workroom").json
        let r = EidisWorkroom.report(video: video, now: now)
        let state = contentState(r, now: now)
        let minute = JarvisWikiNightShift.minutes(now)
        let night = JarvisWikiNightShift.dayKey(now.addingTimeInterval(10 * 60))
        let inNight = minute >= EidisNightChain.awakeFrom || minute < 6 * 60

        // 1) 밤 사슬이 시작될 때 잠금화면을 켠다 (그 밤에 한 번)
        if inNight, store.startedNight != night, store.updates.isEmpty, let start = store.start {
            let status = await pushStart(start, state: state)
            lastResult = "시작 \(status)"
            if status == 200 {
                store.startedNight = night
                store.startedAt = now.timeIntervalSince1970
                save()
            }
            return
        }
        // 켠 뒤 90초 안에 폰이 고칠 토큰을 못 보냈으면 조용한 푸시로 폰을 깨운다 (보내기 대기함을 비운다)
        if store.updates.isEmpty, let at = store.startedAt, now.timeIntervalSince1970 - at > 90,
           now.timeIntervalSince1970 - (store.lastWake ?? 0) > 600, now.timeIntervalSince1970 - at < 3 * 3600 {
            store.lastWake = now.timeIntervalSince1970
            save()
            _ = await JarvisPushNotifier.shared.sendWake()
        }
        guard !store.updates.isEmpty else { return }

        // 2) 끝: 06:00 뒤 사슬이 다 됐거나 08:00이 지났으면 닫는다 (09:00까지 잠금화면에 남김)
        let tone = state["tone"] as? String ?? "idle"
        idleSince = tone == "idle" ? (idleSince ?? now) : nil
        let nightOver = minute >= 6 * 60 && minute < 12 * 60 && (r.chainDone >= 8 || minute >= 8 * 60) && tone == "idle"
        let dayIdle = !inNight && minute >= 12 * 60 && (idleSince.map { now.timeIntervalSince($0) > 30 * 60 } ?? false)
        if nightOver || dayIdle {
            var final = state
            if nightOver { final["head"] = r.chainDone >= 8 ? "밤새 다 됐어요" : "밤 사슬 \(r.chainDone)/8에서 끝" }
            let dismiss = nightOver ? Self.todayAt(minute: 9 * 60, now: now) : now.addingTimeInterval(15 * 60)
            for t in store.updates { _ = await pushUpdate(t, state: final, event: "end", priority: 10, dismissal: dismiss) }
            store.updates = []
            save()
            lastSent = [:]
            return
        }

        // 3) 바뀐 게 있으면 고친다. 단계·색이 바뀌면 바로(우선 10), 작은 줄만 바뀌면 45초에 한 번(우선 5)
        let big = ["head", "tone", "done", "step"].contains { "\(state[$0] ?? "")" != "\(lastSent[$0] ?? "")" }
        let small = "\(state["sub"] ?? "")" != "\(lastSent["sub"] ?? "")"
        guard big || (small && now.timeIntervalSince(lastSentAt) > 45) else { return }
        var codes: [Int] = []
        for t in store.updates {
            let status = await pushUpdate(t, state: state, event: "update", priority: big ? 10 : 5, dismissal: nil)
            codes.append(status)
            if status == 410 || status == 400 { store.updates.removeAll { $0.token == t.token }; save() }
        }
        lastSent = state
        lastSentAt = now
        lastResult = "고침 " + codes.map(String.init).joined(separator: ",")
    }

    /// 폰 EidisWorkAttributes.ContentState와 같은 이름
    private func contentState(_ r: EidisWorkroom.Report, now: Date) -> [String: Any] {
        let live = EidisWorkroom.livePayload(r, now: now)
        let step = EidisNightChain.Step.allCases.first { EidisNightChain.running($0) }
        return [
            "head": JarvisKnowledgeStats.short(live["head"] as? String ?? "", 40),
            "sub": JarvisKnowledgeStats.short(r.log.last ?? (live["sub"] as? String ?? ""), 60),
            "tone": live["tone"] as? String ?? "idle",
            "done": r.chainDone,
            "total": 8,
            "step": step.map { $0.rawValue + 1 } ?? 0,
            "at": now.timeIntervalSince1970
        ]
    }

    private static func todayAt(minute: Int, now: Date) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return cal.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: now) ?? now.addingTimeInterval(3600)
    }

    private func pushStart(_ t: Token, state: [String: Any]) async -> Int {
        let aps: [String: Any] = [
            "timestamp": Int(Date().timeIntervalSince1970),
            "event": "start",
            "content-state": state,
            "attributes-type": "EidisWorkAttributes",
            "attributes": ["title": "이디스 밤 사슬"],
            "alert": ["title": "이디스 밤 사슬 시작", "body": "잠금화면에서 진행을 볼 수 있어요"]
        ]
        return await JarvisPushNotifier.shared.sendLiveActivity(token: t.token, environment: t.environment,
                                                                payload: ["aps": aps], priority: 10)
    }

    private func pushUpdate(_ t: Token, state: [String: Any], event: String, priority: Int, dismissal: Date?) async -> Int {
        var aps: [String: Any] = ["timestamp": Int(Date().timeIntervalSince1970), "event": event, "content-state": state]
        if let dismissal { aps["dismissal-date"] = Int(dismissal.timeIntervalSince1970) }
        if event == "update", priority == 10, state["step"] as? Int != lastSent["step"] as? Int,
           let step = state["step"] as? Int, step > 0 {
            aps["stale-date"] = Int(Date().timeIntervalSince1970) + 3 * 3600
        }
        return await JarvisPushNotifier.shared.sendLiveActivity(token: t.token, environment: t.environment,
                                                                payload: ["aps": aps], priority: priority)
    }
}
