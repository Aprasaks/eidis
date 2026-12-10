import SwiftUI

/// Touch and voice both navigate to the same real data surfaces.
/// A view being available never implies that the Mac data is connected.
enum JARVISMobilePage: String, CaseIterable, Identifiable {
    case core, dashboard, alarm, calendar, letter, eidisday, gunsan, youtube, tableTennis, traffic, approval, memory, stocks, projects, knowledge, social, news, system

    var id: String { rawValue }

    /// Simulator visual QA hook. Not used by normal launches or release builds.
    static var initialPageForVerification: Self {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let choice = args.first(where: { $0.hasPrefix("--jarvis-mobile-preview=") }),
           let name = choice.split(separator: "=", maxSplits: 1).last,
           let page = Self(rawValue: String(name)) {
            return page
        }
        if let raw = ProcessInfo.processInfo.environment["JARVIS_MOBILE_PREVIEW_PAGE"],
           let page = Self(rawValue: raw) {
            return page
        }
        #endif
        return .core
    }

    var title: String {
        switch self {
        case .core: "코어"
        case .dashboard: "전체 현황"
        case .calendar: "일정"
        case .letter: "레터"
        case .youtube: "유튜브"
        case .tableTennis: "탁구"
        case .traffic: "트래픽"
        case .eidisday: "이디스의 하루"
        case .gunsan: "군산닷컴 답사"
        case .alarm: "알람"
        case .approval: "승인"
        case .memory: "기억"
        case .stocks: "주식"
        case .projects: "프로젝트"
        case .knowledge: "지식 보관함"
        case .social: "SNS"
        case .news: "뉴스"
        case .system: "시스템"
        }
    }

    var icon: String {
        switch self {
        case .core: "circle.hexagongrid"
        case .dashboard: "square.grid.2x2"
        case .calendar: "calendar"
        case .letter: "envelope.open"
        case .youtube: "play.rectangle"
        case .tableTennis: "figure.table.tennis"
        case .traffic: "chart.bar.xaxis"
        case .eidisday: "book.closed"
        case .gunsan: "map"
        case .alarm: "alarm"
        case .approval: "checkmark.seal"
        case .memory: "brain.head.profile"
        case .stocks: "chart.xyaxis.line"
        case .projects: "folder"
        case .knowledge: "archivebox"
        case .social: "person.2"
        case .news: "newspaper"
        case .system: "desktopcomputer"
        }
    }

    var summary: String {
        switch self {
        case .core: "금빛 코어와 대화"
        case .dashboard: "전체 정보를 한눈에"
        case .calendar: "EIDIS 자체 일정"
        case .letter: "DECHIVE LETTER 구독자·자동 편집"
        case .youtube: "구독자 수와 칠판 메모"
        case .tableTennis: "군산탁구.com 방문자"
        case .traffic: "내 사이트 전체 방문자"
        case .eidisday: "이디스 하루 시간표 · 지금 하는 일"
        case .gunsan: "현장에서 찍고 재 올 것"
        case .alarm: "이디스 기상 알람"
        case .approval: "승인 기다리는 게시물"
        case .memory: "기획서와 주식"
        case .stocks: "국내·미국 주식 현황표"
        case .projects: "프로젝트와 작업 기록"
        case .knowledge: "보관한 지식과 자료"
        case .social: "SNS 채널 정보"
        case .news: "뉴스 및 브리핑"
        case .system: "맥과 이디스 상태"
        }
    }

    var sourceNotice: String {
        switch self {
        case .core: "아이폰 이디스에서 직접 실행"
        case .dashboard: "맥 데이터 연결 준비 중"
        case .calendar: "EIDIS 자체 일정 저장소 · 이 아이폰"
        case .letter: "맥 이디스 레터 보드 · 읽기 전용"
        case .youtube: "맥 이디스 성장 기록 · YouTube 구독자"
        case .tableTennis: "군산탁구.com 방문 기록 · 사이트가 직접 셈"
        case .traffic: "사이트 방문 기록 · dechive.dev/t.js · 네이버 공개 수"
        case .eidisday: "맥 이디스 작업실 · 4초마다 확인"
        case .gunsan: "이 아이폰에만 저장"
        case .alarm: "EIDIS 자체 알람 · iPhone 시스템"
        case .approval: "SNS 캐러셀 · 지식 글 승인"
        case .memory: "맥 이디스 기획서 · 주식"
        case .stocks: "맥 이디스 증권 데이터 · 연결 전"
        case .projects: "공개 지식 현황 및 연결된 Mac 작업 기록"
        case .knowledge: "맥 이디스 저장 자료 · 연결 전"
        case .social: "캐러셀 검토·승인 · 채널 현황"
        case .news: "맥 이디스 뉴스 브리핑 · 연결 전"
        case .system: "맥 이디스 시스템 정보 · 연결 전"
        }
    }

    /// Offline navigation only. This does not call any server or claim that
    /// an action succeeded; it just selects the corresponding view.
    static func requestedPage(for raw: String) -> JARVISMobilePage? {
        let text = raw.lowercased().filter { !$0.isWhitespace && !$0.isNewline && !$0.isPunctuation }
        guard !text.isEmpty else { return nil }
        let action = ["열어", "보여", "띄워", "확인", "알려", "보고", "화면", "현황", "어때", "돌아", "가자", "맞춰", "설정", "깨워"]
            .contains { text.contains($0) }
        guard action else { return nil }

        if ["코어로", "기본화면", "처음화면", "원래화면"].contains(where: text.contains) {
            return .core
        }
        if ["전체대시보드", "전체현황", "종합현황", "통합현황",
            "전체상황", "모든현황", "관제실", "대시보드", "현황판"]
            .contains(where: text.contains) {
            return .dashboard
        }
        if ["알람", "기상", "깨워", "모닝콜"].contains(where: text.contains) {
            return .alarm
        }
        if ["캘린더", "일정", "스케줄", "약속"].contains(where: text.contains) {
            return .calendar
        }
        if ["레터", "뉴스레터", "letter", "구독자"].contains(where: text.contains) {
            return .letter
        }
        if ["유튜브", "youtube"].contains(where: text.contains) {
            return .youtube
        }
        if ["승인", "검토할", "결재"].contains(where: text.contains) {
            return .approval
        }
        if ["내기억", "기억", "프로필", "기획서"].contains(where: text.contains) {
            return .memory
        }
        if ["주식", "증권", "코스피", "나스닥", "종목"].contains(where: text.contains) {
            return .stocks
        }
        if ["프로젝트", "깃허브", "작업현황", "진행중인작업"].contains(where: text.contains) {
            return .projects
        }
        if ["저장자료", "자료실", "보관함", "내지식"].contains(where: text.contains) {
            return .knowledge
        }
        if ["SNS", "sns", "인스타", "스레드", "유튜브", "페이스북"].contains(where: text.contains) {
            return .social
        }
        if ["뉴스", "브리핑"].contains(where: text.contains) {
            return .news
        }
        if ["시스템", "맥북상태", "맥상태", "컴퓨터상태", "연결상태"].contains(where: text.contains) {
            return .system
        }
        return nil
    }

    var spokenStatus: String {
        switch self {
        case .core: return "주인님, 코어 화면으로 돌아왔어요."
        case .dashboard: return "주인님, 전체 현황 화면을 열었어요. 맥에서 가져오는 정보는 아직 연결 전이에요."
        case .projects: return "주인님, 프로젝트 화면을 열었어요. 확인 가능한 기록을 불러올게요."
        case .calendar: return "주인님, 이디스 캘린더를 열었어요. 저장된 일정과 새 일정을 확인할 수 있어요."
        case .alarm: return "주인님, 이디스 알람을 열었어요. 원하는 시각을 설정하고 저장해 주세요."
        case .letter: return "주인님, 레터 화면을 열었어요. 맥 이디스에서 구독자와 오늘 자동 편집 현황을 받아올게요."
        case .approval: return "주인님, 승인 화면을 열었어요. 맥 이디스가 만든 게시물을 확인할게요."
        case .social: return "주인님, SNS 화면을 열었어요. 맥 이디스가 만든 캐러셀을 확인할게요."
        default: return "주인님, \(title) 화면을 열었어요. 맥 이디스가 아직 연결되지 않아 실제 데이터는 표시하지 않았어요."
        }
    }
}

