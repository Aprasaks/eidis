import Foundation

/// 프로젝트 보드 (2026-12-02 DECHIVE: "단순히 API를 붙이는 게 아니라 이디스가 분석하고 같이 진행하는 거야").
/// "탁구협회 보여 줘" · "레터 어때?" → 방의 창유리에 그 프로젝트 보드가 피어나고, 이디스가 숫자를 읽고
/// 무엇이 막혔는지(진단)와 다음에 할 일 하나를 먼저 말한다. 읽기만 한다 — 사이트·저장소·DB를 바꾸지 않는다.
/// 근거 문서: docs/EIDIS_PROJECT_BOARDS_20261202.md
enum JarvisProject: String, CaseIterable {
    case dev, letter, gunsan, tableTennis, wiki

    var title: String {
        switch self {
        case .dev: "DECHIVE.DEV"
        case .letter: "DECHIVE LETTER"
        case .gunsan: "군산.COM"
        case .tableTennis: "군산시탁구협회"
        case .wiki: "DECHIVE.WIKI"
        }
    }
    /// 소리 내어 말할 이름
    var spoken: String {
        switch self {
        case .dev: "데카이브 닷 데브"
        case .letter: "데카이브 레터"
        case .gunsan: "군산 닷컴"
        case .tableTennis: "탁구협회"
        case .wiki: "데카이브 위키"
        }
    }
    var url: String {
        switch self {
        case .dev: "https://dechive.dev"
        case .letter: "https://letter.dechive.app"
        case .gunsan: "https://xn--6e0b287a.com"
        case .tableTennis: "https://gunsan-table-tennis-association.vercel.app"
        case .wiki: "https://dechive.wiki"
        }
    }
    var repo: String {
        switch self {
        case .dev: "dechive-site"
        case .letter: "DECHIVE-LETTER"
        case .gunsan: "gunsan-com"
        case .tableTennis: "gunsan-table-tennis-association"
        case .wiki: "dechive-wiki-site"
        }
    }
}

/// "탁구협회 보여 줘", "레터 어때", "군산닷컴 상태 알려 줘", "위키 현황", "프로젝트 보드 닫아"
/// 프로젝트 보드가 떠 있을 때: "상세 보여 줘", "사이트 열어 줘", "두 번째 상세페이지 보여 줘", "그 글 원문 보여 줘"
/// (숫자만 있는 "두 번째 보여 줘"는 기존처럼 그 항목을 앞으로 당겨 확대한다 — JarvisRoomFocusIntent)
enum JarvisProjectDetailIntent: Equatable {
    case open(Int?)     // 0부터, -1은 마지막, nil이면 지금 확대한 항목이나 사이트

    static func parse(_ text: String) -> Self? {
        let t = text.lowercased().filter { !$0.isWhitespace }
        guard ["상세", "페이지", "사이트", "원문", "링크", "실제화면", "들어가"].contains(where: t.contains),
              ["보여", "열어", "띄워", "들어가", "가줘", "가자"].contains(where: t.contains),
              !["보여주지마", "열지마", "닫아"].contains(where: t.contains) else { return nil }
        if t.contains("마지막") { return .open(-1) }
        let words = ["첫", "두", "세", "네", "다섯", "여섯", "일곱", "여덟"]
        for (i, w) in words.enumerated().reversed() where t.contains(w + "번째") || t.contains(w + "째") { return .open(i) }
        if let m = t.range(of: #"([1-8])번"#, options: .regularExpression), let n = Int(t[m].prefix(1)) { return .open(n - 1) }
        return .open(nil)
    }
}

enum JarvisProjectIntent: Equatable {
    case show(JarvisProject)
    case hide

    static func project(in text: String) -> JarvisProject? {
        let t = text.lowercased().filter { !$0.isWhitespace }
        if ["탁구협회", "탁구"].contains(where: t.contains) { return .tableTennis }
        if ["군산닷컴", "군산.com", "군산컴", "군산닷", "gunsan"].contains(where: t.contains) { return .gunsan }
        if ["레터", "뉴스레터", "letter"].contains(where: t.contains) { return .letter }
        if ["닷데브", "데브사이트", "dechive.dev", "dechivedev", ".dev", "데카이브데브", "디카이브데브"].contains(where: t.contains) { return .dev }
        if ["위키", "wiki"].contains(where: t.contains) { return .wiki }
        return nil
    }

