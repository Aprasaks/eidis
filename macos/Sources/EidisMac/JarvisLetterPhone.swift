import AppKit
import CryptoKit
import Foundation
import ImageIO

/// 아이폰 레터 탭 · 승인과 구독자 관리 (2026-12-03 DECHIVE 요청).
///
/// "구독자 수랑 이메일(전체 다 보이게), 구독 해지, 초안마다 승인·보류, 초안 프리뷰."
///
/// - 자동 편집기(JarvisLetterDaily)는 초안까지만 만든다: editorial/daily/<날짜>/drafts.json, briefs.json "draft".
/// - 폰에서 [승인]하면 전용 클론에서 scripts/letter-drafts.mjs approve → 공개 빌드 확인 → main에 푸시 → Vercel 배포.
///   [보류]는 상태만 "held"로 바꿔 푸시한다 (나중에 다시 승인할 수 있다).
/// - 승인은 폰이 본 버전(digest: 원고 + 사진 출처 + 상태)에만 묶인다. 바뀌었으면 거절하고 새로고침을 요청한다.
/// - 전체 이메일은 폰에만 보낸다 (맥 대시보드는 계속 가린 명단). 맥 로그에도 남기지 않는다.
/// - 해지는 폰이 본 주소와 id가 함께 와야 한다 (ownerApproved). 행을 지우지 않고 unsubscribed로 바꾼다.
/// 연결·암호화·기기 인증은 JarvisMacNearbyCalendar가 맡는다.
@MainActor
final class JarvisLetterPhone {
    static let shared = JarvisLetterPhone()
    static let requestKind = "letterRequest"

    private var busy = false
    private var work: URL { JarvisLetterDaily.work }

    // MARK: 폰 요청 {action: list|preview|approve|hold|subscribers|unsubscribe|engagement, ...} → "letterReply"

    func handle(_ request: [String: Any], requestID: String) async -> [String: Any] {
        let action = request["action"] as? String ?? "list"
        var reply: [String: Any] = ["kind": "letterReply", "requestID": requestID, "action": action]
        switch action {
        case "preview":
            guard let day = request["date"] as? String, Self.validDay(day),
                  let slug = request["slug"] as? String, Self.validSlug(slug),
                  let preview = Self.preview(day: day, slug: slug, root: work) else {
                reply["message"] = "초안을 찾을 수 없어요."
                return reply
            }
            reply["preview"] = preview
            return reply
        case "approve", "hold":
            reply["message"] = await decide(request, approve: action == "approve")
            reply.merge(await listPayload(sync: false)) { $1 }
            return reply
        case "subscribers":
            reply.merge(await subscribers()) { $1 }
            return reply
        case "engagement":
            reply.merge(await engagement()) { $1 }
            return reply
        case "unsubscribe":
            reply["message"] = await unsubscribe(request)
            reply.merge(await subscribers()) { $1 }
            return reply
        default:
            reply.merge(await listPayload(sync: true)) { $1 }
            return reply
        }
    }

    // MARK: 초안 목록

    private func listPayload(sync: Bool) async -> [String: Any] {
        guard FileManager.default.fileExists(atPath: work.appendingPathComponent(".git").path) else {
            return ["items": [], "note": "아직 자동 편집 기록이 없어요."]
        }
        var note: String?
        if JarvisLetterDaily.shared.running {
            note = "지금 오늘 자동 편집이 돌고 있어요. 끝나면 오늘 초안이 올라와요."
        } else if EidisAIUpdateDesk.shared.running {
            note = "AI Update 작업대가 레터 초안을 올리는 중일 수 있어요. 맥에 있는 기록으로 보여 드려요."   // 2026-12-08: 올리는 중 reset 하지 않게
        } else if sync, !busy {
            if await Self.shell("git fetch -q origin main && git reset -q --hard origin/main && git clean -qfd -e node_modules", in: work).code != 0 {
                note = "깃허브에 연결하지 못해 맥에 있는 기록으로 보여 드려요."
            }
        }
        let running = JarvisLetterDaily.shared.running
        let today = JarvisWikiNightShift.dayKey()   // yyyyMMdd
        let queued = Dictionary(Self.loadQueue().map { ($0.key, $0) }, uniquingKeysWith: { $1 })
        let rows = Self.items(root: work).compactMap { item -> [String: Any]? in
            // 편집 중에는 오늘 폴더가 반쯤 쓰인 상태일 수 있다 → 끝날 때까지 숨긴다
            if running, item.date.replacingOccurrences(of: "-", with: "") == today { return nil }
            var row = item.payload
            // 결정해 두고 아직 안 올린 것 (그 날 전부 결정하면 한꺼번에 올라간다)
            if let d = queued["\(item.type)|\(item.date)|\(item.slug)"], item.status != "approved" {
                row["status"] = d.approve ? "approved" : "held"
                row["queued"] = true
            }
            return row
        }
        var out: [String: Any] = ["items": rows]
        if let note { out["note"] = note }
        return out
    }

