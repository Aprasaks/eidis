import Foundation

/// "SNS 보여 줘" · "인스타 열어 줘" · "스레드 어때" (2026-12-04 DECHIVE: 창문부터 상세 대시보드까지).
/// 대상: @dechive.wiki 인스타그램 · 스레드 (해외 영어권). 읽기만 한다 — 게시·삭제·승인은 여기서 하지 않는다.
/// 창문: 오늘 게시가 잘 됐는지, 내 손이 필요한 것(승인 대기·실패), 팔로워·스레드 조회 숫자 셋, 다음 게시 하나.
/// 상세: 팔로워 흐름 · 제작→승인→게시 흐름 · 최근 스레드(조회·태그) · 최근 인스타(좋아요·댓글) · 최근 제작 기록.
/// 재료: ~/.jarvis-lab/growth/daily.json(JarvisGrowthLog) · 캐러셀 실행 폴더 · Threads/Instagram Graph API(Keychain 토큰, 조회만).
extension JarvisProjectBoard {
    nonisolated static let snsGrowthFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".jarvis-lab/growth/daily.json")

    struct SNSRun {
        let dir: URL
        let title: String
        let status: String
        let started: Date
        let trigger: String
        let review: String          // review.md 마지막 줄 (RESULT: PASS / FIXED)
        let ig: [String: Any]?      // publish.json
        let th: [String: Any]?      // threads-publish.json
        let topic: String?
        let hasThread: Bool
    }

    nonisolated private static func snsJSON(_ url: URL) -> [String: Any]? {
        (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    /// 캐러셀까지 만든 실행만 (2026-12-03 뒤 위키 검증 실행에는 캐러셀이 없다). 최신순.
    nonisolated static func snsRuns(limit: Int = 12) -> [SNSRun] {
        let fm = FileManager.default
        let dirs = ((try? fm.contentsOfDirectory(at: JarvisCarouselRunner.root, includingPropertiesForKeys: nil)) ?? [])
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        var out: [SNSRun] = []
        for dir in dirs where out.count < limit {
            guard fm.fileExists(atPath: dir.appendingPathComponent("caption.txt").path) || fm.fileExists(atPath: dir.appendingPathComponent("slides.html").path),
                  let data = try? Data(contentsOf: dir.appendingPathComponent("meta.json")),
                  let m = try? JSONDecoder().decode(JarvisCarouselRunner.Meta.self, from: data),
                  // 시험 실행(dryrun · test- 위키)은 게시할 수 없으니 보드에 올리지 않는다 (approvalQueue와 같은 기준)
                  m.trigger != "dryrun", !JarvisWikiApprovals.isDryRun(m.wikiSlug ?? "") else { continue }
            let review = ((try? String(contentsOf: dir.appendingPathComponent("review.md"), encoding: .utf8)) ?? "")
                .split(separator: "\n").last.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            out.append(SNSRun(dir: dir, title: m.title, status: m.status, started: m.startedAt, trigger: m.trigger,
                              review: review, ig: snsJSON(dir.appendingPathComponent("publish.json")),
                              th: snsJSON(dir.appendingPathComponent("threads-publish.json")),
                              topic: JarvisThreadsPublisher.topic(dir),
                              hasThread: fm.fileExists(atPath: dir.appendingPathComponent("threads.txt").path)))
        }
        return out
    }

    /// 하루 한 줄 성장 기록 [날짜, 인스타 팔로워, 스레드 팔로워, 페북 팔로워]. 오래된 순.
    nonisolated static func snsGrowth() -> [(day: String, ig: Int, th: Int, fb: Int)] {
        guard let all = snsJSON(snsGrowthFile) else { return [] }
        return all.keys.sorted().compactMap { day in
            guard let row = all[day] as? [String: Any] else { return nil }
            func n(_ k: String) -> Int { (row[k] as? NSNumber)?.intValue ?? 0 }
            return (day, n("igFollowers"), n("threadsFollowers"), n("facebookFollowers"))
        }
    }

    // MARK: Graph API (조회만)

    nonisolated private static func snsGet(_ raw: String, token: String) async -> [String: Any]? {
        guard let url = URL(string: raw) else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 12
        req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        guard let (data, _) = try? await URLSession(configuration: .ephemeral).data(for: req) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    struct SNSPost: Codable {
        let date: Date?
        let text: String
        let link: String
        var views: Int? = nil
        var likes: Int? = nil
        var replies: Int? = nil
        var topic: String? = nil
    }

    nonisolated private static func snsDate(_ s: String?) -> Date? {
        guard let s else { return nil }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
        return f.date(from: s)
    }

    /// 최근 스레드 글과 글마다 조회·좋아요·답글 (Threads Insights)
    nonisolated static func threadsRecent(limit: Int = 8) async -> (posts: [SNSPost], followers: Int?)? {
        guard let token = JarvisMetaChannels.threadsToken(),
              let list = await snsGet("https://graph.threads.net/v1.0/me/threads?fields=id,timestamp,text,permalink,topic_tag&limit=\(limit)", token: token),
              let rows = list["data"] as? [[String: Any]] else { return nil }
        async let followersJSON = snsGet("https://graph.threads.net/v1.0/me/threads_insights?metric=followers_count", token: token)
        var posts = [SNSPost?](repeating: nil, count: rows.count)
        await withTaskGroup(of: (Int, SNSPost).self) { group in
            for (i, r) in rows.enumerated() {
                group.addTask {
                    var p = SNSPost(date: snsDate(r["timestamp"] as? String), text: r["text"] as? String ?? "",
                                    link: r["permalink"] as? String ?? "", topic: r["topic_tag"] as? String)
                    if let id = r["id"] as? String,
                       let ins = await snsGet("https://graph.threads.net/v1.0/\(id)/insights?metric=views,likes,replies", token: token),
                       let data = ins["data"] as? [[String: Any]] {
                        for m in data {
                            let v = ((m["values"] as? [[String: Any]])?.first?["value"] as? NSNumber)?.intValue
                            switch m["name"] as? String {
                            case "views": p.views = v
                            case "likes": p.likes = v
                            case "replies": p.replies = v
                            default: break
                            }
                        }
                    }
                    return (i, p)
                }
            }
            for await (i, p) in group { posts[i] = p }
        }
        let f = await followersJSON
        let followers = ((f?["data"] as? [[String: Any]])?.first?["total_value"] as? [String: Any])?["value"] as? Int
        return (posts.compactMap { $0 }, followers)
    }

    /// 최근 인스타 게시물 (좋아요·댓글). 조회·도달은 토큰에 insights 권한이 있을 때만 (없으면 insightsOK = false).
    nonisolated static func instagramRecent(limit: Int = 8) async -> (posts: [SNSPost], followers: Int?, insightsOK: Bool)? {
        guard let token = JarvisMetaInstagramService.readToken() else { return nil }
        let base = "https://graph.facebook.com/v27.0/" + JarvisMetaInstagramService.accountID
        async let profile = snsGet(base + "?fields=followers_count,media_count", token: token)
        guard let list = await snsGet(base + "/media?fields=id,timestamp,like_count,comments_count,permalink,caption&limit=\(limit)", token: token),
              let rows = list["data"] as? [[String: Any]] else { return nil }
        var posts: [SNSPost] = rows.map { r in
            SNSPost(date: snsDate(r["timestamp"] as? String),
                    text: (r["caption"] as? String ?? "").split(separator: "\n").first.map(String.init) ?? "",
                    link: r["permalink"] as? String ?? "",
                    likes: (r["like_count"] as? NSNumber)?.intValue, replies: (r["comments_count"] as? NSNumber)?.intValue)
        }
        // 맨 위 한 개로 insights 권한을 확인한다 (2026-12-03: #10 권한 없음)
        var insightsOK = false
        if let id = rows.first?["id"] as? String,
           let ins = await snsGet("https://graph.facebook.com/v27.0/\(id)/insights?metric=views", token: token),
           let v = ((ins["data"] as? [[String: Any]])?.first?["values"] as? [[String: Any]])?.first?["value"] as? NSNumber {
            insightsOK = true
            posts[0].views = v.intValue
        }
        let followers = (await profile)?["followers_count"] as? Int
        return (posts, followers, insightsOK)
    }

    // MARK: 창문 + 상세 재료

    nonisolated private static func snsStatusLabel(_ s: String) -> (String, String) {
        switch s {
        case "review": return ("승인 대기", "wait")
        case "approved": return ("승인됨", "")
        case "posted": return ("게시됨", "up")
        case "rejected": return ("반려", "")
        case "failed": return ("실패", "down")
        case "running": return ("제작 중", "")
        case "interrupted": return ("끊김", "down")
        default: return (s, "")
        }
    }

    nonisolated private static func snsResult(_ rec: [String: Any]?) -> (String, String) {
        switch rec?["result"] as? String {
        case "posted": return ("게시", "up")
        case "failed", "blocked": return ("실패", "down")
        case "unknown", "publishing": return ("확인 필요", "down")
        case nil: return ("–", "")
        case let r?: return (r, "")
        }
    }

    nonisolated private static func snsShort(_ s: String, _ n: Int) -> String {
        let t = s.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return t.count > n ? String(t.prefix(n - 1)) + "…" : t
    }

    nonisolated static func sns() async -> Snapshot {
        var s = Snapshot()
        async let thAPI = threadsRecent()
        async let igAPI = instagramRecent()
        let runs = snsRuns()
        let growth = snsGrowth()
        var th = await thAPI, ig = await igAPI
        // API가 잠깐 안 읽히면(연달아 열었을 때 등) 마지막으로 읽은 숫자를 시각과 함께 쓴다. 빈 보드는 띄우지 않는다.
        var cache = SNSCache.load()
        var stale: [String] = []
        if let t = th, !t.posts.isEmpty, t.posts.contains(where: { $0.views != nil }) {
            cache.threads = t.posts; cache.thFollowers = t.followers; cache.thAt = Date()
        } else if let posts = cache.threads, let at = cache.thAt {
            th = (posts, cache.thFollowers); stale.append("스레드 " + SNSCache.clock(at))
        }
        if let i = ig {
            cache.instagram = i.posts; cache.igFollowers = i.followers; cache.igInsights = i.insightsOK; cache.igAt = Date()
        } else if let posts = cache.instagram, let at = cache.igAt {
            ig = (posts, cache.igFollowers, cache.igInsights ?? false); stale.append("인스타 " + SNSCache.clock(at))
        }
        cache.save()
        let seoul = TimeZone(identifier: "Asia/Seoul")!
        let md = DateFormatter(); md.timeZone = seoul; md.dateFormat = "M/d"
        let hm = DateFormatter(); hm.timeZone = seoul; hm.dateFormat = "M/d HH:mm"

        // 숫자
        let igFollowers = ig?.followers ?? growth.last?.ig
        let thFollowers = th?.followers ?? growth.last?.th
        let weekAgo = growth.count >= 8 ? growth[growth.count - 8] : growth.first
        let igWeek = (igFollowers ?? 0) - (weekAgo?.ig ?? igFollowers ?? 0)
        let thWeek = (thFollowers ?? 0) - (weekAgo?.th ?? thFollowers ?? 0)
        let cutoff = Date().addingTimeInterval(-7 * 86_400)
        let thPosts = th?.posts ?? []
        let views7 = thPosts.filter { ($0.date ?? .distantPast) >= cutoff }.compactMap(\.views).reduce(0, +)
        let tagged = thPosts.filter { $0.topic != nil }.compactMap(\.views)
        let untagged = thPosts.filter { $0.topic == nil }.compactMap(\.views)
        func avg(_ a: [Int]) -> Int? { a.isEmpty ? nil : Int((Double(a.reduce(0, +)) / Double(a.count)).rounded()) }

        // 승인·실패·다음 게시
        let waiting = runs.filter { $0.status == "review" }
        let today = md.string(from: Date())
        let failedIG = runs.first { ($0.ig?["result"] as? String) == "failed" && md.string(from: snsDate($0.ig?["at"] as? String) ?? $0.started) == today }
        let failedTH = runs.first { ($0.th?["result"] as? String) == "failed" && md.string(from: snsDate($0.th?["at"] as? String) ?? $0.started) == today }
        let nextIG = runs.reversed().first { $0.status == "approved" && $0.ig == nil }
        let nextTH = runs.reversed().first { ["approved", "posted"].contains($0.status) && $0.hasThread && $0.th == nil }
        // 마지막으로 "올라간" 글은 만든 순서가 아니라 게시 시각 순서 (승인이 늦은 글이 나중에 올라가기도 한다)
        func at(_ rec: [String: Any]?) -> String { rec?["at"] as? String ?? "" }
        let lastIG = runs.filter { ($0.ig?["result"] as? String) == "posted" }.max { at($0.ig) < at($1.ig) }
        let replies = JarvisSNSReplies.recent()   // 남이 단 답글·댓글 (7일)
        let lastTH = runs.filter { ($0.th?["result"] as? String) == "posted" }.max { at($0.th) < at($1.th) }

        // 창문: 판단 한 문장
        if let f = failedIG {
            s.say = "오늘 인스타 게시가 실패했어요 · " + snsShort(f.ig?["error"] as? String ?? "", 40)
        } else if let f = failedTH {
            s.say = "오늘 스레드 게시가 실패했어요 · " + snsShort(f.th?["error"] as? String ?? "", 40)
        } else if let r = replies.first, Date().timeIntervalSince(r.at) < 86_400 {
            let n = replies.filter { Date().timeIntervalSince($0.at) < 86_400 }.count
            s.say = (n > 1 ? "오늘 새 답글 \(n)개 · " : "\(r.platform) 새 답글 · ") + "\(r.user): " + snsShort(r.text, 40)
        } else if !waiting.isEmpty {
            s.say = "새 캐러셀 \(waiting.count)편이 승인을 기다려요"
        } else if let a = avg(tagged), let b = avg(untagged), a > b {
            s.say = "주제 태그 붙은 스레드가 평균 \(a)회, 없는 글은 \(b)회예요"
        } else {
            s.say = "어젯밤 게시까지 문제없이 돌았어요"
        }
        s.insight = s.say
        s.facts = [["인스타 팔로워", igFollowers.map(String.init) ?? "–", igWeek > 0 ? "up" : ""],
                   ["스레드 7일 조회", th == nil ? "–" : "\(views7)", ""],
                   ["승인 대기", "\(waiting.count)편", waiting.isEmpty ? "" : "down"]]
        s.chips = [["스레드 팔로워", thFollowers.map(String.init) ?? "–"]]
        if !replies.isEmpty { s.chips.append(["7일 답글", "\(replies.count)개"]) }
        if let a = avg(tagged) { s.chips.append(["태그 글 평균", "\(a)회"]) }
        if let b = avg(untagged) { s.chips.append(["태그 없는 글", "\(b)회"]) }
        if !waiting.isEmpty {
            s.next = "폰 SNS 탭에서 \"\(snsShort(waiting[0].title, 26))\" 승인하기"
        } else if let n = nextIG {
            s.next = "인스타 00:00 · " + snsShort(n.title.components(separatedBy: ":").first ?? n.title, 30)
        } else if let n = nextTH {
            s.next = "스레드 06:00 · " + snsShort(n.title.components(separatedBy: ":").first ?? n.title, 30)
        } else {
            s.next = "오늘 밤 사슬 ⑤에서 새 캐러셀 만들기"
        }
        s.big = igFollowers.map(String.init) ?? "–"
        s.sub = "인스타 팔로워 · 스레드 \(thFollowers.map(String.init) ?? "–")"
        s.metrics = [["인스타", igFollowers.map(String.init) ?? "–"], ["스레드", thFollowers.map(String.init) ?? "–"], ["7일 조회", "\(views7)"]]

        // 줄 (상세 보여 줘 → 링크)
        if let r = lastIG {
            s.rows.append(["최근 인스타", snsShort(r.title, 34), (r.ig?["at"] as? String).flatMap(snsDate).map(hm.string) ?? "", ""])
            s.links["최근 인스타"] = r.ig?["permalink"] as? String
        }
        if let p = thPosts.first {
            s.rows.append(["최근 스레드", snsShort(p.text, 34), p.views.map { "조회 \($0)" } ?? "", ""])
            s.links["최근 스레드"] = p.link
        }
        if let r = replies.first {
            s.rows.append(["최근 답글", r.user + " · " + snsShort(r.text, 30), hm.string(from: r.at), "up"])
            s.links["최근 답글"] = r.link
        }
        s.rows.append(["승인 대기", "\(waiting.count)편", waiting.first.map { snsShort($0.title, 26) } ?? "", waiting.isEmpty ? "" : "down"])
        s.links["인스타 프로필"] = "https://www.instagram.com/dechive.wiki/"
        s.links["스레드 프로필"] = "https://www.threads.com/@dechive.wiki"

        // 이디스가 하는 말
        var talk = "DECHIVE, SNS예요. "
        if failedIG != nil || failedTH != nil {
            talk += s.say + ". "
        } else if let r = lastIG {
            talk += "최근 인스타에는 '" + snsShort(r.title.components(separatedBy: ":").first ?? r.title, 30) + "' 글이 올라갔고"
            talk += lastTH != nil ? ", 스레드도 아침에 올라갔어요. " : ". "
        }
        talk += "팔로워는 인스타 \(igFollowers ?? 0)명, 스레드 \(thFollowers ?? 0)명이에요."
        if th != nil { talk += " 스레드는 최근 7일 동안 \(views7)번 보였어요." }
        if let r = replies.first {
            talk += replies.count > 1 ? " 최근 7일 답글이 \(replies.count)개 있고, 가장 최근은 \(r.user)님이에요." : " \(r.platform)에 \(r.user)님이 답글을 달았어요."
        }
        if !waiting.isEmpty { talk += " 승인을 기다리는 캐러셀이 \(waiting.count)편 있어요." }
        talk += " 자세한 건 상세정보 보여 줘라고 해 주세요."
        s.spoken = talk

        // 상세 대시보드
        let latest = runs.first
        func stage(_ r: SNSRun?) -> [[String]] {
            guard let r else { return [] }
            let make: String = r.status == "running" ? "run" : (r.status == "failed" || r.status == "interrupted") ? "fail" : "done"
            let check: String = r.review.contains("PASS") || r.review.contains("FIXED") ? "done" : (make == "done" ? "wait" : "idle")
            let approve: String = r.status == "review" ? "wait" : ["approved", "posted"].contains(r.status) ? "done" : r.status == "rejected" ? "fail" : "idle"
            func pub(_ rec: [String: Any]?) -> String {
                switch rec?["result"] as? String {
                case "posted": return "done"
                case "failed", "blocked", "unknown": return "fail"
                default: return approve == "done" ? "wait" : "idle"
                }
            }
            return [["pen", "캐러셀·스레드 글", "Claude · 밤 사슬 ⑤", hm.string(from: r.started), snsShort(r.title.components(separatedBy: ":").first ?? r.title, 18), make],
                    ["check", "시각 검수", "Claude · 슬라이드 한 장씩", "", r.review.replacingOccurrences(of: "RESULT: ", with: ""), check],
                    ["phone", "아이폰 승인", "DECHIVE · SNS 탭", "", r.status == "review" ? "기다리는 중" : "", approve],
                    ["camera", "인스타 게시", "Graph API", "00:00", r.ig == nil ? "" : snsResult(r.ig).0, pub(r.ig)],
                    ["spark", "스레드 게시", "Threads API · 주제 태그", "06:00", r.th == nil ? (r.topic ?? "") : snsResult(r.th).0 + (r.topic.map { " · " + $0 } ?? ""), pub(r.th)]]
        }
        let threadRows: [[String]] = thPosts.map { p in
            [p.date.map(md.string) ?? "", snsShort(p.text, 60), p.views.map(String.init) ?? "–",
             [p.likes.map { "♥ \($0)" }, (p.replies ?? 0) > 0 ? "답글 \(p.replies!)" : nil].compactMap { $0 }.joined(separator: " · "),
             p.topic ?? "태그 없음", p.topic == nil ? "down" : ""]
        }
        let igRows: [[String]] = (ig?.posts ?? []).map { p in
            [p.date.map(md.string) ?? "", snsShort(p.text, 60), p.views.map(String.init) ?? "–",
             "♥ \(p.likes ?? 0)" + ((p.replies ?? 0) > 0 ? " · 댓글 \(p.replies!)" : ""), "", ""]
        }
        let runRows: [[String]] = runs.prefix(8).map { r in
            let (label, tone) = snsStatusLabel(r.status)
            return [md.string(from: r.started), snsShort(r.title.components(separatedBy: ":").first ?? r.title, 26), label,
                    "인스타 " + snsResult(r.ig).0 + " · 스레드 " + (r.hasThread ? snsResult(r.th).0 : "없음"), tone]
        }
        var notes: [String] = []
        if ig != nil, ig?.insightsOK == false { notes.append("인스타 조회·도달은 토큰에 insights 권한이 없어 못 읽어요. 좋아요·댓글만 보여요.") }
        for r in replies.prefix(3).reversed() {
            notes.insert("💬 \(r.platform) \(hm.string(from: r.at)) · \(r.user): " + snsShort(r.text, 110), at: 0)
        }
        if !stale.isEmpty { notes.insert("지금은 API가 응답하지 않아 마지막으로 읽은 숫자예요 · " + stale.joined(separator: " · "), at: 0) }
        if ig == nil { notes.append("인스타 숫자를 읽지 못했어요 (토큰 확인 필요).") }
        if th == nil { notes.append("스레드 숫자를 읽지 못했어요 (토큰 확인 필요).") }
        if let a = avg(tagged), let b = avg(untagged) { notes.append("주제 태그 붙은 스레드 평균 \(a)회 · 태그 없는 글 \(b)회 (최근 \(thPosts.count)개)") }
        s.sns = [
            "kind": "sns", "title": "DECHIVE SNS", "when": timeLabelSNS(),
            "kpis": [["인스타 팔로워", igFollowers.map(String.init) ?? "–", igWeek != 0 ? "7일 \(igWeek > 0 ? "+" : "")\(igWeek)" : "@dechive.wiki", igWeek > 0 ? "up" : ""],
                     ["스레드 팔로워", thFollowers.map(String.init) ?? "–", thWeek != 0 ? "7일 \(thWeek > 0 ? "+" : "")\(thWeek)" : "@dechive.wiki", thWeek > 0 ? "up" : ""],
                     ["스레드 7일 조회", th == nil ? "–" : "\(views7)", "회", ""],
                     ["승인 대기", "\(waiting.count)", "편", waiting.isEmpty ? "" : "down"]],
            "growth": growth.suffix(14).map { [String($0.day.suffix(4)), $0.ig, $0.th] as [Any] },
            "flow": stage(latest), "flowTitle": latest.map { snsShort($0.title.components(separatedBy: ":").first ?? $0.title, 24) } ?? "",
            "threads": threadRows, "instagram": igRows, "runs": runRows, "notes": notes,
            "foot": "Threads API · Instagram Graph API · 조회만 해요 (게시·삭제는 폰 승인 흐름에서만)",
        ]
        return s
    }

    /// 마지막으로 읽은 SNS 숫자 (~/.jarvis-lab/growth/sns-cache.json). 공개 게시물 숫자뿐이라 비밀 값은 없다.
    struct SNSCache: Codable {
        var threads: [SNSPost]?
        var thFollowers: Int?
        var thAt: Date?
        var instagram: [SNSPost]?
        var igFollowers: Int?
        var igInsights: Bool?
        var igAt: Date?

        nonisolated static let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-lab/growth/sns-cache.json")
        nonisolated static func load() -> SNSCache {
            (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(SNSCache.self, from: $0) } ?? SNSCache()
        }
        nonisolated func save() {
            if let data = try? JSONEncoder().encode(self) { try? data.write(to: Self.url, options: .atomic) }
        }
        nonisolated static func clock(_ d: Date) -> String {
            let f = DateFormatter(); f.timeZone = TimeZone(identifier: "Asia/Seoul"); f.dateFormat = "M/d HH:mm"
            return f.string(from: d)
        }
    }

    nonisolated private static func timeLabelSNS() -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "ko_KR"); f.timeZone = TimeZone(identifier: "Asia/Seoul"); f.dateFormat = "M월 d일 HH:mm"
        return f.string(from: Date())
    }

    /// SNS 상세가 떠 있을 때 "스크롤 내려 줘"(+1) · "위로 올려 줘"(-1) · "맨 위로"(0으로). 번호가 붙은 말은 받지 않는다.
    nonisolated static func snsScrollStep(_ text: String) -> Int? {
        let t = text.lowercased().filter { !$0.isWhitespace }
        guard ["스크롤", "내려", "올려", "아래로", "위로", "밑에", "더보여", "맨위", "처음으로"].contains(where: t.contains),
              JarvisYouTubeExpIntent.ordinal(t) == nil else { return nil }
        if ["맨위", "처음으로"].contains(where: t.contains) { return Int.min }
        return ["올려", "위로"].contains(where: t.contains) ? -1 : 1
    }

    /// "상세정보 보여 줘" (SNS)
    func snsDetailSpoken() -> String {
        guard let d = snapshot?.sns else { return "" }
        let threads = (d["threads"] as? [[String]]) ?? []
        let untagged = threads.filter { $0.count > 4 && $0[4] == "태그 없음" }.count
        var talk = "DECHIVE, SNS 상세예요. 왼쪽은 팔로워 흐름과 오늘 글이 만들어져서 올라가는 순서, 가운데는 최근 스레드와 인스타, 오른쪽은 제작 기록이에요."
        if untagged > 0 { talk += " 최근 스레드 중 \(untagged)개는 주제 태그 없이 올라간 글이에요." }
        return talk
    }
}
