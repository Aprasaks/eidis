import Foundation

/// 작업실 라이브 화면에 보낼 것 (2026-12-05 DECHIVE 시안 v2):
/// - head: 지금 하는 일 한 줄 + 색 (run · retry · repair · fail · idle)
/// - made: 만들어지는 결과물 (슬라이드·표지 썸네일, 초안 제목 카드), doc: 지금 쓰는 초안 제목·첫 줄, hook: 스레드 첫 줄
/// - brief: 아무것도 안 돌 때 — 밤새 나간 것 · 승인할 것 (썸네일 카드)
extension EidisWorkroom {
    private static var labRoot: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-lab") }

    static func livePayload(_ r: Report, now: Date = Date()) -> [String: Any] {
        let day = JarvisWikiNightShift.dayKey(now)
        let iso = JarvisKnowledgeDailyBudget.dayKey(at: now)
        var live: [String: Any] = [:]
        let retrying = (r.chain + r.workers).first { $0.tone == .wait && $0.detail.hasPrefix("🔁") }
        let fixing = EidisRepair.repairs().last { $0["state"] as? String == "running" }
        let step = EidisNightChain.Step.allCases.first { EidisNightChain.running($0) }

        // ── 한 줄 + 색
        if let fixing {
            live["tone"] = "repair"
            live["head"] = "🔧 " + (fixing["name"] as? String ?? "") + " · 이디스가 고치는 중"
            live["sub"] = "원래 오류: " + JarvisKnowledgeStats.short(fixing["detail"] as? String ?? "", 70)
        } else if let step, let last = EidisRetry.entries(step.label, day: day).last,
                  now.timeIntervalSince1970 - (last["at"] as? Double ?? 0) < EidisRetry.pendingWindow {
            // 다시 하기로 그 단계가 지금 다시 도는 중
            live["tone"] = "retry"
            live["head"] = "🔁 " + (r.now.first?.name ?? step.label) + " · 한 번 더 하는 중"
            live["sub"] = "원래: " + JarvisKnowledgeStats.short(last["detail"] as? String ?? "", 80)
        } else if let retrying {
            live["tone"] = "retry"
            live["head"] = "🔁 " + retrying.name + " · 한 번 더 하는 중"
            live["sub"] = JarvisKnowledgeStats.short(retrying.detail.replacingOccurrences(of: "🔁 ", with: ""), 80)
        } else if let arc = Optional(archiveStatus()), arc["state"] as? String == "running", r.now.count == 1 {
            // 드라이브 보관함만 도는 중 (2026-12-06): 올리기 → 드라이브와 대조 → 맥에서 지우기
            let phase = arc["phase"] as? String ?? ""
            let cur = arc["current"] as? [String: Any] ?? [:]
            live["tone"] = "archive"
            live["head"] = (phase.contains("지우") ? "🧹 맥에서 지우는 중" : phase.contains("확인") ? "🔎 드라이브와 대조하는 중" : "☁️ 드라이브에 올리는 중")
                + " · \(arc["index"] ?? 0)/\(arc["total"] ?? 0)"
            live["sub"] = [cur["kind"] as? String, cur["name"] as? String, (arc["progress"] as? String).flatMap { $0.isEmpty ? nil : $0 }]
                .compactMap { $0 }.joined(separator: " · ")
            let today = arc["today"] as? [String: Any] ?? [:]
            live["archive"] = ["kind": cur["kind"] as? String ?? "", "name": cur["name"] as? String ?? "", "phase": phase,
                               "progress": arc["progress"] as? String ?? "", "files": "\(cur["files"] ?? 0)", "size": bytes(cur["bytes"]),
                               "uploaded": bytes(today["uploaded"]), "freed": bytes(today["freed"]),
                               "index": "\(arc["index"] ?? 0)", "total": "\(arc["total"] ?? 0)"]
        } else if let first = r.now.first {
            live["tone"] = "run"
            live["head"] = first.name + " · 하는 중"
            live["sub"] = JarvisKnowledgeStats.short(first.detail, 80)
        } else if let p = r.problems.first {
            live["tone"] = "fail"
            live["head"] = "\(r.problems.count)개 안 됨 · " + p.name
            live["sub"] = JarvisKnowledgeStats.short(p.detail, 80)
        } else {
            live["tone"] = "idle"
            let minute = JarvisWikiNightShift.minutes(now)
            live["head"] = r.chainDone >= 8 ? "밤새 다 됐어요" : (minute < EidisNightChain.chainWindow.lowerBound ? "곧 밤 사슬이 시작돼요" : "쉬는 중")
            live["sub"] = [r.fixed.isEmpty ? nil : "고침 \(r.fixed.count)건", r.waiting > 0 ? "승인할 것 \(r.waiting)건" : nil, r.nextLine]
                .compactMap { $0 }.joined(separator: " · ")
        }

        // ── 만들어지는 것
        var made: [[String: String]] = []
        var doc: [String: String]?
        var hook = ""
        if let step {
            switch step {
            case .knowledge:
                if let dir = EidisLive.latestSubdir(JarvisKnowledgeCatalog.root.appendingPathComponent("runs"), within: 2 * 3600) {
                    made = EidisLive.images(in: dir, limit: 6)
                    doc = EidisLive.latestDoc(in: dir)
                }
            case .wikiDraft:
                if let slug = JarvisWikiNightShift.record(day)["slug"] as? String {
                    let dir = JarvisWikiNightShift.drafts.appendingPathComponent(slug)
                    made = EidisLive.images(in: dir, limit: 4)
                    doc = EidisLive.latestDoc(in: dir)
                }
            case .wikiVerify, .sns:
                if let dir = latestCarousel() {
                    made = EidisLive.images(in: dir, limit: 10).filter { $0["label"]?.hasPrefix("slide") == true }
                    hook = firstLine(dir.appendingPathComponent("threads.txt"))
                    if made.isEmpty { doc = EidisLive.latestDoc(in: dir, prefer: ["source.md", "report.md"]) }
                }
            case .letter:
                let dir = JarvisLetterDaily.work.appendingPathComponent("editorial/daily/\(iso)")
                let mds = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
                    .filter { $0.lastPathComponent.hasSuffix(".ko.md") }
                    .sorted { EidisLive.modified($0) < EidisLive.modified($1) }
                made = mds.suffix(6).compactMap { EidisLive.doc($0) }.map { ["text": $0["title"] ?? "", "label": "기사 초안"] }
                doc = mds.last.flatMap(EidisLive.doc)
            default: break
            }
        } else if JarvisAIUpdateDaily.shared.running,
                  let dir = EidisLive.latestSubdir(JarvisAIUpdateDaily.runs, prefix: iso, within: 2 * 3600) {
            made = EidisLive.images(in: dir, limit: 4)
            doc = EidisLive.latestDoc(in: dir)
        }
        live["made"] = made
        if let doc { live["doc"] = doc }
        if !hook.isEmpty { live["hook"] = hook }

        // ── 안 돌 때: 밤새 나간 것 · 승인할 것
        if live["tone"] as? String == "idle" || live["tone"] as? String == "fail" {
            live["brief"] = brief(day: day)
        }
        return live
    }

