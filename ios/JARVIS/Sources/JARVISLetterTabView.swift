import SwiftUI

// MARK: 레터 데이터 (Mac JarvisLetterRemote.swift 의 "letterSnapshot" 응답 · 읽기 전용)

struct JARVISLetterSnapshot: Codable {
    var checkedAt: String?
    var big: String?
    var sub: String?
    var say: String?
    var next: String?
    var metrics: [[String]]?
    var rows: [[String]]?
    var detail: Detail?

    struct Detail: Codable {
        /// [이름, 값, 단위, tone]
        var kpis: [[String]]?
        /// [가린 이메일, 가입일] — 전체 주소는 맥에도 폰에도 오지 않는다
        var subscribers: [[String]]?
        /// [제목, 승인일 yyyy-MM-dd, 분류]
        var articles: [[String]]?
        /// [아이콘, 이름, 하는 일, 언제, 메모, 상태 done·run·fail·idle·wait]
        var flow: [[String]]?
        var todayCount: Int?
        var today: String?
        var editState: String?
        var when: String?
    }
}

// MARK: 초안·구독자 (Mac JarvisLetterPhone.swift 의 "letterRequest" → "letterReply")

struct JARVISLetterDraft: Codable, Identifiable, Equatable {
    /// article · briefs
    var type: String
    var date: String
    var slug: String
    var title: String
    /// pending(승인 대기) · held(보류) · approved(게시됨)
    var status: String
    var summary: String?
    var category: String?
    var photos: Int?
    var digest: String
    /// 대표 사진 축소본 (JPEG base64)
    var cover: String?
    /// 짧은 소식: [제목, 요약, 출처, 링크, 분야]
    var briefs: [[String]]?
    var id: String { date + "/" + slug }
}

struct JARVISLetterPreview: Codable, Equatable {
    var date: String
    var slug: String
    var title: String
    var summary: String?
    var category: String?
    /// [종류 h·p·img·li·ol·quote·table·src, 글, (사진 base64)]
    var blocks: [[String]]
    var digest: String?
}

struct JARVISLetterReply: Codable {
    var action: String?
    var message: String?
    var note: String?
    var items: [JARVISLetterDraft]?
    var preview: JARVISLetterPreview?
    /// [id, 전체 이메일, 가입일]
    var subscribers: [[String]]?
    var active: Int?
    var subscribersError: String?
    var engagement: [JARVISLetterEngagement]?
    var engagementError: String?
}

/// 호별 메일 반응 (LETTER api/letter-engagement → 맥이 기사 제목을 붙여 줌). 숫자만, 이메일 없음.
struct JARVISLetterEngagement: Codable, Equatable, Identifiable {
    struct Article: Codable, Equatable { var article: String; var title: String?; var readers: Int }
    struct Reactions: Codable, Equatable { var good: Int; var meh: Int }
    var issue: String
    var sent: Int
    var readersClicked: Int
    var clicks: Int
    var clickRate: Int?
    var articles: [Article]
    var reactions: Reactions
    var id: String { issue }

    /// "2026-12-1" → "12월 제1호"
    var label: String {
        let p = issue.split(separator: "-")
        guard p.count == 3, let m = Int(p[1]), let n = Int(p[2]) else { return issue }
        return "\(m)월 제\(n)호"
    }
}

enum JARVISLetterEngagementStore {
    struct Saved: Codable { var items: [JARVISLetterEngagement]; var savedAt: Date }
    private static let key = "letter.engagement.v1"
    static func load() -> Saved? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
    }
    static func save(_ items: [JARVISLetterEngagement]) {
        if let data = try? JSONEncoder().encode(Saved(items: items, savedAt: Date())) { UserDefaults.standard.set(data, forKey: key) }
    }
}

