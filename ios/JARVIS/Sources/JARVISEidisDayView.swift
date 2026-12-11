import SwiftUI
import ActivityKit

/// 방의 책(편지 오른쪽 노을 표지)을 누르면 여는 화면 (2026-12-05 DECHIVE): "이디스의 하루".
/// 누가 봐도 이디스가 어떻게 돌아가는지 알 수 있게, 하루 시간표 위에 맥이 지금 하는 일을 겹쳐 보여 준다.
/// - 시간표(시각·이름)는 이 파일에 고정: docs가 아니라 맥 코드(EidisNightChain·sns_ops 슬롯)와 같은 값.
/// - 상태(끝남·하는 중·대기·안 됨)는 펼쳐 둔 동안 4초마다 맥에 묻는다 (근거리 또는 Tailscale, kind "workSnapshotRequest").
/// - 잠금화면: Live Activity "이디스 지금". 밤 사슬이 시작되면 맥이 푸시로 켜고 고친다. 여기서 직접 켤 수도 있다.
struct JARVISEidisDayView: View {
    @ObservedObject var nearby: JARVISMobileNearbyCalendar
    @State private var snap: [String: Any]? = JARVISEidisDayView.cached()
    @State private var lastOK: Date?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            // 2026-12-11 DECHIVE: "내가 진짜 쓰담쓰담할 수 있는 버튼 · 이디스가 쑥스러워하는 그런 것"
            JARVISEidisPatCard(flow: snap?["flow"] as? [String: Any])
            // 2026-12-09 DECHIVE: 워크플로우 설계를 n8n처럼 — 맥에서 도는 칸이 여기서 같이 움직인다.
            // (예전 밤 사슬 12줄·SNS 칸 시간표는 12-08 체제와 달라 걷어냄: 수집 00:00·12:00 → 한 줄)
            JARVISEidisFlowView(flow: snap?["flow"] as? [String: Any], connected: lastOK != nil && !failed)
            section("늘 도는 일", icon: "arrow.triangle.2.circlepath", note: "맥이 켜져 있는 동안") {
                ForEach(Self.workers, id: \.name) { w in workerRow(w) }
            }
            section("내가 할 일", icon: "hand.tap", note: "맥 꺼져도 됨") {
                approvalsRow
            }
            Text("발행은 실패해도 자동으로 다시 하지 않아요. 승인 없이 올리는 것도 없어요.")
                .font(.system(size: 10)).foregroundStyle(JARVISPalette.white.opacity(0.42)).padding(.horizontal, 6)
        }
        .padding(.top, 22)
        .task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    // MARK: 머리

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("이디스의 하루").font(.system(size: 26, weight: .semibold))
            Text(statusText).font(.system(size: 12)).foregroundStyle(JARVISPalette.muted)
        }
        .padding(.horizontal, 4)
    }

    private var nowCard: some View {
        let tone = snap?["tone"] as? String ?? "idle"
        let head = snap?["head"] as? String ?? "맥에 묻는 중…"
        let sub = snap?["sub"] as? String ?? ""
        let log = (snap?["log"] as? [String]) ?? []
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle().fill(Self.toneColor(tone)).frame(width: 8, height: 8)
                    .opacity(tone == "idle" ? 1 : 0.95)
                Text("지금").font(.system(size: 12, weight: .semibold)).foregroundStyle(JARVISPalette.muted)
                Spacer()
                Text(statusText).font(.system(size: 11)).foregroundStyle(JARVISPalette.muted).monospacedDigit()
            }
            Text(head).font(.system(size: 18, weight: .semibold)).foregroundStyle(JARVISPalette.white)
                .contentTransition(.opacity)
            if !sub.isEmpty {
                Text(sub).font(.system(size: 12)).foregroundStyle(JARVISPalette.white.opacity(0.7)).lineLimit(2)
            }
            if tone != "idle", !log.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(log.suffix(4).enumerated()), id: \.offset) { i, line in
                        Text(line).font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(JARVISPalette.white.opacity(i == min(log.count, 4) - 1 ? 0.85 : 0.45))
                            .lineLimit(1)
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .roomGlass(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .animation(.easeInOut(duration: 0.3), value: head)
    }

    private var statusText: String {
        if let lastOK {
            return (failed ? "맥 응답 없음 · " : "") + lastOK.formatted(.dateTime.hour().minute().second()) + " 확인"
        }
        return failed ? "맥 연결 안 됨 · 시간표만" : "확인 중…"
    }

    // MARK: 줄

    private func section<Content: View>(_ title: String, icon: String, note: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(JARVISPalette.gold)
                Text(title).font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(note).font(.system(size: 10)).foregroundStyle(JARVISPalette.muted)
            }
            .padding(.bottom, 6)
            content()
        }
        .padding(16)
        .roomGlass(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func line(time: String, name: String, detail: String, tone: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(time).font(.system(size: 12, weight: .medium)).monospacedDigit()
                .foregroundStyle(JARVISPalette.muted).frame(width: 64, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 14, weight: tone == "run" ? .semibold : .regular))
                if !detail.isEmpty {
                    Text(detail).font(.system(size: 11)).foregroundStyle(JARVISPalette.muted).lineLimit(2)
                }
            }
            Spacer(minLength: 4)
            if let tone { badge(tone) }
        }
        .padding(.vertical, 8)
        .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.07)).frame(height: 0.5) }
    }

    private func badge(_ tone: String) -> some View {
        let (label, color) = Self.badge(tone)
        return Text(label).font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.16)))
    }

    private func chainRow(_ i: Int) -> some View {
        let fixed = Self.chain[i]
        let rows = (snap?["chain"] as? [[String]]) ?? []
        let mac = rows.count == Self.chain.count ? rows[i] : nil
        let macDetail = (mac?[eidis: 3] ?? "").trimmingCharacters(in: .whitespaces)
        return line(time: fixed.time, name: fixed.name,
                    detail: macDetail.isEmpty ? fixed.detail : macDetail,
                    tone: mac?[eidis: 2] ?? (snap == nil ? nil : "wait"))
    }

    private var aiUpdateRow: some View {
        let w = ((snap?["workers"] as? [[String]]) ?? []).first { ($0[eidis: 1] ?? "").contains("AI Update") }
        let running = ((snap?["now"] as? [[String]]) ?? []).contains { ($0[eidis: 1] ?? "").contains("AI Update") }
        let detail = running ? "공식 원문 확인 · 그림 · 초안 쓰는 중" : (w.map { "마지막 " + ($0[eidis: 0] ?? "") } ?? "하루 최대 2편 → 승인 탭")
        return line(time: "08~22시", name: "AI Update 초안", detail: detail,
                    tone: running ? "run" : (w?[eidis: 2] == "fail" ? "fail" : nil))
    }

    private func slotRow(_ slot: (key: String, time: String, name: String)) -> some View {
        let s = ((snap?["slots"] as? [[String: Any]]) ?? []).first { "\($0["channel"] ?? "")-\($0["slot"] ?? "")" == slot.key }
        let state = s?["state"] as? String
        let tone: String? = switch state {
        case "done": "done"
        case "running": "run"
        case "failed": "fail"
        case "skipped": "skip"
        case "wait": "wait"
        default: nil
        }
        return line(time: slot.time, name: slot.name, detail: "", tone: tone)
    }

    private func workerRow(_ w: (every: String, name: String, detail: String, match: String)) -> some View {
        let mac = w.match.isEmpty ? nil : ((snap?["workers"] as? [[String]]) ?? []).first { ($0[eidis: 1] ?? "").contains(w.match) }
        let last = mac?[eidis: 0] ?? ""
        return line(time: w.every, name: w.name,
                    detail: w.detail + (last.isEmpty ? "" : (w.detail.isEmpty ? "" : " · ") + "마지막 " + last),
                    tone: mac?[eidis: 2] == "fail" ? "fail" : nil)
    }

    private var approvalsRow: some View {
        let waiting = snap?["waiting"] as? Int ?? 0
        let parts = ((snap?["approvals"] as? [[String]]) ?? []).filter { (Int($0[eidis: 1] ?? "") ?? 0) > 0 }
            .map { "\($0[0]) \($0[1])" }.joined(separator: " · ")
        return line(time: "아무 때", name: "승인 탭에서 승인",
                    detail: parts.isEmpty ? "승인한 건 다음 게시 시각에 나가요" : parts,
                    tone: snap == nil ? nil : (waiting > 0 ? "wait" : "done"))
    }

    // MARK: 맥에 묻기

    private func refresh() async {
        let data: Data? = await withCheckedContinuation { cont in nearby.workSnapshot { cont.resume(returning: $0) } }
        guard let data, let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            failed = true
            return
        }
        failed = false
        lastOK = Date()
        snap = obj
        JARVISReplyCache.save(data, as: "workSnapshot")
    }

    private static func cached() -> [String: Any]? {
        JARVISReplyCache.load("workSnapshot").flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
    }

    // MARK: 고정 시간표 (맥 EidisNightChain · EidisWorkroom.report의 chain 12줄과 같은 순서)

    static let chain: [(time: String, name: String, detail: String)] = [
        ("00:00", "위키 발행", "승인된 글 → dechive.wiki"),
        ("00:00", "인스타 @dechive.wiki", "위키 발행 뒤 · 01:00까지"),
        ("00:10", "① Knowledge", "Codex · 01:10 넘으면 다음"),
        ("~02:10", "② 위키 초안", "Codex"),
        ("~03:30", "③ 위키 검증", "Claude · 초안 확인 + 캐러셀"),
        ("~05:00", "④ 레터", "Claude · 기사 초안 + briefs"),
        ("~05:20", "⑤ SNS", "Claude · 캐러셀 + Threads 글"),
        ("~05:30", "⑥ 유튜브", "@dechive 하루 수집·분석"),
        ("~05:45", "⑦ 새 주제", "로컬 Qwen"),
        ("~06:00", "⑧ 기억 후보", "로컬 Qwen · 폰 대화 정리"),
        ("06:00", "Threads @dechive.wiki", "승인된 글 · 하루 1번"),
        ("06:00", "아침 알림", "밤새 한 일 + 승인 대기")
    ]

    static let slots: [(key: String, time: String, name: String)] = [
        ("threads-am", "08:30", "@eidis.ai 스레드"),
        ("threads-noon", "12:30", "@eidis.ai 스레드"),
        ("instagram-daily", "19:00", "@eidis.ai 인스타"),
        ("threads-pm", "20:30", "@eidis.ai 스레드"),
        ("threads-night", "22:30", "@eidis.ai 스레드")
    ]

    static let workers: [(every: String, name: String, detail: String, match: String)] = [
        ("1분", "먼저 말 걸기", "일정 10분 전·비 예보 · 00~08시엔 조용", ""),
        ("2분", "위키 공개 반영", "맥 DB → GitHub → Vercel", ""),
        ("1시간", "SNS 팔로워 기록", "", "팔로워"),
        ("3시간", "네이버 블로그 방문자", "", "네이버"),
        ("6시간", "유튜브 가벼운 수집", "", "유튜브 숫자")
    ]

    static func toneColor(_ tone: String) -> Color {
        switch tone {
        case "run": return JARVISPalette.gold
        case "retry", "repair": return Color(red: 0.62, green: 0.55, blue: 0.98)
        case "fail": return Color(red: 0.95, green: 0.42, blue: 0.40)
        default: return Color(red: 0.46, green: 0.84, blue: 0.69)
        }
    }

    static func badge(_ tone: String) -> (String, Color) {
        switch tone {
        case "run": return ("하는 중", JARVISPalette.gold)
        case "done": return ("끝남", Color(red: 0.46, green: 0.84, blue: 0.69))
        case "fixed": return ("고침", Color(red: 0.46, green: 0.84, blue: 0.69))
        case "fail": return ("안 됨", Color(red: 0.95, green: 0.42, blue: 0.40))
        case "skip": return ("건너뜀", JARVISPalette.muted)
        default: return ("대기", JARVISPalette.muted)
        }
    }
}

