import Foundation

/// 이디스 "다시 하기" (2026-12-05 DECHIVE: "오류가 나면 혼자 고치고 다시 진행하는 그런 거").
///
/// 오류가 나면 순서는 이렇다 (EidisRepair.tick이 부른다):
///   1. 그냥 한 번 더 — 그 단계의 오늘 기록을 "끊김(interrupted)"으로 돌려 놓으면, 단계마다 이미 있는
///      "끊긴 실행은 한 번 더" 규칙이 알아서 다시 시작한다. 등록만 실패한 것(Knowledge·AI Update)은 등록만 다시 한다.
///   2. 그래도 실패하면 수리공(jarvis/repair.py)이 원인을 찾아 코드를 고친다.
///   3. 수리공이 고쳤다고 하면 여기서 한 번 더 다시 한다 → 사슬이 이어진다.
/// - 다시 하기는 하루에 단계마다 "그냥 한 번 + 수리 뒤 한 번"까지. 그래도 안 되면 작업실에 실패로 남고 DECHIVE 몫.
/// - 게시·발행(위키 발행·인스타·Threads)은 여기서 다시 하지 않는다. 게시기가 스스로 실제 게시 여부를 확인한다.
/// - 기록은 지우지 않는다: 실패한 위키 초안 폴더는 wiki/retry-aside/로 옮겨 둔다.
@MainActor
enum EidisRetry {
    /// 다시 할 수 있는 역 (작업실 줄 이름에서 번호를 뺀 것)
    nonisolated static let keys = ["Knowledge", "위키 초안", "위키 검증", "레터", "SNS", "AI Update 초안"]
    nonisolated static var file: URL { EidisRepair.root.appendingPathComponent("retries.json") }
    private static let carouselRuns = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-lab/sns-carousel/runs")
    /// 다시 하기를 시작하고 이만큼 안에는 "다시 하는 중"으로 본다 (그 사이 같은 실패 문구가 남아 있어도 기다린다).
    nonisolated static let pendingWindow: TimeInterval = 60 * 60

