import AppKit
import CryptoKit
import Foundation
import ImageIO

/// 폰 승인 탭 · Wiki (2026-11-29).
///
/// 이디스가 준비한 위키 초안(~/.jarvis-lab/wiki/drafts/<slug>/)을 폰에 보여 준다.
/// 2026-11-30부터는 묶음 승인: 위키 글 + 같은 밤 만든 인스타 캐러셀 + Threads 글을 한 번에 승인한다.
/// 승인은 발행 예약일 뿐이다. 다음 00:00에 JarvisWikiNightShift가 이디스 편집실 계정으로 발행하고
/// (tools/wiki/eidis_studio.py --publish), 사이트 반영은 JarvisWikiPublisher가 맡는다.
/// 그날 23:59까지 승인한 건 다음 00:00에 나간다 (2026-12-04 밤 사슬, 예전엔 21:00 마감·21:30 발행).
///
/// 승인은 폰이 본 버전(digest)에만 묶인다: article.md + package.json + 편집실에 준비된 리비전 ID
/// + 캐러셀 digest(슬라이드·캡션·Threads 글). 하나라도 바뀌면 digest가 달라져 예전 승인은 거절된다.
/// 보내는 것: 제목·요약·본문 텍스트·출처 이름·주장 수·그림 축소본. 보내지 않는 것: 비밀번호, 편집실 토큰.
@MainActor
final class JarvisWikiApprovals {
    static let shared = JarvisWikiApprovals()
    static let requestKind = "wikiRequest"

    nonisolated static let drafts = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-lab/wiki/drafts")
    nonisolated static let client = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-lab/wiki/bin/eidis_studio.py")

    // MARK: 폰 요청 {action: list|approve|reject|retry|pickTopic, slug, digest, topic, ownerApproved} → "wikiReply"

    func handle(_ request: [String: Any], requestID: String) async -> [String: Any] {
        let action = request["action"] as? String ?? "list"
        var message: String?
        if action == "approve" || action == "reject" {
            message = decide(request, approve: action == "approve")
        } else if action == "hold" || action == "holdReview" {
            message = hold(request, review: action == "holdReview")
        } else if action == "retry" {
            message = retry(request)
        } else if action == "pickTopic" {
            message = pickTopic(request)
        }
        var reply: [String: Any] = ["kind": "wikiReply", "requestID": requestID, "items": items(),
                                    "nextTopics": Self.nextTopicsPayload()]
        if let message { reply["message"] = message }
        return reply
    }

    nonisolated static func decidedAt(_ request: [String: Any], now: Date = Date()) -> Date? {
        guard let t = request["decidedAt"] as? Double else { return nil }
        let at = Date(timeIntervalSince1970: t)
        guard at <= now.addingTimeInterval(120), now.timeIntervalSince(at) <= 8 * 24 * 3600 else { return nil }
        return at
    }