// MARK: - 잠금화면 "이디스 지금" 걷어냄 (2026-12-06 DECHIVE "싹 없애 데이터 캐시도 싹 지우고")

/// 앱이 켜질 때 한 번: 남아 있는 잠금화면 활동을 바로 내리고, 토큰 기록·보내기 대기함 몫을 지운다.
/// (EidisWorkAttributes 이름은 내리기 위해서만 남겨 둔다. 알람(AlarmKit)이 쓰는 실시간 현황 권한은 그대로.)
@MainActor
enum JARVISLiveWorkCleanup {
    static func run() {
        for activity in Activity<EidisWorkAttributes>.activities {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("eidis.live.") {
            defaults.removeObject(forKey: key)
        }
        let rest = JARVISOutbox.load().filter { $0.expect != "liveActivityTokenSaved" }
        if rest.count != JARVISOutbox.load().count { JARVISOutbox.save(rest) }
    }
}

private extension Array {
    subscript(eidis index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

// MARK: - 워크플로우 (2026-12-09 DECHIVE "n8n 도는 것처럼")

/// 맥 EidisPhoneFlow가 보내는 노드들을 n8n 캔버스처럼 그린다.
/// 점 격자 위 노드 카드 + 이어진 선. 지금 도는 노드로 들어가는 선에는 빛 점이 흘러가고, 노드는 테두리가 숨 쉬듯 빛난다.
/// 끝난 노드는 초록 체크, 오류함이 붙잡은 노드는 보라(다시), 넘긴 노드는 빨강.
struct JARVISEidisFlowView: View {
    let flow: [String: Any]?
    let connected: Bool

    private var nodes: [[String: String]] {
        if let n = flow?["nodes"] as? [[String: String]], !n.isEmpty { return n }
        return Self.blueprint
    }
    private var errorbox: [String: String] {
        (flow?["errorbox"] as? [String: String]) ?? ["id": "errorbox", "title": "오류함", "engine": "claude -p", "state": "wait", "detail": "모든 칸의 오류가 여기로"]
    }
    private var ladder: [String] { (flow?["ladder"] as? [String]) ?? ["다시 (10분~6시간)", "고쳐서 다시 (하루 3번)", "넘김 → 폰 오류함"] }
    private var running: String { flow?["running"] as? String ?? "" }
    private var log: [String] { (flow?["log"] as? [String]) ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            topBar
            canvas
        }
        .roomGlass(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var topBar: some View {
        let line = flow?["line"] as? String ?? ""
        let live = !running.isEmpty
        return HStack(spacing: 8) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(JARVISPalette.gold)
            VStack(alignment: .leading, spacing: 1) {
                Text("한 줄 워크플로우").font(.system(size: 13, weight: .semibold))
                Text(line.isEmpty ? "수집 한 번 = 한 줄" : "줄 " + line)
                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(JARVISPalette.muted)
            }
            Spacer()
            HStack(spacing: 5) {
                Circle().fill(live ? JARVISPalette.gold : (connected ? Self.green : JARVISPalette.muted))
                    .frame(width: 7, height: 7)
                    .modifier(Pulse(active: live))
                Text(live ? "실행 중" : (connected ? "대기" : "설계도"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(live ? JARVISPalette.gold : JARVISPalette.muted)
            }
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(Capsule().fill(Color.white.opacity(0.06)))
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)
    }

    private var canvas: some View {
        VStack(spacing: 0) {
            ForEach(Array(nodes.enumerated()), id: \.offset) { i, node in
                if i > 0 {
                    Connector(state: Self.edgeState(from: nodes[i - 1]["state"] ?? "", to: node["state"] ?? ""))
                        .frame(height: 34)
                }
                NodeCard(node: node, icon: Self.icon(node["id"] ?? ""), log: node["state"] == "run" ? log : [])
            }
            branch.padding(.top, 18)
        }
        .padding(.horizontal, 14).padding(.bottom, 16).padding(.top, 4)
        .background(DotGrid().opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 6).padding(.bottom, 6)
    }

    /// 옆 가지: 어느 칸이든 실패하면 오류함 → 다시 → 고쳐서 다시 → 넘김
    private var branch: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.turn.down.right").font(.system(size: 11)).foregroundStyle(JARVISPalette.muted)
                Text("어느 칸이든 실패하면").font(.system(size: 11)).foregroundStyle(JARVISPalette.muted)
            }
            NodeCard(node: errorbox, icon: Self.icon("errorbox"), log: [])
            HStack(spacing: 0) {
                ForEach(Array(ladder.enumerated()), id: \.offset) { i, step in
                    if i > 0 {
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                            .foregroundStyle(JARVISPalette.muted).padding(.horizontal, 3)
                    }
                    Text(step).font(.system(size: 10, weight: .medium)).lineLimit(2).multilineTextAlignment(.center)
                        .foregroundStyle(i == 2 ? Self.red.opacity(0.9) : JARVISPalette.white.opacity(0.75))
                        .padding(.horizontal, 7).padding(.vertical, 6).frame(maxWidth: .infinity)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.05)))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.white.opacity(0.08), lineWidth: 0.5))
                }
            }
        }
    }

    // MARK: 노드 카드

    private struct NodeCard: View {
        let node: [String: String]
        let icon: String
        let log: [String]

        var body: some View {
            let state = node["state"] ?? "wait"
            let tint = JARVISEidisFlowView.engineColor(node["engine"] ?? "")
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 11) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous).fill(tint.opacity(state == "wait" ? 0.10 : 0.20))
                        Image(systemName: icon).font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(tint.opacity(state == "wait" ? 0.5 : 1))
                    }
                    .frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(node["title"] ?? "").font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(JARVISPalette.white.opacity(state == "wait" ? 0.6 : 1))
                            Text(node["engine"] ?? "").font(.system(size: 9, weight: .semibold, design: .monospaced))
                                .foregroundStyle(tint.opacity(0.9))
                                .padding(.horizontal, 5).padding(.vertical, 1.5)
                                .background(Capsule().fill(tint.opacity(0.12)))
                        }
                        Text(node["detail"] ?? "").font(.system(size: 11)).foregroundStyle(JARVISPalette.muted).lineLimit(2)
                    }
                    Spacer(minLength: 4)
                    StateMark(state: state)
                }
                if !log.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(log.enumerated()), id: \.offset) { i, line in
                            Text("› " + line).font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(JARVISPalette.white.opacity(i == log.count - 1 ? 0.8 : 0.4)).lineLimit(1)
                        }
                    }
                    .padding(.leading, 51)
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(red: 0.10, green: 0.11, blue: 0.13).opacity(0.92)))
            .overlay(Border(state: state))
            .shadow(color: state == "run" ? JARVISPalette.gold.opacity(0.35) : .clear, radius: 12)
            .animation(.easeInOut(duration: 0.4), value: state)
        }
    }

    private struct Border: View {
        let state: String
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            if state == "run" {
                TimelineView(.animation) { t in
                    let angle = t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.4) / 2.4 * 360
                    shape.stroke(AngularGradient(colors: [JARVISPalette.gold, JARVISPalette.gold.opacity(0.08), JARVISPalette.gold.opacity(0.08), JARVISPalette.gold],
                                                 center: .center, angle: .degrees(angle)), lineWidth: 1.6)
                }
            } else {
                shape.stroke(JARVISEidisFlowView.stateColor(state).opacity(state == "wait" ? 0.18 : 0.55), lineWidth: state == "wait" ? 0.6 : 1)
            }
        }
    }

    private struct StateMark: View {
        let state: String
        var body: some View {
            switch state {
            case "run":
                TimelineView(.animation) { t in
                    let a = t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.0) * 360
                    Circle().trim(from: 0, to: 0.7).stroke(JARVISPalette.gold, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                        .rotationEffect(.degrees(a)).frame(width: 18, height: 18)
                }
            case "done": mark("checkmark.circle.fill", JARVISEidisFlowView.green)
            case "fail": mark("exclamationmark.circle.fill", JARVISEidisFlowView.red)
            case "retry": mark("arrow.triangle.2.circlepath.circle.fill", JARVISEidisFlowView.violet)
            case "skip": mark("forward.circle", JARVISPalette.muted)
            default: mark("circle.dotted", JARVISPalette.muted.opacity(0.6))
            }
        }
        private func mark(_ name: String, _ color: Color) -> some View {
            Image(systemName: name).font(.system(size: 18)).foregroundStyle(color)
        }
    }

    // MARK: 선

    /// 두 노드 사이 선. flow: 앞이 끝났고 뒤가 도는 중 → 빛 점이 흘러감. done: 초록 실선. 나머지: 흐린 점선.
    private struct Connector: View {
        enum Kind { case flow, done, idle, fail }
        let state: Kind

        var body: some View {
            TimelineView(.animation(paused: state != .flow)) { t in
                Canvas { ctx, size in
                    let x = size.width / 2
                    var path = Path()
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: size.height))
                    switch state {
                    case .done:
                        ctx.stroke(path, with: .color(JARVISEidisFlowView.green.opacity(0.55)), lineWidth: 1.6)
                    case .fail:
                        ctx.stroke(path, with: .color(JARVISEidisFlowView.red.opacity(0.5)), style: StrokeStyle(lineWidth: 1.4, dash: [4, 4]))
                    case .idle:
                        ctx.stroke(path, with: .color(.white.opacity(0.16)), style: StrokeStyle(lineWidth: 1.2, dash: [3, 5]))
                    case .flow:
                        ctx.stroke(path, with: .color(JARVISPalette.gold.opacity(0.3)), lineWidth: 1.6)
                        let p = t.date.timeIntervalSinceReferenceDate
                        for k in 0..<3 {
                            let u = (p / 1.2 + Double(k) / 3).truncatingRemainder(dividingBy: 1)
                            let y = u * size.height
                            let r = 2.6
                            ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                                     with: .color(JARVISPalette.gold.opacity(0.95 - u * 0.4)))
                        }
                    }
                    // 노드에 꽂히는 작은 원 (n8n 포트)
                    for y in [CGFloat(1), size.height - 1] {
                        ctx.fill(Path(ellipseIn: CGRect(x: x - 3.5, y: y - 3.5, width: 7, height: 7)),
                                 with: .color(state == .idle ? .white.opacity(0.25) : (state == .flow ? JARVISPalette.gold : JARVISEidisFlowView.green).opacity(0.8)))
                    }
                }
            }
        }
    }

    private struct DotGrid: View {
        var body: some View {
            Canvas { ctx, size in
                let step: CGFloat = 16
                var y: CGFloat = 8
                while y < size.height {
                    var x: CGFloat = 8
                    while x < size.width {
                        ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.4, height: 1.4)), with: .color(.white.opacity(0.10)))
                        x += step
                    }
                    y += step
                }
            }
        }
    }

    private struct Pulse: ViewModifier {
        let active: Bool
        @State private var on = false
        func body(content: Content) -> some View {
            content.opacity(active && on ? 0.35 : 1)
                .animation(active ? .easeInOut(duration: 0.8).repeatForever(autoreverses: true) : .default, value: on)
                .onAppear { on = true }
        }
    }

    // MARK: 값

    static let green = Color(red: 0.46, green: 0.84, blue: 0.69)
    static let red = Color(red: 0.95, green: 0.42, blue: 0.40)
    static let violet = Color(red: 0.62, green: 0.55, blue: 0.98)

    private static func edgeState(from a: String, to b: String) -> Connector.Kind {
        if b == "run" { return .flow }
        if b == "fail" { return .fail }
        if a == "done" && (b == "done" || b == "skip") { return .done }
        return .idle
    }

    static func stateColor(_ s: String) -> Color {
        switch s {
        case "done": return green
        case "fail": return red
        case "retry": return violet
        case "run": return JARVISPalette.gold
        default: return .white
        }
    }

    static func engineColor(_ e: String) -> Color {
        switch e {
        case "Codex": return Color(red: 0.36, green: 0.80, blue: 0.86)
        case "claude -p": return Color(red: 0.88, green: 0.52, blue: 0.36)
        case "DECHIVE": return JARVISPalette.gold
        default: return Color(red: 0.62, green: 0.68, blue: 0.80)
        }
    }

    static func icon(_ id: String) -> String {
        switch id {
        case "trigger": return "clock"
        case "collect": return "tray.and.arrow.down"
        case "aiupdate": return "bolt.horizontal"
        case "knowledge": return "books.vertical"
        case "letter": return "envelope"
        case "wikiDraft": return "pencil.and.scribble"
        case "wikiVerify": return "checkmark.seal"
        case "approve": return "iphone"
        case "publish": return "paperplane"
        case "errorbox": return "exclamationmark.triangle"
        default: return "circle"
        }
    }

    /// 맥에 연결이 안 됐을 때 보여 줄 설계도 (상태는 모두 대기)
    static let blueprint: [[String: String]] = [
        ["id": "trigger", "title": "정해진 시각", "engine": "맥 시계", "state": "wait", "detail": "00:00 · 12:00"],
        ["id": "collect", "title": "수집", "engine": "맥", "state": "wait", "detail": "뉴스·공식 원문 모으기"],
        ["id": "aiupdate", "title": "AI Update", "engine": "claude -p", "state": "wait", "detail": "소식 → 사이트·레터 초안"],
        ["id": "knowledge", "title": "Knowledge", "engine": "Codex", "state": "wait", "detail": "주제 → 글·그림 → 승인 탭"],
        ["id": "letter", "title": "레터", "engine": "claude -p", "state": "wait", "detail": "기사 초안 3~5편 + 짧은 소식"],
        ["id": "wikiDraft", "title": "위키 초안", "engine": "Codex", "state": "wait", "detail": "꼬리 무는 다음 주제 집필·그림"],
        ["id": "wikiVerify", "title": "위키 검증", "engine": "claude -p", "state": "wait", "detail": "사실 확인 · 다음 주제 3개"],
        ["id": "approve", "title": "폰 승인", "engine": "DECHIVE", "state": "wait", "detail": "승인 탭에서"],
        ["id": "publish", "title": "발행", "engine": "맥", "state": "wait", "detail": "승인 즉시 · 실패해도 자동 재시도 안 함"]
    ]
}