    struct Item {
        let type: String, date: String, slug: String, title: String, status: String
        let summary: String, category: String, photos: Int, digest: String
        let cover: String?, briefs: [[String]]

        var payload: [String: Any] {
            var row: [String: Any] = ["type": type, "date": date, "slug": slug, "title": title, "status": status,
                                      "summary": summary, "category": category, "photos": photos, "digest": digest]
            if let cover { row["cover"] = cover }
            if !briefs.isEmpty { row["briefs"] = briefs }
            return row
        }
    }

    nonisolated static func validDay(_ s: String) -> Bool { s.range(of: "^\\d{4}-\\d{2}-\\d{2}$", options: .regularExpression) != nil }
    nonisolated static func validSlug(_ s: String) -> Bool { s.range(of: "^[a-z0-9][a-z0-9-]{0,100}$", options: .regularExpression) != nil }

    private nonisolated static func json(_ url: URL) -> [String: Any]? {
        (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    /// 결정이 필요한 것(대기·보류) 전부 + 최근 승인 몇 개. 최근 14일만 본다.
    nonisolated static func items(root: URL) -> [Item] {
        let daily = root.appendingPathComponent("editorial/daily")
        let days = ((try? FileManager.default.contentsOfDirectory(atPath: daily.path)) ?? [])
            .filter(validDay).sorted(by: >).prefix(14)
        var out: [Item] = []
        var approvedShown = 0
        var coverBudget = 200_000
        for day in days {
            let dir = daily.appendingPathComponent(day)
            if let drafts = json(dir.appendingPathComponent("drafts.json"))?["drafts"] as? [[String: Any]] {
                for d in drafts.sorted(by: { ($0["editorialPriority"] as? Int ?? 9) < ($1["editorialPriority"] as? Int ?? 9) }) {
                    guard let slug = d["slug"] as? String, validSlug(slug) else { continue }
                    let status = d["status"] as? String ?? "pending"
                    if status == "approved" { approvedShown += 1; if approvedShown > 6 { continue } }
                    let md = (try? String(contentsOf: dir.appendingPathComponent(slug + ".ko.md"), encoding: .utf8)) ?? ""
                    let front = frontMatter(md)
                    let images = imageFiles(md, slug: slug)
                    var cover: String?
                    if status != "approved", let first = images.first,
                       let thumb = thumbnail(dir.appendingPathComponent("assets/\(slug)/\(first)"), max: 420, cap: 45_000),
                       thumb.count <= coverBudget {
                        coverBudget -= thumb.count
                        cover = thumb
                    }
                    out.append(Item(type: "article", date: day, slug: slug,
                                    title: front["title"] ?? d["title"] as? String ?? slug, status: status,
                                    summary: front["description"] ?? "", category: front["category"] ?? "",
                                    photos: images.count, digest: articleDigest(dir: dir, slug: slug, status: status),
                                    cover: cover, briefs: []))
                }
            }
            let briefsURL = dir.appendingPathComponent("briefs.json")
            if let b = json(briefsURL), let list = b["items"] as? [[String: Any]] {
                let raw = b["status"] as? String ?? "draft"
                let status = raw == "draft" ? "pending" : raw == "held" ? "held" : "approved"
                if status == "approved" { approvedShown += 1; if approvedShown > 6 { continue } }
                let rows = list.map { [$0["title"] as? String ?? "", $0["summary"] as? String ?? "",
                                       $0["source"] as? String ?? "", $0["url"] as? String ?? "",
                                       $0["category"] as? String ?? ""] }
                out.append(Item(type: "briefs", date: day, slug: "briefs-" + day, title: "짧은 소식 \(list.count)건",
                                status: status, summary: rows.prefix(3).map { $0[0] }.joined(separator: " · "),
                                category: "BRIEFS", photos: 0,
                                digest: sha((try? Data(contentsOf: briefsURL)) ?? Data()),
                                cover: nil, briefs: status == "approved" ? [] : rows))
            }
        }
        return out
    }

    nonisolated static func sha(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// 원고 + 사진 출처 기록 + 사진 파일 크기 + 상태. 하나라도 바뀌면 예전 승인은 거절된다.
    nonisolated static func articleDigest(dir: URL, slug: String, status: String) -> String {
        var data = Data(status.utf8)
        data.append((try? Data(contentsOf: dir.appendingPathComponent(slug + ".ko.md"))) ?? Data())
        data.append((try? Data(contentsOf: dir.appendingPathComponent(slug + ".images.json"))) ?? Data())
        let assets = dir.appendingPathComponent("assets/" + slug)
        for name in ((try? FileManager.default.contentsOfDirectory(atPath: assets.path)) ?? []).sorted() {
            let size = (try? FileManager.default.attributesOfItem(atPath: assets.appendingPathComponent(name).path)[.size] as? Int) ?? 0
            data.append(Data("\(name):\(size);".utf8))
        }
        return sha(data)
    }

    nonisolated static func frontMatter(_ md: String) -> [String: String] {
        let parts = md.components(separatedBy: "\n---")
        guard md.hasPrefix("---"), parts.count > 1 else { return [:] }
        var out: [String: String] = [:]
        for line in parts[0].split(separator: "\n") {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("\""), let data = value.data(using: .utf8),
               let decoded = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? String {
                value = decoded
            }
            out[key] = value
        }
        return out
    }

    nonisolated static func body(_ md: String) -> String {
        guard md.hasPrefix("---") else { return md }
        let parts = md.components(separatedBy: "\n---")
        guard parts.count > 1 else { return md }
        var rest = parts.dropFirst().joined(separator: "\n---")
        if let nl = rest.firstIndex(of: "\n") { rest = String(rest[rest.index(after: nl)...]) }
        return rest
    }

    nonisolated static func imageFiles(_ md: String, slug: String) -> [String] {
        let pattern = "!\\[[^\\]]*\\]\\(assets/" + NSRegularExpression.escapedPattern(for: slug) + "/([a-z0-9][a-z0-9-]*\\.(?:webp|png|jpe?g))\\)"
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = md as NSString
        return re.matches(in: md, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: 1)) }
    }

    nonisolated static func thumbnail(_ file: URL, max: Int, cap: Int) -> String? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: max,
                  kCGImageSourceCreateThumbnailWithTransform: true
              ] as CFDictionary) else { return nil }
        for quality in [0.62, 0.45, 0.3] {
            if let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: quality]),
               jpeg.count <= cap {
                return jpeg.base64EncodedString()
            }
        }
        return nil
    }

    // MARK: 프리뷰 — 사이트 기사 순서 그대로: 제목·요약 → 소제목·문단·사진(캡션)·목록·표·인용 → 한마디 → 출처

    /// blocks: [종류, 글, (사진 base64)] 종류 = h · p · img · li · ol · quote · table · src
    nonisolated static func preview(day: String, slug: String, root: URL) -> [String: Any]? {
        let dir = root.appendingPathComponent("editorial/daily/" + day)
        guard let md = try? String(contentsOf: dir.appendingPathComponent(slug + ".ko.md"), encoding: .utf8) else { return nil }
        let front = frontMatter(md)
        var blocks: [[String]] = []
        var budget = 330_000
        var inSources = false
        let lines = body(md).components(separatedBy: "\n")
        var i = 0
        var paragraph: [String] = []
        func flush() {
            if !paragraph.isEmpty { blocks.append(["p", paragraph.joined(separator: " ")]); paragraph = [] }
        }
        let imageRE = try? NSRegularExpression(pattern: "^!\\[([^\\]]*)\\]\\(assets/[a-z0-9-]+/([a-z0-9][a-z0-9-]*\\.(?:webp|png|jpe?g))\\)$")
        while i < lines.count {
            let line = lines[i].trimmingCharacters(in: .whitespaces)
            i += 1
            if line.isEmpty || line.hasPrefix("[이미지 — ") { flush(); continue }
            if line.hasPrefix("# ") { flush(); continue }   // 제목은 위에 따로
            if line.hasPrefix("## ") {
                flush()
                let heading = String(line.dropFirst(3))
                inSources = heading == "출처"
                blocks.append(["h", heading])
                continue
            }
            let ns = line as NSString
            if let m = imageRE?.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                flush()
                let alt = ns.substring(with: m.range(at: 1)), file = ns.substring(with: m.range(at: 2))
                var caption = alt
                var j = i
                while j < lines.count, lines[j].trimmingCharacters(in: .whitespaces).isEmpty { j += 1 }
                if j < lines.count {
                    let c = lines[j].trimmingCharacters(in: .whitespaces)
                    if c.count > 2, c.hasPrefix("*"), c.hasSuffix("*"), !c.hasPrefix("**") { caption = String(c.dropFirst().dropLast()); i = j + 1 }
                }
                var row = ["img", caption]
                if let thumb = thumbnail(dir.appendingPathComponent("assets/\(slug)/\(file)"), max: 900, cap: 110_000),
                   thumb.count <= budget {
                    budget -= thumb.count
                    row.append(thumb)
                }
                blocks.append(row)
                continue
            }
            if line.hasPrefix("- ") { flush(); blocks.append([inSources ? "src" : "li", String(line.dropFirst(2))]); continue }
            if line.range(of: "^\\d+\\.\\s", options: .regularExpression) != nil {
                flush()
                blocks.append(["ol", line.replacingOccurrences(of: "^\\d+\\.\\s+", with: "", options: .regularExpression)])
                continue
            }
            if line.hasPrefix(">") { flush(); blocks.append(["quote", line.replacingOccurrences(of: "^>\\s?", with: "", options: .regularExpression)]); continue }
            if line.hasPrefix("|") {
                flush()
                let cells = line.trimmingCharacters(in: CharacterSet(charactersIn: "|")).split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                if !cells.allSatisfy({ $0.range(of: "^:?-{3,}:?$", options: .regularExpression) != nil }) {
                    let row = cells.joined(separator: "  ·  ")
                    // 연속된 표 줄은 한 덩어리로 (첫 줄은 머리글)
                    if let last = blocks.last, last.first == "table" { blocks[blocks.count - 1][1] += "\n" + row }
                    else { blocks.append(["table", row]) }
                }
                continue
            }
            paragraph.append(line)
        }
        flush()
        return ["date": day, "slug": slug, "title": front["title"] ?? slug, "summary": front["description"] ?? "",
                "category": front["category"] ?? "", "blocks": blocks,
                "digest": articleDigest(dir: dir, slug: slug,
                                        status: (json(dir.appendingPathComponent("drafts.json"))?["drafts"] as? [[String: Any]])?
                                            .first { $0["slug"] as? String == slug }?["status"] as? String ?? "pending")]
    }

    // MARK: 승인·보류

    private func decide(_ request: [String: Any], approve: Bool) async -> String {
        guard request["ownerApproved"] as? Bool == true,
              let type = request["type"] as? String, ["article", "briefs"].contains(type),
              let day = request["date"] as? String, Self.validDay(day),
              let slug = request["slug"] as? String, Self.validSlug(slug),
              let digest = request["digest"] as? String else { return "요청을 확인할 수 없어요." }
        guard !JarvisLetterDaily.shared.running else { return "지금 자동 편집이 돌고 있어요. 끝난 뒤 다시 눌러 주세요." }
        guard !busy else { return "앞의 승인을 처리하는 중이에요. 잠시 뒤 다시 눌러 주세요." }
        busy = true
        defer { busy = false }

        // 깃허브 최신 상태에서 폰이 본 버전과 같은지 다시 확인한다
        guard await Self.shell("git fetch -q origin main && git reset -q --hard origin/main && git clean -qfd -e node_modules", in: work).code == 0 else {
            return "깃허브에 연결하지 못했어요. 잠시 뒤 다시 해 주세요."
        }
        guard let item = Self.items(root: work).first(where: { $0.date == day && $0.slug == slug && $0.type == type }) else {
            return "초안을 찾을 수 없어요."
        }
        guard item.digest == digest else { return "초안이 바뀌었어요. 새로고침한 뒤 다시 확인해 주세요." }
        guard item.status != "approved" else { return "이미 게시된 초안이에요." }
        if !approve, item.status == "held" { return "이미 보류한 초안이에요." }

        // 2026-12-16 DECHIVE: 하나씩 올리지 말고, 그 날 초안을 전부 결정했을 때 한 커밋으로 한꺼번에 올린다.
        // (10개 중 9개만 결정됐으면 아무것도 올리지 않는다 — 결정은 맥의 대기열에만 쌓아 둔다.)
        var queue = Self.loadQueue()
        guard !queue.contains(where: { $0.key == "\(type)|\(day)|\(slug)" }) else { return "이미 결정해 둔 초안이에요." }
        queue.append(Decision(type: type, date: day, slug: slug, approve: approve, digest: digest, title: item.title))
        Self.saveQueue(queue)
        NSLog("EIDIS LETTER queued %@ from iPhone: %@ %@", approve ? "approve" : "hold", day, slug)

        let left = Self.undecided(day: day, root: work, queue: queue)
        let verb = approve ? "승인" : "보류"
        if left > 0 {
            return "'\(item.title)' \(verb)해 뒀어요. \(day) 초안 \(left)개가 남았어요. 전부 결정하면 한꺼번에 올려요."
        }
        return await publishBatch(day: day)
    }

    // MARK: 한꺼번에 올리기

    struct Decision: Codable {
        let type: String, date: String, slug: String, approve: Bool, digest: String, title: String
        var key: String { "\(type)|\(date)|\(slug)" }
    }

    nonisolated static var queueURL: URL { JarvisLetterDaily.lab.appendingPathComponent("phone-decisions.json") }

    nonisolated static func loadQueue() -> [Decision] {
        (try? Data(contentsOf: queueURL)).flatMap { try? JSONDecoder().decode([Decision].self, from: $0) } ?? []
    }

    nonisolated static func saveQueue(_ queue: [Decision]) {
        guard let data = try? JSONEncoder().encode(queue) else { return }
        try? data.write(to: queueURL, options: .atomic)
    }

    /// 그 날 아직 승인도 보류도 안 한 초안 수 (대기열에 넣어 둔 것은 결정한 것으로 친다)
    nonisolated static func undecided(day: String, root: URL, queue: [Decision]) -> Int {
        let decided = Set(queue.map(\.key))
        return items(root: root).filter {
            $0.date == day && $0.status == "pending" && !decided.contains("\($0.type)|\($0.date)|\($0.slug)")
        }.count
    }

    /// 그 날 대기열 전부를 적용 → 공개 빌드 한 번 → 커밋 하나 → 푸시 한 번 (Vercel 배포 한 번)
    private func publishBatch(day: String) async -> String {
        let all = Self.loadQueue()
        let batch = all.filter { $0.date == day }
        guard !batch.isEmpty else { return "올릴 결정이 없어요." }
        let current = Self.items(root: work)
        var applied: [Decision] = [], dropped: [String] = []
        for d in batch {
            // 결정한 뒤 초안이 바뀌었으면 그 결정은 버리고 다시 보게 한다
            guard let item = current.first(where: { $0.date == d.date && $0.slug == d.slug && $0.type == d.type }),
                  item.digest == d.digest, item.status != "approved" else { dropped.append(d.title); continue }
            let command = d.type == "briefs"
                ? "node scripts/letter-drafts.mjs briefs \(d.date) \(d.approve ? "approve" : "hold")"
                : "node scripts/letter-drafts.mjs \(d.approve ? "approve" : "hold") \(d.date) \(d.slug)"
            let step = await Self.shell(command, in: work)
            guard step.code == 0 else {
                _ = await Self.shell("git checkout -- . && git reset -q --hard origin/main", in: work)
                let message = (try? JSONSerialization.jsonObject(with: Data(step.output.utf8)) as? [String: Any])?["message"] as? String
                return "'\(d.title)' 처리에서 멈췄어요. 아무것도 올리지 않았어요. \(message ?? "")"
            }
            applied.append(d)
        }
        let keep = all.filter { $0.date != day }
        guard !applied.isEmpty else {
            Self.saveQueue(keep)
            return "초안이 그사이 바뀌어서 올리지 않았어요: \(dropped.joined(separator: ", ")). 새로고침한 뒤 다시 결정해 주세요."
        }
        let approvedCount = applied.filter(\.approve).count
        let heldCount = applied.count - approvedCount
        if approvedCount > 0 {
            // 공개 빌드가 통과해야만 올린다 (Vercel에서 실패하지 않게). 실패하면 대기열은 그대로 둔다.
            let build = await Self.shell("npm run build >/dev/null 2>&1 && git checkout -- src/data/published-reports.json", in: work, timeout: 300)
            guard build.code == 0 else {
                _ = await Self.shell("git checkout -- . && git reset -q --hard origin/main", in: work)
                NSLog("EIDIS LETTER batch: build failed for %@", day)
                return "\(day) 묶음 빌드가 실패해서 올리지 않았어요. 결정은 맥에 남아 있어요. 맥에서 확인이 필요해요."
            }
        }
        let summary = [approvedCount > 0 ? "승인 \(approvedCount)건" : nil, heldCount > 0 ? "보류 \(heldCount)건" : nil]
            .compactMap { $0 }.joined(separator: " · ")
        let commit = """
        git add editorial/daily src/data/approved-editorial-articles.json editorial/ledger.json && \
        git commit -qm "레터: \(day) \(summary) (DECHIVE 아이폰)" && \
        (git push -q origin HEAD:main || (git pull -q --rebase origin main && git push -q origin HEAD:main))
        """
        guard await Self.shell(commit, in: work, timeout: 90).code == 0 else {
            _ = await Self.shell("git reset -q --hard origin/main", in: work)
            return "깃허브에 올리지 못했어요. 결정은 맥에 남아 있어요. 잠시 뒤 아무 초안이나 새로고침해 주세요."
        }
        Self.saveQueue(keep)
        JarvisLetterRemote.invalidate()
        NSLog("EIDIS LETTER batch from iPhone: %@ %@", day, summary)
        var message = "\(day) \(summary) 한꺼번에 올렸어요. 1~2분 뒤 letter.dechive.app 에 보여요."
        if !dropped.isEmpty { message += " 그사이 바뀐 초안은 빼고 올렸어요: \(dropped.joined(separator: ", "))." }
        return message
    }

    // MARK: 구독자 (전체 이메일 · 폰 전용)

    private static let ownerURL = URL(string: "https://letter.dechive.app/api/letter-owner")!

    private func subscribers() async -> [String: Any] {
        guard let secret = JarvisSitePulse.statsSecret() else { return ["subscribersError": "맥 키체인에 레터 통계 키가 없어요."] }
        var req = URLRequest(url: Self.ownerURL)
        req.timeoutInterval = 15
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("Bearer " + secret, forHTTPHeaderField: "Authorization")
        guard let (body, response) = try? await URLSession(configuration: .ephemeral).data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let list = json["subscribers"] as? [[String: Any]] else {
            return ["subscribersError": "구독자 명단을 받지 못했어요."]
        }
        // [id, 전체 이메일, 가입일]
        let rows = list.compactMap { row -> [String]? in
            guard let id = row["id"] as? String, let email = row["email"] as? String else { return nil }
            return [id, email, row["since"] as? String ?? ""]
        }
        return ["subscribers": rows, "active": json["active"] as? Int ?? rows.count]
    }

    // MARK: 메일 반응 (호별 클릭·반응 · 숫자만)

    private static let engagementURL = URL(string: "https://letter.dechive.app/api/letter-engagement")!

    /// letter-engagement 집계를 받아 기사 slug 옆에 제목을 붙여 폰에 넘긴다.
    private func engagement() async -> [String: Any] {
        guard let secret = JarvisSitePulse.statsSecret() else { return ["engagementError": "맥 키체인에 레터 통계 키가 없어요."] }
        var req = URLRequest(url: Self.engagementURL)
        req.timeoutInterval = 15
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("Bearer " + secret, forHTTPHeaderField: "Authorization")
        guard let (body, response) = try? await URLSession(configuration: .ephemeral).data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let issues = json["issues"] as? [[String: Any]] else {
            return ["engagementError": "메일 반응을 받지 못했어요."]
        }
        let root = work
        let out: [[String: Any]] = issues.map { issue in
            var row = issue
            let articles = (issue["articles"] as? [[String: Any]] ?? []).map { a -> [String: Any] in
                var a = a
                if let slug = a["article"] as? String { a["title"] = Self.articleTitle(slug: slug, root: root) ?? (slug == "(issue)" ? "웹에서 이번 호 보기" : slug) }
                return a
            }
            row["articles"] = articles
            return row
        }
        return ["engagement": out]
    }

    /// editorial/daily/<날짜>/<slug>.ko.md 의 title (없으면 nil)
    nonisolated static func articleTitle(slug: String, root: URL) -> String? {
        guard validSlug(slug) else { return nil }
        let daily = root.appendingPathComponent("editorial/daily")
        let days = (try? FileManager.default.contentsOfDirectory(atPath: daily.path)) ?? []
        for day in days.sorted(by: >) {
            let file = daily.appendingPathComponent(day).appendingPathComponent(slug + ".ko.md")
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            for line in text.split(separator: "\n").prefix(30) where line.hasPrefix("title:") {
                var t = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("\""), t.hasSuffix("\""), t.count >= 2 { t = String(t.dropFirst().dropLast()) }
                return t.isEmpty ? nil : t
            }
        }
        return nil
    }

    private func unsubscribe(_ request: [String: Any]) async -> String {
        guard request["ownerApproved"] as? Bool == true,
              let id = request["id"] as? String, UUID(uuidString: id) != nil,
              let email = request["email"] as? String, !email.isEmpty else { return "요청을 확인할 수 없어요." }
        // 폰이 본 주소와 id가 지금도 같은 사람인지 확인한 뒤 해지한다
        let current = await subscribers()
        guard let rows = current["subscribers"] as? [[String]] else { return "구독자 명단을 확인하지 못했어요." }
        guard rows.contains(where: { $0[0] == id && $0[1] == email }) else { return "이미 해지됐거나 명단이 바뀌었어요." }
        guard let secret = JarvisSitePulse.statsSecret() else { return "맥 키체인에 레터 통계 키가 없어요." }
        var req = URLRequest(url: Self.ownerURL)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("Bearer " + secret, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["action": "unsubscribe", "id": id])
        guard let (body, response) = try? await URLSession(configuration: .ephemeral).data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
            return "해지하지 못했어요. 잠시 뒤 다시 해 주세요."
        }
        JarvisLetterRemote.invalidate()
        return json["ok"] as? Bool == true ? "\(email) 구독을 해지했어요." : (json["message"] as? String ?? "해지하지 못했어요.")
    }

    // MARK: 셸

    /// nvm으로 깐 node의 bin 폴더들 (새 버전이 앞).
    nonisolated static func nodeBins() -> [String] {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".nvm/versions/node")
        let versions = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return versions.sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            .map { root.appendingPathComponent($0).appendingPathComponent("bin").path }
            .filter { FileManager.default.isExecutableFile(atPath: $0 + "/node") }
    }

    nonisolated static func shell(_ command: String, in dir: URL, timeout: TimeInterval = 60) async -> (code: Int32, output: String) {
        await withCheckedContinuation { continuation in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/bash")
            p.arguments = ["-c", command]
            p.currentDirectoryURL = dir
            var env = ProcessInfo.processInfo.environment
            for key in Array(env.keys) where ["API_KEY", "SECRET", "TOKEN", "VERCEL", "SANITY"].contains(where: { key.uppercased().contains($0) }) {
                env.removeValue(forKey: key)
            }
            // 12/04: node는 nvm에만 있다 (/opt/homebrew/bin에 없음) → 폰 승인이 "node: command not found"로 실패했다.
            env["PATH"] = (nodeBins() + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]).joined(separator: ":")
            env["TZ"] = "Asia/Seoul"
            env["NO_COLOR"] = "1"
            p.environment = env
            p.standardInput = FileHandle.nullDevice
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            let once = ShellOnce(continuation)
            p.terminationHandler = { proc in
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                once.finish(proc.terminationStatus, String(data: data, encoding: .utf8) ?? "")
            }
            do { try p.run() } catch { once.finish(-1, ""); return }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if p.isRunning { p.terminate() }
            }
        }
    }
}

/// 셸 결과를 한 번만 돌려준다 (종료 처리기와 실행 실패가 겹치지 않게).
private final class ShellOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<(code: Int32, output: String), Never>?
    init(_ c: CheckedContinuation<(code: Int32, output: String), Never>) { continuation = c }
    func finish(_ code: Int32, _ out: String) {
        lock.lock(); let c = continuation; continuation = nil; lock.unlock()
        c?.resume(returning: (code, out))
    }
}