struct JARVISMobileDashboardView: View {
    @ObservedObject var calendar: JARVISCalendarStore
    @ObservedObject var nearby: JARVISMobileNearbyCalendar
    let onOpen: (JARVISMobilePage) -> Void

    private let panels: [JARVISMobilePage] = [
        .alarm, .calendar, .memory, .stocks, .projects,
        .knowledge, .social, .news, .system
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 19) {
            Color.clear.frame(height: 8)

            VStack(alignment: .leading, spacing: 12) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 11),
                                    GridItem(.flexible(), spacing: 11)], spacing: 11) {
                    ForEach(panels) { panel in
                        Button { onOpen(panel) } label: {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Image(systemName: panel.icon)
                                        .font(.system(size: 21, weight: .light))
                                        .foregroundStyle(JARVISPalette.gold)
                                    Spacer()
                                    Image(systemName: "arrow.up.right")
                                        .font(.system(size: 10))
                                        .foregroundStyle(JARVISPalette.muted)
                                }
                                Spacer(minLength: 0)
                                Text(panel.title)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(JARVISPalette.white)
                                Text(panel.summary)
                                    .font(.system(size: 10))
                                    .foregroundStyle(JARVISPalette.muted)
                                    .lineLimit(2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(maxWidth: .infinity, minHeight: 107, alignment: .leading)
                            .padding(14)
                            .background(JARVISPalette.panel,
                                        in: RoundedRectangle(cornerRadius: 15))
                            .overlay(RoundedRectangle(cornerRadius: 15)
                                .stroke(JARVISPalette.panelEdge, lineWidth: 0.75))
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(panel.sourceNotice)
                    }
                }
            }

        }
    }


}

struct JARVISMobileDataPageView: View {
    let page: JARVISMobilePage
    @ObservedObject var calendar: JARVISCalendarStore
    @ObservedObject var nearby: JARVISMobileNearbyCalendar

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // 2026-12-03 DECHIVE: 화면 이름·아이콘 제목은 띄우지 않는다 (방에서 무엇을 눌렀는지로 충분)
            Color.clear.frame(height: 8)

