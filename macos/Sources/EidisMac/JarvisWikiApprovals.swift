import AppKit
import CryptoKit
import Foundation
import ImageIO

/// 폰 승인 탭 · Wiki (2026-11-29).
///
/// 이디스가 준비한 위키 초안(~/.jarvis-lab/wiki/drafts/<slug>/)을 폰에 보여 주고,
/// DECHIVE가 폰에서 승인하면 이디스 편집실 계정으로 발행한다(tools/wiki/eidis_studio.py --publish).
/// 발행 뒤 사이트 반영은 JarvisWikiPublisher가 맡는다.
///
/// 승인은 폰이 본 버전(digest)에만 묶인다: article.md + package.json + 편집실에 준비된 리비전 ID.
/// 초안이 바뀌면 digest가 달라져 예전 승인은 거절된다.
/// 보내는 것: 제목·요약·본문 텍스트·출처 이름·주장 수·그림 축소본. 보내지 않는 것: 비밀번호, 편집실 토큰.
@MainActor
final class JarvisWikiApprovals {
    static let shared = JarvisWikiApprovals()
    static let requestKind = "wikiRequest"

    nonisolated static let drafts = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-lab/wiki/drafts")
    nonisolated static let client = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-lab/wiki/bin/eidis_studio.py")

    /// 지금 발행 중인 초안(slug) · 마지막 결과
    private var publishing: String?
    private var lastResult: [String: String] = [:]

    // MARK: 폰 요청 {action: list|approve|reject, slug, digest, ownerApproved} → "wikiReply"

    func handle(_ request: [String: Any], requestID: String) async -> [String: Any] {
        let action = request["action"] as? String ?? "list"
        var message: String?
        if action == "approve" || action == "reject" {
            message = decide(request, approve: action == "approve")
        }
        var reply: [String: Any] = ["kind": "wikiReply", "requestID": requestID, "items": items()]
        if let message { reply["message"] = message }
        return reply
    }

    private func decide(_ request: [String: Any], approve: Bool) -> String {
        guard request["ownerApproved"] as? Bool == true,
              let slug = request["slug"] as? String, Self.validSlug(slug),
              let digest = request["digest"] as? String,
              let item = Self.load(slug) else { return "요청을 확인할 수 없어요." }
        guard item.digest == digest else { return "초안이 바뀌었어요. 새로고침한 뒤 다시 확인해 주세요." }
        guard item.status == "ready" else { return "이미 처리된 초안이에요." }
        guard publishing == nil else { return "다른 위키 글을 발행하는 중이에요. 잠시 뒤에 다시 시도해 주세요." }
        if !approve {
            Self.writeDecision(slug, ["rejected": true, "rejectedAt": ISO8601DateFormatter().string(from: Date())])
            return "'\(item.title)' 초안을 보류했어요. 발행하지 않아요."
        }
        Self.writeDecision(slug, ["approvedDigest": digest, "approvedAt": ISO8601DateFormatter().string(from: Date())])
        publishing = slug
        let title = item.title
        Task { [weak self] in
            let (ok, tail) = await Self.runClient(slug: slug)
            guard let self else { return }
            self.publishing = nil
            self.lastResult[slug] = ok ? "published" : "failed"
            if ok {
                JarvisCompletionNotices.shared.announce(agent: "WIKI", text: "위키 글 '\(title)'을 발행했어요. 곧 사이트에 반영돼요.",
                                                       pushTitle: "EIDIS · DECHIVE.WIKI", page: "approval")
                await JarvisWikiPublisher.shared.tick()
            } else {
                NSLog("EIDIS wiki publish failed: %@", tail)
                JarvisCompletionNotices.shared.announce(agent: "WIKI", text: "위키 글 '\(title)' 발행이 실패했어요. 편집실 검증을 통과하지 못했어요.",
                                                       pushTitle: "EIDIS · DECHIVE.WIKI", page: "approval")
            }
        }
        return "'\(item.title)' 발행을 시작했어요. 끝나면 알려 드릴게요."
    }

    // MARK: Draft folders

    struct Item {
        let slug: String, title: String, summary: String, domain: String
        let body: String, sources: [String], claimCount: Int, words: Int
        let digest: String, status: String, url: String?, image: String?, updatedAt: Date
    }

    nonisolated static func validSlug(_ slug: String) -> Bool {
        slug.range(of: "^[a-z0-9][a-z0-9-]{0,80}$", options: .regularExpression) != nil
    }

    private func items() -> [[String: Any]] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: Self.drafts.path)) ?? []).filter(Self.validSlug)
        return names.compactMap { Self.load($0) }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(12)
            .map { item in
                var status = item.status
                if publishing == item.slug { status = "publishing" }
                else if status == "ready", lastResult[item.slug] == "failed" { status = "failed" }
                var row: [String: Any] = ["slug": item.slug, "title": item.title, "summary": item.summary,
                                          "domain": item.domain, "body": item.body, "sources": item.sources,
                                          "claimCount": item.claimCount, "words": item.words,
                                          "digest": item.digest, "status": status,
                                          "updatedAt": ISO8601DateFormatter().string(from: item.updatedAt)]
                if let url = item.url { row["url"] = url }
                if let image = item.image { row["image"] = image }
                return row
            }
    }

    /// 초안 하나 읽기. status: ready(편집실에 준비됨·승인 대기) · draft(아직 편집실 준비 전) · published · rejected
    nonisolated static func load(_ slug: String) -> Item? {
        let dir = drafts.appendingPathComponent(slug)
        guard let article = try? Data(contentsOf: dir.appendingPathComponent("article.md")),
              let packageData = try? Data(contentsOf: dir.appendingPathComponent("package.json")),
              let pkg = try? JSONSerialization.jsonObject(with: packageData) as? [String: Any] else { return nil }
        let state = (try? Data(contentsOf: dir.appendingPathComponent("state.json")))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let revision = state["revisionId"] as? String ?? ""
        var hasher = SHA256()
        hasher.update(data: article); hasher.update(data: packageData); hasher.update(data: Data(revision.utf8))
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()

        let published = state["published"] as? [String: Any]
        let status = published?["published"] as? Bool == true ? "published"
            : state["rejected"] as? Bool == true ? "rejected"
            : revision.isEmpty ? "draft" : "ready"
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
                    image: media.flatMap { thumbnail(dir.appendingPathComponent($0)) },
                    updatedAt: modified)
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