/// 마지막으로 받은 레터 현황은 폰에 남겨 둔다 → 맥과 연결이 끊겨도 레터 탭을 볼 수 있다.
struct JARVISLetterCache: Codable {
    var snapshot: JARVISLetterSnapshot
    var receivedAt: Date
    private static let key = "eidis.letter.cache.v1"
    static func load() -> JARVISLetterCache? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }
    static func save(_ snapshot: JARVISLetterSnapshot, at date: Date) {
        if let data = try? JSONEncoder().encode(JARVISLetterCache(snapshot: snapshot, receivedAt: date)) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

/// 2026-12-04: 초안 목록과 미리보기(사진 포함)를 폰에 저장 → 맥이 꺼져 있어도 보고 승인한다.
/// 미리보기는 버전(digest)째 저장하고, 결정이 끝난 기사 것은 지운다. 파일 보호: 처음 잠금 해제 뒤에만 읽힘.
enum JARVISLetterDraftStore {
    struct Saved: Codable { var items: [JARVISLetterDraft]; var savedAt: Date }

    static func load() -> Saved? {
        JARVISReplyCache.load("letter-drafts").flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
    }
    static func save(_ items: [JARVISLetterDraft]) {
        if let data = try? JSONEncoder().encode(Saved(items: items, savedAt: Date())) {
            JARVISReplyCache.save(data, as: "letter-drafts")
        }
    }

    private static func name(date: String, slug: String) -> String { "letter-preview-\(date)-\(slug)" }

    static func savePreview(_ preview: JARVISLetterPreview) {
        if let data = try? JSONEncoder().encode(preview) {
            JARVISReplyCache.save(data, as: name(date: preview.date, slug: preview.slug))
        }
    }
    /// 같은 버전만 (anyVersion이면 예전 버전도)
    static func preview(for draft: JARVISLetterDraft, anyVersion: Bool = false) -> JARVISLetterPreview? {
        guard let data = JARVISReplyCache.load(name(date: draft.date, slug: draft.slug)),
              let p = try? JSONDecoder().decode(JARVISLetterPreview.self, from: data) else { return nil }
        return anyVersion || p.digest == draft.digest ? p : nil
    }
    /// 결정할 것이 남은 기사의 미리보기만 남긴다.
    static func prune(keeping open: [JARVISLetterDraft]) {
        let keep = Set(open.map { name(date: $0.date, slug: $0.slug) + ".json" }.map { "eidis-reply-" + $0 })
        let dir = JARVISReplyCache.url("x").deletingLastPathComponent()
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        for f in files where f.hasPrefix("eidis-reply-letter-preview-") && !keep.contains(f) {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(f))
        }
    }
}

// MARK: 레터 탭

/// 2026-12-03 DECHIVE: "일정 옆에 letter". 맥 레터 보드와 같은 숫자 — 구독자, 오늘 자동 편집 흐름, 승인 기사.
/// + 초안마다 미리보기·승인·보류 (승인한 것만 사이트에 게시), 구독자 전체 이메일과 해지.
/// 발송은 여기서 하지 않는다 (발행호·발송은 DECHIVE가 직접).
struct JARVISLetterTabView: View {
    @ObservedObject var nearby: JARVISMobileNearbyCalendar
    @State private var showSubscribers = false
    @State private var confirmApprove: JARVISLetterDraft?
    @State private var confirmUnsubscribe: [String]?
    @State private var openBriefs: String?

