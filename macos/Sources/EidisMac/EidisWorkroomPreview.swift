import Foundation

/// 작업실 v5 (2026-12-07 DECHIVE: "한쪽에는 돌아가는 워크플로우 싹 보여 주고, 한쪽에만 카드 형식으로 위에서 밑으로",
/// "각 카드를 누르거나 상세정보를 띄우면 실시간으로 이게 어떻게 돌아가는지, 뭐가 생성됐는지 프리뷰로 다 보이게",
/// "이디스 스레드나 인스타를 그렇게 보려고 하니까").
/// - flows: 왼쪽 기본 화면 — 오늘 도는 워크플로우 줄 (밤 사슬 · @eidis.ai 운영 · 오늘 밤 예약 · 늘 도는 일)
/// - 방마다 preview: 실제 결과물 (그림 썸네일 + 제목·본문 첫 줄 + 게시됨/대기) 과 live: 지금(또는 마지막) 동작 줄
/// 모두 실제 파일에서 읽는다. 없으면 비워 둔다.
extension EidisWorkroom {
    private static var previewCache: [String: (Date, [String: Any])] = [:]
    private static let igRoot = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop/eidis-instagram")

    // MARK: 왼쪽 — 워크플로우

    static func flowsPayload(_ r: Report, now: Date = Date()) -> [[String: Any]] {
        func steps(_ rows: [Row]) -> [[String: String]] {
            rows.map { ["label": $0.key, "time": $0.time, "tone": $0.tone.rawValue, "detail": $0.detail] }
        }
        var flows: [[String: Any]] = []
        flows.append(["name": "밤 사슬", "steps": steps(r.chain)])
        // @eidis.ai 운영: 칸마다 한 역 (스레드 08:30 · 12:30 · 20:30 · 22:30, 인스타 19:00)
        let ops = snsOps(now: now)
        let minute = JarvisWikiNightShift.minutes(now)
        let sns: [[String: String]] = snsSlots.sorted { $0.2 < $1.2 }.map { channel, slot, start in
            let job = ops.today["\(channel)-\(slot)"] ?? [:]
            let state = job["state"] as? String
            let tone = state == "done" ? "done" : state == "running" ? "run" : state == "failed" ? "fail" : state == "skipped" ? "skip"
                : (minute < start + 120 ? "wait" : "skip")
            let say = (job["say"] as? String) ?? (job["problem"] as? String) ?? ""
            return ["label": channel == "threads" ? "스레드" : "인스타", "time": clock(start), "tone": tone, "detail": short(say, 80)]
        }
        flows.append(["name": "@eidis.ai 운영", "steps": sns])
        flows.append(["name": "오늘 밤 예약", "steps": steps(r.tonight)])
        flows.append(["name": "늘 도는 일", "steps": steps(r.workers)])
        return flows
    }

    // MARK: 방마다 결과물 미리보기 + 동작 줄

