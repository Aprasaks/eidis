import Foundation

/// "탁구협회 보여 줘" (2026-12-04 DECHIVE): 창문에는 회원 수·하루 방문자, "상세정보 보여 줘"에서는 트래픽과 서버 상태.
/// 재료: 군산탁구.com /api/stats/visits (숫자만 — 누가 왔는지·회원 이름은 오지 않는다). 읽기만 한다.
extension JarvisProjectBoard {
    nonisolated static let tableTennisHome = "https://xn--2e0bh898lcfp.com"

    struct TableTennisStats {
        var todayVisitors = 0, todayViews = 0, yesterdayVisitors = 0
        var days: [(day: String, visitors: Int, views: Int, joined: Int)] = []
        var pages: [(String, Int)] = []
        var referrers: [(String, Int)] = []
        var members: Int?, pending = 0, joinedToday = 0, joinedWeek = 0
        var dbMs: Int?
        var apiMs = 0, siteMs: Int?
    }

    /// 통계 API + 첫 화면 응답 시간을 함께 잰다.
    nonisolated static func tableTennisStats() async -> TableTennisStats? {
        guard let api = URL(string: tableTennisHome + "/api/stats/visits"), let home = URL(string: tableTennisHome) else { return nil }
        async let page = JarvisSitePulse.get(home)
        let (status, data, seconds) = await JarvisSitePulse.get(api)
        let (homeStatus, _, homeSeconds) = await page
        guard status == 200, let data, let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        var s = TableTennisStats()
        s.apiMs = Int(seconds * 1000)
        s.siteMs = (200..<400).contains(homeStatus) ? Int(homeSeconds * 1000) : nil
        let today = json["today"] as? [String: Any], yesterday = json["yesterday"] as? [String: Any]
        s.todayVisitors = today?["visitors"] as? Int ?? 0
        s.todayViews = today?["views"] as? Int ?? 0
        s.yesterdayVisitors = yesterday?["visitors"] as? Int ?? 0
        let members = json["members"] as? [String: Any]
        let joined = Dictionary(((members?["days"] as? [[String: Any]]) ?? []).map { ($0["day"] as? String ?? "", $0["joined"] as? Int ?? 0) },
                                uniquingKeysWith: { a, _ in a })
        s.days = ((json["days"] as? [[String: Any]]) ?? []).map {
            let day = $0["day"] as? String ?? ""
            return (day, $0["visitors"] as? Int ?? 0, $0["views"] as? Int ?? 0, joined[day] ?? 0)
        }
        func top(_ key: String) -> [(String, Int)] {
            ((json[key] as? [[String: Any]]) ?? []).map { ($0["name"] as? String ?? "", $0["count"] as? Int ?? 0) }
        }
        s.pages = top("pages"); s.referrers = top("referrers")
        s.members = members?["total"] as? Int
        s.pending = members?["pending"] as? Int ?? 0
        s.joinedToday = members?["today"] as? Int ?? 0
        s.joinedWeek = members?["week"] as? Int ?? 0
        s.dbMs = (json["server"] as? [String: Any])?["dbMs"] as? Int
        return s
    }

    /// 주소 → 사람이 읽는 메뉴 이름
    nonisolated static func tableTennisPage(_ path: String) -> String {
        let names = ["/": "첫 화면", "/notice": "공지사항", "/board": "게시판", "/schedule": "대회일정", "/members": "회원등록·이적",
                     "/association": "협회관리", "/organization": "협회소개", "/league": "동호인리그", "/division": "디비전리그",
                     "/login": "로그인", "/signup": "회원가입", "/ads": "광고문의", "/profile": "정보수정", "/admin": "관리자"]
        if let n = names[path] { return n }
        if let k = names.keys.filter({ $0 != "/" && path.hasPrefix($0 + "/") }).max(by: { $0.count < $1.count }) { return names[k]! + " 안" }
        return path
    }

    /// 응답 시간 → 판정 (정상 · 느림 · 문제)
    nonisolated static func speedTone(_ ms: Int?) -> (String, String) {
        guard let ms else { return ("응답 없음", "down") }
        return ms < 1500 ? ("정상", "up") : ms < 4000 ? ("조금 느림", "") : ("느림", "down")
    }