    static func parse(_ text: String) -> Self? {
        let t = text.lowercased().filter { !$0.isWhitespace }
        // 기존 작업실·편집실·관제실 명령은 그대로 둔다
        if ["작업실", "편집실", "운영실", "관제실", "스튜디오"].contains(where: t.contains) { return nil }
        if ["보여주지마", "열지마", "띄우지마"].contains(where: t.contains) { return nil }
        let close = ["닫아", "꺼줘", "치워", "숨겨", "접어"].contains(where: t.contains)
        if close && (t.contains("프로젝트") || project(in: t) != nil) { return .hide }
        guard let p = project(in: t) else { return nil }
        let ask = ["보여", "열어", "띄워", "어때", "상태", "현황", "어떻게돼", "어떻게되", "분석", "봐줘", "알려", "점검", "체크", "방문자", "통계"]
        return ask.contains(where: t.contains) ? .show(p) : nil
    }
}

@MainActor
final class JarvisProjectBoard: ObservableObject {
    static let shared = JarvisProjectBoard()

    struct Snapshot {
        var eyebrow = ""
        var big = ""
        var sub = ""
        var metrics: [[String]] = []
        var rows: [[String]] = []            // [이름, 값, 상태, tone]
        var links: [String: String] = [:]    // 행 이름 → 상세페이지 주소 ("상세 보여 줘")
        var items: [[String: Any]] = []      // 확대용 자세히
        var insight = ""                     // 이디스 진단 (화면)
        var next = ""                        // 다음 할 일 하나 (화면)
        var spoken = ""                      // 보드를 열 때 이디스가 하는 말
    }

    @Published private(set) var project: JarvisProject?
    @Published private(set) var snapshot: Snapshot?
    var visible: Bool { project != nil }

    func hide() { project = nil; snapshot = nil; receded = false }

    /// 보드를 열고(불러오는 중 화면) 숫자를 모아 분석한 뒤 이디스가 할 말을 돌려준다.
    func open(_ p: JarvisProject) async -> String {
        project = p
        receded = false
        snapshot = Snapshot(eyebrow: "\(p.title) · 확인 중", big: "…", sub: "사이트와 저장소를 읽고 있어요")
        let snap = await Self.collect(p)
        guard project == p else { return "" }
        snapshot = snap
        return snap.spoken
    }

    // MARK: 모으기 + 분석

    nonisolated static func collect(_ p: JarvisProject) async -> Snapshot {
        async let site = JarvisSitePulse.checkSite(p.url)
        async let commit = lastCommit(p.repo)
        var s: Snapshot
        switch p {
        case .dev: s = await dev()
        case .letter: s = await letter()
        case .gunsan: s = await gunsan(commit: await commit)
        case .tableTennis: s = tableTennis()
        case .wiki: s = wiki()
        }
        let (ok, label) = await site
        let c = await commit
        s.rows.insert(["사이트", ok ? "정상" : "문제", label, ok ? "" : "down"], at: 0)
        s.links["사이트"] = p.url
        // 탁구협회는 하루 방문자만 본다 (DECHIVE 결정) — 커밋 같은 개발 정보는 올리지 않는다
        if let c, p != .tableTennis { s.rows.append(["마지막 커밋", c.title, JarvisSitePulse.relative(c.date), ""]) }
        s.items = s.rows.map { r in
            ["title": r[0], "big": r[1], "lines": [["상세", r.count > 2 ? r[2] : ""]]]
        }
        s.eyebrow = "\(p.title) · " + timeLabel()
        if !ok {     // 사이트가 안 열리면 무엇보다 먼저 말한다
            s.insight = "사이트가 응답하지 않아요 (\(label)). " + s.insight
            s.next = "Vercel 배포 상태부터 확인하기"
            s.spoken = "DECHIVE, \(p.spoken) 사이트가 지금 응답하지 않아요. 배포 상태부터 같이 볼까요?"
        }
        return s
    }

