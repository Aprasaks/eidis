import SwiftUI

/// 방의 탁구채를 누르면 여는 화면 (2026-12-03 DECHIVE).
/// 위: 군산탁구.com 오늘 방문자 수 (어제보다 몇 명), 최근 7일 막대, 오늘 많이 본 곳·들어온 곳.
/// 아래: 사이트로 가기. 숫자는 사이트가 직접 세서 준다 (맥 없이 아이폰이 바로 읽는다).
struct JARVISTableTennisView: View {
    static let site = URL(string: "https://xn--2e0bh898lcfp.com")!
    static let statsURL = URL(string: "https://xn--2e0bh898lcfp.com/api/stats/visits")!

    @Environment(\.openURL) private var openURL
    @State private var stats: JARVISSiteVisits? = JARVISSiteVisits.load()
    @State private var loading = false
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // 유튜브 화면과 같은 자리: 오른쪽 위 화살표로도 바로 사이트에 간다
            HStack {
                Spacer()
                Button { openURL(Self.site) } label: {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(JARVISPalette.white)
                        .frame(width: 43, height: 43)
                        .roomGlass(Circle())
                }
                .accessibilityLabel("군산탁구.com 열기")
            }
            .padding(.top, 22)
            visitors
            if let stats, !stats.pages.isEmpty || !stats.referrers.isEmpty { places(stats) }
            openSite
        }
        .task { await refresh() }
    }

    private func refresh() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            var request = URLRequest(url: Self.statsURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            var fresh = try JSONDecoder().decode(JARVISSiteVisits.self, from: data)
            fresh.at = Date()
            withAnimation(.easeOut(duration: 0.3)) { stats = fresh }
            fresh.save()
            failed = false
        } catch {
            failed = true
        }
    }

    /// 방문자 카드: 유튜브 구독자 카드와 같은 결
    private var visitors: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "figure.table.tennis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(red: 1, green: 0.78, blue: 0.5))
                Text("군산탁구.com")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(JARVISPalette.white.opacity(0.9))
                Spacer()
                if let delta = stats.map({ $0.today.visitors - $0.yesterday.visitors }), delta != 0 {
                    Text(delta > 0 ? "+\(delta) 어제보다" : "\(delta) 어제보다")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(delta > 0 ? Color(red: 0.62, green: 0.93, blue: 0.7) : Color(red: 1, green: 0.68, blue: 0.62))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.1)))
                }
            }

            if let stats {
                Text(stats.today.visitors.formatted())
                    .font(.system(size: 58, weight: .thin, design: .rounded))
                    .monospacedDigit()
                    .tracking(-1)
                    .contentTransition(.numericText())
                    .padding(.top, 14)
                Text("오늘 방문자")
                    .font(.system(size: 12))
                    .foregroundStyle(JARVISPalette.white.opacity(0.55))

                week(stats.days)
                    .padding(.top, 20)

                Rectangle()
                    .fill(Color.white.opacity(0.14))
                    .frame(height: 0.6)
                    .padding(.vertical, 16)

                HStack(alignment: .firstTextBaseline) {
                    stat("오늘 페이지뷰", stats.today.views)
                    Spacer()
                    stat("어제 방문자", stats.yesterday.visitors)
                    Spacer()
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(stats.at.formatted(.dateTime.hour().minute()))
                            .font(.system(size: 15, weight: .regular, design: .rounded))
                            .monospacedDigit()
                        Text(loading ? "확인 중…" : failed ? "마지막 확인" : "방금 확인")
                            .font(.system(size: 10))
                            .foregroundStyle(JARVISPalette.white.opacity(0.5))
                    }
                }
            } else {
                Text(loading ? "사이트에서 받아오는 중…" : "아직 방문 기록을 받지 못했어요.")
                    .font(.system(size: 13))
                    .foregroundStyle(JARVISPalette.white.opacity(0.7))
                    .padding(.top, 22)
                    .padding(.bottom, 6)
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .roomGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private func stat(_ label: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value.formatted())
                .font(.system(size: 15, weight: .regular, design: .rounded))
                .monospacedDigit()
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(JARVISPalette.white.opacity(0.5))
        }
    }

    /// 최근 7일 방문자 막대 (오늘이 맨 오른쪽, 오늘만 밝게)
    private func week(_ days: [JARVISSiteVisits.Day]) -> some View {
        let top = max(days.map(\.visitors).max() ?? 0, 1)
        return HStack(alignment: .bottom, spacing: 8) {
            ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                let isToday = index == days.count - 1
                VStack(spacing: 5) {
                    Text(day.visitors > 0 ? "\(day.visitors)" : "")
                        .font(.system(size: 9, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(JARVISPalette.white.opacity(isToday ? 0.85 : 0.45))
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(isToday ? Color(red: 1, green: 0.82, blue: 0.58) : Color.white.opacity(0.22))
                        .frame(height: max(3, 54 * CGFloat(day.visitors) / CGFloat(top)))
                    Text(Self.weekday(day.day, today: isToday))
                        .font(.system(size: 9))
                        .foregroundStyle(JARVISPalette.white.opacity(isToday ? 0.85 : 0.45))
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 86, alignment: .bottom)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("최근 7일 방문자 " + days.map { "\($0.visitors)" }.joined(separator: ", "))
    }

    /// 오늘 많이 본 곳 · 들어온 곳
    private func places(_ stats: JARVISSiteVisits) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if !stats.pages.isEmpty {
                ranked("오늘 많이 본 곳", stats.pages.map { (Self.pageName($0.name), $0.count) })
            }
            if !stats.referrers.isEmpty {
                ranked("들어온 곳", stats.referrers.map { (Self.referrerName($0.name), $0.count) })
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .roomGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private func ranked(_ title: String, _ items: [(String, Int)]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(JARVISPalette.white.opacity(0.5))
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack {
                    Text(item.0)
                        .font(.system(size: 14))
                        .lineLimit(1)
                    Spacer()
                    Text("\(item.1)")
                        .font(.system(size: 14, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(JARVISPalette.white.opacity(0.7))
                }
            }
        }
    }

    /// 다 보고 나서 사이트로
    private var openSite: some View {
        Button { openURL(Self.site) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("사이트로 가기")
                        .font(.system(size: 16, weight: .semibold))
                    Text("군산탁구.com")
                        .font(.system(size: 12))
                        .foregroundStyle(JARVISPalette.white.opacity(0.6))
                }
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 16, weight: .medium))
            }
            .foregroundStyle(JARVISPalette.white)
            .padding(.horizontal, 22)
            .padding(.vertical, 18)
            .roomGlass(RoundedRectangle(cornerRadius: 22, style: .continuous), tint: Color(red: 1, green: 0.8, blue: 0.55))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("군산탁구.com 사이트 열기")
    }

    static func pageName(_ path: String) -> String {
        let names = ["/": "홈", "/notice": "공지사항", "/schedule": "대회일정", "/members": "회원등록 · 이적",
                     "/organization": "협회소개", "/board": "게시판", "/league": "리그", "/division": "부수",
                     "/login": "로그인", "/signup": "회원가입", "/privacy": "개인정보 안내", "/profile": "내 정보"]
        if let name = names[path] { return name }
        if let base = names.first(where: { $0.key != "/" && path.hasPrefix($0.key + "/") }) { return base.value + " 글" }
        return path
    }

    static func referrerName(_ host: String) -> String {
        if host.contains("naver") { return "네이버" }
        if host.contains("google") { return "구글" }
        if host.contains("daum") || host.contains("kakao") { return host.contains("kakao") ? "카카오" : "다음" }
        if host.contains("instagram") { return "인스타그램" }
        if host.contains("facebook") { return "페이스북" }
        if host.contains("youtube") { return "유튜브" }
        return host
    }

    private static func weekday(_ day: String, today: Bool) -> String {
        if today { return "오늘" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.timeZone = TimeZone(identifier: "Asia/Seoul")
        f.dateFormat = "yyyy-MM-dd"
        guard let date = f.date(from: day) else { return "" }
        f.dateFormat = "E"
        return f.string(from: date)
    }
}

/// 사이트가 준 방문자 수 (마지막 값은 이 아이폰에 둔다)
struct JARVISSiteVisits: Codable {
    struct Day: Codable { var day: String; var visitors: Int; var views: Int }
    struct Item: Codable { var name: String; var count: Int }

    var today: Day
    var yesterday: Day
    var days: [Day]
    var pages: [Item]
    var referrers: [Item]
    var at: Date = Date()

    enum CodingKeys: String, CodingKey { case today, yesterday, days, pages, referrers, at }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        today = try c.decode(Day.self, forKey: .today)
        yesterday = try c.decode(Day.self, forKey: .yesterday)
        days = try c.decode([Day].self, forKey: .days)
        pages = (try? c.decode([Item].self, forKey: .pages)) ?? []
        referrers = (try? c.decode([Item].self, forKey: .referrers)) ?? []
        at = (try? c.decode(Date.self, forKey: .at)) ?? Date()
    }

    private static let key = "jarvis.tabletennis.visits"
    static func load() -> Self? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }
    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}
