import Foundation

/// 2026-12-05 DECHIVE: 아이폰 방의 책 → "이디스의 하루" 시간표.
/// (잠금화면 Live Activity는 2026-12-06 DECHIVE "싹 없애" → 걷어냄. 남은 토큰 파일도 지운다.)
/// "맥에서 뭔가 돌아가면 핸드폰에서 반영돼서 같이 돌아가는 게 보이게"
///
/// - 책: 폰이 펼쳐 둔 동안 몇 초마다 "workSnapshotRequest"를 보낸다 → 작업실과 같은 Report를 글자만 담아 돌려준다.
///   보내는 것: 지금 하는 일 한 줄, 밤 사슬·스레드/인스타 칸·늘 도는 일의 상태, 작업 줄 몇 줄. 그림·파일·토큰은 없다.
@MainActor
enum EidisPhoneWork {
    static let requestKind = "workSnapshotRequest"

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
            "next": r.nextLine
        ]
        if let doc = live["doc"] as? [String: String], let title = doc["title"], !title.isEmpty { out["doc"] = title }
        let made = (live["made"] as? [[String: String]]) ?? []
        if !made.isEmpty { out["made"] = made.count }
        return out
    }
}

/// 2026-12-06: 걷어낸 잠금화면 활동의 흔적 (토큰 파일) 지우기. 앱이 켜질 때 한 번.
enum EidisLiveActivityCleanup {
    static func run() {
        let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-lab/push/live-activity.json")
        try? FileManager.default.removeItem(at: file)
    }
}