            if page == .calendar {
                JARVISCalendarView(store: calendar, nearby: nearby)
            } else if page == .projects {
                JARVISMobileProjectsView(nearby: nearby)
            } else if page == .approval {
                // 승인함 (P7 M2): SNS 캐러셀과 dechive.dev 지식 글을 한 탭에서 승인한다
                JARVISApprovalInboxView(nearby: nearby)
            } else if page == .social {
                // SNS: Mac 자비스 캐러셀 미리보기·승인 (JARVISMobileSocialView.swift)
                JARVISMobileSocialView(nearby: nearby)
            } else {
                macDisconnectedBody
            }
            Spacer(minLength: 14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var macDisconnectedBody: some View {
        VStack(spacing: 14) {
            Image(systemName: page.icon)
                .font(.system(size: 34, weight: .ultraLight))
                .foregroundStyle(JARVISPalette.gold)
            Text("연결 준비 중")
                .font(.system(size: 14))
                .foregroundStyle(JARVISPalette.muted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }
}


/// 승인 탭 (2026-12-08 DECHIVE 개편): 날짜 칸·기타 다 없애고, 아래로 펼치는 탭 다섯 개만.
/// Knowledge · AI Update · Wiki · Letter → 누르면 승인할 글의 제목만. (2026-12-08 SNS 탭 뺌 — SNS는 DECHIVE가 직접)
/// 제목을 누르면 미리보기 창이 뜨고, 맨 아래까지 다 읽어야 승인·보류 두 버튼이 나타난다.
/// 보류는 버리지 않는다: 발행하지 않고 목록에 '보류'로 남아 나중에 다시 읽고 승인할 수 있다.
/// 네 탭 모두 같은 뜻, 기록은 맥 한 곳 (Knowledge·AI Update·Wiki: EidisApprovalHolds · Letter: 레터 초안 상태)
struct JARVISApprovalInboxView: View {
    /// 날짜별 항목(JARVISApprovalEntry)이 쓰는 종류 이름 (SNS 화면이 아직 쓴다)
    enum Section: String, CaseIterable, Identifiable {
        case social = "SNS", knowledge = "Knowledge", wiki = "Wiki"
        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .social: "photo.on.rectangle"
            case .knowledge: "doc.text"
            case .wiki: "books.vertical"
            }
        }
    }

    enum Tab: String, CaseIterable, Identifiable {
        case knowledge = "Knowledge", aiUpdate = "AI Update", wiki = "Wiki", letter = "Letter"
        var id: String { rawValue }
    }

    /// 미리보기 창에 띄울 것 하나
    enum Item: Identifiable {
        case review(JARVISReviewArticle, canPublish: Bool, note: String?)
        case wiki(JARVISWikiDraft)
        case carousel(JARVISSocialCarousel)
        case threadFix(JARVISThreadFix)
        case letter(JARVISLetterDraft)
        var id: String {
            switch self {
            case .review(let r, _, _): "review:" + r.id
            case .wiki(let w): "wiki:" + w.slug
            case .carousel(let c): "sns:" + c.runID
            case .threadFix(let f): "fix:" + f.runID
            case .letter(let d): "letter:" + d.id
            }
        }
    }

    struct Row: Identifiable {
        let id: String
        let title: String
        let tag: String?
        let open: () -> Void
    }

    @ObservedObject var nearby: JARVISMobileNearbyCalendar
    @State private var open: Tab?
    @State private var openLane: String?
    @State private var reading: Item?
    @State private var publishedSlugs: Set<String>?

    /// 아직 공개 안 된 원고 (목차 순서). 공개 현황을 모르면 빈 목록이 아니라 nil.
    private var pendingReviews: [JARVISReviewArticle]? {
        guard let publishedSlugs else { return nil }
        return (nearby.projectSnapshot?.reviews ?? [])
            .filter { !publishedSlugs.contains($0.slug) }
            .sorted { ($0.topicNumber ?? Int.max, $0.slug) < ($1.topicNumber ?? Int.max, $1.slug) }
    }

    private func rows(_ tab: Tab) -> [Row] {
        switch tab {
        case .knowledge, .aiUpdate:
            guard let pending = pendingReviews else { return [] }
            let list = pending.filter { $0.isAIUpdate == (tab == .aiUpdate) }
            let firstKnowledge = pending.first { !$0.isAIUpdate }?.id
            return list.map { review in
                // 2026-12-08: 569 목록이 없어진 새 Knowledge(목차 번호 없음)는 글마다 따로 승인
                let first = review.isAIUpdate || review.topicNumber == nil || review.id == firstKnowledge
                return Row(id: review.id, title: review.isAIUpdate ? review.title : review.numberedTitle,
                           tag: review.held == true ? "보류" : nil) {
                    reading = .review(review, canPublish: first,
                                      note: first ? nil : "Knowledge는 목차 순서대로 발행해요. 앞 원고를 먼저 승인해 주세요.")
                }
            }
        case .wiki:
            return nearby.wikiItems.filter { ["ready", "failed"].contains($0.status) }.map { item in
                Row(id: item.slug, title: item.title,
                    tag: item.status == "failed" ? "발행 실패" : item.held == true ? "보류" : nil) { reading = .wiki(item) }
            }
        case .letter:
            return nearby.letterDrafts.filter { $0.status != "approved" }.map { draft in
                // 2026-12-08 DECHIVE: 레터도 다른 것과 같은 미리보기 창에서 승인·보류
                Row(id: draft.id, title: draft.title, tag: draft.status == "held" ? "보류" : nil) {
                    if draft.type != "briefs" { nearby.loadLetterPreview(draft) }
                    reading = .letter(draft)
                }
            }
        }
    }

    @State private var restaging: String?
    @State private var restageNote: [String: String] = [:]

    @State private var openError: String?

    /// 2026-12-09 DECHIVE "아이폰 승인탭에서 오류 보게 하고 다시 올리기" → "확실히 알 수 있게":
    /// 이디스 오류함 전체. 맨 위는 직접 보셔야 할 것, 그다음 이디스가 고치는/다시 하는 중, 맨 아래 혼자 해결한 것.
    /// 칸을 누르면 이디스가 지금까지 한 일(시각 · 무엇)이 펼쳐진다.
    @ViewBuilder private var errorSection: some View {
        let list = nearby.projectSnapshot?.errorBox ?? []
        if !list.isEmpty {
            let mine = list.filter { $0.state == "escalated" }.count
            let solved = list.filter { $0.state == "resolved" }.count
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Image(systemName: mine > 0 ? "exclamationmark.triangle.fill" : "checkmark.seal")
                        .foregroundStyle(mine > 0 ? Color.orange : JARVISPalette.muted)
                    Text("오류함").font(.system(size: 16, weight: .semibold)).foregroundStyle(JARVISPalette.white)
                    Spacer()
                    Text(mine > 0 ? "직접 \(mine) · 혼자 해결 \(solved)" : "혼자 해결 \(solved) · 진행 \(list.count - solved)")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(mine > 0 ? Color.orange : JARVISPalette.muted)
                }
                .padding(.horizontal, 16).padding(.vertical, 13)
                ForEach(list) { e in
                    Divider().overlay(Color.white.opacity(0.06)).padding(.leading, 16)
                    errorRow(e)
                }
            }
            .background(JARVISPalette.panel, in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).stroke(mine > 0 ? Color.orange.opacity(0.5) : Color.white.opacity(0.1), lineWidth: 0.9))
        }
    }

    private func errorRow(_ e: JARVISErrorItem) -> some View {
        let color: Color = e.state == "escalated" ? .orange : e.state == "resolved" ? .green : JARVISPalette.gold
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { openError = openError == e.id ? nil : e.id }
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Circle().fill(color).frame(width: 7, height: 7)
                        Text(e.label).font(.system(size: 11, weight: .bold)).foregroundStyle(color)
                        Text("· \(e.area) · \(e.kindLabel)").font(.system(size: 11)).foregroundStyle(JARVISPalette.muted)
                        Spacer()
                        Image(systemName: "chevron.down").font(.system(size: 10)).foregroundStyle(JARVISPalette.muted)
                            .rotationEffect(.degrees(openError == e.id ? 180 : 0))
                    }
                    Text(e.title).font(.system(size: 14)).foregroundStyle(JARVISPalette.white).multilineTextAlignment(.leading)
                    if e.state != "resolved" {
                        Text(e.reason).font(.system(size: 11)).foregroundStyle(Color.orange.opacity(0.9)).lineLimit(openError == e.id ? 6 : 2)
                    } else if let last = e.steps.last {
                        Text(last).font(.system(size: 11)).foregroundStyle(Color.green.opacity(0.85)).lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if openError == e.id {
                VStack(alignment: .leading, spacing: 3) {
                    Text("이디스가 한 일 · 시도 \(e.attempts)번 · 고침 \(e.fixes)번").font(.system(size: 10, weight: .semibold)).foregroundStyle(JARVISPalette.muted)
                    ForEach(Array(e.steps.enumerated()), id: \.offset) { _, step in
                        Text(step).font(.system(size: 11, design: .monospaced)).foregroundStyle(JARVISPalette.white.opacity(0.85))
                    }
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
            }
            if (e.area == "Knowledge" || (e.area == "AI Update" && (e.key.hasSuffix(":site") || e.key.hasSuffix(":letter")))) && e.state != "resolved" && e.state != "fixing" {
                HStack {
                    Text(restageNote[e.key] ?? "").font(.system(size: 11)).foregroundStyle(JARVISPalette.muted)
                    Spacer()
                    Button {
                        restaging = e.key
                        restageNote[e.key] = "다시 올리는 중…"
                        nearby.restageKnowledge(e.key, area: e.area) { _, message in
                            restaging = nil
                            restageNote[e.key] = message
                            nearby.refreshProjects()
                        }
                    } label: {
                        if restaging == e.key { ProgressView().controlSize(.small) }
                        else { Text("지금 다시 올리기").font(.system(size: 12, weight: .semibold)) }
                    }
                    .buttonStyle(.bordered).tint(JARVISPalette.gold)
                    .disabled(restaging != nil)
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
    }

    var body: some View {
        VStack(spacing: 10) {
            errorSection
            ForEach(Tab.allCases) { tab in
                let list = rows(tab)
                VStack(spacing: 0) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.22)) { open = open == tab ? nil : tab }
                    } label: {
                        HStack {
                            Text(tab.rawValue).font(.system(size: 16, weight: .semibold))
                            Spacer()
                            if !list.isEmpty {
                                Text("\(list.count)").font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(JARVISPalette.black)
                                    .padding(.horizontal, 8).padding(.vertical, 2)
                                    .background(JARVISPalette.gold, in: Capsule())
                            }
                            Image(systemName: "chevron.down")
                                .font(.system(size: 13, weight: .semibold))
                                .rotationEffect(.degrees(open == tab ? 180 : 0))
                                .foregroundStyle(JARVISPalette.muted)
                        }
                        .foregroundStyle(JARVISPalette.white)
                        .padding(.horizontal, 16).padding(.vertical, 15)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(open == tab ? .isSelected : [])

                    if open == tab {
                        Divider().overlay(Color.white.opacity(0.08))
                        if list.isEmpty {
                            Text(emptyText(tab))
                                .font(.system(size: 13)).foregroundStyle(JARVISPalette.muted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(16)
                        }
                        ForEach(list) { row in
                            Button(action: row.open) {
                                HStack(spacing: 8) {
                                    Text(row.title).font(.system(size: 14)).multilineTextAlignment(.leading)
                                        .foregroundStyle(JARVISPalette.white)
                                    Spacer(minLength: 6)
                                    if let tag = row.tag {
                                        Text(tag).font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(JARVISPalette.muted)
                                    }
                                    Image(systemName: "chevron.right").font(.system(size: 11))
                                        .foregroundStyle(JARVISPalette.muted)
                                }
                                .padding(.horizontal, 16).padding(.vertical, 13)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if row.id != list.last?.id { Divider().overlay(Color.white.opacity(0.06)).padding(.leading, 16) }
                        }
                    }
                }
                .background(JARVISPalette.panel, in: RoundedRectangle(cornerRadius: 15))
                .overlay(RoundedRectangle(cornerRadius: 15).stroke(Color.white.opacity(0.1), lineWidth: 0.7))
            }
            // 2026-12-08 DECHIVE: 라디오 후보·블로그 재료는 승인이 아니라 제목만 본다
            Text("보기만 · 수집실 칸").font(.system(size: 11, weight: .semibold))
                .foregroundStyle(JARVISPalette.muted)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4).padding(.top, 6)
            laneSection("radio", "라디오 후보")
            laneSection("blog", "블로그 재료")
            if let note = statusNote {
                Text(note).font(.system(size: 11)).foregroundStyle(JARVISPalette.muted)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
            }
        }
        .onAppear {
            nearby.refreshWiki()
            nearby.refreshProjects()
            nearby.refreshLetterDrafts()
        }
        .task { publishedSlugs = await JARVISMobileProjectsView.publishedSlugs() ?? publishedSlugs }
        .onChange(of: nearby.publishRevision) { _, _ in
            Task { publishedSlugs = await JARVISMobileProjectsView.publishedSlugs() ?? publishedSlugs }
        }
        .sheet(item: $reading, onDismiss: { nearby.closeLetterPreview() }) { item in
            JARVISApprovalReader(item: item, nearby: nearby) { reading = nil }
        }
    }

    /// 제목만 보이는 칸: 누를 것도, 승인·보류도 없다
    private func laneSection(_ key: String, _ name: String) -> some View {
        let list = nearby.projectSnapshot?.collectLanes?[key] ?? []
        return VStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.22)) { openLane = openLane == key ? nil : key }
            } label: {
                HStack {
                    Text(name).font(.system(size: 16, weight: .semibold))
                    Spacer()
                    if !list.isEmpty {
                        Text("\(list.count)").font(.system(size: 13, weight: .bold))
                            .foregroundStyle(JARVISPalette.muted)
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .semibold))
                        .rotationEffect(.degrees(openLane == key ? 180 : 0))
                        .foregroundStyle(JARVISPalette.muted)
                }
                .foregroundStyle(JARVISPalette.white)
                .padding(.horizontal, 16).padding(.vertical, 15)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if openLane == key {
                Divider().overlay(Color.white.opacity(0.08))
                if list.isEmpty {
                    Text(nearby.projectSnapshot == nil ? "맥에서 받는 중…" : "최근 14일 동안 들어온 게 없어요.")
                        .font(.system(size: 13)).foregroundStyle(JARVISPalette.muted)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                }
                ForEach(list) { item in
                    HStack(spacing: 8) {
                        Text(item.title).font(.system(size: 14)).multilineTextAlignment(.leading)
                            .foregroundStyle(JARVISPalette.white)
                        Spacer(minLength: 6)
                        if item.check == true {
                            Text("확인 필요").font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(JARVISPalette.muted)
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    if item.id != list.last?.id { Divider().overlay(Color.white.opacity(0.06)).padding(.leading, 16) }
                }
            }
        }
        .background(JARVISPalette.panel.opacity(0.6), in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(Color.white.opacity(0.06), lineWidth: 0.7))
    }

    private func emptyText(_ tab: Tab) -> String {
        if (tab == .knowledge || tab == .aiUpdate) && pendingReviews == nil { return "공개 현황 확인 중…" }
        return "승인할 글이 없어요."
    }

    /// 승인·보류 뒤 맥이 돌려준 한 줄 (가장 최근 것)
    private var statusNote: String? {
        nearby.publishStatus ?? nearby.socialDecisionStatus ?? nearby.letterMessage
    }
}