    private var snap: JARVISLetterSnapshot? { nearby.letterSnapshot }
    private var detail: JARVISLetterSnapshot.Detail? { snap?.detail }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                Spacer()
                Button { nearby.refreshLetter() } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 40, height: 40)
                        .rotationEffect(.degrees(nearby.letterLoading ? 360 : 0))
                        .animation(nearby.letterLoading ? .linear(duration: 1).repeatForever(autoreverses: false) : .default,
                                   value: nearby.letterLoading)
                }
                .foregroundStyle(JARVISPalette.white)
                .disabled(nearby.letterLoading)
                .accessibilityLabel("레터 현황 다시 받기")
                if let url = URL(string: "https://letter.dechive.app") {
                    Link(destination: url) {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(JARVISPalette.black)
                            .frame(width: 40, height: 40)
                            .background(JARVISPalette.gold, in: Circle())
                    }
                    .accessibilityLabel("letter.dechive.app 열기")
                }
            }
            Text(nearby.letterStatus)
                .font(.system(size: 11))
                .foregroundStyle(JARVISPalette.muted)

            if let message = nearby.letterMessage { messageBanner(message) }

            if let snap {
                hero(snap)
                if let kpis = detail?.kpis, !kpis.isEmpty { kpiRow(kpis) }
                draftsCard
                engagementCard
                subscribersCard
                if let flow = detail?.flow, !flow.isEmpty { flowCard(flow) }
                if let articles = detail?.articles, !articles.isEmpty { articlesCard(articles) }
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "envelope.open")
                        .font(.system(size: 36, weight: .ultraLight))
                        .foregroundStyle(JARVISPalette.gold)
                    Text("맥북이 연결되면 레터 현황을 받아올게요.")
                        .font(.system(size: 13))
                        .foregroundStyle(JARVISPalette.white.opacity(0.85))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
                .letterCard()
            }
            if snap == nil {
                draftsCard
                engagementCard
                subscribersCard
            }
        }
        .onAppear {
            // 1분 안에 받은 게 있으면 그대로 쓴다 (맥도 60초 캐시)
            if nearby.letterReceivedAt.map({ Date().timeIntervalSince($0) > 60 }) ?? true { nearby.refreshLetter() }
            nearby.refreshLetterDrafts()
            nearby.refreshLetterEngagement()
        }
        .confirmationDialog("이 초안을 사이트에 게시할까요?", isPresented: Binding(
            get: { confirmApprove != nil }, set: { if !$0 { confirmApprove = nil } }), titleVisibility: .visible,
            presenting: confirmApprove) { draft in
            Button("승인하고 게시") { nearby.decideLetter(draft, approve: true) }
            Button("취소", role: .cancel) { }
        } message: { draft in
            Text(draft.type == "briefs" ? "\(draft.date) \(draft.title)이 letter.dechive.app/briefs 에 올라가요."
                 : "'\(draft.title)'이 letter.dechive.app 에 올라가요.")
        }
        .confirmationDialog("구독을 해지할까요?", isPresented: Binding(
            get: { confirmUnsubscribe != nil }, set: { if !$0 { confirmUnsubscribe = nil } }), titleVisibility: .visible,
            presenting: confirmUnsubscribe) { row in
            Button("\(row[safe: 1] ?? "") 해지", role: .destructive) {
                nearby.unsubscribeLetter(id: row[safe: 0] ?? "", email: row[safe: 1] ?? "")
            }
            Button("취소", role: .cancel) { }
        } message: { _ in
            Text("이 주소로 더 이상 레터를 보내지 않아요. 기록은 지우지 않고 해지 상태로 남겨요.")
        }
        .fullScreenCover(isPresented: Binding(
            get: { nearby.letterPreview != nil }, set: { if !$0 { nearby.closeLetterPreview() } })) {
            if let preview = nearby.letterPreview {
                JARVISLetterPreviewView(preview: preview,
                                        draft: nearby.letterDrafts.first { $0.date == preview.date && $0.slug == preview.slug },
                                        nearby: nearby,
                                        onApprove: { draft in nearby.closeLetterPreview(); confirmApprove = draft })
            }
        }
    }

    private func messageBanner(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: nearby.letterActing != nil ? "hourglass" : "info.circle")
                .font(.system(size: 13)).foregroundStyle(JARVISPalette.gold)
            Text(text).font(.system(size: 12)).foregroundStyle(JARVISPalette.white).frame(maxWidth: .infinity, alignment: .leading)
            if nearby.letterActing == nil {
                Button { nearby.letterMessage = nil } label: {
                    Image(systemName: "xmark").font(.system(size: 11)).foregroundStyle(JARVISPalette.muted)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .letterCard(radius: 13)
    }

    // MARK: 초안 승인

    private var draftsCard: some View {
        let pending = nearby.letterDrafts.filter { $0.status != "approved" }
        let done = nearby.letterDrafts.filter { $0.status == "approved" }.prefix(4)
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("초안 승인").font(.system(size: 12, weight: .semibold)).foregroundStyle(JARVISPalette.white.opacity(0.75))
                let waiting = pending.filter { $0.status == "pending" }.count
                if waiting > 0 {
                    Text("\(waiting)건 대기").font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(JARVISPalette.black)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(JARVISPalette.gold, in: Capsule())
                }
                Spacer()
                Button { nearby.refreshLetterDrafts() } label: {
                    if nearby.letterDraftsLoading { ProgressView().controlSize(.small).tint(JARVISPalette.white) }
                    else { Image(systemName: "arrow.clockwise").font(.system(size: 12)) }
                }
                .foregroundStyle(JARVISPalette.muted)
                .buttonStyle(.plain)
                .accessibilityLabel("초안 다시 받기")
            }
            .padding(.bottom, 8)
            if let note = nearby.letterDraftNote {
                Text(note).font(.system(size: 11)).foregroundStyle(JARVISPalette.muted).padding(.bottom, 8)
            }
            if pending.isEmpty {
                Text(nearby.letterDraftsLoading ? "초안을 불러오는 중…" : "승인할 초안이 없어요. 매일 아침 자동 편집이 끝나면 여기로 와요.")
                    .font(.system(size: 12)).foregroundStyle(JARVISPalette.white.opacity(0.7))
                    .padding(.vertical, 6)
            }
            ForEach(Array(pending.enumerated()), id: \.element.id) { index, draft in
                draftRow(draft)
                if index < pending.count - 1 { Divider().overlay(Color.white.opacity(0.08)) }
            }
            if !done.isEmpty {
                Text("최근 게시").font(.system(size: 10, weight: .semibold)).foregroundStyle(JARVISPalette.muted)
                    .padding(.top, 12).padding(.bottom, 4)
                ForEach(Array(done), id: \.id) { d in
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 11))
                            .foregroundStyle(Color(red: 0.59, green: 0.89, blue: 0.67))
                        Text(shortDate(d.date)).font(.system(size: 10, design: .monospaced)).foregroundStyle(JARVISPalette.muted)
                        Text(d.title).font(.system(size: 12)).foregroundStyle(JARVISPalette.white.opacity(0.75)).lineLimit(1)
                    }
                    .padding(.vertical, 3)
                }
            }
        }
        .padding(16)
        .letterCard()
    }

    private func draftRow(_ draft: JARVISLetterDraft) -> some View {
        let acting = nearby.letterActing == draft.slug
        let busy = nearby.letterActing != nil
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                if let cover = draft.cover, let data = Data(base64Encoded: cover), let image = UIImage(data: data) {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: 74, height: 74).clipShape(RoundedRectangle(cornerRadius: 10))
                } else {
                    RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)).frame(width: 74, height: 74)
                        .overlay(Image(systemName: draft.type == "briefs" ? "list.bullet.rectangle" : "doc.text")
                            .font(.system(size: 20, weight: .light)).foregroundStyle(JARVISPalette.gold))
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(shortDate(draft.date)).font(.system(size: 10, design: .monospaced)).foregroundStyle(JARVISPalette.muted)
                        if let c = draft.category, !c.isEmpty, draft.type != "briefs" {
                            Text(c).font(.system(size: 9, weight: .semibold)).foregroundStyle(JARVISPalette.gold).lineLimit(1)
                        }
                        if draft.status == "held" {
                            Text("보류").font(.system(size: 9, weight: .semibold)).foregroundStyle(JARVISPalette.black)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(JARVISPalette.muted, in: Capsule())
                        }
                    }
                    Text(draft.title).font(.system(size: 14, weight: .semibold)).lineLimit(3)
                    if let summary = draft.summary, !summary.isEmpty {
                        Text(summary).font(.system(size: 11)).foregroundStyle(JARVISPalette.white.opacity(0.7)).lineLimit(3)
                    }
                    if let photos = draft.photos, draft.type == "article" {
                        Text("사진 \(photos)장").font(.system(size: 10)).foregroundStyle(JARVISPalette.muted)
                    }
                }
            }
            if draft.type == "briefs", openBriefs == draft.id, let rows = draft.briefs {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, b in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(b[safe: 0] ?? "").font(.system(size: 12, weight: .semibold))
                            Text(b[safe: 1] ?? "").font(.system(size: 11)).foregroundStyle(JARVISPalette.white.opacity(0.75))
                            if let link = b[safe: 3], let url = URL(string: link) {
                                Link(b[safe: 2].map { "\($0) 원문" } ?? "원문", destination: url)
                                    .font(.system(size: 10)).foregroundStyle(JARVISPalette.gold)
                            }
                        }
                    }
                }
                .padding(12)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            }
            HStack(spacing: 8) {
                Button {
                    if draft.type == "briefs" {
                        withAnimation(.easeInOut(duration: 0.2)) { openBriefs = openBriefs == draft.id ? nil : draft.id }
                    } else { nearby.loadLetterPreview(draft) }
                } label: {
                    HStack(spacing: 5) {
                        if nearby.letterPreviewLoading == draft.slug { ProgressView().controlSize(.mini).tint(JARVISPalette.white) }
                        else { Image(systemName: draft.type == "briefs" ? (openBriefs == draft.id ? "chevron.up" : "list.bullet") : "eye") }
                        Text(draft.type == "briefs" ? (openBriefs == draft.id ? "접기" : "전체 보기") : "미리보기")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(LetterButton(kind: .plain))
                .disabled(nearby.letterPreviewLoading != nil)
                if draft.status == "pending" {
                    Button { nearby.decideLetter(draft, approve: false) } label: {
                        Label("보류", systemImage: "pause").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(LetterButton(kind: .plain))
                    .disabled(busy)
                }
                Button { confirmApprove = draft } label: {
                    HStack(spacing: 5) {
                        if acting { ProgressView().controlSize(.mini).tint(JARVISPalette.black) }
                        else { Image(systemName: "checkmark") }
                        Text(acting ? "처리 중" : "승인")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(LetterButton(kind: .gold))
                .disabled(busy)
            }
        }
        .padding(.vertical, 12)
        .opacity(draft.status == "held" ? 0.8 : 1)
    }

    private func hero(_ s: JARVISLetterSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("DECHIVE LETTER")
                .font(.system(size: 11, weight: .semibold))
                .tracking(1.6)
                .opacity(0.75)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(s.big ?? "–")
                    .font(.system(size: 54, weight: .light, design: .rounded))
                Text(s.sub ?? "")
                    .font(.system(size: 14))
                    .opacity(0.88)
            }
            if let say = s.say, !say.isEmpty, say != s.sub {
                Text(say).font(.system(size: 13)).opacity(0.85)
            }
            if let next = s.next, !next.isEmpty {
                (Text("다음 → ").foregroundStyle(JARVISPalette.white.opacity(0.6)) + Text(next).fontWeight(.semibold))
                    .font(.system(size: 13))
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .letterCard()
    }

    private func kpiRow(_ kpis: [[String]]) -> some View {
        HStack(spacing: 8) {
            ForEach(Array(kpis.enumerated()), id: \.offset) { _, k in
                VStack(spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 1) {
                        Text(k[safe: 1] ?? "–").font(.system(size: 19, weight: .medium, design: .rounded))
                        Text(k[safe: 2] ?? "").font(.system(size: 10)).opacity(0.7)
                    }
                    .foregroundStyle(tone(k[safe: 3]))
                    Text(k[safe: 0] ?? "").font(.system(size: 10)).foregroundStyle(JARVISPalette.muted)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .letterCard(radius: 13)
            }
        }
    }

    private func flowCard(_ flow: [[String]]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionTitle("오늘 자동 편집", trailing: detail?.when.map { "\($0) 기준" })
            ForEach(Array(flow.enumerated()), id: \.offset) { index, step in
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(stateColor(step[safe: 5]).opacity(0.18)).frame(width: 30, height: 30)
                        Image(systemName: flowIcon(step[safe: 0]))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(stateColor(step[safe: 5]))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(step[safe: 1] ?? "").font(.system(size: 13, weight: .semibold))
                        Text([step[safe: 2], step[safe: 3]].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.system(size: 10)).foregroundStyle(JARVISPalette.muted).lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(stateLabel(step[safe: 5]))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(stateColor(step[safe: 5]))
                        if let note = step[safe: 4], !note.isEmpty {
                            Text(note).font(.system(size: 10)).foregroundStyle(JARVISPalette.white.opacity(0.7)).lineLimit(1)
                        }
                    }
                }
                .padding(.vertical, 8)
                if index < flow.count - 1 { Divider().overlay(Color.white.opacity(0.08)) }
            }
        }
        .padding(16)
        .letterCard()
    }

    private func articlesCard(_ articles: [[String]]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionTitle("승인 기사", trailing: detail?.todayCount.map { "오늘 \($0)편" })
            ForEach(Array(articles.prefix(8).enumerated()), id: \.offset) { index, a in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(shortDate(a[safe: 1]))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(a[safe: 1] == detail?.today ? JARVISPalette.gold : JARVISPalette.muted)
                        .frame(width: 38, alignment: .leading)
                    Text(a[safe: 0] ?? "").font(.system(size: 13)).lineLimit(2)
                    Spacer(minLength: 4)
                    if let c = a[safe: 2], !c.isEmpty {
                        Text(c).font(.system(size: 10)).foregroundStyle(JARVISPalette.muted).lineLimit(1)
                    }
                }
                .padding(.vertical, 8)
                if index < min(articles.count, 8) - 1 { Divider().overlay(Color.white.opacity(0.08)) }
            }
        }
        .padding(16)
        .letterCard()
    }

    // MARK: 메일 반응 (클릭 · 도움 됐어요/별로예요)

    private var engagementCard: some View {
        let items = nearby.letterEngagement ?? []
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("메일 반응").font(.system(size: 12, weight: .semibold)).foregroundStyle(JARVISPalette.white.opacity(0.75))
                Spacer()
                if nearby.letterEngagementLoading { ProgressView().controlSize(.small).tint(JARVISPalette.white) }
                else if let note = nearby.letterEngagementNote {
                    Text(note).font(.system(size: 10)).foregroundStyle(JARVISPalette.muted).lineLimit(1)
                }
            }
            .padding(.bottom, 8)
            if let latest = items.first(where: { $0.sent > 0 || $0.clicks > 0 }) ?? items.first {
                Text(latest.label).font(.system(size: 11)).foregroundStyle(JARVISPalette.gold)
                HStack(spacing: 8) {
                    engagementStat("보냄", "\(latest.sent)명")
                    engagementStat("누른 사람", latest.clickRate.map { "\(latest.readersClicked)명 · \($0)%" } ?? "\(latest.readersClicked)명")
                    engagementStat("도움 됐어요", "\(latest.reactions.good)")
                    engagementStat("별로예요", "\(latest.reactions.meh)")
                }
                .padding(.top, 8)
                if !latest.articles.isEmpty {
                    Text("많이 누른 기사").font(.system(size: 11)).foregroundStyle(JARVISPalette.muted).padding(.top, 14)
                    ForEach(Array(latest.articles.prefix(5).enumerated()), id: \.offset) { index, a in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text("\(index + 1)").font(.system(size: 11, design: .monospaced)).foregroundStyle(JARVISPalette.muted)
                                .frame(width: 14, alignment: .leading)
                            Text(a.title ?? a.article).font(.system(size: 13)).lineLimit(2)
                            Spacer(minLength: 4)
                            Text("\(a.readers)명").font(.system(size: 11)).foregroundStyle(JARVISPalette.white.opacity(0.85))
                        }
                        .padding(.vertical, 6)
                    }
                }
                if items.count > 1 {
                    Text("지난 호").font(.system(size: 11)).foregroundStyle(JARVISPalette.muted).padding(.top, 12)
                    ForEach(items.filter { $0.issue != latest.issue }.prefix(4)) { e in
                        HStack {
                            Text(e.label).font(.system(size: 12))
                            Spacer()
                            Text("\(e.readersClicked)/\(e.sent)명 · 좋아요 \(e.reactions.good) · 별로 \(e.reactions.meh)")
                                .font(.system(size: 11)).foregroundStyle(JARVISPalette.muted)
                        }
                        .padding(.top, 6)
                    }
                }
            } else if !nearby.letterEngagementLoading {
                Text("다음 호부터 누가 어떤 기사를 눌렀는지, 반응이 어땠는지 여기 쌓여요.")
                    .font(.system(size: 12)).foregroundStyle(JARVISPalette.muted)
            }
        }
        .padding(16)
        .letterCard()
    }

    private func engagementStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 10)).foregroundStyle(JARVISPalette.muted).lineLimit(1)
            Text(value).font(.system(size: 15, weight: .semibold)).foregroundStyle(JARVISPalette.white)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 구독자 (전체 이메일 · 해지)

    private var subscribersCard: some View {
        let rows = nearby.letterSubscriberRows
        let count = rows?.count ?? detail?.subscribers?.count
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.25)) { showSubscribers.toggle() }
                if showSubscribers, rows == nil { nearby.refreshLetterSubscribers() }
            } label: {
                HStack {
                    Text("구독자").font(.system(size: 12, weight: .semibold)).foregroundStyle(JARVISPalette.white.opacity(0.75))
                    if let count { Text("\(count)명").font(.system(size: 11)).foregroundStyle(JARVISPalette.muted) }
                    Spacer()
                    if nearby.letterSubscribersLoading { ProgressView().controlSize(.small).tint(JARVISPalette.white) }
                    Image(systemName: showSubscribers ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11)).foregroundStyle(JARVISPalette.muted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showSubscribers {
                if let rows {
                    if rows.isEmpty {
                        Text("아직 구독자가 없어요.").font(.system(size: 12)).foregroundStyle(JARVISPalette.muted).padding(.top, 10)
                    }
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row[safe: 1] ?? "").font(.system(size: 13, design: .monospaced))
                                    .textSelection(.enabled).lineLimit(1).minimumScaleFactor(0.7)
                                Text((row[safe: 2]).map { "\($0) 가입" } ?? "").font(.system(size: 10)).foregroundStyle(JARVISPalette.muted)
                            }
                            Spacer(minLength: 6)
                            Button {
                                confirmUnsubscribe = row
                            } label: {
                                if nearby.letterActing == row[safe: 0] { ProgressView().controlSize(.mini).tint(JARVISPalette.white) }
                                else { Text("해지") }
                            }
                            .buttonStyle(LetterButton(kind: .danger))
                            .disabled(nearby.letterActing != nil)
                        }
                        .padding(.top, 11)
                    }
                    Button { nearby.refreshLetterSubscribers() } label: {
                        Label("명단 다시 받기", systemImage: "arrow.clockwise").font(.system(size: 11))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(JARVISPalette.muted)
                    .padding(.top, 12)
                } else if !nearby.letterSubscribersLoading {
                    Text("맥북에서 전체 명단을 받지 못했어요.").font(.system(size: 12)).foregroundStyle(JARVISPalette.muted).padding(.top, 10)
                }
            }
        }
        .padding(16)
        .letterCard()
    }

    private func sectionTitle(_ title: String, trailing: String?) -> some View {
        HStack {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(JARVISPalette.white.opacity(0.75))
            Spacer()
            if let trailing { Text(trailing).font(.system(size: 10)).foregroundStyle(JARVISPalette.muted) }
        }
        .padding(.bottom, 6)
    }

    private func shortDate(_ s: String?) -> String {
        guard let s, s.count >= 10 else { return s ?? "" }
        let m = Int(s.dropFirst(5).prefix(2)) ?? 0, d = Int(s.dropFirst(8).prefix(2)) ?? 0
        return "\(m)/\(d)"
    }

    private func tone(_ t: String?) -> Color {
        switch t {
        case "up": Color(red: 0.59, green: 0.89, blue: 0.67)
        case "down": Color(red: 1, green: 0.62, blue: 0.4)
        default: JARVISPalette.white
        }
    }

    private func flowIcon(_ name: String?) -> String {
        switch name {
        case "radar": "dot.radiowaves.left.and.right"
        case "check": "checkmark.seal"
        case "camera": "camera"
        case "spark": "sparkles"
        case "pen": "pencil.line"
        case "rocket": "paperplane"
        case "phone": "iphone"
        case "mail": "envelope"
        default: "circle"
        }
    }

    private func stateColor(_ s: String?) -> Color {
        switch s {
        case "done": Color(red: 0.59, green: 0.89, blue: 0.67)
        case "run": JARVISPalette.gold
        case "fail": Color(red: 1, green: 0.5, blue: 0.4)
        case "wait": Color(red: 0.62, green: 0.75, blue: 1)
        default: JARVISPalette.muted
        }
    }

    private func stateLabel(_ s: String?) -> String {
        switch s {
        case "done": "완료"
        case "run": "진행 중"
        case "fail": "실패"
        case "wait": "주인님 차례"
        default: "대기"
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

private extension View {
    func letterCard(radius: CGFloat = 16) -> some View {
        background(JARVISPalette.panel, in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(Color.white.opacity(0.14), lineWidth: 0.7))
    }
}

private struct LetterButton: ButtonStyle {
    enum Kind { case plain, gold, danger }
    let kind: Kind
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(kind == .gold ? JARVISPalette.black : kind == .danger ? Color(red: 1, green: 0.55, blue: 0.45) : JARVISPalette.white)
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(kind == .gold ? JARVISPalette.gold : Color.white.opacity(kind == .danger ? 0.06 : 0.09),
                        in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(kind == .danger ? Color(red: 1, green: 0.55, blue: 0.45).opacity(0.4) : .clear, lineWidth: 0.7))
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
    }
}

// MARK: 초안 프리뷰 — 사이트 기사 순서 그대로 (제목·요약 → 소제목·문단·사진·목록 → 한마디 → 출처)

struct JARVISLetterPreviewView: View {
    let preview: JARVISLetterPreview
    let draft: JARVISLetterDraft?
    @ObservedObject var nearby: JARVISMobileNearbyCalendar
    let onApprove: (JARVISLetterDraft) -> Void
    /// 2026-12-08 승인 탭: 맨 아래까지 읽어야 승인·보류가 나타난다
    var readToEnd = false
    @State private var images: [Int: UIImage] = [:]
    @State private var readAll = false

    var body: some View {
        ZStack(alignment: .bottom) {
            Color(red: 0.98, green: 0.975, blue: 0.965).ignoresSafeArea()
            JARVISReadToEndScroll(reachedEnd: $readAll) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("미리보기 · 아직 공개 안 됨").font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color(red: 0.6, green: 0.38, blue: 0.1))
                        Spacer()
                        Button { nearby.closeLetterPreview() } label: {
                            Image(systemName: "xmark").font(.system(size: 15, weight: .semibold))
                                .frame(width: 36, height: 36).background(Color.black.opacity(0.06), in: Circle())
                        }
                        .foregroundStyle(.black)
                        .accessibilityLabel("닫기")
                    }
                    if let c = preview.category, !c.isEmpty {
                        Text(c).font(.system(size: 11, weight: .bold)).tracking(1.2).foregroundStyle(Color(red: 0.75, green: 0.45, blue: 0.1))
                    }
                    Text(preview.title).font(.system(size: 26, weight: .bold)).foregroundStyle(.black)
                    if let s = preview.summary, !s.isEmpty {
                        Text(s).font(.system(size: 15)).foregroundStyle(Color.black.opacity(0.62))
                    }
                    Divider()
                    ForEach(Array(preview.blocks.enumerated()), id: \.offset) { index, block in
                        blockView(index, block)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 110)
            }
            if let draft, draft.status != "approved", !readToEnd || readAll {
                HStack(spacing: 10) {
                    if draft.status == "pending" {
                        Button {
                            nearby.closeLetterPreview()
                            nearby.decideLetter(draft, approve: false)
                        } label: { Label("보류", systemImage: "pause").frame(maxWidth: .infinity) }
                        .buttonStyle(LetterButton(kind: .plain))
                    }
                    Button { onApprove(draft) } label: { Label("승인하고 게시", systemImage: "checkmark").frame(maxWidth: .infinity) }
                        .buttonStyle(LetterButton(kind: .gold))
                }
                .disabled(nearby.letterActing != nil)
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
                .environment(\.colorScheme, .dark)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
        }
        .onAppear {
            var out: [Int: UIImage] = [:]
            for (i, b) in preview.blocks.enumerated() where b.first == "img" {
                if let s = b[safe: 2], let data = Data(base64Encoded: s), let image = UIImage(data: data) { out[i] = image }
            }
            images = out
        }
    }

    @ViewBuilder
    private func blockView(_ index: Int, _ block: [String]) -> some View {
        let kind = block[safe: 0] ?? "p"
        let text = block[safe: 1] ?? ""
        switch kind {
        case "h":
            Text(text).font(.system(size: 20, weight: .bold)).foregroundStyle(.black).padding(.top, 14)
        case "img":
            VStack(alignment: .leading, spacing: 6) {
                if let image = images[index] {
                    Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 10))
                } else {
                    RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.06)).frame(height: 160)
                        .overlay(Text("사진 (용량 때문에 생략)").font(.system(size: 11)).foregroundStyle(Color.black.opacity(0.4)))
                }
                Text(text).font(.system(size: 12)).foregroundStyle(Color.black.opacity(0.55))
            }
        case "li", "ol", "src":
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(kind == "ol" ? "–" : "•").foregroundStyle(Color.black.opacity(0.45))
                Text(markdown(text)).font(.system(size: kind == "src" ? 12 : 15)).foregroundStyle(Color.black.opacity(0.85))
                    .tint(Color(red: 0.75, green: 0.45, blue: 0.1))
            }
        case "quote":
            Text(markdown(text)).font(.system(size: 15).italic()).foregroundStyle(Color.black.opacity(0.7))
                .padding(.leading, 12)
                .overlay(Rectangle().fill(Color(red: 1, green: 0.66, blue: 0.27)).frame(width: 3), alignment: .leading)
        case "table":
            let rows = text.components(separatedBy: "\n")
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                    Text(markdown(row)).font(.system(size: 12, weight: i == 0 ? .semibold : .regular))
                        .foregroundStyle(Color.black.opacity(0.82))
                        .padding(.vertical, 7).padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(i == 0 ? Color.black.opacity(0.06) : .clear)
                    if i < rows.count - 1 { Divider() }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.black.opacity(0.1), lineWidth: 0.7))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        default:
            Text(markdown(text)).font(.system(size: 15)).lineSpacing(4).foregroundStyle(Color.black.opacity(0.88))
                .tint(Color(red: 0.75, green: 0.45, blue: 0.1))
        }
    }

    private func markdown(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}
