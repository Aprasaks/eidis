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

// MARK: 레터 탭

/// 2026-12-03 DECHIVE: "일정 옆에 letter". 맥 레터 보드와 같은 숫자 — 구독자, 오늘 자동 편집 흐름, 승인 기사.
/// 발송은 여기서 하지 않는다 (발행호·발송은 DECHIVE가 직접).
struct JARVISLetterTabView: View {
    @ObservedObject var nearby: JARVISMobileNearbyCalendar
    @State private var showSubscribers = false

    private var snap: JARVISLetterSnapshot? { nearby.letterSnapshot }
    private var detail: JARVISLetterSnapshot.Detail? { snap?.detail }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                Text("레터")
                    .font(.system(size: 29, weight: .semibold))
                    .tracking(-1)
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

            if let snap {
                hero(snap)
                if let kpis = detail?.kpis, !kpis.isEmpty { kpiRow(kpis) }
                if let flow = detail?.flow, !flow.isEmpty { flowCard(flow) }
                if let articles = detail?.articles, !articles.isEmpty { articlesCard(articles) }
                if let subs = detail?.subscribers, !subs.isEmpty { subscribersCard(subs) }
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
        }
        .onAppear {
            // 1분 안에 받은 게 있으면 그대로 쓴다 (맥도 60초 캐시)
            if nearby.letterReceivedAt.map({ Date().timeIntervalSince($0) > 60 }) ?? true { nearby.refreshLetter() }
        }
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

    private func subscribersCard(_ subs: [[String]]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.25)) { showSubscribers.toggle() }
            } label: {
                HStack {
                    Text("구독자 명단").font(.system(size: 12, weight: .semibold)).foregroundStyle(JARVISPalette.white.opacity(0.75))
                    Text("\(subs.count)명").font(.system(size: 11)).foregroundStyle(JARVISPalette.muted)
                    Spacer()
                    Image(systemName: showSubscribers ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11)).foregroundStyle(JARVISPalette.muted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showSubscribers {
                ForEach(Array(subs.enumerated()), id: \.offset) { _, s in
                    HStack {
                        Text(s[safe: 0] ?? "***").font(.system(size: 12, design: .monospaced))
                        Spacer()
                        Text(s[safe: 1] ?? "").font(.system(size: 11)).foregroundStyle(JARVISPalette.muted)
                    }
                    .padding(.top, 9)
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
        case "wait": "DECHIVE 차례"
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