/// 승인 미리보기 창: 맨 아래까지 읽어야 승인·보류가 나타난다.
struct JARVISApprovalReader: View {
    let item: JARVISApprovalInboxView.Item
    @ObservedObject var nearby: JARVISMobileNearbyCalendar
    let close: () -> Void
    @State private var readAll = false

    var body: some View {
        NavigationStack {
            JARVISReadToEndScroll(reachedEnd: $readAll) {
                VStack(alignment: .leading, spacing: 14) { content }
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(navTitle).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기", action: close) } }
            .safeAreaInset(edge: .bottom) { bottomBar }
        }
        .preferredColorScheme(.dark)
        // 레터 원고가 늦게 도착하면 '끝까지 읽음'을 다시 센다
        .onChange(of: nearby.letterPreview) { _, _ in readAll = false }
    }

    /// 레터 초안의 미리보기 (짧은 소식 묶음은 미리보기 없이 목록 그대로)
    private var letterPreview: JARVISLetterPreview? {
        guard case .letter(let d) = item, let p = nearby.letterPreview, p.date == d.date, p.slug == d.slug else { return nil }
        return p
    }

    /// 읽을 원고가 다 왔는지
    private var contentReady: Bool {
        if case .letter(let d) = item { return d.type == "briefs" || letterPreview != nil }
        return true
    }

    private var navTitle: String {
        switch item {
        case .review(let r, _, _): r.isAIUpdate ? "AI Update" : "Knowledge"
        case .wiki: "Wiki"
        case .carousel: "SNS · 인스타"
        case .threadFix: "SNS · Threads"
        case .letter: "Letter"
        }
    }

    @ViewBuilder private var content: some View {
        switch item {
        case .review(let review, _, let note):
            Text(review.isAIUpdate ? review.title : review.numberedTitle).font(.title2.bold())
            if let note { Text(note).font(.caption).foregroundStyle(JARVISPalette.gold) }
            ForEach(["cover.png", "body-01.png"], id: \.self) { name in
                if let url = review.imageURL(name) {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image { image.resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 10)) }
                        else if phase.error != nil { Text("이미지 조회 실패: " + name).font(.caption) }
                        else { ProgressView().frame(maxWidth: .infinity, minHeight: 120) }
                    }
                }
            }
            Text(review.article).font(.body).textSelection(.enabled)
        case .wiki(let w):
            Text(w.title).font(.title2.bold())
            if let data = w.image.flatMap({ Data(base64Encoded: $0) }), let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 10))
            }
            if !w.summary.isEmpty { Text(w.summary).font(.subheadline).foregroundStyle(JARVISPalette.muted) }
            Text(w.body).font(.callout).textSelection(.enabled)
            if !w.sources.isEmpty {
                Text("출처").font(.headline)
                ForEach(Array(w.sources.enumerated()), id: \.offset) { i, s in
                    Text("\(i + 1). " + s).font(.caption).foregroundStyle(.secondary)
                }
            }
        case .carousel(let c):
            Text(c.title).font(.title2.bold())
            ForEach(Array(c.previews.enumerated()), id: \.offset) { i, b64 in
                if let data = Data(base64Encoded: b64), let image = UIImage(data: data) {
                    Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 10))
                        .accessibilityLabel("슬라이드 \(i + 1)")
                }
            }
            if c.previews.count < c.slideCount {
                Text("슬라이드 \(c.slideCount)장 중 \(c.previews.count)장 미리보기").font(.caption).foregroundStyle(JARVISPalette.muted)
            }
            Text("인스타 캡션").font(.headline)
            Text(c.caption).font(.callout).textSelection(.enabled)
            if let t = c.threadText, !t.isEmpty {
                Text("Threads 글").font(.headline)
                Text(t).font(.callout).textSelection(.enabled)
            }
        case .threadFix(let f):
            Text(f.title).font(.title2.bold())
            Text("\(f.originalCount)자 → \(f.count)자로 줄인 Threads 글").font(.caption).foregroundStyle(JARVISPalette.muted)
            Text(f.text).font(.callout).textSelection(.enabled)
        case .letter(let d):
            if d.type == "briefs" {
                Text(d.title).font(.title2.bold())
                ForEach(Array((d.briefs ?? []).enumerated()), id: \.offset) { _, b in
                    let cell = { (i: Int) -> String? in b.indices.contains(i) ? b[i] : nil }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(cell(0) ?? "").font(.headline)
                        Text(cell(1) ?? "").font(.callout)
                        if let link = cell(3), let url = URL(string: link) {
                            Link(cell(2).map { "\($0) 원문" } ?? "원문", destination: url)
                                .font(.caption).foregroundStyle(JARVISPalette.gold)
                        }
                    }
                }
            } else if let p = letterPreview {
                JARVISLetterArticle(preview: p)
                    .padding(16)
                    .background(Color(red: 0.98, green: 0.975, blue: 0.965), in: RoundedRectangle(cornerRadius: 14))
            } else if nearby.letterPreviewLoading != nil {
                Text(d.title).font(.title2.bold())
                ProgressView("원고 받는 중…").frame(maxWidth: .infinity, minHeight: 160)
            } else {
                Text(d.title).font(.title2.bold())
                Text(nearby.letterMessage ?? "미리보기를 받지 못했어요.").font(.callout).foregroundStyle(JARVISPalette.muted)
            }
        }
    }

    @ViewBuilder private var bottomBar: some View {
        Group {
            if readAll && contentReady {
                HStack(spacing: 10) {
                    Button { holdTapped() } label: { Text("보류").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered).controlSize(.large)
                    Button { approveTapped() } label: { Text("승인").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                        .tint(JARVISPalette.gold).foregroundStyle(JARVISPalette.black)
                        .disabled(!approvable)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                Label("끝까지 읽으면 승인·보류가 나타나요", systemImage: "arrow.down")
                    .font(.system(size: 12)).foregroundStyle(JARVISPalette.muted)
                    .frame(maxWidth: .infinity).frame(height: 44)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.ultraThinMaterial)
        .animation(.easeOut(duration: 0.25), value: readAll)
    }

    private var approvable: Bool {
        switch item {
        case .review(_, let ok, _): ok && nearby.canPublish && !nearby.publishing
        case .wiki: nearby.wikiActing == nil
        case .carousel, .threadFix: !nearby.socialDeciding
        case .letter: nearby.letterActing == nil
        }
    }

    private func approveTapped() {
        switch item {
        case .review(let r, let ok, _): if ok { nearby.publish(r) }
        case .wiki(let w): nearby.refreshWiki(action: "approve", item: w)
        case .carousel(let c): nearby.decideSocial(c, approve: true)
        case .threadFix(let f): nearby.decideThreadFix(f, approve: true)
        case .letter(let d): nearby.decideLetter(d, approve: true)
        }
        close()
    }

    private func holdTapped() {
        switch item {
        // 2026-12-08 네 탭 공통: 발행하지 않고 목록에 '보류'로 남긴다 (맥에 기록)
        case .review(let r, _, _): nearby.holdReview(r)
        case .wiki(let w): nearby.refreshWiki(action: "hold", item: w)
        case .carousel(let c): nearby.decideSocial(c, approve: false)
        case .threadFix(let f): nearby.decideThreadFix(f, approve: false)
        case .letter(let d): if d.status == "pending" { nearby.decideLetter(d, approve: false) }   // 이미 보류면 그대로
        }
        close()
    }
}

private struct JARVISReadEndKey: PreferenceKey {
    static let defaultValue: CGFloat = .infinity
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
}

/// 스크롤을 맨 아래까지 내렸는지 알려 주는 스크롤 (iOS 17: 맨 끝 표시의 화면 위치로 판단)
struct JARVISReadToEndScroll<Content: View>: View {
    @Binding var reachedEnd: Bool
    @ViewBuilder var content: Content

    var body: some View {
        GeometryReader { outer in
            let bottom = outer.frame(in: .global).maxY
            ScrollView {
                VStack(spacing: 0) {
                    content
                    Color.clear.frame(height: 1)
                        .background(GeometryReader { g in
                            Color.clear.preference(key: JARVISReadEndKey.self, value: g.frame(in: .global).minY)
                        })
                }
            }
            .onPreferenceChange(JARVISReadEndKey.self) { y in
                if y <= bottom + 4 { reachedEnd = true }
            }
        }
    }
}

/// 승인 탭의 한 항목 (날짜별 보기용 요약). 실제 승인 버튼은 원래 카드(위키·SNS·Knowledge)를 그대로 쓴다.
struct JARVISApprovalEntry: Identifiable {
    let id: String
    let kind: JARVISApprovalInboxView.Section
    let day: String
    let title: String
    let status: String
    /// DECHIVE가 결정해야 하는 항목
    let pending: Bool

    static func collect(wiki: [JARVISWikiDraft], social: JARVISSocialSnapshot?,
                        reviews: [JARVISReviewArticle], published: Set<String>?) -> [JARVISApprovalEntry] {
        var out: [JARVISApprovalEntry] = []
        for item in wiki where item.status != "test" {
            out.append(.init(id: "wiki:" + item.slug, kind: .wiki, day: item.approvalDay, title: item.title,
                             status: item.statusLabel, pending: ["ready", "failed", "makeFailed"].contains(item.status)))
        }
        // 위키 묶음 캐러셀은 위키 카드에서 함께 승인하므로 따로 세지 않는다
        if let carousel = social?.carousel, !carousel.isWikiBundle {
            out.append(.init(id: "sns:" + carousel.runID, kind: .social, day: JARVISApprovalDates.day(carousel.createdAt),
                             title: carousel.title, status: carousel.status, pending: carousel.status == "review"))
        }
        // 줄인 Threads 글은 날짜가 없어 오늘 결정할 것으로 둔다
        for fix in social?.threadFixes ?? [] {
            out.append(.init(id: "fix:" + fix.runID, kind: .social, day: JARVISApprovalDates.today,
                             title: fix.title, status: "Threads 글 줄임", pending: true))
        }
        // 공개 CMS 확인 전에는 대기라고 단정하지 않는다
        if let published {
            for review in reviews where !published.contains(review.slug) {
                out.append(.init(id: "knowledge:" + review.id, kind: .knowledge, day: JARVISApprovalDates.day(review.checkedAt),
                                 title: review.numberedTitle, status: "발행 대기", pending: true))
            }
        }
        return out
    }
}

/// 승인 날짜는 모두 서울 날짜(yyyy-MM-dd)로 맞춘다.
enum JARVISApprovalDates {
    static let seoul = TimeZone(identifier: "Asia/Seoul") ?? .current
    static var today: String { key(Date()) }

    static func key(_ date: Date) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = seoul
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    /// ISO8601(소수 초 있음/없음), yyyy-MM-dd…, yyyyMMdd 를 받아 서울 날짜로. 못 읽으면 오늘.
    static func day(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return today }
        let iso = ISO8601DateFormatter()
        if let d = iso.date(from: raw) { return key(d) }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: raw) { return key(d) }
        if raw.range(of: #"^\d{4}-\d{2}-\d{2}"#, options: .regularExpression) != nil { return String(raw.prefix(10)) }
        if raw.range(of: #"^\d{8}$"#, options: .regularExpression) != nil {
            return "\(raw.prefix(4))-\(raw.dropFirst(4).prefix(2))-\(raw.suffix(2))"
        }
        return today
    }

    private static func date(_ day: String) -> Date? {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = seoul
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: day)
    }

    private static func weekday(_ d: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = seoul
        return ["일", "월", "화", "수", "목", "금", "토"][cal.component(.weekday, from: d) - 1]
    }

    /// 날짜 띠: 오늘 · 어제 · 12/1 월
    static func chipTitle(_ day: String) -> String {
        if day == today { return "오늘" }
        if day == key(Date().addingTimeInterval(-86_400)) { return "어제" }
        guard let d = date(day) else { return day }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = seoul
        return "\(cal.component(.month, from: d))/\(cal.component(.day, from: d)) \(weekday(d))"
    }

    /// 하루 제목: 12월 3일 목요일
    static func longTitle(_ day: String) -> String {
        guard let d = date(day) else { return day }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = seoul
        return "\(cal.component(.month, from: d))월 \(cal.component(.day, from: d))일 \(weekday(d))요일"
    }
}

