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
        let rows = Self.items(root: work).compactMap { item -> [String: Any]? in
            // 편집 중에는 오늘 폴더가 반쯤 쓰인 상태일 수 있다 → 끝날 때까지 숨긴다
            if running, item.date.replacingOccurrences(of: "-", with: "") == today { return nil }
            return item.payload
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

        let command = type == "briefs"
            ? "node scripts/letter-drafts.mjs briefs \(day) \(approve ? "approve" : "hold")"
            : "node scripts/letter-drafts.mjs \(approve ? "approve" : "hold") \(day) \(slug)"
        let step = await Self.shell(command, in: work)
        guard step.code == 0 else {
            _ = await Self.shell("git reset -q --hard origin/main", in: work)
            let message = (try? JSONSerialization.jsonObject(with: Data(step.output.utf8)) as? [String: Any])?["message"] as? String
            return message ?? "처리하지 못했어요."
        }
        if approve {
            // 공개 빌드가 통과해야만 올린다 (Vercel에서 실패하지 않게)
            let build = await Self.shell("npm run build >/dev/null 2>&1 && git checkout -- src/data/published-reports.json", in: work, timeout: 240)
            guard build.code == 0 else {
                _ = await Self.shell("git checkout -- . && git reset -q --hard origin/main", in: work)
                NSLog("EIDIS LETTER approve: build failed for %@", slug)
                return "'\(item.title)' 빌드가 실패해서 올리지 않았어요. 맥에서 확인이 필요해요."
            }
        }
        let verb = approve ? "승인" : "보류"
        let what = type == "briefs" ? "\(day) 짧은 소식" : slug
        let commit = """
        git add editorial/daily src/data/approved-editorial-articles.json editorial/ledger.json && \
        git commit -qm "레터: \(what) \(verb) (DECHIVE 아이폰)" && \
        (git push -q origin HEAD:main || (git pull -q --rebase origin main && git push -q origin HEAD:main))
        """
        guard await Self.shell(commit, in: work, timeout: 90).code == 0 else {
            _ = await Self.shell("git reset -q --hard origin/main", in: work)
            return "깃허브에 올리지 못했어요. 잠시 뒤 다시 해 주세요."
        }
        JarvisLetterRemote.invalidate()
        NSLog("EIDIS LETTER %@ from iPhone: %@ %@", verb, day, slug)
        if !approve { return "'\(item.title)' 보류했어요. 사이트에 올리지 않아요. 나중에 다시 승인할 수 있어요." }
        return type == "briefs"
            ? "\(day) 짧은 소식을 게시했어요. 1~2분 뒤 letter.dechive.app/briefs 에 보여요."
            : "'\(item.title)' 게시했어요. 1~2분 뒤 letter.dechive.app/reports/\(slug)/ 에 보여요."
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