    private func decide(_ request: [String: Any], approve: Bool) -> String {
        guard request["ownerApproved"] as? Bool == true,
              let slug = request["slug"] as? String, Self.validSlug(slug),
              let digest = request["digest"] as? String,
              let item = Self.load(slug) else { return "요청을 확인할 수 없어요." }
        guard item.digest == digest else { return "초안이 바뀌었어요. 새로고침한 뒤 다시 확인해 주세요." }
        // 승인 대기(ready)와 발행 실패(failed)만 승인할 수 있다. 시험 초안(test)은 절대 승인되지 않는다.
        // 제작 실패(makeFailed)는 보류(건너뛰기)만 된다. 다시 하려면 retry.
        let decidable = approve ? ["ready", "failed"] : ["ready", "failed", "makeFailed"]
        guard decidable.contains(item.status) else { return "이미 처리된 초안이에요." }
        // 2026-12-04: 맥이 꺼져 있을 때 폰에 담아 둔 결정은 나중에 온다. 폰에서 누른 시각(decidedAt)으로 기록해
        // 발행일(누른 날 다음 00:00)이 하루 밀리지 않게 한다. 8일보다 오래됐거나 미래 시각이면 받은 시각을 쓴다.
        let now = Self.decidedAt(request) ?? Date()
        let stamp = ISO8601DateFormatter().string(from: now)
        if !approve {
            Self.writeDecision(slug, ["rejected": true, "rejectedAt": stamp])
            JarvisWikiNightShift.dropCandidates(fromSlug: slug)   // 보류한 글에서 이어지는 후보도 뺀다
            if let bundle = item.bundle {
                _ = JarvisCarouselRunner.shared.recordOwnerDecision(runID: bundle.runID, digest: bundle.digest,
                                                                    approve: false, viaWikiBundle: true)
            }
            return "'\(item.title)' 글을 보류했어요. 위키에 올리지 않아요."
        }
        // 승인 = 일정에 올리기. 실제 발행은 다음 00:00(위키) → 인스타 → 06:00(Threads). (2026-12-04 밤 사슬)
        if let bundle = item.bundle, bundle.status == "review" {
            let result = JarvisCarouselRunner.shared.recordOwnerDecision(runID: bundle.runID, digest: bundle.digest,
                                                                         approve: true, viaWikiBundle: true)
            guard result == .approved else { return "캐러셀이 바뀌었거나 찾을 수 없어요. 새로고침한 뒤 다시 확인해 주세요." }
        }
        // 2026-12-08 DECHIVE "폰에서 승인하는 건 그 즉시 올려": 00:00까지 기다리지 않고 바로 발행
        Self.writeDecision(slug, ["approvedDigest": digest, "approvedAt": stamp, "publishFailed": false, "publishAttemptDay": ""])
        EidisApprovalHolds.set("wiki:" + slug, held: false)
        Task { @MainActor in await JarvisWikiNightShift.shared.publishApprovedIfDue() }
        return "'\(item.title)' 승인했어요. 지금 dechive.wiki에 발행할게요."
    }

    /// 2026-12-08 보류 (네 탭 공통): 발행하지 않고 목록에 '보류'로 남긴다. 버리지 않는다.
    ///   hold = 위키 글 · holdReview = Knowledge·AI Update 원고 (같은 통로·같은 기록 EidisApprovalHolds)
    private func hold(_ request: [String: Any], review: Bool) -> String {
        guard request["ownerApproved"] as? Bool == true,
              let slug = request["slug"] as? String, Self.validSlug(slug) else { return "요청을 확인할 수 없어요." }
        if review {
            EidisApprovalHolds.set("review:" + slug, held: true)
            return "보류했어요. 발행하지 않고 목록에 '보류'로 남겨 둘게요."
        }
        guard let item = Self.load(slug), ["ready", "failed"].contains(item.status) else { return "보류할 수 있는 글이 아니에요." }
        EidisApprovalHolds.set("wiki:" + slug, held: true)
        return "'\(item.title)' 보류했어요. 발행하지 않고 목록에 '보류'로 남겨 둘게요."
    }

    /// 제작 실패(01:00 초안 또는 02:00 검증·SNS)를 폰에서 다시 시작한다 (2026-12-01 DECHIVE 요청).
    /// 02:00 단계는 Claude 결과가 남아 있으면 그대로 두고 이디스 검사부터 다시 한다 (토큰을 다시 쓰지 않는다).
    /// 결과가 없으면 Claude를 처음부터 다시 돌린다. 어느 쪽이든 끝나면 다시 승인 대기로 온다. 발행은 하지 않는다.
    private func retry(_ request: [String: Any]) -> String {
        guard request["ownerApproved"] as? Bool == true,
              let slug = request["slug"] as? String, Self.validSlug(slug),
              let digest = request["digest"] as? String,
              let item = Self.load(slug) else { return "요청을 확인할 수 없어요." }
        guard item.digest == digest else { return "상태가 바뀌었어요. 새로고침한 뒤 다시 확인해 주세요." }
        guard item.status == "makeFailed" else { return "다시 할 실패 기록이 없어요." }
        guard !JarvisCarouselRunner.shared.isRunning, !JarvisWikiNightShift.shared.drafting,
              !JarvisAgentTerminalBay.shared.nightShiftRunning else {
            return "지금 다른 제작이 돌고 있어요. 끝난 뒤 다시 눌러 주세요."
        }
        let state = Self.state(slug)
        let step = state["failedStep"] as? String ?? "verify"
        Self.writeDecision(slug, ["failure": "", "retrying": true, "retryAt": ISO8601DateFormatter().string(from: Date())])
        if step == "draft" {
            guard JarvisWikiNightShift.shared.retryDraft(slug: slug) else {
                Self.writeDecision(slug, ["failure": "초안을 다시 시작하지 못했어요", "retrying": false])
                return "초안을 다시 시작하지 못했어요."
            }
            return "'\(item.title)' 초안부터 다시 써요 (Codex → Claude 검증). 끝나면 승인 알림이 와요."
        }
        let mode = JarvisCarouselRunner.shared.retryWikiBundle(slug: slug, runName: state["failedRun"] as? String)
        return mode == .resumed
            ? "'\(item.title)' 검증 결과는 그대로 두고 이디스 검사부터 다시 해요. 끝나면 승인 알림이 와요."
            : "'\(item.title)' 사실 확인·그림을 처음부터 다시 해요 (Claude). 끝나면 승인 알림이 와요."
    }