    // MARK: 아침 브리핑

    private static var briefCache: (at: Date, value: [String: Any])?

    /// 30초마다 한 번만 디스크를 훑는다 (화면은 3초마다 다시 그려진다)
    private static func brief(day: String) -> [String: Any] {
        if let c = briefCache, Date().timeIntervalSince(c.at) < 30 { return c.value }
        var published: [[String: String]] = []
        var approve: [[String: String]] = []
        let fm = FileManager.default

        // 위키: 오늘 발행한 글 / 승인 기다리는 글
        for slug in JarvisWikiApprovals.slugs() where !JarvisWikiApprovals.isDryRun(slug) {
            let st = JarvisWikiApprovals.state(slug)
            let dir = JarvisWikiApprovals.drafts.appendingPathComponent(slug)
            let title = (st["title"] as? String) ?? slug
            let img = ["image.jpg", "image.png", "image.webp"].map { dir.appendingPathComponent($0) }
                .first { fm.fileExists(atPath: $0.path) }.flatMap { EidisLive.thumb($0) } ?? ""
            if st["publishedDay"] as? String == day {
                published.append(["label": "위키", "title": title, "img": img])
            } else if JarvisWikiApprovals.load(slug)?.status == "ready" {
                approve.append(["label": "위키", "title": title, "img": img])
            }
        }
        // 캐러셀: 오늘 인스타·Threads에 나간 것 / 승인 기다리는 것
        let todayISO = JarvisKnowledgeDailyBudget.dayKey(at: Date())
        for dir in JarvisInstagramPublisher.runs().prefix(12) {
            let meta = json(dir.appendingPathComponent("meta.json")) ?? [:]
            let title = meta["title"] as? String ?? dir.lastPathComponent
            let slide = EidisLive.thumb(dir.appendingPathComponent("slide-01.png")) ?? ""
            for (file, label) in [("publish.json", "인스타"), ("threads-publish.json", "Threads")] {
                let f = dir.appendingPathComponent(file)
                if fm.fileExists(atPath: f.path), JarvisKnowledgeDailyBudget.dayKey(at: EidisLive.modified(f)) == todayISO {
                    published.append(["label": label, "title": title, "img": slide])
                }
            }
            if meta["status"] as? String == "review", meta["trigger"] as? String != "dryrun" {
                approve.append(["label": "캐러셀", "title": title, "img": slide])
            }
        }
        // AI Update 초안
        for review in JarvisAIUpdateDaily.phoneReviews() {
            let title = (review["title"] as? String ?? "").replacingOccurrences(of: "AI Update · ", with: "")
            let slug = review["slug"] as? String ?? ""
            let dir = JarvisAIUpdateDaily.runs.appendingPathComponent(
                ((try? fm.contentsOfDirectory(atPath: JarvisAIUpdateDaily.runs.path)) ?? []).first { $0.hasSuffix("-" + slug) } ?? "")
            approve.append(["label": "AI Update", "title": title, "img": EidisLive.thumb(dir.appendingPathComponent("cover.webp")) ?? ""])
        }
        // 레터 초안
        for item in JarvisLetterPhone.items(root: JarvisLetterDaily.work) where item.status == "pending" && item.type == "article" {
            approve.append(["label": "레터", "title": item.title, "img": ""])
        }
        // Knowledge (검토 등록됐지만 아직 승인 안 한 글)
        let kn = JarvisWikiNightShift.knowledgeWaitingCount()
        if kn > 0 { approve.append(["label": "Knowledge", "title": "검토할 글 \(kn)편", "img": ""]) }

        let value: [String: Any] = ["published": Array(published.prefix(6)), "approve": Array(approve.prefix(8))]
        briefCache = (Date(), value)
        return value
    }

    // MARK: 도우미

    private static func latestCarousel() -> URL? {
        JarvisInstagramPublisher.runs().first
    }

    private static func firstLine(_ url: URL) -> String {
        ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(separator: "\n").first.map { JarvisKnowledgeStats.short(String($0), 90) } ?? ""
    }
}
