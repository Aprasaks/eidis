import Foundation

/// @dechive.wiki 글에 새 답글·댓글이 달리면 이디스가 먼저 말한다 (2026-12-04 DECHIVE: "댓글 떴는데 왜 안 알려줬어").
/// - 스레드: 최근 글 10개의 답글 (/{id}/replies) · 인스타: 댓글 수가 있는 최근 글 8개의 댓글 (/{id}/comments)
/// - 5분마다 확인. 본 적 있는 id는 ~/.jarvis-lab/growth/sns-replies.json에 남겨 두 번 말하지 않는다.
/// - 밤(08시 전)에는 확인하지 않는다 → 밤사이 답글은 08시 넘어 처음 확인할 때 말한다.
/// - 처음 켤 때는 24시간 안의 답글만 말하고, 그보다 오래된 것은 본 것으로 둔다.
/// - 조회만 한다. 답글을 대신 쓰거나 지우지 않는다. 토큰은 Keychain → Authorization 헤더.
@MainActor
final class JarvisSNSReplies {
    static let shared = JarvisSNSReplies()
    private var lastCheck: Date?
    private var checking = false

    struct Reply: Codable {
        let id: String
        let platform: String   // 스레드 | 인스타
        let user: String
        let text: String
        let at: Date
        let parent: String
        let link: String
    }

    struct Store: Codable {
        var seen: [String] = []
        var recent: [Reply] = []
    }

    nonisolated static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".jarvis-lab/growth/sns-replies.json")
    nonisolated static let ownNames: Set<String> = ["dechive.wiki"]

    nonisolated static func load() -> Store? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Store.self, from: $0) }
    }

    nonisolated static func save(_ store: Store) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(store) { try? data.write(to: url, options: .atomic) }
    }

    /// 보드용: 최근 n일 안에 달린 남의 답글 (새것 먼저)
    nonisolated static func recent(days: Double = 7) -> [Reply] {
        let cutoff = Date().addingTimeInterval(-days * 86_400)
        return (load()?.recent ?? []).filter { $0.at >= cutoff }.sorted { $0.at > $1.at }
    }

    func checkIfDue() async {
        guard !checking, !JarvisCompletionNotices.isQuietHours() else { return }
        if let last = lastCheck, Date().timeIntervalSince(last) < 300 { return }
        checking = true
        defer { checking = false }
        lastCheck = Date()

        async let th = Self.threadsReplies()
        async let ig = Self.instagramComments()
        let (thList, igList) = await (th, ig)
        guard thList != nil || igList != nil else { return }   // 둘 다 못 읽으면 다음에
        let found = (thList ?? []) + (igList ?? [])

        let firstRun = Self.load() == nil
        var store = Self.load() ?? Store()
        let seen = Set(store.seen)
        let fresh = found.filter { !seen.contains($0.id) && !Self.ownNames.contains($0.user.lowercased()) }
        store.seen = Array((store.seen + found.map(\.id)).suffix(500))
        let known = Set(store.recent.map(\.id))
        store.recent = Array((store.recent + fresh.filter { !known.contains($0.id) }).sorted { $0.at > $1.at }.prefix(30))
        Self.save(store)

        let speak = fresh.filter { !firstRun || Date().timeIntervalSince($0.at) < 86_400 }.sorted { $0.at < $1.at }
        guard !speak.isEmpty else { return }
        if speak.count > 3 {
            let th = speak.filter { $0.platform == "스레드" }.count
            let text = "SNS에 새 답글이 \(speak.count)개 왔어요" + (th > 0 && th < speak.count ? " (스레드 \(th) · 인스타 \(speak.count - th))" : "")
                + ". 가장 최근은 \(speak.last!.user)님이에요: " + Self.short(speak.last!.text, 100)
            JarvisCompletionNotices.shared.announce(agent: "SNS", text: text, pushTitle: "💬 새 답글 \(speak.count)개")
            return
        }
        for r in speak {
            let kind = r.platform == "인스타" ? "댓글" : "답글"
            let text = "\(r.platform)에 새 \(kind)이 왔어요. \(r.user)님이 '\(Self.short(r.parent, 28))' 글에 달았어요: " + Self.short(r.text, 140)
            JarvisCompletionNotices.shared.announce(agent: "SNS", text: text, pushTitle: "💬 \(r.platform) 새 \(kind) · \(r.user)")
        }
    }

    nonisolated static func short(_ s: String, _ n: Int) -> String {
        let t = s.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return t.count > n ? String(t.prefix(n - 1)) + "…" : t
    }

    // MARK: 읽기

    nonisolated private static func get(_ raw: String, token: String) async -> [String: Any]? {
        guard let url = URL(string: raw) else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await URLSession(configuration: .ephemeral).data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    nonisolated private static func date(_ s: Any?) -> Date? {
        guard let s = s as? String else { return nil }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
        return f.date(from: s)
    }

    nonisolated static func threadsReplies() async -> [Reply]? {
        guard let token = JarvisMetaChannels.threadsToken(),
              let list = await get("https://graph.threads.net/v1.0/me/threads?fields=id,text,permalink&limit=10", token: token),
              let posts = list["data"] as? [[String: Any]] else { return nil }
        return await withTaskGroup(of: [Reply].self) { group in
            for p in posts {
                guard let id = p["id"] as? String else { continue }
                let parent = p["text"] as? String ?? ""
                group.addTask {
                    guard let r = await get("https://graph.threads.net/v1.0/\(id)/replies?fields=id,text,username,timestamp,permalink", token: token),
                          let rows = r["data"] as? [[String: Any]] else { return [] }
                    return rows.compactMap { row in
                        guard let rid = row["id"] as? String, let at = date(row["timestamp"]) else { return nil }
                        return Reply(id: "th:" + rid, platform: "스레드", user: row["username"] as? String ?? "",
                                     text: row["text"] as? String ?? "", at: at, parent: parent,
                                     link: row["permalink"] as? String ?? p["permalink"] as? String ?? "")
                    }
                }
            }
            var all: [Reply] = []
            for await chunk in group { all += chunk }
            return all
        }
    }

    nonisolated static func instagramComments() async -> [Reply]? {
        guard let token = JarvisMetaInstagramService.readToken() else { return nil }
        let base = "https://graph.facebook.com/v27.0/"
        guard let list = await get(base + JarvisMetaInstagramService.accountID + "/media?fields=id,caption,permalink,comments_count&limit=8", token: token),
              let media = list["data"] as? [[String: Any]] else { return nil }
        var all: [Reply] = []
        for m in media where (m["comments_count"] as? Int ?? 0) > 0 {
            guard let id = m["id"] as? String,
                  let r = await get(base + id + "/comments?fields=id,text,username,timestamp", token: token),
                  let rows = r["data"] as? [[String: Any]] else { continue }
            let parent = m["caption"] as? String ?? ""
            all += rows.compactMap { row in
                guard let rid = row["id"] as? String, let at = date(row["timestamp"]) else { return nil }
                return Reply(id: "ig:" + rid, platform: "인스타", user: row["username"] as? String ?? "",
                             text: row["text"] as? String ?? "", at: at, parent: parent, link: m["permalink"] as? String ?? "")
            }
        }
        return all
    }
}