    /// 폰에서 다음 밤에 쓸 주제를 고른다 (2026-12-03). 고른 주제가 목록 맨 앞에 고정된다.
    private func pickTopic(_ request: [String: Any]) -> String {
        guard request["ownerApproved"] as? Bool == true,
              let title = request["topic"] as? String, !title.isEmpty, title.count <= 120 else { return "요청을 확인할 수 없어요." }
        guard JarvisWikiNightShift.pinTopic(title: title) else { return "그 주제가 목록에 없어요. 새로고침해 주세요." }
        return "다음 위키 주제를 '\(title)'(으)로 정했어요. 오늘 밤 이 주제부터 써요."
    }

    /// 폰 Wiki 탭 '다음 주제' 목록: 아직 초안이 없는 주제만, 01:00에 쓸 순서대로.
    nonisolated static func nextTopicsPayload() -> [[String: Any]] {
        let titles = Dictionary(slugs().compactMap { s -> (String, String)? in
            guard let item = load(s) else { return nil }
            return (s, JarvisWikiNightShift.topicPart(of: item.title))
        }, uniquingKeysWith: { a, _ in a })
        return JarvisWikiNightShift.rawTopics().compactMap { row in
            guard let title = row["title"] as? String, !title.isEmpty else { return nil }
            let s = JarvisWikiNightShift.slug(for: title)
            guard !s.isEmpty, !FileManager.default.fileExists(atPath: drafts.appendingPathComponent(s).path) else { return nil }
            var out: [String: Any] = ["title": title, "note": row["note"] as? String ?? "",
                                      "domain": row["domain"] as? String ?? "", "pinned": row["pinned"] as? Bool == true]
            if let from = row["fromSlug"] as? String { out["fromTitle"] = titles[from] ?? from }
            return out
        }
    }

    nonisolated static func failedCount() -> Int {
        slugs().compactMap { load($0) }.filter { $0.status == "makeFailed" }.count
    }

    // MARK: Draft folders

    /// 묶음 안의 캐러셀(같은 밤 Claude가 같은 초안으로 만든 것). digest는 슬라이드·캡션·Threads 글 전체.
    struct Bundle { let runID: String; let digest: String; let status: String; let dir: URL }

    struct Item {
        let slug: String, title: String, summary: String, domain: String
        let body: String, sources: [String], claimCount: Int, words: Int
        let digest: String, status: String, url: String?, imageFile: URL?, updatedAt: Date
        let bundle: Bundle?
        /// 승인된 경우 발행일(yyyyMMdd): 승인한 다음 날 00:00
        let publishDay: String?
        /// 제작 실패 이유와 단계(draft|verify)
        var failure: String? = nil
        var failedStep: String? = nil
    }

    nonisolated static func validSlug(_ slug: String) -> Bool {
        slug.range(of: "^[a-z0-9][a-z0-9-]{0,80}$", options: .regularExpression) != nil
    }