/// 승인 탭 · Wiki: 이디스가 준비한 위키 글 (2026-11-30~).
/// 2026-12-04부터 위키는 위키만: 승인 한 번 = 위키 글 하나. 승인은 예약일 뿐, 다음 00:00에 발행된다.
/// 인스타·Threads는 발행된 글로 밤 사슬 ⑤에서 따로 만들어 SNS 탭에서 승인한다.
/// (예전 묶음 글은 발행 기록으로만 남아 인스타·Threads 미리보기를 그대로 보여 준다.)
struct JARVISWikiApprovalView: View {
    @ObservedObject var nearby: JARVISMobileNearbyCalendar
    /// 날짜별 보기: 이 날(yyyy-MM-dd)의 위키 묶음만. nil이면 전체.
    var day: String? = nil
    @State private var reading: JARVISWikiDraft?
    @State private var confirm: JARVISWikiDraft?
    @State private var pick: JARVISWikiNextTopic?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if day == nil {
                HStack {
                    Text(nearby.wikiStatus).font(.caption).foregroundStyle(JARVISPalette.muted)
                    Spacer()
                    Button { nearby.refreshWiki() } label: { Image(systemName: "arrow.clockwise") }
                        .disabled(nearby.wikiBusy)
                        .accessibilityLabel("위키 초안 새로고침")
                }
                // 2026-12-04: 맥이 꺼져 있을 때 누른 승인·보류는 폰에 담아 두었다가 맥이 켜지면 보낸다
                if nearby.outboxCount > 0 {
                    Label("맥으로 보낼 결정 \(nearby.outboxCount)개 · 맥이 켜지면 자동으로 보내요", systemImage: "tray.and.arrow.up")
                        .font(.caption).foregroundStyle(JARVISPalette.muted)
                }
            }
            ForEach(nearby.wikiItems.filter { day == nil || ($0.status != "test" && $0.approvalDay == day) }) { item in card(item) }
            if day == nil { nextTopics }
        }
        .onAppear { if day == nil { nearby.refreshWiki() } }
        .sheet(item: $reading) { JARVISWikiDraftReader(item: $0) }
        // 2026-12-02: confirmationDialog가 스크롤 안 카드에서 안 뜨던 문제 → alert로 바꿈
        .alert("다음 위키 주제로 정할까요?", isPresented: Binding(get: { pick != nil }, set: { if !$0 { pick = nil } }),
               presenting: pick) { topic in
            Button("이 주제로") { nearby.pickWikiTopic(topic.title) }
            Button("취소", role: .cancel) {}
        } message: { topic in
            Text("'\(topic.title)' · 오늘 밤 01:00에 이 주제부터 써요. 발행은 여전히 폰 승인 뒤에만 돼요.")
        }
        .alert(confirm?.bundle == nil ? "이 위키 글을 승인할까요?" : "이 묶음을 승인할까요?",
               isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
               presenting: confirm) { item in
            Button(item.bundle == nil ? "승인" : "묶음 승인") { nearby.refreshWiki(action: "approve", item: item) }
            Button("취소", role: .cancel) {}
        } message: { item in
            Text("'\(item.title)' · " + (item.bundle == nil
                    ? "승인하면 다음 00:00에 dechive.wiki에 발행돼요. 인스타·Threads는 발행 뒤 따로 만들어 SNS 탭에서 승인해요. "
                    : "위키 글 + 인스타 \(item.bundle?.slideCount ?? 0)장 + Threads 글. 다음 00:00 위키 → 인스타 → 06:00 Threads. ")
                 + "지금 본 버전으로만 올라가요.")
        }
    }

    /// 다음 주제: 맨 위가 01:00에 쓸 주제. 누르면 그 주제를 맨 앞으로 고정한다.
    @ViewBuilder private var nextTopics: some View {
        if !nearby.wikiNextTopics.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("다음 주제 · 맨 위부터 01:00에 써요").font(.subheadline.weight(.semibold))
                ForEach(Array(nearby.wikiNextTopics.enumerated()), id: \.element.id) { index, topic in
                    Button { if index > 0 || !topic.pinned { pick = topic } } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                if index == 0 {
                                    Text(topic.pinned ? "고른 주제" : "다음").font(.caption2.weight(.bold))
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(Color.cyan.opacity(0.2), in: Capsule()).foregroundStyle(.cyan)
                                }
                                Text(topic.title).font(.callout.weight(.semibold)).foregroundStyle(.primary)
                                Spacer()
                                if !topic.domain.isEmpty {
                                    Text(topic.domain.capitalized).font(.caption2).foregroundStyle(JARVISPalette.muted)
                                }
                            }
                            if !topic.note.isEmpty {
                                Text(topic.note).font(.caption).foregroundStyle(JARVISPalette.muted).multilineTextAlignment(.leading)
                            }
                            if let from = topic.fromTitle {
                                Text("← " + from).font(.caption2).foregroundStyle(JARVISPalette.muted)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(Color.white.opacity(index == 0 ? 0.08 : 0.04), in: RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(.plain)
                    .disabled(nearby.wikiActing != nil)
                }
            }
        }
    }

    private func card(_ item: JARVISWikiDraft) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let data = item.image.flatMap({ Data(base64Encoded: $0) }), let image = UIImage(data: data) {
                Color.clear.frame(maxWidth: .infinity).frame(height: 160)
                    .overlay(Image(uiImage: image).resizable().scaledToFill().allowsHitTesting(false))
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                    .contentShape(Rectangle())
            }
            HStack(spacing: 6) {
                Text(item.statusLabel).font(.caption2.weight(.bold))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(item.statusColor.opacity(0.2), in: Capsule())
                    .foregroundStyle(item.statusColor)
                Text(item.domain.capitalized).font(.caption2).foregroundStyle(JARVISPalette.muted)
            }
            Text(item.title).font(.headline)
            if !item.summary.isEmpty { Text(item.summary).font(.subheadline).foregroundStyle(JARVISPalette.muted) }
            Text("\(item.words)단어 · 출처 \(item.sources.count)개 · 확인한 주장 \(item.claimCount)개")
                .font(.caption).foregroundStyle(JARVISPalette.muted)
            if let bundle = item.bundle { bundleSection(bundle) }
            if let failure = item.failure, item.status == "makeFailed" {
                Text((item.failedStep == "draft" ? "01:00 초안 실패 · " : "사실 확인·그림 실패 · ") + failure)
                    .font(.caption).foregroundStyle(.red).lineLimit(4)
            }
            HStack {
                if !item.body.isEmpty { Button("전문 보기") { reading = item }.buttonStyle(.bordered) }
                if item.status == "makeFailed" {
                    // 2026-12-01: 실패해도 멈추지 않고 여기서 다시 할지 정한다. 다시 해도 발행은 하지 않는다(끝나면 다시 승인 대기).
                    Button("다시 하기") { nearby.refreshWiki(action: "retry", item: item) }
                        .buttonStyle(.borderedProminent).tint(JARVISPalette.gold).foregroundStyle(JARVISPalette.black)
                    Button("건너뛰기") { nearby.refreshWiki(action: "reject", item: item) }.buttonStyle(.bordered)
                } else if item.status == "ready" || item.status == "failed" {
                    Button(item.bundle == nil ? "승인" : "묶음 승인") { confirm = item }
                        .buttonStyle(.borderedProminent).tint(JARVISPalette.gold).foregroundStyle(JARVISPalette.black)
                    Button("보류") { nearby.refreshWiki(action: "reject", item: item) }.buttonStyle(.bordered)
                } else if item.status == "published", let link = item.url.flatMap(URL.init(string:)) {
                    Link("사이트에서 보기", destination: link).font(.subheadline)
                }
                if nearby.wikiActing == item.slug { ProgressView().padding(.leading, 4) }
            }
            .disabled(nearby.wikiActing != nil)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(JARVISPalette.panel, in: RoundedRectangle(cornerRadius: 13))
    }

    /// 묶음 안의 인스타 슬라이드 축소본 + Threads 글 미리보기
    private func bundleSection(_ bundle: JARVISWikiBundle) -> some View {
        let images = bundle.previews.compactMap { Data(base64Encoded: $0).flatMap(UIImage.init(data:)) }
        return VStack(alignment: .leading, spacing: 6) {
            Text("인스타 \(bundle.slideCount)장" + (bundle.visualChecked ? " · 시각 검수 통과" : " · 시각 검수 미완료")
                 + (bundle.threadText.isEmpty ? "" : " · Threads \(bundle.threadText.count)자"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(bundle.visualChecked ? JARVISPalette.gold : .orange)
            if !images.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(images.enumerated()), id: \.offset) { _, image in
                            Image(uiImage: image).resizable().scaledToFit().frame(height: 150)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
            }
            if !bundle.threadText.isEmpty {
                Text(bundle.threadText).font(.caption).foregroundStyle(JARVISPalette.muted).lineLimit(4)
            }
        }
    }
}