    static func roomPreview(_ id: String, r: Report, now: Date = Date()) -> [String: Any] {
        if let hit = previewCache[id], now.timeIntervalSince(hit.0) < 12, !(hit.1["running"] as? Bool ?? false) { return hit.1 }
        var out: [String: Any] = [:]
        let day = JarvisWikiNightShift.dayKey(now)
        let iso = JarvisKnowledgeDailyBudget.dayKey(at: now)
        func stepLog(_ steps: [EidisNightChain.Step]) {
            guard let step = steps.first(where: { EidisNightChain.running($0) }) ?? steps.last(where: { EidisNightChain.done($0) }) else { return }
            out["live"] = activity(step, day: day, iso: iso, limit: 10)
            out["liveTitle"] = step.label + (EidisNightChain.running(step) ? " · 지금 하는 중" : " · 마지막 기록")
            out["running"] = EidisNightChain.running(step)
        }
        switch id {
        case "threads": out.merge(threadsPreview(), uniquingKeysWith: { $1 }); out.merge(snsLive("threads"), uniquingKeysWith: { $1 })
        case "insta": out.merge(instaPreview(), uniquingKeysWith: { $1 }); out.merge(snsLive("instagram"), uniquingKeysWith: { $1 })
        case "dechiveWiki":
            if let dir = JarvisInstagramPublisher.runs().first {
                let meta = json(dir.appendingPathComponent("meta.json")) ?? [:]
                let slides = EidisLive.images(in: dir, limit: 10).filter { $0["label"]?.hasPrefix("slide") == true }
                out["items"] = [["title": meta["title"] as? String ?? dir.lastPathComponent, "label": statusWord(meta["status"] as? String),
                                 "text": firstLines(dir.appendingPathComponent("threads.txt"), 3), "imgs": slides.map { $0["img"] ?? "" }]]
            }
            stepLog([.wikiVerify, .sns])
        case "knowledge":
            if let dir = EidisLive.latestSubdir(JarvisKnowledgeCatalog.root.appendingPathComponent("runs"), within: 3 * 86400) {
                let d = EidisLive.latestDoc(in: dir)
                out["items"] = [["title": d?["title"] ?? dir.lastPathComponent, "text": d?["text"] ?? "", "label": "최근 원고",
                                 "imgs": EidisLive.images(in: dir, limit: 4).map { $0["img"] ?? "" }]]
            }
            stepLog([.knowledge])
        case "wiki":
            if let slug = JarvisWikiNightShift.record(day)["slug"] as? String {
                let dir = JarvisWikiNightShift.drafts.appendingPathComponent(slug)
                let d = EidisLive.latestDoc(in: dir)
                out["items"] = [["title": d?["title"] ?? slug, "text": d?["text"] ?? "", "label": "오늘 밤 초안",
                                 "imgs": EidisLive.images(in: dir, limit: 3).map { $0["img"] ?? "" }]]
            }
            stepLog([.wikiDraft, .wikiVerify])
        case "aiUpdate":
            let dirs = ((try? FileManager.default.contentsOfDirectory(at: JarvisAIUpdateDaily.runs, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
                .filter { $0.hasDirectoryPath }.sorted { EidisLive.modified($0) > EidisLive.modified($1) }.prefix(3)
            out["items"] = dirs.map { dir -> [String: Any] in
                let d = EidisLive.latestDoc(in: dir)
                let published = FileManager.default.fileExists(atPath: dir.appendingPathComponent("sanity-publish.json").path)
                let staged = FileManager.default.fileExists(atPath: dir.appendingPathComponent("sanity-stage.json").path)
                return ["title": d?["title"] ?? dir.lastPathComponent, "text": d?["text"] ?? "",
                        "label": published ? "게시됨" : staged ? "아이폰 승인 대기" : "쓰는 중",
                        "imgs": EidisLive.images(in: dir, limit: 2).map { $0["img"] ?? "" }]
            }
            out["live"] = EidisLive.tail(JarvisAIUpdateDaily.days.appendingPathComponent(iso).appendingPathComponent("stream.jsonl"), limit: 10)
            out["liveTitle"] = JarvisAIUpdateDaily.shared.running ? "AI Update · 지금 하는 중" : "AI Update · 오늘 마지막 기록"
            out["running"] = JarvisAIUpdateDaily.shared.running
        case "letter":
            let dir = JarvisLetterDaily.work.appendingPathComponent("editorial/daily/\(iso)")
            let mds = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
                .filter { $0.lastPathComponent.hasSuffix(".ko.md") }.sorted { EidisLive.modified($0) > EidisLive.modified($1) }
            out["items"] = mds.prefix(6).compactMap(EidisLive.doc).map { ["title": $0["title"] ?? "", "text": $0["text"] ?? "", "label": "오늘 기사 초안"] }
            stepLog([.letter])
        case "youtube": stepLog([.youtube])
        case "memory": stepLog([.topicScout, .phoneMemory])
        case "drive":
            let arc = archiveStatus()
            out["live"] = Array(((arc["log"] as? [String]) ?? []).suffix(10))
            out["liveTitle"] = arc["state"] as? String == "running" ? "드라이브 보관 · 지금 올리는 중" : "드라이브 보관 · 마지막 기록"
            out["running"] = arc["state"] as? String == "running"
        case "repair":
            if let rep = EidisRepair.repairs().last {
                out["live"] = ["원래 오류: " + short(rep["detail"] as? String ?? "", 100)] + ((rep["log"] as? [String]) ?? []).suffix(9)
                out["liveTitle"] = "🔧 " + (rep["name"] as? String ?? "") + (rep["state"] as? String == "running" ? " · 고치는 중" : " · 마지막 수리")
                out["running"] = rep["state"] as? String == "running"
            }
        default: break
        }
        previewCache[id] = (now, out)
        return out
    }

    // MARK: @eidis.ai 스레드 · 인스타

    /// 스레드: 최근 글 (게시됨 → 대기 순), 본글 몇 줄 + 훅 그림
    private static func threadsPreview() -> [String: Any] {
        let base = igRoot.appendingPathComponent("threads")
        var items: [[String: Any]] = []
        var seen = Set<String>()                   // 게시된 글이 대기열에도 남아 있으면 한 번만 (게시됨으로)
        for (folder, label) in [("posted", "게시됨"), ("queue", "대기")] {
            let files = ((try? FileManager.default.contentsOfDirectory(at: base.appendingPathComponent(folder), includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
                .filter { $0.pathExtension == "md" }.sorted { EidisLive.modified($0) > EidisLive.modified($1) }
            for f in files.prefix(folder == "posted" ? 4 : 3) {
                let stem = f.deletingPathExtension().lastPathComponent
                guard seen.insert(stem).inserted else { continue }
                let raw = (try? String(contentsOf: f, encoding: .utf8)) ?? ""
                let img = base.appendingPathComponent("img/\(stem).png")
                let posted = raw.range(of: #"posted:\s*([^\n]+)"#, options: .regularExpression).map { String(raw[$0]).replacingOccurrences(of: "posted:", with: "").trimmingCharacters(in: .whitespaces) }
                items.append(["title": stem, "label": label + (posted.map { " · " + $0 } ?? ""), "text": section(raw, "본글"),
                              "imgs": FileManager.default.fileExists(atPath: img.path) ? [EidisLive.thumb(img, maxSide: 360) ?? ""] : []])
            }
        }
        return ["items": items]
    }

    /// 인스타: 대기열·게시된 글 폴더의 업로드 슬라이드 + 캡션 첫 줄
    private static func instaPreview() -> [String: Any] {
        let fm = FileManager.default
        let ig = igRoot.appendingPathComponent("ig")
        let posts = ((try? fm.contentsOfDirectory(at: igRoot, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { $0.hasDirectoryPath && $0.lastPathComponent.range(of: #"^\d+-"#, options: .regularExpression) != nil }
            .sorted { EidisLive.modified($0) > EidisLive.modified($1) }
        let posted = ((try? fm.contentsOfDirectory(atPath: ig.appendingPathComponent("posted").path)) ?? [])
        let queued = ((try? fm.contentsOfDirectory(atPath: ig.appendingPathComponent("queue").path)) ?? [])
        let items: [[String: Any]] = posts.prefix(3).map { dir in
            let name = dir.lastPathComponent
            let slug = name.replacingOccurrences(of: #"^\d+-"#, with: "", options: .regularExpression)
            let label = queued.contains(name + ".md") ? "대기 · 19:00 게시" : posted.contains { $0.hasSuffix(slug + ".md") } ? "게시됨" : "작업 중"
            let up = dir.appendingPathComponent("upload")
            let imgs = EidisLive.images(in: fm.fileExists(atPath: up.path) ? up : dir, limit: 6).map { $0["img"] ?? "" }
            return ["title": name, "label": label, "text": firstLines(dir.appendingPathComponent("caption.txt"), 3), "imgs": imgs]
        }
        return ["items": items]
    }

    /// 그 채널의 지금(또는 마지막) 운영 기록: 무엇을 했는지 한 줄 + 실제 동작 줄
    private static func snsLive(_ channel: String) -> [String: Any] {
        let ops = snsOps()
        guard let job = ops.history.last(where: { $0["channel"] as? String == channel }), let id = job["id"] as? String else { return [:] }
        let running = job["state"] as? String == "running"
        var lines = EidisLive.tail(snsOpsRoot.appendingPathComponent("runs/\(id)/stream.jsonl"), limit: 9)
        if !running, let say = job["say"] as? String, !say.isEmpty { lines.append("→ " + say) }
        if let problem = job["problem"] as? String, !problem.isEmpty { lines.append("! " + problem) }
        return ["live": lines, "liveTitle": snsName(job) + (running ? " · 지금 하는 중" : " · 마지막 기록"), "running": running]
    }

    // MARK: 도우미

    private static func statusWord(_ s: String?) -> String {
        ["posted": "게시됨", "review": "승인 대기", "approved": "승인됨", "running": "만드는 중", "rejected": "거절", "failed": "실패", "staged": "준비됨"][s ?? ""] ?? (s ?? "")
    }

    private static func firstLines(_ url: URL, _ n: Int) -> String {
        ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.prefix(n).joined(separator: "\n")
    }

    /// 마크다운 "## 이름" 아래 몇 줄
    private static func section(_ raw: String, _ name: String) -> String {
        guard let r = raw.range(of: "## " + name) else { return "" }
        let rest = raw[r.upperBound...].split(separator: "\n").map(String.init)
        return rest.prefix { !$0.hasPrefix("## ") }.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.prefix(5).joined(separator: "\n")
    }
}
