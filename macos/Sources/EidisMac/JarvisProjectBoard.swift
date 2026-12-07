import Foundation

/// 프로젝트 보드 (2026-12-02 DECHIVE: "단순히 API를 붙이는 게 아니라 이디스가 분석하고 같이 진행하는 거야").
/// "탁구협회 보여 줘" · "레터 어때?" → 방의 창유리에 그 프로젝트 보드가 피어나고, 이디스가 숫자를 읽고
/// 무엇이 막혔는지(진단)와 다음에 할 일 하나를 먼저 말한다. 읽기만 한다 — 사이트·저장소·DB를 바꾸지 않는다.
/// 근거 문서: docs/EIDIS_PROJECT_BOARDS_20261202.md
enum JarvisProject: String, CaseIterable {
    case dev, letter, gunsan, tableTennis, wiki, youtube, radio, workroom, sns

    var title: String {
        switch self {
        case .dev: "DECHIVE.DEV"
        case .letter: "DECHIVE LETTER"
        case .gunsan: "군산.COM"
        case .tableTennis: "군산시탁구협회"
        case .wiki: "DECHIVE.WIKI"
        case .youtube: "DECHIVE YOUTUBE"
        case .radio: "DECHIVE AI RADIO"
        case .workroom: "EIDIS 작업실"
        case .sns: "DECHIVE SNS"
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
        case .youtube: "유튜브"
        case .radio: "라디오"
        case .workroom: "작업실"
        case .sns: "에스엔에스"
        }
    }
    var url: String {
        switch self {
        case .dev: "https://dechive.dev"
        case .letter: "https://letter.dechive.app"
        case .gunsan: "https://xn--6e0b287a.com"
        case .tableTennis: "https://gunsan-table-tennis-association.vercel.app"
        case .wiki: "https://dechive.wiki"
        case .youtube: "https://www.youtube.com/@dechive"
        case .radio: "https://www.youtube.com/@dechive/videos"
        case .workroom: "http://127.0.0.1:8765/api/workroom"     // "사이트" 줄 = 로컬 서버가 살아 있는지
        case .sns: "https://www.instagram.com/dechive.wiki/"
        }
    }
    var repo: String {
        switch self {
        case .dev: "dechive-site"
        case .letter: "DECHIVE-LETTER"
        case .gunsan: "gunsan-com"
        case .tableTennis: "gunsan-table-tennis-association"
        case .wiki: "dechive-wiki-site"
        case .youtube: ""     // 저장소 없음 (커밋 줄을 올리지 않는다)
        case .radio: ""
        case .workroom: ""
        case .sns: ""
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
        guard !t.contains("홈페이지"),      // "홈페이지 열어 줘"는 dechive.dev 보드를 여는 말
              ["상세", "자세히", "대시보드", "페이지", "사이트", "원문", "링크", "실제화면", "들어가"].contains(where: t.contains),
              ["보여", "열어", "띄워", "들어가", "가줘", "가자"].contains(where: t.contains),
              !["보여주지마", "열지마", "닫아"].contains(where: t.contains) else { return nil }
        if t.contains("마지막") { return .open(-1) }
        let words = ["첫", "두", "세", "네", "다섯", "여섯", "일곱", "여덟"]
        for (i, w) in words.enumerated().reversed() where t.contains(w + "번째") || t.contains(w + "째") { return .open(i) }
        if let m = t.range(of: #"([1-8])번"#, options: .regularExpression), let n = Int(t[m].prefix(1)) { return .open(n - 1) }
        return .open(nil)
    }
}

extension JarvisProjectDetailIntent {
    /// "상세정보 보여 줘", "자세히 보여 줘", "대시보드 보여 줘" → 투명 대시보드. "사이트 열어 줘"·"원문"·"두 번째 상세페이지"는 예전처럼 유리 창.
    static func wantsDashboard(_ text: String) -> Bool {
        let t = text.lowercased().filter { !$0.isWhitespace }
        guard parse(text) == .open(nil) else { return false }
        return !["사이트", "원문", "링크", "실제화면", "상세페이지", "페이지열", "들어가"].contains(where: t.contains)
    }
}

enum JarvisProjectIntent: Equatable {
    case show(JarvisProject)
    case hide

    static func project(in text: String) -> JarvisProject? {
        let t = text.lowercased().filter { !$0.isWhitespace }
        // 2026-12-03 라디오 보드: "라디오 보여 줘" (유튜브보다 먼저 — "유튜브 라디오"도 라디오 보드)
        if ["라디오", "radio"].contains(where: t.contains) { return .radio }
        if ["유튜브", "유투브", "youtube"].contains(where: t.contains) { return .youtube }
        // 2026-12-04 SNS 보드: @dechive.wiki 인스타·스레드 (영어 받아쓰기는 "S&S"로도 적는다)
        if ["sns", "s&s", "에스엔에스", "인스타", "instagram", "스레드", "threads", "소셜", "social"].contains(where: t.contains) { return .sns }
        if ["탁구협회", "탁구"].contains(where: t.contains) { return .tableTennis }
        if ["군산닷컴", "군산.com", "군산컴", "군산닷", "gunsan"].contains(where: t.contains) { return .gunsan }
        if ["레터", "뉴스레터", "letter"].contains(where: t.contains) { return .letter }
        if ["닷데브", "데브사이트", "dechive.dev", "dechivedev", ".dev", "데카이브데브", "디카이브데브"].contains(where: t.contains) { return .dev }
        if ["위키", "wiki"].contains(where: t.contains) { return .wiki }
        // 2026-12-03 DECHIVE: "데카이브 데브"는 잘 못 알아들으니 "홈페이지 열어 줘"가 곧 dechive.dev
        if ["홈페이지", "홈피"].contains(where: t.contains) { return .dev }
        // 받아쓰기가 "데카이브 대불", "데카이브 대구", "Open DEB·DEP·DE3"로 적던 말 (2026-12-03 라우터 기록) — 다른 프로젝트 이름이 없으면 dev
        if ["데카이브대", "디카이브대", "데카이브데", "데카이브뎁", "dechivede"].contains(where: t.contains) { return .dev }
        if t.range(of: #"^(open)?(the)?de[bpv3]$|^opende[bpv3]"#, options: .regularExpression) != nil { return .dev }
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
        let ask = ["보여", "열어", "띄워", "open", "show", "어때", "상태", "현황", "어떻게돼", "어떻게되", "분석", "봐줘", "알려", "점검", "체크", "방문자", "통계"]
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
        var say = ""                         // 하늘 보드의 판단 한 문장 (비면 insight)
        var facts: [[String]] = []           // 하늘 보드 숫자 [이름, 값, tone]
        var stats: JarvisKnowledgeStats?     // dechive.dev 상세 대시보드 재료
        var candidates: [JarvisTopicScout.Candidate] = []
        var letter: [String: Any]?           // 레터 상세 대시보드 재료 (구독자 명단·승인 기사·자동화 흐름)
        var wiki: [String: Any]?             // 위키 상세 대시보드 재료 (분야별·자동화 흐름·다음 주제)
        var youtube: [String: Any]?          // 유튜브 상세 대시보드 재료 (28일 흐름·유입·영상 성적·이탈 그래프)
        var radio: [String: Any]?            // 라디오 상세 대시보드 재료 (오늘 후보 3개 · 메모 창고 · 대본 초안)
        var chips: [[String]] = []           // 하늘 보드 숫자 아래 작은 칸 [이름, 값] (위키 분야별 수)
        var workroom: [String: Any]?         // 작업실 상세 (EidisWorkroom.detailPayload)
        var sns: [String: Any]?              // SNS 상세 (팔로워 흐름 · 제작→게시 흐름 · 최근 스레드·인스타 · 제작 기록)
        var tableTennis: [String: Any]?      // 탁구협회 상세 (7일 방문·가입 · 많이 본 화면 · 서버 상태)
    }

    @Published private(set) var project: JarvisProject?
    @Published private(set) var snapshot: Snapshot?
    var visible: Bool { project != nil }

    func hide() { project = nil; snapshot = nil; receded = false; detailOpen = false; hierarchyOpen = false; live?.cancel(); live = nil }

    /// 작업실이 떠 있는 동안 3초마다 다시 읽는다 (실시간). 다른 보드로 바뀌거나 닫으면 멈춘다.
    private var live: Task<Void, Never>?
    private func startLive() {
        live?.cancel()
        live = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                guard let self, let p = self.project, p == .workroom || p == .youtube else { return }
                if p == .youtube {   // 유튜브는 1분마다 (Data API 한도 아끼기)
                    tick += 1
                    guard tick % 20 == 0 else { continue }
                    guard self.ytExp == nil else { continue }   // 제목 실험실 화면일 땐 안 읽는다
                }
                await self.reload()
            }
        }
    }

    /// 위키 "상태 보여 줘": 방 위에 지식 계층(세포 지도)을 띄운다. 그동안 하늘 보드는 뒤로 물러난다.
    @Published var hierarchyOpen = false

    /// 보드를 열고(불러오는 중 화면) 숫자를 모아 분석한 뒤 이디스가 할 말을 돌려준다.
    func open(_ p: JarvisProject) async -> String {
        project = p
        receded = false
        snapshot = Snapshot(eyebrow: "\(p.title) · 확인 중", big: "…", sub: "사이트와 저장소를 읽고 있어요")
        let snap = await Self.collect(p)
        guard project == p else { return "" }
        snapshot = snap
        if p == .workroom || p == .youtube { startLive() } else { live?.cancel(); live = nil }
        return snap.spoken
    }

    /// 말없이 숫자만 다시 읽는다 ("추가해" 뒤에 전체 수가 570으로 바뀌게). 상세 대시보드는 열린 채로 둔다.
    func reload() async {
        guard let p = project else { return }
        let snap = await Self.collect(p)
        guard project == p else { return }
        snapshot = snap
    }

    // MARK: 모으기 + 분석

    /// 유튜브 화면을 열 때·떠 있는 동안 1분마다: 로컬 서버가 Data API로 지금 숫자를 받아 live.json에 쓴다
    /// (유튜브 보드 파일은 로컬 파일만 읽는다 — 네트워크는 여기서만).
    nonisolated static func refreshYouTubeLive() async {
        guard let url = URL(string: "http://127.0.0.1:8765/api/youtube/live") else { return }
        var req = URLRequest(url: url); req.timeoutInterval = 10
        _ = try? await URLSession.shared.data(for: req)
    }

    nonisolated static func collect(_ p: JarvisProject) async -> Snapshot {
        async let site = JarvisSitePulse.checkSite(p.url)
        async let commit = lastCommit(p.repo)
        var s: Snapshot
        switch p {
        case .dev: s = await dev()
        case .letter: s = await letter()
        case .gunsan: s = await gunsan(commit: await commit)
        case .tableTennis: s = await tableTennis()
        case .wiki: s = wiki()
        case .youtube: await refreshYouTubeLive(); s = youtube()   // 2026-12-07 실시간 숫자 먼저
        case .radio: s = await radio()
        case .workroom: s = await workroom()
        case .sns: s = await sns()
        }
        // SNS는 사이트가 아니라 API로 본다 (인스타 웹은 로그인 화면으로 돌려보내서 "문제"로 보인다)
        let (ok, label) = p == .sns ? (true, "API") : await site
        let c = await commit
        if p != .sns {
            s.rows.insert(["사이트", ok ? "정상" : "문제", label, ok ? "" : "down"], at: 0)
            s.links["사이트"] = p.url
        }
        // 탁구협회는 하루 방문자만 본다 (DECHIVE 결정) — 커밋 같은 개발 정보는 올리지 않는다
        if let c, p != .tableTennis, p != .youtube, p != .radio, p != .workroom { s.rows.append(["마지막 커밋", c.title, JarvisSitePulse.relative(c.date), ""]) }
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
        guard !repo.isEmpty, let url = URL(string: "https://api.github.com/repos/Aprasaks/\(repo)/commits?per_page=1") else { return nil }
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

    // dechive.dev (2026-12-03 DECHIVE): 지식을 몇 개 썼는지(569 트리 기준) · 꾸준한지 · 트리에 더할 새 주제
    nonisolated static func dev() async -> Snapshot {
        var s = Snapshot()
        guard let k = await JarvisKnowledgeStats.fetch() else {
            s.big = "–"; s.sub = "콘텐츠 숫자를 읽지 못했어요"
            s.insight = "Sanity에서 숫자를 읽지 못했어요."
            s.spoken = "DECHIVE, 데카이브 닷 데브 콘텐츠 숫자를 지금 읽지 못했어요."
            return s
        }
        let pending = JarvisTopicScout.pending()
        let quiet = k.daysSinceLast ?? 0
        let aiGap = k.aiGap ?? 0
        let percent = k.total > 0 ? Int((Double(k.published) / Double(k.total) * 100).rounded()) : 0
        s.big = "\(k.published)"; s.sub = "Knowledge \(k.total)개 중 · 이번 주 +\(k.week)"
        s.metrics = [["Knowledge", "\(k.published)/\(k.total)"], ["이번 주", "+\(k.week)"], ["AI Update", "\(aiGap)일 전"]]
        // 하늘 보드: 판단 한 문장 + 숫자 셋 + 다음 할 일
        let knowledgeSay = quiet >= 3 ? "Knowledge가 \(quiet)일째 멈춰 있어요" :
            (k.week >= 3 ? "Knowledge는 이번 주 \(k.week)편으로 꾸준한데" : "Knowledge는 이번 주 \(k.week)편이에요")
        if aiGap > 14 {
            s.say = quiet >= 3 ? knowledgeSay + ". AI Update도 \(aiGap)일째예요." : knowledgeSay + (k.week >= 3 ? ", AI Update가 \(aiGap)일째 멈춰 있어요." : ". AI Update는 \(aiGap)일째 멈춰 있어요.")
        } else {
            s.say = knowledgeSay + (k.week >= 3 && quiet < 3 ? ", AI Update도 살아 있어요." : ".")
        }
        s.facts = [["Knowledge · \(percent)%", "\(k.published)/\(k.total)", ""],
                   [quiet == 0 ? "오늘도 올라옴" : "마지막 글", quiet == 0 ? "+\(k.week)" : "\(quiet)일 전", quiet >= 3 ? "down" : (quiet == 0 ? "up" : "")],
                   ["AI Update 멈춘 지", "\(aiGap)일", aiGap > 14 ? "down" : ""]]
        if quiet == 0 { s.facts[1][0] = "이번 주 · 오늘도 올라옴" }
        let nextUp = k.upcoming.first
        if !pending.isEmpty {
            s.next = "새 주제 후보 \(pending.count)개 — 상세에서 보고 \"추가해\""
        } else if let nextUp {
            s.next = "다음 글 \(nextUp.code) " + JarvisKnowledgeStats.short(nextUp.title, 22)
        }
        s.insight = s.say
        // 상세에서 볼 줄들
        if let last = k.recent.first {
            s.rows.append(["최신 Knowledge", last.title, JarvisSitePulse.relative(last.date), ""])
            s.links["최신 Knowledge"] = "https://dechive.dev/knowledge/" + last.slug
        }
        s.rows.append(["AI Update", "\(k.aiCount)편", "\(aiGap)일째 새 글 없음", aiGap > 14 ? "down" : ""])
        s.rows.append(["건너뛴 글", "\(k.skipped.count)편", k.skipped.map(\.code).joined(separator: " "), k.skipped.isEmpty ? "" : "down"])
        s.stats = k
        s.candidates = pending
        // 이디스가 하는 말
        var talk = "DECHIVE, 데카이브 닷 데브예요. Knowledge는 \(k.total)개 중 \(k.published)개가 올라갔고, "
        talk += quiet >= 3 ? "마지막 글 뒤로 \(quiet)일째 멈춰 있어요." : "이번 주에 \(k.week)편 썼어요."
        if aiGap > 14 { talk += " AI Update는 \(aiGap)일째 새 글이 없어요." }
        if !k.skipped.isEmpty { talk += " 중간에 건너뛴 글이 \(k.skipped.count)편 있어요." }
        talk += pending.isEmpty ? (nextUp.map { " 다음 차례는 " + JarvisKnowledgeStats.short($0.title, 30) + "예요." } ?? "")
                                : " 트리에 더할 새 주제 후보도 \(pending.count)개 찾아 뒀어요. 상세정보 보여 줘라고 하면 같이 볼 수 있어요."
        s.spoken = talk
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
        // 2026-12-03 DECHIVE: "레터 보여줘" → 창문에 구독자 수가 먼저 뜬다.
        s.big = subs.map { "\($0.active)" } ?? "–"
        s.sub = subs.map { "명 구독 중" + ($0.week > 0 ? " · 이번 주 +\($0.week)" : "") } ?? "구독자 수를 못 읽음"
        s.metrics = (subs.map { [["구독자", "\($0.active)"], ["이번 주", "+\($0.week)"]] } ?? [["구독자", "–"]])
            + [["게시 기사", "\(articles)"], ["발행호", "\(realIssues)"]]
        s.rows.append(["구독자", subs.map { "\($0.active)명" } ?? "숫자를 못 읽음",
                       subs.map { $0.week > 0 ? "이번 주 +\($0.week)" : "" } ?? "통계 비밀 값 확인 필요", subs == nil ? "down" : ""])
        s.rows.append(["오늘 자동 편집", run == nil ? "아직 안 돌았어요" : (runOK ? "성공" : "확인 필요"),
                       (run?["summary"] as? String).map { String($0.prefix(30)) } ?? "", runOK || run == nil ? "" : "down"])
        s.rows.append(["발행호", realIssues == 0 ? "아직 0호" : "\(realIssues)호", "", realIssues == 0 ? "down" : ""])
        s.links["오늘 자동 편집"] = "https://letter.dechive.app/"
        let head = subs.map { "구독자 \($0.active)명" + ($0.week > 0 ? ", 이번 주에 \($0.week)명 늘었어요." : "이에요.") }
            ?? "구독자 수를 읽지 못했어요."
        s.insight = head
        s.say = head
        let editNote = run == nil ? "" : (runOK ? " 오늘 자동 편집은 잘 끝났어요." : " 오늘 자동 편집은 확인이 필요해요.")
        s.next = run != nil && !runOK ? "오늘 자동 편집 기록 확인하기" : (realIssues == 0 ? "첫 호 묶기 (발송은 DECHIVE가 직접)" : "다음 호에 넣을 기사 고르기")
        s.spoken = "DECHIVE, 레터 " + head + " 게시 기사는 \(articles)편, 발행호는 \(realIssues)호예요." + editNote
        s.letter = await letterDetail(subs: subs, run: run, realIssues: realIssues)
        return s
    }

    /// "상세정보 보여 줘" 레터 대시보드 재료. 이메일은 사이트 API가 가린 형태(he***@gmail.com)로만 받는다.
    nonisolated static func letterDetail(subs: (active: Int, week: Int)?, run: [String: Any]?, realIssues: Int) async -> [String: Any] {
        let repo = letterRepo.appendingPathComponent("DECHIVE-LETTER")
        // 승인 기사: 등록부 + 원고 제목
        var articles: [[String]] = []
        if let d = try? Data(contentsOf: repo.appendingPathComponent("src/data/approved-editorial-articles.json")),
           let list = (try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]] {
            for a in list.reversed() {
                guard let path = a["path"] as? String else { continue }
                let text = (try? String(contentsOf: repo.appendingPathComponent(path), encoding: .utf8)) ?? ""
                func front(_ key: String) -> String {
                    guard let r = text.range(of: "(?m)^" + key + #":\s*"?([^"\n]+)"?"#, options: .regularExpression) else { return "" }
                    return String(text[r]).replacingOccurrences(of: #"^[a-z_]+:\s*"?|"$"#, with: "", options: .regularExpression)
                }
                let title = front("title"), category = front("category")
                articles.append([title.isEmpty ? (a["slug"] as? String ?? "") : title, a["approvedAt"] as? String ?? "", category])
            }
            articles.sort { $0[1] > $1[1] }
        }
        let f = DateFormatter(); f.timeZone = TimeZone(identifier: "Asia/Seoul"); f.dateFormat = "yyyy-MM-dd"
        let today = f.string(from: Date())
        let todayCount = articles.filter { $0[1] == today }.count
        // 수집기(GitHub Actions) 마지막 결과 시각
        let radar = (try? FileManager.default.attributesOfItem(atPath: repo.appendingPathComponent("radar/latest.json").path))?[.modificationDate] as? Date
        let t = DateFormatter(); t.timeZone = TimeZone(identifier: "Asia/Seoul"); t.dateFormat = "M/d HH:mm"
        // 오늘 자동 편집 상태 → 흐름도 단계 상태 (done · run · fail · idle)
        let state = run?["state"] as? String
        let edit: String = state == "done" ? "done" : state == "running" ? "run" : (state == "failed" || state == "interrupted") ? "fail" : "idle"
        let startedAt = (run?["startedAt"] as? Double).map { t.string(from: Date(timeIntervalSince1970: $0)) } ?? ""
        let failNote = (run?["exitCode"] as? Int) == 128 ? "네트워크 없어 시작 못 함" : "확인 필요"
        let radarNote: String = radar.map { t.string(from: $0) + " 완료" } ?? "기록 없음"
        let radarState: String = radar == nil ? "idle" : "done"
        let publishNote: String = todayCount > 0 ? "오늘 \(todayCount)편" : ""
        let publishState: String = todayCount > 0 ? "done" : edit
        let issueNote: String = realIssues == 0 ? "아직 0호" : "\(realIssues)호"
        // 2026-12-03: 초안 → DECHIVE 아이폰 승인 → 게시
        let waiting: Int = JarvisLetterPhone.items(root: repo).filter { $0.status == "pending" }.count
        let approveNote: String = waiting > 0 ? "\(waiting)건 대기" : ""
        let approveState: String = waiting > 0 ? "wait" : (edit == "done" ? "done" : "idle")
        let raw: [[String]] = [   // [아이콘, 이름, 하는 일, 언제, 메모, 상태]
            ["radar", "수집", "RADAR · GitHub", "07:15 · 19:15", radarNote, radarState],
            ["check", "원문 확인", "Claude · 공식 원문", "밤 사슬", startedAt, edit],
            ["camera", "실제 사진", "Chrome 캡처 · 공식 이미지", "", "", edit],
            ["spark", "보충 이미지", "Codex CLI", "", "", edit],
            ["pen", "집필", "Claude · DECHIVE 기준", "", "", edit],
            ["phone", "아이폰 승인", "DECHIVE · 레터 탭", "", approveNote, approveState],
            ["rocket", "빌드·게시", "승인한 것만 → Vercel", "", publishNote, publishState],
            ["mail", "발행호·발송", "DECHIVE가 말할 때", "주 1회", issueNote, "wait"],
        ]
        let flow: [[String]] = raw.map { (row: [String]) -> [String] in   // 실패는 처음 단계(원문 확인)에만 표시하고, 그 뒤는 돌지 않은 단계로 둔다
            guard row[5] == "fail" else { return row }
            return row[0] == "check" ? Array(row[0...3]) + [failNote, "fail"] : Array(row[0...4]) + ["idle"]
        }
        let subscribers = await letterSubscriberList() ?? []
        return ["kind": "letter", "title": "DECHIVE LETTER", "when": t.string(from: Date()),
                "kpis": [["구독자", subs.map { "\($0.active)" } ?? "–", "명", ""],
                         ["이번 주", subs.map { "+\($0.week)" } ?? "–", "명", (subs?.week ?? 0) > 0 ? "up" : ""],
                         ["승인 기사", "\(articles.count)", "편", ""],
                         ["오늘", "\(todayCount)", "편", todayCount == 0 ? "down" : "up"]],
                "subscribers": subscribers, "articles": Array(articles.prefix(14)), "todayCount": todayCount, "today": today,
                "flow": flow, "editState": edit]
    }

    /// 구독자 명단 (가린 이메일, 가입일). 사이트 API가 가린 뒤 보내 준다 — 전체 주소는 이 앱에 오지 않는다.
    nonisolated static func letterSubscriberList() async -> [[String]]? {
        guard let secret = JarvisSitePulse.statsSecret(),
              let url = URL(string: "https://letter.dechive.app/api/letter-subscribers") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 12
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("Bearer " + secret, forHTTPHeaderField: "Authorization")
        guard let (body, response) = try? await URLSession(configuration: .ephemeral).data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let list = json["subscribers"] as? [[String: Any]] else { return nil }
        return list.map { [$0["email"] as? String ?? "***", $0["since"] as? String ?? ""] }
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

    // 탁구협회 (2026-12-04 DECHIVE): 창문에는 오늘 방문자 · 회원 수, 상세정보에서 트래픽과 서버 상태
    nonisolated static func tableTennis() async -> Snapshot {
        var s = Snapshot()
        s.sub = "오늘 방문자"
        guard let t = await tableTennisStats() else {
            s.big = "–"
            s.rows.append(["오늘 방문자", "숫자를 못 읽음", "통계 API가 답하지 않아요", "down"])
            s.insight = "탁구협회 방문 통계를 지금 읽지 못했어요."
            s.next = "사이트 배포 상태 확인하기"
            s.spoken = "DECHIVE, 탁구협회 방문 통계를 지금 읽지 못했어요."
            return s
        }
        let members = t.members.map { "\($0)명" } ?? "–"
        s.big = "\(t.todayVisitors)"
        s.sub = "오늘 방문자 · 페이지뷰 \(t.todayViews)"
        s.metrics = [["오늘 방문자", "\(t.todayVisitors)"], ["회원", members], ["가입 대기", "\(t.pending)"]]
        s.facts = [["오늘 방문자", "\(t.todayVisitors)명", t.todayVisitors > t.yesterdayVisitors ? "up" : ""],
                   ["회원", members, ""],
                   [t.joinedToday > 0 ? "오늘 가입" : "이번 주 가입", t.joinedToday > 0 ? "+\(t.joinedToday)" : "+\(t.joinedWeek)", t.joinedToday > 0 ? "up" : ""]]
        s.rows.append(["오늘 방문자", "\(t.todayVisitors)명", "어제 \(t.yesterdayVisitors)명 · 페이지뷰 \(t.todayViews)", ""])
        s.rows.append(["회원", members, t.pending > 0 ? "승인 대기 \(t.pending)명" : "이번 주 +\(t.joinedWeek)", t.pending > 0 ? "down" : ""])
        s.say = "오늘 \(t.todayVisitors)명이 들렀고, 회원은 \(members)이에요." + (t.pending > 0 ? " 가입 승인 대기가 \(t.pending)명 있어요." : "")
        s.insight = s.say
        s.next = t.pending > 0 ? "협회관리에서 가입 \(t.pending)명 승인하기" : "\"상세정보 보여 줘\" — 트래픽·서버 상태"
        s.spoken = "DECHIVE, 탁구협회예요. " + s.say
        s.tableTennis = tableTennisDetail(t, say: s.say)
        return s
    }

    // dechive.wiki: JarvisProjectBoardWiki.swift (창문은 지식 수·분야별 수, 상세는 위키 자동화 흐름)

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
        if !snapshot.say.isEmpty { p["say"] = snapshot.say }
        if !snapshot.facts.isEmpty { p["facts"] = snapshot.facts }
        if !snapshot.chips.isEmpty { p["chips"] = snapshot.chips }
        if receded || hierarchyOpen { p["recede"] = true }
        if detailOpen, !hierarchyOpen, let d = detailPayload() { p["detail"] = d }
        return p
    }

    // MARK: 상세 대시보드 (2026-12-03 DECHIVE: "상세정보 보여줘" → 화면 거의 전체에 투명 대시보드)

    /// 하늘 보드가 떠 있을 때 "상세정보 보여 줘" → 이디스가 직접 그린 투명 대시보드. 재료가 없는 보드는 예전처럼 사이트를 연다.
    @Published var detailOpen = false { didSet { if !detailOpen { ytExp = nil; snsScroll = 0 } } }
    /// SNS 상세: "스크롤 내려 줘" 몇 번 했는지 (방 유리는 마우스를 받지 않아서 말로 내린다)
    @Published var snsScroll = 0
    /// 유튜브 "제목 실험 보여 줘" → 상세 대시보드 자리에 실험 화면 (JarvisYouTubeExperiments.payload)
    @Published var ytExp: [String: Any]?
    var hasDashboard: Bool { snapshot?.stats != nil || snapshot?.letter != nil || snapshot?.wiki != nil || snapshot?.youtube != nil || snapshot?.radio != nil || snapshot?.workroom != nil || snapshot?.sns != nil || snapshot?.tableTennis != nil }

    func refreshCandidates() {
        guard snapshot != nil else { return }
        snapshot?.candidates = JarvisTopicScout.pending()
        if let s = snapshot, s.candidates.isEmpty, s.next.hasPrefix("새 주제 후보"), let up = s.stats?.upcoming.first {
            snapshot?.next = "다음 글 \(up.code) " + JarvisKnowledgeStats.short(up.title, 22)
        }
    }

    func detailPayload() -> [String: Any]? {
        if project == .letter, var d = snapshot?.letter { d["say"] = snapshot?.say ?? ""; return d }
        if project == .wiki, let d = snapshot?.wiki { return d }
        if project == .radio, let d = snapshot?.radio { return d }
        if project == .workroom, let d = snapshot?.workroom { return d }
        if project == .sns, var d = snapshot?.sns { d["say"] = snapshot?.say ?? ""; d["scroll"] = snsScroll; return d }
        if project == .tableTennis, let d = snapshot?.tableTennis { return d }
        if project == .youtube, let e = ytExp { return e }
        if project == .youtube, var d = snapshot?.youtube { d["say"] = snapshot?.say ?? ""; return d }
        guard let project, let snapshot, let k = snapshot.stats else { return nil }
        let f = DateFormatter(); f.timeZone = JarvisKnowledgeStats.seoul; f.locale = Locale(identifier: "ko_KR")
        func md(_ d: Date?) -> String { guard let d else { return "–" }; f.dateFormat = "M월 d일"; return f.string(from: d) }
        let quiet = k.daysSinceLast ?? 0, aiGap = k.aiGap ?? 0
        let site = snapshot.rows.first { $0.first == "사이트" }
        var d: [String: Any] = [
            "title": project.title, "when": snapshot.eyebrow.components(separatedBy: " · ").last ?? "",
            "say": snapshot.say,
            "kpis": [["올라간 지식", "\(k.published)", "/ \(k.total)", ""],
                     ["이번 주", "+\(k.week)", "편", k.week >= 3 ? "up" : ""],
                     ["마지막 글", quiet == 0 ? "오늘" : "\(quiet)일 전", md(k.lastDate), quiet >= 3 ? "down" : ""],
                     ["AI Update", "\(aiGap)일째", "마지막 " + md(k.aiLast), aiGap > 14 ? "down" : ""]],
            "categories": k.categories.map { [$0.name, $0.done, $0.total] as [Any] },
            "daily": k.daily.map { [$0.day, $0.count] as [Any] },
            "upcoming": k.upcoming.map { [$0.code, JarvisKnowledgeStats.short($0.title, 30)] },
            "skipped": k.skipped.map { [$0.code, JarvisKnowledgeStats.short($0.title, 30)] },
            "candidates": snapshot.candidates.map { ["title": $0.title, "category": $0.category, "after": $0.after,
                                                       "reason": $0.reason, "source": JarvisKnowledgeStats.short($0.source, 34)] },
            "ai": ["count": k.aiCount, "gap": aiGap, "last": md(k.aiLast),
                   "months": k.aiMonthly.map { [String($0.month.suffix(2)).replacingOccurrences(of: "^0", with: "", options: .regularExpression) + "월", $0.count] as [Any] }],
            "recent": k.recent.map { [JarvisKnowledgeStats.short($0.title, 30), JarvisSitePulse.relative($0.date)] },
            "site": [site?[1] ?? "–", site?[2] ?? "", site?[3] ?? ""],
            "additions": k.additions
        ]
        if let scout = JarvisTopicScout.latest() { d["scoutDate"] = scout.date; d["scoutSources"] = scout.sources.count }
        return d
    }

    /// 상세 대시보드를 열 때 이디스가 하는 말
    func detailSpoken() -> String {
        if project == .wiki { return wikiDetailSpoken() }
        if project == .youtube { return youtubeDetailSpoken() }
        if project == .radio { return radioDetailSpoken() }
        if project == .workroom { return "" }     // 작업실은 열 때 이미 말했다
        if project == .sns { return snsDetailSpoken() }
        if project == .tableTennis { return tableTennisDetailSpoken() }
        if project == .letter, let d = snapshot?.letter {
            let subs = (d["subscribers"] as? [[String]])?.count ?? 0
            let today = d["todayCount"] as? Int ?? 0
            return "DECHIVE, 레터 상세예요. 왼쪽은 구독자 \(subs)명, 가운데는 승인된 기사, 오른쪽은 자동화가 도는 순서예요."
                + (today > 0 ? " 오늘은 기사 \(today)편이 올라갔어요." : " 오늘은 아직 올라간 기사가 없어요.")
        }
        guard let k = snapshot?.stats else { return "" }
        var talk = "DECHIVE, 상세 대시보드예요."
        let lead = k.categories.filter { $0.done > 0 }.max { Double($0.done) / Double($0.total) < Double($1.done) / Double($1.total) }
        if let lead { talk += " 분야별로는 \(lead.name.dropFirst(3))가 \(lead.total)개 중 \(lead.done)개로 가장 앞서 있어요." }
        if let up = k.upcoming.first { talk += " 다음 차례는 " + JarvisKnowledgeStats.short(up.title, 30) + "예요." }   // 코드(K03-23)는 소리로 읽으면 어색해서 뺀다
        let pending = snapshot?.candidates ?? []
        if pending.isEmpty {
            if let scout = JarvisTopicScout.latest(), !scout.sources.isEmpty {
                talk += " 새 주제는 최근 기사 \(scout.sources.count)편을 봤는데, 밑바탕 개념이 다 트리에 있어서 더할 게 없었어요."
            } else {
                talk += " 새 주제 후보는 아직 없어요. 매일 밤 열 시 넘어 한 번씩 찾아볼게요."
            }
        } else {
            let ord = ["첫 번째", "두 번째", "세 번째"]
            talk += " 새 주제 후보는 \(pending.count)개예요. " + pending.enumerated().map { "\(ord[min($0.offset, 2)]), \($0.element.title)" }.joined(separator: ". ")
            talk += ". 트리에 넣으려면 추가해라고 해 주세요."
        }
        return talk
    }
}