struct JARVISWikiDraftReader: View {
    let item: JARVISWikiDraft
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(item.body).font(.callout).textSelection(.enabled)
                    if !item.sources.isEmpty {
                        Text("출처").font(.headline)
                        ForEach(Array(item.sources.enumerated()), id: \.offset) { i, s in
                            Text("\(i + 1). " + s).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if let bundle = item.bundle {
                        if !bundle.caption.isEmpty {
                            Text("인스타 캡션").font(.headline)
                            Text(bundle.caption).font(.caption).textSelection(.enabled)
                        }
                        if !bundle.threadText.isEmpty {
                            Text("Threads 글 (06:00)").font(.headline)
                            Text(bundle.threadText).font(.caption).textSelection(.enabled)
                        }
                    }
                }
                .padding()
            }
            .navigationTitle(item.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("닫기") { dismiss() } } }
        }
    }
}

/// 위키 글과 함께 승인되는 인스타 캐러셀 + Threads 글 (Mac JarvisWikiApprovals.bundlePayload)
struct JARVISWikiBundle: Decodable {
    let runID: String
    let status: String
    let caption: String
    let threadText: String
    let visualChecked: Bool
    let slideCount: Int
    let previews: [String]
}

struct JARVISWikiDraft: Decodable, Identifiable {
    var id: String { slug }
    let slug: String
    let title: String
    let summary: String
    let domain: String
    let body: String
    let sources: [String]
    let claimCount: Int
    let words: Int
    let digest: String
    let status: String
    let url: String?
    let image: String?
    let bundle: JARVISWikiBundle?
    /// 승인된 묶음의 발행일 (yyyyMMdd)
    let publishDay: String?
    /// 제작 실패 이유와 단계(draft|verify)
    let failure: String?
    let failedStep: String?
    /// 맥에서 마지막으로 바뀐 시각 (ISO8601). 이전 맥 빌드에서는 없음.
    let updatedAt: String?
    /// 2026-12-08 맥에 기록된 보류 (발행 안 함 · 목록에 남음)
    let held: Bool?

    /// 날짜별 승인 보기에서 이 묶음이 속한 날 (서울). 마지막으로 만들어지거나 바뀐 날.
    var approvalDay: String { JARVISApprovalDates.day(updatedAt) }

    var statusLabel: String {
        switch status {
        case "ready": "승인 대기"
        case "approved": "승인됨 · 00:00 발행 예정"
        case "publishing": "발행 중"
        case "published": "발행됨"
        case "rejected": "보류"
        case "failed": "발행 실패"
        case "test": "시험 실행 · 승인 불가"
        case "makeFailed": "제작 실패 · 다시 할까요?"
        case "retrying": "다시 만드는 중"
        default: "준비 중"
        }
    }
    var statusColor: Color {
        switch status {
        case "ready": JARVISPalette.gold
        case "approved", "published": .green
        case "failed", "makeFailed": .red
        case "retrying": .orange
        default: JARVISPalette.muted
        }
    }
}