    nonisolated static func slugs() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: drafts.path)) ?? []).filter(validSlug).sorted()
    }

    nonisolated static func state(_ slug: String) -> [String: Any] {
        (try? Data(contentsOf: drafts.appendingPathComponent(slug).appendingPathComponent("state.json")))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }

    nonisolated static func isDryRun(_ slug: String) -> Bool {
        slug.hasPrefix("test-") || state(slug)["dryRun"] as? Bool == true
    }

    /// 폰 승인을 기다리는 위키 묶음 수 (08:00·20:00 알림, 오늘 시간표)
    nonisolated static func waitingCount() -> Int {
        slugs().compactMap { load($0) }.filter { $0.status == "ready" }.count
    }

    /// 캐러셀 실행이 위키 묶음에 속하면, 그 위키 글이 발행된 뒤에만 인스타·Threads에 올릴 수 있다.
    /// (위키보다 SNS가 먼저 나가지 않게. 묶음이 아닌 예전 캐러셀은 그대로 true.)
    nonisolated static func socialCleared(_ runDir: URL) -> Bool {
        guard let data = try? Data(contentsOf: runDir.appendingPathComponent("meta.json")),
              let meta = try? JSONDecoder().decode(JarvisCarouselRunner.Meta.self, from: data),
              let slug = meta.wikiSlug else { return true }
        guard validSlug(slug), !isDryRun(slug) else { return false }
        return load(slug)?.status == "published"
    }

    /// 이 초안으로 만든 가장 최근 캐러셀 실행 (검토 대기·승인·게시·반려)
    nonisolated static func bundle(for slug: String) -> Bundle? {
        let root = JarvisCarouselRunner.root
        let dirs = ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        for dir in dirs {
            guard JarvisCarouselRunner.runDirectory(named: dir.lastPathComponent) != nil,
                  let data = try? Data(contentsOf: dir.appendingPathComponent("meta.json")),
                  let meta = try? JSONDecoder().decode(JarvisCarouselRunner.Meta.self, from: data),
                  meta.wikiSlug == slug, ["review", "approved", "posted", "rejected"].contains(meta.status),
                  let digest = JarvisCarouselRunner.contentDigest(of: dir) else { continue }
            return Bundle(runID: dir.lastPathComponent, digest: digest, status: meta.status, dir: dir)
        }
        return nil
    }

    /// 폰 메시지 한도는 500KB(암호화 포함). 12/01 시험 묶음 + Lucretius 묶음 미리보기가 겹쳐 넘치는 바람에
    /// 답장이 아예 안 가서 Wiki 탭이 비었다. 결정할 묶음만 미리보기를 싣고, 전체를 430KB 안으로 줄인다.
    static let replyBudget = 430_000

    private func items() -> [[String: Any]] {
        var rows = rawItems()
        func size() -> Int { (try? JSONSerialization.data(withJSONObject: rows))?.count ?? Int.max }
        let actionable: Set<String> = ["ready", "failed", "makeFailed"]
        // 줄이는 순서: 결정할 필요 없는 글의 그림·미리보기 → 결정할 글의 그림 → 결정할 글의 미리보기
        for pass in 0..<3 where size() > Self.replyBudget {
            for i in rows.indices.reversed() where size() > Self.replyBudget {
                let important = actionable.contains(rows[i]["status"] as? String ?? "")
                if pass == 0 && important { continue }
                if pass == 0 || pass == 2, var bundle = rows[i]["bundle"] as? [String: Any] {
                    bundle["previews"] = [String](); rows[i]["bundle"] = bundle
                }
                if pass <= 1 { rows[i]["image"] = nil }
                if pass == 0 { rows[i]["body"] = String((rows[i]["body"] as? String ?? "").prefix(600)) }
            }
        }
        return rows
    }

    private func rawItems() -> [[String: Any]] {
        let loaded = Self.slugs().compactMap { Self.load($0) }.sorted { $0.updatedAt > $1.updatedAt }.prefix(12)
        var publishedShown = 0
        return loaded.map { item in
            var row: [String: Any] = ["slug": item.slug, "title": item.title, "summary": item.summary,
                                      "domain": item.domain, "sources": item.sources,
                                      "claimCount": item.claimCount, "words": item.words,
                                      "digest": item.digest, "status": item.status, "held": EidisApprovalHolds.contains("wiki:" + item.slug),
                                      "updatedAt": ISO8601DateFormatter().string(from: item.updatedAt)]
            if let url = item.url { row["url"] = url }
            if let day = item.publishDay { row["publishDay"] = day }
            if let failure = item.failure { row["failure"] = failure; row["failedStep"] = item.failedStep ?? "verify" }
            // 폰 메시지 한도(500KB): 본문·그림은 결정이 필요한 글과 가장 최근 발행 글 하나에만 싣는다.
            let heavy = item.status != "published" || publishedShown == 0
            if item.status == "published" { publishedShown += 1 }
            if heavy {
                row["body"] = item.body
                if let file = item.imageFile, let image = Self.thumbnail(file) { row["image"] = image }
            } else {
                row["body"] = String(item.body.prefix(600))
            }
            if let bundle = item.bundle {
                row["bundle"] = Self.bundlePayload(bundle, previews: ["ready", "failed", "makeFailed"].contains(item.status))
            }
            return row
        }
    }

    /// 폰에 보낼 묶음 내용: 캡션, Threads 글, 슬라이드 축소본(결정이 필요한 묶음만), 시각 검수 결과.
    nonisolated static func bundlePayload(_ bundle: Bundle, previews: Bool) -> [String: Any] {
        let dir = bundle.dir
        var row: [String: Any] = ["runID": bundle.runID, "status": bundle.status,
                                  "caption": String(((try? String(contentsOf: dir.appendingPathComponent("caption.txt"), encoding: .utf8)) ?? "").prefix(2_400)),
                                  "threadText": (try? String(contentsOf: dir.appendingPathComponent("threads.txt"), encoding: .utf8)) ?? ""]
        let review = (try? String(contentsOf: dir.appendingPathComponent("review.md"), encoding: .utf8)) ?? ""
        let verdict = review.split(separator: "\n").last.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
        row["visualChecked"] = verdict == "RESULT: PASS" || verdict == "RESULT: FIXED"
        var images: [String] = []
        var used = 0
        var total = 0
        for index in 1...12 {
            let file = dir.appendingPathComponent(String(format: "slide-%02d.png", index))
            guard FileManager.default.fileExists(atPath: file.path) else { break }
            total += 1
            guard previews, let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceThumbnailMaxPixelSize: 360,
                      kCGImageSourceCreateThumbnailWithTransform: true
                  ] as CFDictionary),
                  let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.6]) else { continue }
            let encoded = jpeg.base64EncodedString()
            guard used + encoded.count <= 220_000 else { continue }
            used += encoded.count
            images.append(encoded)
        }
        row["slideCount"] = total
        row["previews"] = images
        return row
    }

    /// 초안 하나 읽기. status:
    /// draft(편집실 준비 전) · ready(검토 단계까지 올라감·승인 대기) · approved(승인됨·00:00 발행 대기)
    /// · failed(00:00 발행 실패) · published · rejected · test(시험 실행 · 승인 불가)
    /// · makeFailed(01:00 초안 또는 검증 실패 · 폰에서 다시 하기/건너뛰기) · retrying(다시 만드는 중)
    nonisolated static func load(_ slug: String) -> Item? {
        let dir = drafts.appendingPathComponent(slug)
        let state = state(slug)
        let failure = (state["failure"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let retrying = state["retrying"] as? Bool == true
        guard let article = try? Data(contentsOf: dir.appendingPathComponent("article.md")),
              let packageData = try? Data(contentsOf: dir.appendingPathComponent("package.json")),
              let pkg = try? JSONSerialization.jsonObject(with: packageData) as? [String: Any] else {
            // 초안 파일조차 없는 01:00 실패도 폰에 보여야 다시 할 수 있다.
            guard failure != nil || retrying, state["rejected"] as? Bool != true else { return nil }
            let digest = SHA256.hash(data: Data(("failed:" + slug + (failure ?? "") + String(retrying)).utf8))
                .map { String(format: "%02x", $0) }.joined()
            let modified = (try? dir.appendingPathComponent("state.json").resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? Date.distantPast
            return Item(slug: slug, title: state["title"] as? String ?? slug, summary: "", domain: "", body: "",
                        sources: [], claimCount: 0, words: 0, digest: digest,
                        status: retrying ? "retrying" : "makeFailed", url: nil, imageFile: nil,
                        updatedAt: modified, bundle: nil, publishDay: nil,
                        failure: failure, failedStep: state["failedStep"] as? String)
        }
        let revision = state["revisionId"] as? String ?? ""
        let bundle = bundle(for: slug)
        var hasher = SHA256()
        hasher.update(data: article); hasher.update(data: packageData); hasher.update(data: Data(revision.utf8))
        // 묶음 승인: 위키 글 + 캐러셀 + Threads 글을 digest 하나로. 폰이 본 것과 하나라도 다르면 승인이 거절된다.
        if let bundle { hasher.update(data: Data(("carousel:" + bundle.digest).utf8)) }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()

        let published = state["published"] as? [String: Any]
        let approvedAt = (state["approvedAt"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
        let approved = approvedAt != nil && state["approvedDigest"] as? String == digest
        let status = published?["published"] as? Bool == true ? "published"
            : state["rejected"] as? Bool == true ? "rejected"
            : retrying ? "retrying"
            : failure != nil ? "makeFailed"
            : revision.isEmpty ? "draft"
            : isDryRun(slug) ? "test"
            : state["publishFailed"] as? Bool == true ? "failed"
            : approved ? "approved" : "ready"
        let entity = (published?["entity_id"] as? String) ?? (state["entityId"] as? String)
        let text = String(decoding: article, as: UTF8.self)
        let sources = (pkg["sources"] as? [[String: Any]] ?? []).compactMap { $0["description"] as? String }
        let media = (pkg["media"] as? [[String: Any]])?.first?["file"] as? String
        let modified = [dir.appendingPathComponent("state.json"), dir.appendingPathComponent("article.md")]
            .compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max() ?? Date.distantPast
        return Item(slug: slug, title: pkg["title"] as? String ?? slug, summary: pkg["summary"] as? String ?? "",
                    domain: pkg["domain"] as? String ?? "", body: String(text.prefix(24_000)), sources: sources,
                    claimCount: (pkg["claims"] as? [Any])?.count ?? 0,
                    words: text.split(whereSeparator: { $0.isWhitespace }).count,
                    digest: digest, status: status,
                    url: status == "published" ? entity.map { JarvisWikiPublisher.publicBase + "/knowledge/" + $0 } : nil,
                    imageFile: media.map { dir.appendingPathComponent($0) },
                    updatedAt: modified, bundle: bundle,
                    publishDay: status == "approved" ? approvedAt.map { JarvisWikiNightShift.publishDay(approvedAt: $0) } : nil,
                    failure: status == "makeFailed" ? failure : nil, failedStep: state["failedStep"] as? String)
    }

    /// 긴 변 640px JPEG (약 40~70KB) — 폰 메시지 한도(500KB) 안에서 충분하다.
    nonisolated static func thumbnail(_ file: URL) -> String? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 640,
                  kCGImageSourceCreateThumbnailWithTransform: true
              ] as CFDictionary),
              let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.6]),
              jpeg.count < 150_000 else { return nil }
        return jpeg.base64EncodedString()
    }

    nonisolated static func writeDecision(_ slug: String, _ values: [String: Any]) {
        let file = drafts.appendingPathComponent(slug).appendingPathComponent("state.json")
        var state = (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        for (k, v) in values { state[k] = v }
        if let data = try? JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted]) {
            try? data.write(to: file, options: .atomic)
        }
    }

    /// 이디스 편집실 계정으로 승인·발행. 비밀번호는 스크립트가 키체인에서 직접 읽는다.
    nonisolated static func runClient(slug: String) async -> (Bool, String) {
        await withCheckedContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            p.arguments = ["-I", client.path, drafts.appendingPathComponent(slug).path, "--publish"]
            p.environment = ["HOME": FileManager.default.homeDirectoryForCurrentUser.path, "PATH": "/usr/bin:/bin"]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            p.terminationHandler = { proc in
                let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                cont.resume(returning: (proc.terminationStatus == 0 && out.contains("PUBLISHED"), String(out.suffix(600))))
            }
            do { try p.run() } catch { cont.resume(returning: (false, "client did not start")) }
        }
    }
}