    nonisolated private static func timeLabel() -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "ko_KR"); f.dateFormat = "M월 d일 HH:mm"
        return f.string(from: Date())
    }

    struct Commit { let title: String; let date: Date }

    nonisolated static func lastCommit(_ repo: String) async -> Commit? {
        guard let url = URL(string: "https://api.github.com/repos/Aprasaks/\(repo)/commits?per_page=1") else { return nil }
        let (status, data, _) = await JarvisSitePulse.get(url, accept: "application/vnd.github+json")
        guard status == 200, let data,
              let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]],
              let commit = list.first?["commit"] as? [String: Any],
              let message = commit["message"] as? String,
              let date = ((commit["committer"] as? [String: Any])?["date"] as? String)
                .flatMap(ISO8601DateFormatter().date(from:)) else { return nil }
        let title = message.split(separator: "\n").first.map(String.init) ?? message
        return Commit(title: String(title.prefix(40)), date: date)
    }

    nonisolated static func days(since date: Date?) -> Int? {
        date.map { max(0, Int(Date().timeIntervalSince($0) / 86_400)) }
    }

    nonisolated private static func iso(_ s: String?) -> Date? {
        guard let s else { return nil }
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s) ?? ISO8601DateFormatter().date(from: s)
    }

    // dechive.dev: Sanity 공개 읽기 API (키 없음)
    nonisolated static func dev() async -> Snapshot {
        var s = Snapshot()
        let groq = #"{"k":count(*[_type=="knowledge" && !(_id in path("drafts.**"))]),"u":count(*[_type=="aiUpdate" && !(_id in path("drafts.**"))]),"k7":count(*[_type=="knowledge" && !(_id in path("drafts.**")) && dateTime(publishedAt) > dateTime(now()) - 604800]),"lk":*[_type=="knowledge" && !(_id in path("drafts.**"))]|order(publishedAt desc)[0]{title,publishedAt,"slug":slug.current},"lu":*[_type=="aiUpdate" && !(_id in path("drafts.**"))]|order(publishedAt desc)[0]{title,publishedAt,"slug":slug.current}}"#
        var comps = URLComponents(string: "https://5e2ms6sb.apicdn.sanity.io/v2024-01-01/data/query/production")!
        comps.queryItems = [URLQueryItem(name: "query", value: groq)]
        guard let url = comps.url else { return s }
        let (status, data, _) = await JarvisSitePulse.get(url)
        guard status == 200, let data,
              let r = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["result"] as? [String: Any] else {
            s.big = "–"; s.sub = "콘텐츠 숫자를 읽지 못했어요"
            s.insight = "Sanity에서 숫자를 읽지 못했어요."
            s.spoken = "DECHIVE, 데카이브 닷 데브 콘텐츠 숫자를 지금 읽지 못했어요."
            return s
        }
        let k = r["k"] as? Int ?? 0, u = r["u"] as? Int ?? 0, k7 = r["k7"] as? Int ?? 0
        let lk = r["lk"] as? [String: Any], lu = r["lu"] as? [String: Any]
        let lkDate = iso(lk?["publishedAt"] as? String), luDate = iso(lu?["publishedAt"] as? String)
        let updateGap = days(since: luDate) ?? 999
        s.big = "\(k)"; s.sub = "Knowledge 글 · 이번 주 +\(k7)"
        s.metrics = [["Knowledge", "\(k)"], ["AI Update", "\(u)"], ["이번 주", "+\(k7)"]]
        s.rows.append(["최신 Knowledge", lk?["title"] as? String ?? "–", lkDate.map(JarvisSitePulse.relative) ?? "", ""])
        s.rows.append(["최신 AI Update", lu?["title"] as? String ?? "–", luDate.map(JarvisSitePulse.relative) ?? "", updateGap > 14 ? "down" : ""])
        s.rows.append(["방문자", "아직 측정 안 함", "통계 장치 없음", "down"])
        if let slug = lk?["slug"] as? String { s.links["최신 Knowledge"] = "https://dechive.dev/knowledge/" + slug }
        if let slug = lu?["slug"] as? String { s.links["최신 AI Update"] = "https://dechive.dev/ai-update/" + slug }
        if updateGap > 14 {
            s.insight = "Knowledge는 이번 주 \(k7)편으로 잘 쌓이는데, AI Update는 \(updateGap)일째 새 글이 없어요."
            s.next = "레터 기사 중 겹치는 주제를 AI Update로 옮겨 다시 켜기"
            s.spoken = "DECHIVE, 데카이브 닷 데브는 Knowledge가 이번 주 \(k7)편 올라와서 흐름이 좋아요. 그런데 AI Update가 \(updateGap)일째 멈춰 있어요. 레터 기사 중에 겹치는 주제로 다시 켜 볼까요?"
        } else {
            s.insight = "Knowledge 이번 주 \(k7)편, AI Update도 최근 \(updateGap)일 안에 올라왔어요."
            s.next = "방문자 통계를 달아서 어떤 글이 읽히는지 보기"
            s.spoken = "DECHIVE, 데카이브 닷 데브는 Knowledge \(k)편, 이번 주에만 \(k7)편이 올라왔어요. 다음은 방문자 통계를 달아서 어떤 글이 읽히는지 보는 거예요."
        }
        return s
    }

    // letter.dechive.app: 구독자 수(통계 API) + 이디스가 매일 편집하는 저장소 데이터
    nonisolated static let letterRepo = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-lab/letter")

    nonisolated static func letter() async -> Snapshot {
        var s = Snapshot()
        let data = letterRepo.appendingPathComponent("DECHIVE-LETTER/src/data")
        func jsonList(_ name: String, key: String) -> [[String: Any]] {
            guard let d = try? Data(contentsOf: data.appendingPathComponent(name)),
                  let any = try? JSONSerialization.jsonObject(with: d) else { return [] }
            if let list = any as? [[String: Any]] { return list }
            return (any as? [String: Any])?[key] as? [[String: Any]] ?? []
        }
        let articles = jsonList("approved-editorial-articles.json", key: "articles").count
        let issues = jsonList("letter-issues.json", key: "issues")
        let realIssues = issues.filter { ($0["number"] as? Int ?? 0) > 0 && !(($0["slug"] as? String ?? "").contains("sample")) }.count
        // 오늘 자동 편집 기록
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd"
        let runURL = letterRepo.appendingPathComponent("runs/\(f.string(from: Date())).json")
        let run = (try? Data(contentsOf: runURL)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let runState = run?["state"] as? String
        let runOK = runState == "done" && (run?["exitCode"] as? Int ?? 1) == 0
        let subs = await letterSubscribers()
        s.big = subs.map { "\($0.active)" } ?? "\(articles)"
        s.sub = subs.map { "명 구독 중" + ($0.week > 0 ? " · 이번 주 +\($0.week)" : "") } ?? "편의 승인 기사"
        s.metrics = [["승인 기사", "\(articles)"], ["발행호", "\(realIssues)"]] + (subs.map { [["구독자", "\($0.active)"]] } ?? [])
        s.rows.append(["오늘 자동 편집", run == nil ? "아직 안 돌았어요" : (runOK ? "성공" : "확인 필요"),
                       (run?["summary"] as? String).map { String($0.prefix(30)) } ?? "", runOK || run == nil ? "" : "down"])
        s.rows.append(["발행호", realIssues == 0 ? "아직 0호" : "\(realIssues)호", realIssues == 0 ? "시험 발송본만 있음" : "", realIssues == 0 ? "down" : ""])
        if subs == nil { s.rows.append(["구독자", "숫자를 못 읽음", "통계 비밀 값 확인 필요", "down"]) }
        // 레터는 목록 페이지가 첫 화면이다 (/reports, /issues 목록 주소는 없다)
        s.links["오늘 자동 편집"] = "https://letter.dechive.app/"
        s.rows.append(["방문자", "아직 측정 안 함", "통계 장치 없음", "down"])
        if realIssues == 0 {
            s.insight = "기사가 \(articles)편 쌓였는데 아직 구독자에게 나간 호가 없어요." + (subs.map { " 구독자 \($0.active)명이 기다리고 있어요." } ?? "")
            s.next = "이번 주 기사로 1호 묶기 (발송은 DECHIVE가 직접)"
            s.spoken = "DECHIVE, 레터는 승인 기사가 \(articles)편 쌓였는데 아직 1호를 안 보냈어요." + (subs.map { " 구독자는 \($0.active)명이에요." } ?? "") + " 이번 주 기사로 1호를 묶어 볼까요? 발송 버튼은 DECHIVE가 직접 누르면 돼요."
        } else {
            s.insight = "지금까지 \(realIssues)호 발행, 승인 기사 \(articles)편."
            s.next = runOK ? "다음 호에 넣을 기사 고르기" : "오늘 자동 편집 기록 확인하기"
            s.spoken = "DECHIVE, 레터는 \(realIssues)호까지 나갔고 승인 기사는 \(articles)편이에요." + (runOK ? " 오늘 자동 편집도 잘 끝났어요." : " 오늘 자동 편집은 확인이 필요해요.")
        }
        return s
    }

    nonisolated static func letterSubscribers() async -> (active: Int, week: Int)? {
        guard let secret = JarvisSitePulse.statsSecret(),
              let url = URL(string: "https://letter.dechive.app/api/letter-stats") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 12
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("Bearer " + secret, forHTTPHeaderField: "Authorization")
        guard let (body, response) = try? await URLSession(configuration: .ephemeral).data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let active = json["active"] as? Int else { return nil }
        return (active, json["newThisWeek"] as? Int ?? 0)
    }

    // 군산.com: 단계별 리빌드 (README의 "N단계")
    nonisolated static func gunsan(commit: Commit?) async -> Snapshot {
        var s = Snapshot()
        var stage = "–"
        if let url = URL(string: "https://raw.githubusercontent.com/Aprasaks/gunsan-com/main/README.md") {
            let (status, data, _) = await JarvisSitePulse.get(url)
            if status == 200, let data, let text = String(data: data, encoding: .utf8),
               let r = text.range(of: #"\*\*(\d+)단계[^*]*\*\*"#, options: .regularExpression) {
                stage = String(text[r]).replacingOccurrences(of: "**", with: "")
            }
        }
        let idle = days(since: commit?.date) ?? 0
        s.big = stage.components(separatedBy: ":").first ?? stage
        s.sub = "리빌드 진행 단계"
        s.metrics = [["멈춘 지", "\(idle)일"]]
        s.rows.append(["리빌드", stage, "docs/REBUILD_STEPS.md", ""])
        s.rows.append(["방문자", "아직 측정 안 함", "통계 장치 없음", "down"])
        if idle > 14 {
            s.insight = "리빌드가 \(stage)에서 \(idle)일째 멈춰 있어요. 확인하지 않은 장소는 올리지 않는 원칙이라 콘텐츠는 직접 다녀온 곳부터예요."
            s.next = "메인 영역(다음 단계) 시작하기"
            s.spoken = "DECHIVE, 군산 닷컴은 \(stage)에서 \(idle)일째 멈춰 있어요. 다음 단계인 메인 영역부터 다시 시작해 볼까요?"
        } else {
            s.insight = "리빌드 \(stage) 진행 중. 최근 \(idle)일 안에 작업했어요."
            s.next = "다음 단계 이어 가기"
            s.spoken = "DECHIVE, 군산 닷컴은 리빌드 \(stage) 진행 중이에요."
        }
        return s
    }

    // 탁구협회: 하루 방문자 수만 본다 (DECHIVE 결정). 아직 세는 장치가 없다.
    nonisolated static func tableTennis() -> Snapshot {
        var s = Snapshot()
        s.big = "–"
        s.sub = "오늘 방문자 · 아직 측정 전"
        s.rows.append(["오늘 방문자", "측정 장치 없음", "사이트에 방문 집계 코드가 없어요", "down"])
        s.insight = "이 사이트는 하루 방문자만 보기로 했는데, 지금은 방문을 세는 장치가 없어서 숫자를 보여 드릴 수 없어요."
        s.next = "방문 집계 달기 (Supabase 표 하나 + 신호 코드)"
        s.spoken = "DECHIVE, 탁구협회 사이트는 잘 열리는데 아직 방문자를 세는 장치가 없어요. 집계 코드를 달려면 Supabase에 표 하나를 만들어야 해요. 진행할까요?"
        return s
    }

    // dechive.wiki: 맥의 공개본 + 밤 파이프라인 기록
    nonisolated static func wiki() -> Snapshot {
        var s = Snapshot()
        let home = FileManager.default.homeDirectoryForCurrentUser
        let snap = home.appendingPathComponent("Desktop/dechive-wiki-site/content/snapshot.json")
        let entries = ((try? Data(contentsOf: snap)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })?["entries"]
        let published = (entries as? [Any])?.count ?? (entries as? [String: Any])?.count ?? 0
        let topicsURL = home.appendingPathComponent(".jarvis-lab/wiki/next-topics.json")
        let topicsAny = (try? Data(contentsOf: topicsURL)).flatMap { try? JSONSerialization.jsonObject(with: $0) }
        let topics = (topicsAny as? [Any])?.count ?? ((topicsAny as? [String: Any])?["topics"] as? [Any])?.count ?? 0
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd"
        let night = (try? Data(contentsOf: home.appendingPathComponent(".jarvis-lab/wiki/night/\(f.string(from: Date())).json")))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let title = night?["title"] as? String
        let verify = night?["verify"] as? String ?? ""
        let fact = (night?["factcheck"] as? String ?? "").contains("PASS")
        s.big = "\(published)"; s.sub = "편 공개 중"
        s.metrics = [["공개", "\(published)"], ["다음 주제 후보", "\(topics)"]]
        s.rows.append(["오늘 밤 초안", title ?? "없음", night == nil ? "" : (fact ? "사실 확인 통과" : "사실 확인 필요"), night != nil && !fact ? "down" : ""])
        s.rows.append(["승인", verify == "staged" ? "DECHIVE 승인 대기" : (verify.isEmpty ? "–" : verify), "", verify == "staged" ? "up" : ""])
        s.rows.append(["방문자", "아직 측정 안 함", "통계 장치 없음", "down"])
        if let title, verify == "staged" {
            s.insight = "오늘 초안 \"\(title)\"이 사실 확인을 \(fact ? "통과했고" : "아직 못 거쳤고") 승인만 기다려요." + (topics < 3 ? " 다음 주제 후보가 \(topics)개뿐이에요." : "")
            s.next = "\"\(title)\" 읽고 승인하기"
            s.spoken = "DECHIVE, 위키는 \(published)편 공개 중이에요. 오늘 밤 초안 \(title)이 사실 확인을 \(fact ? "통과해서" : "기다리며") 승인만 남았어요." + (topics < 3 ? " 다음 주제 후보가 \(topics)개뿐이라 몇 개 더 골라 두면 좋겠어요." : "")
        } else {
            s.insight = "공개 \(published)편. 오늘은 승인 대기 초안이 없어요." + (topics < 3 ? " 다음 주제 후보가 \(topics)개뿐이에요." : "")
            s.next = topics < 3 ? "다음 주제 후보 더 고르기" : "다음 주제로 밤 초안 돌리기"
            s.spoken = "DECHIVE, 위키는 \(published)편 공개 중이고 오늘 승인할 초안은 없어요." + (topics < 3 ? " 다음 주제 후보를 몇 개 더 골라 둘까요?" : "")
        }
        return s
    }

    // MARK: 창유리 보드에 보낼 내용

    /// "상세 보여 줘": 항목 번호(0부터)가 있으면 그 행, 없으면 사이트. 주소가 없는 행이면 사이트로.
    func detail(_ index: Int?) -> (url: URL, label: String)? {
        guard let project, let snapshot else { return nil }
        if let index, index >= 0, index < snapshot.rows.count {
            let name = snapshot.rows[index][0]
            if let link = snapshot.links[name], let url = URL(string: link) { return (url, name) }
        }
        return URL(string: project.url).map { ($0, "사이트") }
    }

    /// 상세페이지가 유리 창에 떠 있으면 보드는 뒤로 물러난다
    @Published var receded = false

    func payload() -> [String: Any]? {
        guard let snapshot else { return nil }
        var p: [String: Any] = ["kind": "project", "eyebrow": snapshot.eyebrow, "big": snapshot.big, "sub": snapshot.sub,
                                "metrics": snapshot.metrics, "rows": snapshot.rows, "items": snapshot.items]
        if !snapshot.insight.isEmpty { p["insight"] = snapshot.insight }
        if !snapshot.next.isEmpty { p["next"] = snapshot.next }
        if receded { p["recede"] = true }
        return p
    }
}