struct JARVISWikiReply: Decodable {
    let items: [JARVISWikiDraft]
    let message: String?
    /// 01:00에 쓸 순서의 다음 주제 (Mac build 278+). 이전 맥 빌드에서는 없음.
    let nextTopics: [JARVISWikiNextTopic]?
}

/// 다음 위키 주제 후보 (Mac JarvisWikiApprovals.nextTopicsPayload). 02:00 Claude가 그날 글에서 3개씩 제안한다.
struct JARVISWikiNextTopic: Decodable, Identifiable {
    var id: String { title }
    let title: String
    let note: String
    let domain: String
    let pinned: Bool
    let fromTitle: String?
}

struct JARVISLearningCandidate: Decodable, Identifiable {
    let id: Int
    let category: String
    let content: String
    let source: String
}

struct JARVISRouteProposal: Decodable, Identifiable {
    let id: Int
    let phrase: String
    let skill: String
    let action: String
}

struct JARVISLearningReply: Decodable {
    let pending: [JARVISLearningCandidate]
    let approvedCount: Int
    let routes: [JARVISRouteProposal]?
}

/// Project metadata and owner-only staged article previews.
struct JARVISProjectSnapshot: Decodable {
    let checkedAt: String
    let day: String
    let planned: Int?
    let starts: Int
    let limit: Int
    let dailyStagedCount: Int?
    let repairStarts: Int?
    let repairLimit: Int?
    let nightReason: String?
    let nightStaged: String?
    let latestTitle: String?
    let latestCode: String?
    let latestState: String?
    let reviewRecorded: Bool?
    let reviews: [JARVISReviewArticle]?
    /// 2026-12-08: 수집실 라디오 후보·블로그 재료 (승인 없이 제목만)
    let collectLanes: [String: [JARVISLaneItem]]?
    /// 2026-12-09: 이디스 오류함 — 이디스가 못 푼 것(DECHIVE 몫) + 다시 하는 중 + 혼자 푼 것
    let errorBox: [JARVISErrorItem]?
}

struct JARVISErrorItem: Decodable, Identifiable {
    let id: String
    let area: String
    let key: String
    let title: String
    let state: String       // escalated · fixing · retrying · resolved
    let kind: String        // transient · content
    let reason: String
    let attempts: Int
    let fixes: Int
    let next: String
    let steps: [String]
    var label: String {
        switch state {
        case "escalated": "직접 보셔야 해요"
        case "fixing": "이디스가 고치는 중"
        case "retrying": next.count >= 16 ? "자동으로 다시 · \(next.dropFirst(11).prefix(5))" : "자동으로 다시 하는 중"
        default: "혼자 해결"
        }
    }
    var kindLabel: String { kind == "transient" ? "일시적인 오류" : "글 내용 오류" }
}

struct JARVISLaneItem: Decodable, Identifiable {
    let title: String
    let at: String?
    let check: Bool?
    var id: String { title }
}

struct JARVISReviewArticle: Decodable, Identifiable {
    let slug: String
    let rev: String
    let title: String
    let article: String
    let assets: [String: String]
    let checkedAt: String
    let topicNumber: Int?
    let topicCode: String?
    let kind: String?
    /// 2026-12-08 맥에 기록된 보류 (발행 안 함 · 목록에 남음)
    let held: Bool?
    var id: String { slug + ":" + rev }
    /// 2026-12-04: AI Update 초안은 목차 순서와 상관없이 바로 발행할 수 있다
    var isAIUpdate: Bool { kind == "aiUpdate" }
    var numberedTitle: String {
        guard let topicNumber else { return title }
        return String(format: "%03d", topicNumber) + " · " + title
    }

    func imageURL(_ name: String) -> URL? {
        guard let ref = assets[name],
              ref.range(of: "^image-[a-f0-9]+-[0-9]+x[0-9]+-png$", options: .regularExpression) != nil else { return nil }
        let file = String(ref.dropFirst(6).dropLast(4)) + ".png"
        return URL(string: "https://cdn.sanity.io/images/5e2ms6sb/production/" + file)
    }

}

struct JARVISMobileProjectsView: View {
    struct Article: Decodable, Identifiable {
        let title: String
        let slug: String
        var id: String { slug }
    }
    struct Reply: Decodable { let result: [Article] }