    /// [{day, key, by: auto|repair, at, detail}]
    nonisolated static func ledger() -> [[String: Any]] {
        (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? []
    }

    nonisolated static func entries(_ key: String, day: String) -> [[String: Any]] {
        ledger().filter { $0["day"] as? String == day && $0["key"] as? String == key }
    }

    /// 다시 하는 중인가: 마지막 다시 하기가 1시간 안이고, 지금 실패 문구가 그때와 같다 (아직 다시 돈 결과가 안 나왔다).
    nonisolated static func pending(_ key: String, day: String, detail: String, now: Date = Date()) -> Bool {
        guard let last = entries(key, day: day).last,
              let at = last["at"] as? Double, now.timeIntervalSince1970 - at < pendingWindow else { return false }
        return last["detail"] as? String == detail
    }

    nonisolated static func did(_ key: String, day: String, by: String) -> Bool {
        entries(key, day: day).contains { $0["by"] as? String == by }
    }

    /// 아직 그 단계 자체 기록이 실패인가 (수리공이 이미 손으로 되살렸으면 다시 하지 않는다 — 초안이 두 번 생기지 않게)
    static func stillFailed(_ key: String, day: String) -> Bool {
        let iso = isoDay(day)
        switch key {
        case "레터": return JarvisLetterDaily.record(day)["state"] as? String == "failed"
        case "위키 초안": return JarvisWikiNightShift.record(day)["draft"] as? String == "failed"
        case "위키 검증": return JarvisWikiNightShift.record(day)["verify"] as? String == "failed"
        case "SNS": return !failedMetas(trigger: "sns", iso: iso).isEmpty
        case "Knowledge": return !unstagedKnowledge(iso: iso).isEmpty
        case "AI Update 초안":
            let r = JarvisAIUpdateDaily.record(iso)
            return r["state"] as? String == "failed" || !((r["stageFailed"] as? [String]) ?? []).isEmpty
        default: return false
        }
    }

    /// 다시 하기. 시작했으면 true (기록에 남는다).
    @discardableResult
    static func run(_ key: String, day: String, by: String, detail: String) async -> Bool {
        guard keys.contains(key), stillFailed(key, day: day) else { return false }
        let iso = isoDay(day)
        append(["day": day, "key": key, "by": by, "at": Date().timeIntervalSince1970, "detail": detail])
        NSLog("EIDIS retry (%@): %@", by, key)
        switch key {
        case "레터":
            JarvisLetterDaily.updateRecord(day, ["state": "interrupted", "attempts": 0, "retryBy": by])
        case "위키 초안":
            let rec = JarvisWikiNightShift.record(day)
            if let slug = rec["slug"] as? String, !slug.isEmpty, !slug.contains("/") {
                let dir = JarvisWikiNightShift.drafts.appendingPathComponent(slug)
                if FileManager.default.fileExists(atPath: dir.path) {
                    let aside = FileManager.default.homeDirectoryForCurrentUser
                        .appendingPathComponent(".jarvis-lab/wiki/retry-aside/\(slug)-\(Int(Date().timeIntervalSince1970))")
                    try? FileManager.default.createDirectory(at: aside.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? FileManager.default.moveItem(at: dir, to: aside)
                }
            }
            JarvisWikiNightShift.updateRecord(day, ["draft": "interrupted", "attempts": 0, "retryBy": by])
        case "위키 검증":
            if let id = JarvisWikiNightShift.record(day)["runID"] as? String { setMeta(id, status: "interrupted") }
            for m in failedMetas(trigger: "schedule", iso: iso) { setMeta(m, status: "interrupted") }
        case "SNS":
            for m in failedMetas(trigger: "sns", iso: iso) { setMeta(m, status: "interrupted") }
        case "Knowledge":
            for dir in unstagedKnowledge(iso: iso) { _ = await stageKnowledge(dir) }
        case "AI Update 초안":
            let r = JarvisAIUpdateDaily.record(iso)
            if r["state"] as? String == "failed" {
                JarvisAIUpdateDaily.updateRecord(iso, ["state": "interrupted", "attempts": 0])
            } else {
                var staged = (r["staged"] as? [String]) ?? [], failed: [String] = []
                for name in (r["stageFailed"] as? [String]) ?? [] {
                    let folder = JarvisAIUpdateDaily.runs.appendingPathComponent(name)
                    await JarvisAIUpdateDaily.ensureCover(folder)
                    if await JarvisAIUpdateDaily.stage(folder) { staged.append(name) } else { failed.append(name) }
                }
                JarvisAIUpdateDaily.updateRecord(iso, ["staged": staged, "stageFailed": failed])
            }
        default: return false
        }
        return true
    }

    // MARK: 도우미

    private static func append(_ entry: [String: Any]) {
        var all = ledger().suffix(200).map { $0 }
        all.append(entry)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: all, options: [.prettyPrinted]) { try? data.write(to: file, options: .atomic) }
    }

    /// yyyyMMdd → yyyy-MM-dd
    nonisolated static func isoDay(_ day: String) -> String {
        guard day.count == 8 else { return day }
        let c = Array(day)
        return String(c[0..<4]) + "-" + String(c[4..<6]) + "-" + String(c[6..<8])
    }

    /// 오늘(KST) 시작한 실패 캐러셀 실행 id
    private static func failedMetas(trigger: String, iso: String) -> [String] {
        let ids = (try? FileManager.default.contentsOfDirectory(atPath: carouselRuns.path)) ?? []
        return ids.filter { id in
            guard let m = meta(id), m["trigger"] as? String == trigger, m["status"] as? String == "failed",
                  let started = m["startedAt"] as? Double else { return false }
            return JarvisKnowledgeDailyBudget.dayKey(at: Date(timeIntervalSinceReferenceDate: started)) == iso
        }
    }

    private static func meta(_ id: String) -> [String: Any]? {
        (try? Data(contentsOf: carouselRuns.appendingPathComponent(id).appendingPathComponent("meta.json")))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    private static func setMeta(_ id: String, status: String) {
        guard !id.contains("/"), var m = meta(id), m["status"] as? String == "failed" else { return }
        m["status"] = status
        if let data = try? JSONSerialization.data(withJSONObject: m, options: [.prettyPrinted]) {
            try? data.write(to: carouselRuns.appendingPathComponent(id).appendingPathComponent("meta.json"), options: .atomic)
        }
    }

    /// 오늘 밤 Knowledge에서 시도했지만 검토 등록이 안 된 글의 최신 실행 폴더 (글은 다 써졌고 등록만 실패한 것)
    private static func unstagedKnowledge(iso: String) -> [URL] {
        let root = JarvisKnowledgeCatalog.root
        let summary = (try? Data(contentsOf: root.appendingPathComponent("night-shifts/\(iso)/summary.json")))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let codes = (summary["attempted"] as? String ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let runs = root.appendingPathComponent("runs")
        let dirs = ((try? FileManager.default.contentsOfDirectory(atPath: runs.path)) ?? []).sorted()
        return codes.compactMap { code in
            // 폴더 이름 끝은 uuid라 이름순 ≠ 시간순 → 수정 시각으로 마지막 실행을 고른다
            let mine = dirs.filter { $0.hasPrefix(code + "-") }.sorted {
                let a = (try? runs.appendingPathComponent($0).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let b = (try? runs.appendingPathComponent($1).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return a < b
            }
            guard !mine.contains(where: { FileManager.default.fileExists(atPath: runs.appendingPathComponent($0).appendingPathComponent("sanity-stage.json").path) }),
                  let last = mine.last else { return nil }
            let dir = runs.appendingPathComponent(last)
            // 글이 없으면(쓰다가 실패) 등록으로는 못 살린다 → 수리공 몫.
            // 2026-12-06: result.md는 "403으로 중단" 같은 실패 메모일 수 있다 → 본문·표지가 있어야 "등록만 실패"로 본다.
            guard FileManager.default.fileExists(atPath: dir.appendingPathComponent("article.md").path),
                  FileManager.default.fileExists(atPath: dir.appendingPathComponent("cover.png").path) else { return nil }
            return dir
        }
    }

    private static func stageKnowledge(_ dir: URL) async -> Bool {
        let site = JarvisAIUpdateDaily.site
        let log = dir.appendingPathComponent("stage-retry.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let code: Int32 = await withCheckedContinuation { continuation in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: JarvisAIUpdateDaily.node)
            p.currentDirectoryURL = site
            p.arguments = [site.appendingPathComponent("node_modules/.bin/sanity").path, "exec",
                           site.appendingPathComponent("scripts/jarvis-knowledge-import.mjs").path,
                           "--with-user-token", "--", "--run-dir", dir.path, "--mode", "stage"]
            let h = FileHandle(forWritingAtPath: log.path)
            p.standardOutput = h ?? FileHandle.nullDevice
            p.standardError = h ?? FileHandle.nullDevice
            p.terminationHandler = { proc in try? h?.close(); continuation.resume(returning: proc.terminationStatus) }
            do { try p.run() } catch { continuation.resume(returning: -1) }
        }
        return code == 0
    }
}