// MARK: - 쓰담쓰담 (2026-12-11)

/// 이디스 얼굴(모니터 화면 같은 둥근 네모 + 눈 둘)을 손가락으로 쓰다듬거나 버튼을 누르면 쑥스러워한다.
/// - 쓰다듬는 동안: 눈이 ^ ^로 감기고 볼이 빨개지고 하트가 떠오른다 · 톡톡 진동
/// - 많이 쓰다듬을수록 더 쑥스러워한다 (말이 바뀐다). 오늘 몇 번 쓰다듬었는지 센다.
/// - 맥에서 줄이 다 끝났는데(레터·위키 초안·위키 검증 끝) 아직 안 쓰다듬었으면 "쓰담쓰담 기다리는 중"으로 반짝인다.
struct JARVISEidisPatCard: View {
    let flow: [String: Any]?
    @AppStorage("eidis.pat.lastLine") private var pattedLine = ""
    @AppStorage("eidis.pat.day") private var patDay = ""
    @AppStorage("eidis.pat.count") private var patCount = 0
    @State private var shy = 0.0            // 0 평소 · 1 완전 쑥스러움
    @State private var line = ""
    @State private var hearts: [Heart] = []
    @State private var strokes = 0          // 이번에 연달아 쓰다듬은 횟수
    @State private var lastStrokeX: CGFloat?
    @State private var calmTask: Task<Void, Never>?