    /// "상세정보 보여 줘" 재료
    nonisolated static func tableTennisDetail(_ t: TableTennisStats, say: String) -> [String: Any] {
        let f = DateFormatter(); f.timeZone = TimeZone(identifier: "Asia/Seoul"); f.dateFormat = "M/d HH:mm"
        let past = t.days.dropLast()
        let avg = past.isEmpty ? 0 : Double(past.map(\.visitors).reduce(0, +)) / Double(past.count)
        let level: (String, String, String) = {     // 트래픽 수준
            if t.todayVisitors == 0 { return ("조용함", "오늘 아직 방문 없음", "") }
            if avg < 1 { return ("기록 쌓는 중", "평균을 낼 만큼 날이 차지 않았어요", "") }
            let x = Double(t.todayVisitors) / avg
            return x >= 3 ? ("평소보다 많음", String(format: "7일 평균의 %.1f배", x), "up")
                 : x >= 0.5 ? ("평소 수준", String(format: "7일 평균 %.0f명", avg), "up") : ("평소보다 적음", String(format: "7일 평균 %.0f명", avg), "")
        }()
        let site = speedTone(t.siteMs), api = speedTone(t.apiMs), db = speedTone(t.dbMs)
        let allOK = t.siteMs != nil && site.1 != "down" && api.1 != "down" && (t.dbMs == nil || db.1 != "down")
        var notes: [String] = []
        if t.pending > 0 { notes.append("가입 승인을 기다리는 사람이 \(t.pending)명 있어요. 협회관리 → 처리할 일에서 승인해요.") }
        if t.joinedToday > 0 { notes.append("오늘 새로 가입한 사람이 \(t.joinedToday)명이에요.") }
        if let top = t.referrers.first { notes.append("오늘은 \(top.0)에서 가장 많이 들어왔어요 (\(top.1)번).") }
        if notes.isEmpty { notes.append("특이사항 없어요.") }
        return [
            "kind": "tabletennis", "title": "군산시탁구협회", "when": f.string(from: Date()), "say": say,
            "kpis": [["오늘 방문자", "\(t.todayVisitors)", "어제 \(t.yesterdayVisitors)명", t.todayVisitors > t.yesterdayVisitors ? "up" : ""],
                     ["페이지뷰", "\(t.todayViews)", "오늘 본 화면 수", ""],
                     ["회원", t.members.map(String.init) ?? "–", "가입 승인된 계정", ""],
                     ["이번 주 가입", "+\(t.joinedWeek)", t.pending > 0 ? "승인 대기 \(t.pending)명" : "최근 7일", t.pending > 0 ? "down" : (t.joinedWeek > 0 ? "up" : "")]],
            "days": t.days.map { [String($0.day.suffix(5)).replacingOccurrences(of: "-", with: "/").replacingOccurrences(of: #"^0|(?<=/)0"#, with: "", options: .regularExpression),
                                  $0.visitors, $0.views, $0.joined] as [Any] },
            "pages": t.pages.map { [tableTennisPage($0.0), $0.1] as [Any] },
            "referrers": t.referrers.map { [$0.0, $0.1] as [Any] },
            "traffic": [level.0, level.1, level.2],
            "server": [["첫 화면 열리는 시간", t.siteMs.map { "\($0)ms" } ?? "–", site.0, site.1],
                       ["통계 API", "\(t.apiMs)ms", api.0, api.1],
                       ["DB(Supabase) 응답", t.dbMs.map { "\($0)ms" } ?? "–", t.dbMs == nil ? "다음 배포 뒤 보임" : db.0, t.dbMs == nil ? "" : db.1]],
            "serverOK": allOK,
            "notes": notes,
        ]
    }

    func tableTennisDetailSpoken() -> String {
        guard let d = snapshot?.tableTennis else { return "" }
        let traffic = (d["traffic"] as? [String])?.first ?? ""
        let ok = d["serverOK"] as? Bool ?? false
        return "DECHIVE, 탁구협회 상세예요. 왼쪽은 일주일 방문과 가입 흐름, 가운데는 많이 본 화면과 들어온 곳, 오른쪽은 서버 상태예요. "
            + "트래픽은 \(traffic)이고, 서버는 " + (ok ? "정상이에요." : "확인이 필요해요.")
    }
}
