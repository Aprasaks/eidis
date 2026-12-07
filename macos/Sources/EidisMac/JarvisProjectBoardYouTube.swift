import Foundation

/// "유튜브 보여 줘" 창유리 보드 (2026-12-03 DECHIVE: 유튜브도 이디스 안에서 보고, 같이 키운다).
/// 숫자는 EIDIS 서버의 YouTube 수집기(jarvis/youtube_collector.py)가 매일 남기는 로컬 스냅샷
/// ~/.jarvis-lab/youtube/snapshots/날짜.json 에서만 읽는다. 네트워크도, 쓰기도 없다.
/// 창문: 구독자 수 + 28일 조회수 · 롱폼 30초 유지율 · 최근 영상. 이디스가 막힌 것 하나와 다음 할 일 하나를 말한다.
/// 상세 대시보드는 다음 단계 (DECHIVE 결정) — 지금 "상세 보여 줘"는 최근 영상 페이지를 연다.
extension JarvisProjectBoard {
    nonisolated static let youtubeRoot = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".jarvis-lab/youtube")

    struct YouTubeVideo {
        let id: String
        let title: String
        let published: Date?
        let short: Bool
        let views: Int
        let at30: Double?          // 30초 지점에 남아 있는 비율 (롱폼 이탈 그래프)
        let avgPercent: Double?    // 평균 시청률 (%)

        var url: String { short ? "https://www.youtube.com/shorts/" + id : "https://www.youtube.com/watch?v=" + id }
    }

    struct YouTubeFacts {
        var date = ""              // 스냅샷 날짜 yyyy-MM-dd
        var staleDays = 0          // 오늘과 스냅샷 날짜 차이
        var subscribers: Int?
        var weekGain: Int?         // 7일 전 스냅샷 대비 (기록이 쌓여야 생긴다)
        var views28: Int?
        var net28: Int?            // 28일 구독 순증 (증가 - 감소)
        var shortsViews: Int?
        var longViews: Int?
        var videos: [YouTubeVideo] = []   // 최신순
        var errors: [String] = []
        var raw: [String: Any] = [:]      // 스냅샷 원본 (상세 대시보드 재료)
        var root: URL? = nil
        // 2026-12-07 실시간: live.json(Data API, 화면이 떠 있는 동안 1분마다)에서 덮어쓴 값
        var liveAt: Date? = nil
        var todayViews: Int? = nil        // KST 00시 기준점부터 늘어난 조회수 (모든 영상 합)
        var todaySubs: Int? = nil
        var baselineAt: Date? = nil

        /// 최근 롱폼 8편의 30초 유지율 평균
        var longAt30: (value: Double, count: Int)? {
            let list = videos.filter { !$0.short }.compactMap(\.at30).prefix(8)
            return list.isEmpty ? nil : (list.reduce(0, +) / Double(list.count), list.count)
        }
        var latest: YouTubeVideo? { videos.first }

        /// 최신 영상이 같은 종류(쇼츠/롱폼) 직전 10편 조회수 중앙값의 몇 배인지
        var latestRatio: Double? {
            guard let latest else { return nil }
            let peers = videos.dropFirst().filter { $0.short == latest.short }.prefix(10).map(\.views).sorted()
            guard peers.count >= 3 else { return nil }
            let median = peers[peers.count / 2]
            return median > 0 ? Double(latest.views) / Double(median) : nil
        }
    }

    nonisolated private static func ytJSON(_ url: URL) -> [String: Any]? {
        (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    nonisolated private static func ytNumber(_ any: Any?) -> Double? { (any as? NSNumber)?.doubleValue }

    nonisolated static func youtubeFacts(root: URL = youtubeRoot, now: Date = Date()) -> YouTubeFacts? {
        let folder = root.appendingPathComponent("snapshots")
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return nil }
        let files = names.filter { $0.hasSuffix(".json") }.sorted()
        guard let last = files.last, let snap = ytJSON(folder.appendingPathComponent(last)) else { return nil }
        var y = YouTubeFacts()
        y.raw = snap; y.root = root
        let day = DateFormatter()
        day.timeZone = TimeZone(identifier: "Asia/Seoul"); day.dateFormat = "yyyy-MM-dd"
        y.date = snap["date"] as? String ?? String(last.dropLast(5))
        if let d = day.date(from: y.date), let today = day.date(from: day.string(from: now)) {
            y.staleDays = max(0, Int((today.timeIntervalSince(d) / 86_400).rounded()))
        }
        let channel = snap["channel"] as? [String: Any] ?? [:]
        y.subscribers = ytNumber(channel["subscribers"]).map { Int($0) }
        if let d = day.date(from: y.date) {
            let weekAgo = day.string(from: d.addingTimeInterval(-7 * 86_400))
            if let old = ytJSON(folder.appendingPathComponent(weekAgo + ".json")),
               let before = ytNumber((old["channel"] as? [String: Any])?["subscribers"]), let subs = y.subscribers {
                y.weekGain = subs - Int(before)
            }
        }
        let detail = snap["detail"] as? [String: Any] ?? [:]
        if let totals = detail["totals"] as? [String: Any] {
            y.views28 = ytNumber(totals["views"]).map { Int($0) }
            if let gained = ytNumber(totals["subscribersGained"]), let lost = ytNumber(totals["subscribersLost"]) {
                y.net28 = Int(gained - lost)
            }
        }
        for row in detail["content_types"] as? [[String: Any]] ?? [] {
            let views = ytNumber(row["views"]).map { Int($0) }
            switch row["creatorContentType"] as? String {
            case "shorts": y.shortsViews = views
            case "videoOnDemand": y.longViews = views
            default: break
            }
        }
        let iso = ISO8601DateFormatter()
        y.videos = (snap["videos"] as? [[String: Any]] ?? []).compactMap { v in
            guard let id = v["id"] as? String, (v["privacy"] as? String ?? "public") == "public" else { return nil }
            return YouTubeVideo(id: id, title: v["title"] as? String ?? "",
                                published: (v["published_at"] as? String).flatMap(iso.date(from:)),
                                short: v["short"] as? Bool ?? false,
                                views: ytNumber(v["views"]).map { Int($0) } ?? 0,
                                at30: ytNumber((v["retention"] as? [String: Any])?["at_30s"]),
                                avgPercent: ytNumber((v["analytics"] as? [String: Any])?["averageViewPercentage"]))
        }.sorted { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) }
        // 수집기 오류 키 → 화면에 쓸 말 (댓글은 force-ssl 권한이 생기기 전까지 못 읽는다)
        let errorNames = ["comments": "댓글(권한 필요)", "lifetime": "영상별 분석", "detail": "28일 상세", "retention": "이탈 그래프"]
        y.errors = ((snap["errors"] as? [String: Any]) ?? [:]).keys.sorted().map { errorNames[$0] ?? $0 }
        applyLive(&y, root: root, now: now)
        return y
    }

    /// live.json이 15분 안의 것이면 구독자·영상별 조회수를 지금 숫자로 바꾸고 '오늘' 숫자를 붙인다.
    nonisolated static func applyLive(_ y: inout YouTubeFacts, root: URL, now: Date = Date()) {
        guard let live = ytJSON(root.appendingPathComponent("live.json")),
              let atText = live["at"] as? String, let at = ytISO(atText),
              now.timeIntervalSince(at) < 15 * 60 else { return }
        y.liveAt = at
        if let subs = ytNumber(live["subscribers"]) { y.subscribers = Int(subs) }
        let views = live["videos"] as? [String: Any] ?? [:]
        y.videos = y.videos.map { v in
            guard let n = ytNumber(views[v.id]) else { return v }
            return YouTubeVideo(id: v.id, title: v.title, published: v.published, short: v.short,
                                views: Int(n), at30: v.at30, avgPercent: v.avgPercent)
        }
        y.todayViews = ytNumber(live["today_views"]).map { Int($0) }
        y.todaySubs = ytNumber(live["today_subscribers"]).map { Int($0) }
        y.baselineAt = (live["baseline_at"] as? String).flatMap(ytISO)
    }

    nonisolated private static func ytISO(_ s: String) -> Date? {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s) ?? ISO8601DateFormatter().date(from: s)
    }

    nonisolated static func ytCount(_ n: Int?) -> String {
        guard let n else { return "–" }
        let f = NumberFormatter(); f.numberStyle = .decimal
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    nonisolated private static func ytSigned(_ n: Int) -> String { n > 0 ? "+\(n)" : "\(n)" }

    nonisolated private static func ytShort(_ title: String, _ limit: Int) -> String {
        // "| DECHIVE AI RADIO EP.038" 같은 꼬리와 해시태그는 창문에서 뺀다
        let head = title.components(separatedBy: " | ").first ?? title
        let clean = head.replacingOccurrences(of: #"\s*#\S+"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return clean.count > limit ? String(clean.prefix(limit)) + "…" : clean
    }

    // MARK: 창문 보드

    nonisolated static func youtube() -> Snapshot {
        var s = Snapshot()
        guard let y = youtubeFacts() else {
            s.big = "–"; s.sub = "아직 수집 기록이 없어요"
            s.insight = "유튜브 수집 기록이 아직 없어요. 수집기가 매일 아침 6시 넘어 돌면 숫자가 생겨요."
            s.say = s.insight
            s.next = "수집기 첫 실행 기다리기 (매일 06시)"
            s.spoken = "DECHIVE, 유튜브는 아직 수집 기록이 없어요. 내일 아침부터 숫자를 모을게요."
            return s
        }
        let latest = y.latest
        let ratio = y.latestRatio
        let gap = days(since: latest?.published) ?? 0
        let at30 = y.longAt30
        let leave30 = at30.map { 100 - Int(($0.value * 100).rounded()) }

        s.big = ytCount(y.subscribers)
        s.sub = "구독자" + (y.net28.map { " · 28일 순증 \(ytSigned($0))" } ?? "")
        s.metrics = [["구독자", ytCount(y.subscribers)], ["28일 조회수", ytCount(y.views28)]]
            + (at30.map { [["롱폼 30초", "\(Int(($0.value * 100).rounded()))%"]] } ?? [])

        // 하늘 보드 숫자 셋
        s.facts = [["28일 조회수", ytCount(y.views28), ""]]
        if let at30 { s.facts.append(["롱폼 30초까지 남음", "\(Int((at30.value * 100).rounded()))%", at30.value < 0.6 ? "down" : "up"]) }
        if let latest {
            let tone = (ratio ?? 1) >= 1.5 ? "up" : ((ratio ?? 1) < 0.5 && gap >= 2 ? "down" : "")
            s.facts.append(["최근 영상 · " + JarvisSitePulse.relative(latest.published ?? Date()), "\(ytCount(latest.views))회", tone])
        }
        s.chips = [["쇼츠 28일", ytCount(y.shortsViews)], ["롱폼 28일", ytCount(y.longViews)]]
        if let w = y.weekGain { s.chips.append(["이번 주 구독", ytSigned(w)]) }

        // 이디스 판단: 막힌 것 · 잘된 것 중 가장 중요한 두 가지
        var parts: [String] = []
        if y.staleDays >= 2 { parts.append("수집 기록이 \(y.staleDays)일 전 것이에요") }
        if let r = ratio, r >= 1.5 {
            parts.append("최근 영상이 같은 종류 평소보다 \(String(format: "%.1f", r))배 잘 나가요")
        } else if gap >= 3 {
            parts.append("마지막 업로드가 \(gap)일 전이에요")
        }
        if let leave30, let at30, at30.value < 0.6 { parts.append("롱폼은 30초 안에 \(leave30)%가 나가요") }
        if parts.isEmpty, let net = y.net28 { parts.append("28일 동안 구독자가 \(ytSigned(net))명 늘었어요") }
        s.say = parts.prefix(2).joined(separator: ". ") + (parts.isEmpty ? "" : ".")
        if s.say.isEmpty { s.say = "구독자 \(ytCount(y.subscribers))명이에요." }
        s.insight = s.say

        // 다음 할 일 하나
        if y.staleDays >= 2 {
            s.next = "수집기 상태 확인하기"
        } else if let r = ratio, r >= 1.5, let latest {
            s.next = "‘" + ytShort(latest.title, 18) + "’ 같은 주제 하나 더"
        } else if let at30, at30.value < 0.6 {
            s.next = "다음 롱폼은 첫 15초에 결론부터"
        } else if gap >= 3 {
            s.next = "이번 주 영상 올리기"
        } else {
            s.next = "제목 바꿔 볼 영상 고르기"
        }

        // 상세에서 볼 줄들
        if let latest {
            s.rows.append(["최근 영상", ytShort(latest.title, 26),
                           "\(ytCount(latest.views))회 · " + JarvisSitePulse.relative(latest.published ?? Date()),
                           (ratio ?? 1) >= 1.5 ? "up" : ""])
            s.links["최근 영상"] = latest.url
        }
        let monthAgo = Date().addingTimeInterval(-30 * 86_400)
        if let best = y.videos.filter({ ($0.published ?? .distantPast) > monthAgo }).max(by: { $0.views < $1.views }) {
            s.rows.append(["이번 달 1등", ytShort(best.title, 26), "\(ytCount(best.views))회", "up"])
            s.links["이번 달 1등"] = best.url
        }
        if let at30 {
            s.rows.append(["롱폼 30초", "\(Int((at30.value * 100).rounded()))% 남음", "최근 롱폼 \(at30.count)편 평균",
                           at30.value < 0.6 ? "down" : ""])
        }
        s.rows.append(["수집", y.date, y.errors.isEmpty ? "정상" : "일부 못 읽음: " + y.errors.joined(separator: ", "),
                       y.staleDays >= 2 ? "down" : ""])

        // 이디스가 하는 말
        var talk = "DECHIVE, 유튜브예요. 구독자는 \(ytCount(y.subscribers))명"
        talk += y.net28.map { ", 28일 동안 \(ytSigned($0))명이에요." } ?? "이에요."
        if let v = y.views28 { talk += " 28일 조회수는 \(ytCount(v))회예요." }
        if let r = ratio, r >= 1.5 {   // 제목 뒤에 조사를 붙이면 "~할까?이"처럼 어색해서 제목은 화면에만 둔다
            talk += " 최근 영상이 같은 종류 평소보다 \(String(format: "%.1f", r))배 잘 나가고 있어요."
        } else if gap >= 3 {
            talk += " 마지막 업로드가 \(gap)일 전이에요."
        }
        if let leave30, let at30, at30.value < 0.6 {
            talk += " 롱폼은 30초 안에 \(leave30)%가 나가서, 다음 영상은 첫 15초에 결론부터 말하는 게 좋겠어요."
        }
        if y.staleDays >= 2 { talk += " 다만 수집 기록이 \(y.staleDays)일 전 것이라 수집기부터 확인할게요." }
        s.spoken = talk
        s.youtube = youtubeDetail(y)
        return s
    }

    // MARK: 상세 대시보드 ("상세정보 보여 줘")

    nonisolated static let ytTraffic: [String: String] = [
        "SHORTS": "쇼츠 피드", "YT_SEARCH": "유튜브 검색", "SUBSCRIBER": "구독자 피드", "ADVERTISING": "광고",
        "RELATED_VIDEO": "추천 영상", "YT_OTHER_PAGE": "유튜브 기타", "YT_CHANNEL": "채널 페이지",
        "PLAYLIST": "재생목록", "EXT_URL": "외부 링크", "NO_LINK_OTHER": "직접·기타", "NOTIFICATION": "알림",
        "END_SCREEN": "최종 화면", "HASHTAGS": "해시태그", "YT_PLAYLIST_PAGE": "재생목록 페이지",
    ]
    nonisolated static let ytCountry: [String: String] = [
        "KR": "한국", "US": "미국", "IN": "인도", "JP": "일본", "FR": "프랑스", "DE": "독일", "BR": "브라질",
        "GB": "영국", "CA": "캐나다", "VN": "베트남", "ID": "인도네시아", "TW": "대만", "AU": "호주",
    ]

    nonisolated static func youtubeDetail(_ y: YouTubeFacts) -> [String: Any] {
        let detail = y.raw["detail"] as? [String: Any] ?? [:]
        let totals = detail["totals"] as? [String: Any] ?? [:]
        let minutes = ytNumber(totals["estimatedMinutesWatched"]) ?? 0
        let t = DateFormatter(); t.timeZone = TimeZone(identifier: "Asia/Seoul"); t.dateFormat = "M/d HH:mm"
        let at30 = y.longAt30

        // 28일 흐름: [날짜, 조회수, 새 구독]
        let daily: [[Any]] = (detail["daily"] as? [[String: Any]] ?? []).compactMap { r in
            guard let d = r["day"] as? String else { return nil }
            return [d, Int(ytNumber(r["views"]) ?? 0), Int(ytNumber(r["subscribersGained"]) ?? 0)]
        }
        // 유입 경로: [이름, 조회수, 비율%]
        let trafficRows = detail["traffic"] as? [[String: Any]] ?? []
        let trafficTotal = max(1, trafficRows.reduce(0) { $0 + (ytNumber($1["views"]) ?? 0) })
        let traffic: [[Any]] = trafficRows.prefix(6).map { r in
            let key = r["insightTrafficSourceType"] as? String ?? ""
            let v = ytNumber(r["views"]) ?? 0
            return [ytTraffic[key] ?? key, Int(v), Int((v / trafficTotal * 100).rounded())]
        }
        // 최근 영상 12편: [종류, 제목, 조회수, 지표, tone, 언제]
        let videos: [[String]] = y.videos.prefix(12).enumerated().map { k, v in
            let peers = y.videos.dropFirst(k + 1).filter { $0.short == v.short }.prefix(10).map(\.views).sorted()
            let median = peers.isEmpty ? 0 : peers[peers.count / 2]
            let age = days(since: v.published) ?? 0
            var tone = ""
            if median > 0, peers.count >= 3 {
                let r = Double(v.views) / Double(median)
                tone = r >= 1.5 ? "up" : (r <= 0.5 && age >= 2 ? "down" : "")
            }
            let metric: String = v.short
                ? (v.avgPercent.map { "평균 \(Int($0.rounded()))%" } ?? "")
                : (v.at30.map { "30초 \(Int(($0 * 100).rounded()))%" } ?? (v.avgPercent.map { "평균 \(Int($0.rounded()))%" } ?? ""))
            return [v.short ? "쇼츠" : "롱폼", ytShort(v.title, 30), ytCount(v.views), metric, tone,
                    JarvisSitePulse.relative(v.published ?? Date())]
        }
        // 이탈 그래프: 이탈 기록이 있는 가장 최근 롱폼
        var retention: [String: Any] = [:]
        if let root = y.root {
            for v in y.videos where !v.short {
                guard let r = ytJSON(root.appendingPathComponent("retention/\(v.id).json")),
                      let curve = r["curve"] as? [[Any]], curve.count > 10 else { continue }
                let points: [[Double]] = curve.compactMap { c in
                    guard c.count >= 2, let a = ytNumber(c[0]), let b = ytNumber(c[1]) else { return nil }
                    return [a, b]
                }
                let summary = r["summary"] as? [String: Any] ?? [:]
                retention = ["title": ytShort(v.title, 34), "curve": points,
                             "duration": ytNumber(r["duration_seconds"]).map { Int($0) } ?? 0,
                             "drop": ytNumber(summary["steepest_drop_second"]).map { Int($0) } ?? -1,
                             "at30": ytNumber(summary["at_30s"]) ?? -1,
                             "middle": ytNumber(summary["middle"]) ?? -1]
                break
            }
        }
        // 시청자: 국가 상위 4, 연령·성별 상위 3
        let countries: [[Any]] = (detail["countries"] as? [[String: Any]] ?? []).filter { (ytNumber($0["views"]) ?? 0) > 0 }
            .prefix(4).map { r in
                let code = r["country"] as? String ?? ""
                return [ytCountry[code] ?? code, Int(ytNumber(r["views"]) ?? 0)]
            }
        let ageName = ["age13-17": "10대", "age18-24": "18–24세", "age25-34": "25–34세", "age35-44": "35–44세",
                       "age45-54": "45–54세", "age55-64": "55–64세", "age65-": "65세+"]
        let audience: [[Any]] = (detail["demographics"] as? [[String: Any]] ?? [])
            .sorted { (ytNumber($0["viewerPercentage"]) ?? 0) > (ytNumber($1["viewerPercentage"]) ?? 0) }
            .prefix(3).map { r in
                let age = ageName[r["ageGroup"] as? String ?? ""] ?? (r["ageGroup"] as? String ?? "")
                let sex = (r["gender"] as? String) == "male" ? "남성" : ((r["gender"] as? String) == "female" ? "여성" : "")
                return [age + " " + sex, ytNumber(r["viewerPercentage"]) ?? 0]
            }
        return [
            "kind": "youtube", "title": "DECHIVE YOUTUBE",
            "when": y.liveAt.map { "실시간 " + t.string(from: $0) } ?? t.string(from: Date()),
            "kpis": ytKPIs(y, minutes: minutes, at30: at30),
            "daily": daily, "traffic": traffic, "videos": videos, "retention": retention,
            "countries": countries, "audience": audience, "collected": y.date,
            "errors": y.errors,
        ]
    }

    /// 상세 맨 위 숫자 칸. 실시간(live.json)이 있으면 '오늘 조회수' 칸이 하나 더 붙는다.
    nonisolated static func ytKPIs(_ y: YouTubeFacts, minutes: Double, at30: (value: Double, count: Int)?) -> [[String]] {
        let subsSub: [String] = [y.todaySubs.map { "오늘 " + ytSigned($0) }, y.net28.map { "28일 " + ytSigned($0) }].compactMap { $0 }
        var out: [[String]] = [["구독자", ytCount(y.subscribers), subsSub.joined(separator: " · "), (y.net28 ?? 0) > 0 ? "up" : ""]]
        if let n = y.todayViews {
            let h = DateFormatter(); h.timeZone = TimeZone(identifier: "Asia/Seoul"); h.dateFormat = "HH:mm"
            let from = y.baselineAt.map { h.string(from: $0) } ?? "00:00"
            out.append(["오늘 조회수", "+" + ytCount(n), from + "부터", n > 0 ? "up" : ""])
        }
        out.append(["28일 조회수", ytCount(y.views28), "쇼츠 \(ytCount(y.shortsViews))", ""])
        out.append(["시청 시간", "\(Int((minutes / 60).rounded()))시간", "28일", ""])
        let pct = at30.map { "\(Int(($0.value * 100).rounded()))%" } ?? "–"
        out.append(["롱폼 30초", pct, "까지 남음", (at30?.value ?? 1) < 0.6 ? "down" : "up"])
        return out
    }

    /// 상세 대시보드를 열 때 이디스가 하는 말
    func youtubeDetailSpoken() -> String {
        guard let d = snapshot?.youtube else { return "" }
        var talk = "DECHIVE, 유튜브 상세예요. 왼쪽은 28일 흐름과 유입 경로, 가운데는 최근 영상 성적, 오른쪽은 롱폼 이탈 그래프예요."
        if let top = (d["traffic"] as? [[Any]])?.first, let name = top.first as? String, let pct = top.last as? Int {
            talk += " 유입은 \(name)가 \(pct)%로 가장 많아요."
        }
        if let r = d["retention"] as? [String: Any], let drop = r["drop"] as? Int, drop >= 0 {
            talk += " 가장 최근 롱폼은 \(drop)초 무렵에 가장 많이 나가요."
        }
        let up = (d["videos"] as? [[String]] ?? []).filter { $0.count > 4 && $0[4] == "up" }.count
        if up > 0 { talk += " 최근 12편 중 \(up)편이 평소보다 잘 나갔어요." }
        return talk
    }
}