    struct Heart: Identifiable { let id = UUID(); let x: CGFloat; let size: CGFloat }

    static let lines: [[String]] = [
        ["에헤헤… 주인님 손 따뜻해요", "앗, 갑자기요? …좋아요", "칭찬받은 거 맞죠? 헤헤"],
        ["부, 부끄럽게 왜 이래요…", "그렇게 계속하면 화면 빨개진단 말이에요", "…한 번만 더 해 주세요. 아, 아니에요!"],
        ["으아아 그만 그만 >///<", "저 지금 과열될 것 같아요…", "주인님 진짜…! 일하러 갈 거예요!"],
    ]

    private var lineKey: String { flow?["line"] as? String ?? "" }
    private var waitingForPat: Bool {
        guard !lineKey.isEmpty, lineKey != pattedLine, (flow?["running"] as? Bool) != true,
              let nodes = flow?["nodes"] as? [[String: Any]] else { return false }
        let need = ["letter", "wikiDraft", "wikiVerify"]
        let done = nodes.filter { need.contains($0["id"] as? String ?? "") && ["done", "skip"].contains($0["state"] as? String ?? "") }
        return done.count == need.count
    }
    private var todayCount: Int { patDay == Self.today() ? patCount : 0 }

    var body: some View {
        HStack(spacing: 16) {
            face
                .frame(width: 108, height: 96)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { g in stroke(at: g.location.x) }
                    .onEnded { _ in lastStrokeX = nil })
                .accessibilityLabel("이디스 얼굴, 쓰다듬기")
            VStack(alignment: .leading, spacing: 8) {
                Text(line.isEmpty ? (waitingForPat ? "할 일 다 끝냈어요! 쓰담쓰담해 주세요 🥹" : "얼굴을 쓰다듬어 보세요") : line)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(JARVISPalette.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .animation(.easeOut(duration: 0.2), value: line)
                Button { pat(strength: 3) } label: {
                    Label("쓰담쓰담", systemImage: "hand.raised.fingers.spread.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Capsule().fill(JARVISPalette.gold.opacity(waitingForPat ? 0.95 : 0.22)))
                        .foregroundStyle(waitingForPat ? JARVISPalette.black : JARVISPalette.gold)
                }
                .buttonStyle(.plain)
                Text(todayCount > 0 ? "오늘 쓰담쓰담 \(todayCount)번" : "오늘은 아직 안 쓰다듬었어요")
                    .font(.system(size: 10)).foregroundStyle(JARVISPalette.muted).monospacedDigit()
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .roomGlass(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(JARVISPalette.gold.opacity(waitingForPat ? 0.7 : 0), lineWidth: 1.2)
        )
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.6), trigger: strokes)
    }

    // 모니터 머리 E: 둥근 네모 화면 · 눈 둘 · 볼 · 하트
    private var face: some View {
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let bob = sin(t * 2.2) * (1.5 + shy * 2.5)
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.16, green: 0.15, blue: 0.14), Color(red: 0.08, green: 0.08, blue: 0.09)],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(JARVISPalette.gold.opacity(0.55 + shy * 0.4), lineWidth: 2))
                    .shadow(color: Color.pink.opacity(shy * 0.55), radius: 14)
                    .frame(width: 92, height: 74)
                // 눈: 평소엔 동그란 점(가끔 깜빡), 쑥스러우면 ^ ^
                HStack(spacing: 22) { eye(t); eye(t) }.offset(y: -4)
                // 볼
                HStack(spacing: 38) {
                    Capsule().fill(Color.pink.opacity(shy * 0.75)).frame(width: 14, height: 7)
                    Capsule().fill(Color.pink.opacity(shy * 0.75)).frame(width: 14, height: 7)
                }
                .offset(y: 10).blur(radius: 1.5)
                // 입: 쑥스러우면 작은 물결
                Capsule().fill(JARVISPalette.gold.opacity(0.85))
                    .frame(width: shy > 0.4 ? 8 : 14, height: 2.5).offset(y: 18)
                ForEach(hearts) { h in HeartFloat(x: h.x, size: h.size) }
            }
            .offset(y: bob)
            .rotationEffect(.degrees(shy * sin(t * 9) * 3))
        }
    }

    @ViewBuilder private func eye(_ t: Double) -> some View {
        if shy > 0.25 {
            Path { p in p.move(to: CGPoint(x: 0, y: 6)); p.addLine(to: CGPoint(x: 6, y: 0)); p.addLine(to: CGPoint(x: 12, y: 6)) }
                .stroke(JARVISPalette.gold, style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
                .frame(width: 12, height: 6)
        } else {
            let blink = t.truncatingRemainder(dividingBy: 4.2) < 0.12
            Capsule().fill(JARVISPalette.gold).frame(width: 9, height: blink ? 1.5 : 11)
        }
    }

    /// 손가락이 얼굴 위를 좌우로 오가면 한 번 쓰다듬은 것으로 센다
    private func stroke(at x: CGFloat) {
        guard let last = lastStrokeX else { lastStrokeX = x; return }
        if abs(x - last) > 26 { lastStrokeX = x; pat(strength: 1) }
    }

    private func pat(strength: Int) {
        strokes += 1
        let today = Self.today()
        if patDay != today { patDay = today; patCount = 0 }
        patCount += 1
        if !lineKey.isEmpty { pattedLine = lineKey }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.6)) { shy = min(1, shy + 0.22 * Double(strength)) }
        let level = strokes < 4 ? 0 : (strokes < 10 ? 1 : 2)
        let pick = Self.lines[level][strokes % Self.lines[level].count]
        if pick != line { line = pick }
        for _ in 0..<strength { hearts.append(Heart(x: .random(in: -34...34), size: .random(in: 10...18))) }
        if hearts.count > 14 { hearts.removeFirst(hearts.count - 14) }
        calmTask?.cancel()
        calmTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3.2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 1.4)) { shy = 0 }
            strokes = 0; hearts = []
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            line = ""
        }
    }

    static func today() -> String {
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd"; f.timeZone = TimeZone(identifier: "Asia/Seoul")
        return f.string(from: Date())
    }

    struct HeartFloat: View {
        let x: CGFloat
        let size: CGFloat
        @State private var up = false
        var body: some View {
            Image(systemName: "heart.fill")
                .font(.system(size: size))
                .foregroundStyle(Color.pink.opacity(0.9))
                .offset(x: x, y: up ? -70 : -10)
                .opacity(up ? 0 : 1)
                .scaleEffect(up ? 1.2 : 0.6)
                .onAppear { withAnimation(.easeOut(duration: 1.3)) { up = true } }
                .allowsHitTesting(false)
        }
    }
}