    /// 공개 CMS에 발행된 Knowledge slug (승인 탭 날짜별 보기에서 이미 발행된 원고를 빼는 데 쓴다)
    static func publishedSlugs() async -> Set<String>? {
        var url = URLComponents(string: "https://5e2ms6sb.api.sanity.io/v2026-09-16/data/query/production")!
        url.queryItems = [
            URLQueryItem(name: "query", value: #"*[_type=="knowledge" && status=="published" && humanVerified==true && defined(slug.current)]{title,"slug":slug.current}"#),
            URLQueryItem(name: "perspective", value: "published")
        ]
        var request = URLRequest(url: url.url!)
        request.timeoutInterval = 12
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let result = try? JSONDecoder().decode(Reply.self, from: data).result else { return nil }
        return Set(result.map(\.slug))
    }

    @ObservedObject var nearby: JARVISMobileNearbyCalendar
    @State private var articles: [Article]?
    @State private var checkedAt: Date?
    @State private var publicError: String?
    @State private var loading = false
    @State private var showingPairing = false
    @State private var showingArticles = false
    @State private var selectedReview: JARVISReviewArticle?
    @State private var confirmingPublication = false

    private var pendingReviews: [JARVISReviewArticle] {
        guard let articles, publicError == nil else { return [] }
        return (nearby.projectSnapshot?.reviews ?? [])
            .filter { review in !articles.contains { $0.slug == review.slug } }
            .sorted { ($0.topicNumber ?? Int.max, $0.slug) < ($1.topicNumber ?? Int.max, $1.slug) }
    }

    private func isFirstReview(_ review: JARVISReviewArticle) -> Bool {
        if review.isAIUpdate || review.topicNumber == nil { return true }   // 2026-12-08 새 Knowledge는 글마다 따로
        return review.topicNumber != nil && pendingReviews.first { !$0.isAIUpdate }?.id == review.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("DECHIVE Knowledge").font(.system(size: 20, weight: .semibold))
                Spacer()
                Button { Task { await refresh() } } label: {
                    Image(systemName: "arrow.clockwise").foregroundStyle(JARVISPalette.gold)
                }
                .disabled(loading)
                .accessibilityLabel("프로젝트 새로고침")
            }
            VStack(alignment: .leading, spacing: 12) {
                Text("실제 공개 발행").font(.subheadline).foregroundStyle(JARVISPalette.muted)
                Text(articles.map { "\($0.count)편" } ?? "—")
                    .font(.system(size: 36, weight: .semibold, design: .monospaced))
                    .foregroundStyle(JARVISPalette.gold)
                if let checkedAt {
                    Text("공개 CMS 확인 · " + checkedAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption).foregroundStyle(JARVISPalette.muted)
                }
                if loading { ProgressView().tint(JARVISPalette.gold) }
                if let publicError { Text(publicError).font(.caption).foregroundStyle(.orange) }
                if let articles {
                    DisclosureGroup("공개 글 목록", isExpanded: $showingArticles) {
                        ForEach(articles) { article in
                            Text(article.title).font(.subheadline)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 5)
                        }
                    }
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(JARVISPalette.panel, in: RoundedRectangle(cornerRadius: 15))

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Mac 작업 현황").font(.headline)
                    Spacer()
                    Button { showingPairing = true } label: {
                        Image(systemName: "link").foregroundStyle(JARVISPalette.gold)
                    }
                    .accessibilityLabel("Mac 보안 연결")
                }
                Text(nearby.connectionSummary).font(.caption).foregroundStyle(JARVISPalette.gold)
                Text(nearby.projectStatus)
                    .font(.caption).foregroundStyle(JARVISPalette.muted)
                if let snapshot = nearby.projectSnapshot {
                    Text("기록 확인 " + (ISO8601DateFormatter().date(from: snapshot.checkedAt)
                        .map { $0.formatted(date: .abbreviated, time: .standard) } ?? snapshot.checkedAt))
                        .font(.caption).foregroundStyle(JARVISPalette.muted)
                    if let planned = snapshot.planned { Text("전체 집필 계획  \(planned)개 주제") }
                    Divider()
                    VStack(alignment: .leading, spacing: 7) {
                        Text("일일 집필 현황").font(.headline)
                        Text(snapshot.day + " · 한국 시간").font(.caption)
                            .foregroundStyle(JARVISPalette.muted)
                        HStack {
                            Text(snapshot.repairStarts == nil ? "기존 실행 (복구 포함)" : "신규 집필 시작")
                            Spacer()
                            Text("\(snapshot.starts) / \(snapshot.limit)회")
                                .font(.system(.title3, design: .monospaced).weight(.semibold))
                                .foregroundStyle(JARVISPalette.gold)
                        }
                        if let done = snapshot.dailyStagedCount {
                            HStack {
                                Text("오늘 검토 등록")
                                Spacer()
                                Text("\(done) / \(snapshot.limit)편").foregroundStyle(JARVISPalette.gold)
                            }
                        }
                        if let repairs = snapshot.repairStarts, let repairLimit = snapshot.repairLimit {
                            HStack {
                                Text("복구 작업")
                                Spacer()
                                Text("\(repairs) / \(repairLimit)회")
                            }
                        }
                        Text(snapshot.starts == 0
                             ? "해당 날짜 신규 집필 시작 기록 없음"
                             : "실행 횟수 · 검토 등록 및 공개 발행과 별개")
                            .font(.caption).foregroundStyle(JARVISPalette.muted)
                        if let reason = snapshot.nightReason { Text("야간 작업 종료: " + reason) }
                        if let staged = snapshot.nightStaged, !staged.isEmpty {
                            Text("검토 등록 기록: " + staged)
                        }
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 7) {
                        Text("최근 작업 기록").font(.headline)
                        Text("이전 작업도 포함 · 다음 집필 예정 주제가 아님")
                            .font(.caption).foregroundStyle(JARVISPalette.muted)
                        if let title = snapshot.latestTitle {
                            Text(title).font(.subheadline.weight(.semibold))
                            let matchingReviews = (snapshot.reviews ?? []).filter { $0.title == title }
                            if let articles, matchingReviews.count == 1,
                               articles.contains(where: { $0.slug == matchingReviews[0].slug }) {
                                Text("공개 CMS 발행 확인").foregroundStyle(JARVISPalette.gold)
                            } else if snapshot.reviewRecorded == true {
                                Text("검토 등록 기록 있음 · 공개 발행과 별개")
                                    .foregroundStyle(JARVISPalette.gold)
                            } else if let state = snapshot.latestState {
                                Text(["running":"집필 중 기록", "artifactsReady":"산출물 생성 완료 기록", "failed":"실패 기록", "incomplete":"미완료 기록", "cancelled":"중단 기록"][state] ?? "상태 확인 필요")
                            }
                        } else {
                            Text("최근 작업 기록 없음").font(.caption)
                                .foregroundStyle(JARVISPalette.muted)
                        }
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 5) {
                        Text("다음 집필 주제").font(.headline)
                        Text("자동화가 실제 CMS를 대조해 선정합니다. 확정된 주제는 아직 별도로 제공되지 않습니다.")
                            .font(.caption).foregroundStyle(JARVISPalette.muted)
                    }
                } else {
                    Text("집필·검토 기록은 기존 12자리 보안 연결 후 확인할 수 있어요.")
                        .font(.subheadline).foregroundStyle(JARVISPalette.muted)
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(JARVISPalette.panel, in: RoundedRectangle(cornerRadius: 15))
            if let message = nearby.publishStatus {
                Text(message).font(.subheadline).foregroundStyle(JARVISPalette.gold)
            }
            if nearby.publishing { ProgressView("발행 처리 중").tint(JARVISPalette.gold) }
            if articles != nil, publicError == nil, nearby.projectSnapshot?.reviews != nil {
                let pending = pendingReviews
                if !pending.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("발행 대기 · \(pending.count)편").font(.headline)
                        Text("목차 순서대로 발행합니다. 뒤 원고는 먼저 읽을 수 있지만 발행은 앞 원고 완료 후 가능합니다.")
                            .font(.caption).foregroundStyle(JARVISPalette.muted)
                        ForEach(Array(pending.enumerated()), id: \.element.id) { index, review in
                            VStack(alignment: .leading, spacing: 8) {
                                Text("발행 대기 순서 \(index + 1) / \(pending.count)")
                                    .font(.caption.weight(.semibold)).foregroundStyle(JARVISPalette.gold)
                                Text(review.numberedTitle).font(.subheadline)
                                Text(isFirstReview(review) ? "다음 발행 대상" : "앞 원고 발행 대기")
                                    .font(.caption).foregroundStyle(JARVISPalette.muted)
                                Button(isFirstReview(review) ? "원고 확인 및 발행" : "원고 미리보기") { selectedReview = review }
                                    .buttonStyle(.borderedProminent)
                                    .tint(JARVISPalette.gold)
                                    .foregroundStyle(JARVISPalette.black)
                                    .disabled((!nearby.connected && !nearby.remoteProjectVerified) || nearby.publishing)
                            }
                        }
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    .background(JARVISPalette.panel, in: RoundedRectangle(cornerRadius: 15))
                }
            }
            Text("잠금화면 발행 알림 · APNs 연결 전")
                .font(.caption).foregroundStyle(JARVISPalette.muted)
        }
        .sheet(isPresented: $showingPairing) { JARVISCalendarPairingView(nearby: nearby) }
        .sheet(item: $selectedReview) { review in
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(review.numberedTitle).font(.title2.bold())
                        if let index = pendingReviews.firstIndex(where: { $0.id == review.id }) {
                            Text("발행 대기 순서 \(index + 1) / \(pendingReviews.count)")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(JARVISPalette.gold)
                        }
                        if !isFirstReview(review) {
                            Text("앞선 목차 원고의 발행을 먼저 완료하세요.")
                                .font(.caption).foregroundStyle(JARVISPalette.muted)
                        }
                        ForEach(["cover.png","body-01.png"], id: \.self) { name in
                            if let url = review.imageURL(name) {
                                AsyncImage(url: url) { phase in
                                    if let image = phase.image { image.resizable().scaledToFit() }
                                    else if phase.error != nil { Text("이미지 조회 실패: " + name) }
                                    else { ProgressView() }
                                }
                            }
                        }
                        Text(review.article).font(.body).textSelection(.enabled)
                    }.padding()
                }
                .navigationTitle("발행 검토")
                .navigationBarTitleDisplayMode(.inline)
                .safeAreaInset(edge: .bottom) {
                    Button("내용 확인 완료 · 발행") {
                        confirmingPublication = true
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(JARVISPalette.gold)
                    .foregroundStyle(JARVISPalette.black)
                    .disabled(!nearby.canPublish || !isFirstReview(review))
                    .confirmationDialog("실제 사이트에 공개하시겠습니까?", isPresented: $confirmingPublication, titleVisibility: .visible) {
                        Button("공개 발행 승인") {
                            guard isFirstReview(review) else { return }
                            nearby.publish(review)
                            selectedReview = nil
                        }
                        Button("취소", role: .cancel) {}
                    } message: {
                        Text(review.numberedTitle + "\n목차 순서와 검토한 원고 버전을 다시 확인한 후 공개합니다.")
                    }
                    .padding()
                }
                .toolbar { ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { selectedReview = nil }
                }}
            }
        }
        .onChange(of: nearby.publishRevision) { _, _ in Task { await refresh() } }
        .task { await refresh() }
    }

    @MainActor
    private func refresh() async {
        nearby.refreshProjects()
        guard !loading else { return }
        loading = true
        defer { loading = false }
        var url = URLComponents(string: "https://5e2ms6sb.api.sanity.io/v2026-09-16/data/query/production")!
        url.queryItems = [
            URLQueryItem(name: "query", value: #"*[_type=="knowledge" && status=="published" && humanVerified==true && defined(slug.current)]{title,"slug":slug.current}"#),
            URLQueryItem(name: "perspective", value: "published")
        ]
        do {
            var request = URLRequest(url: url.url!)
            request.timeoutInterval = 12
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let result = try JSONDecoder().decode(Reply.self, from: data).result
            guard Set(result.map(\.slug)).count == result.count else { throw CocoaError(.fileReadCorruptFile) }
            articles = result.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            checkedAt = Date()
            publicError = nil
        } catch {
            if !Task.isCancelled { publicError = articles == nil ? "공개 현황 조회 실패" : "갱신 실패 · 마지막 확인값 표시" }
        }
    }
}
