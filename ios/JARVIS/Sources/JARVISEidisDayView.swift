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
    @State private var liveOn = JARVISLiveWork.shared.isRunning
    @State private var liveNote = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            nowCard
            lockScreenCard
            section("밤 · 만들고 발행", icon: "moon.stars", note: "23:55~08:00 맥 꼭 켜짐") {
                ForEach(0..<10, id: \.self) { i in chainRow(i) }
                Text("Codex가 한도에 걸리면 풀린 뒤 5분부터 ①② 를 돌리고, 그동안 ③~⑧ 이 먼저 돌아요. 단계가 포기 시각까지 시작을 못 하면 다음으로 넘어가요.")
                    .font(.system(size: 11)).foregroundStyle(JARVISPalette.muted).padding(.top, 6)
            }
            section("아침", icon: "sunrise", note: "~08:00 맥 켜짐") {
                chainRow(10)
                chainRow(11)
            }
            section("낮 · 정해진 시각", icon: "sun.max", note: "±2시간 안에 켜지면 따라잡음") {
                aiUpdateRow
                ForEach(Self.slots, id: \.key) { slot in slotRow(slot) }
            }
            section("늘 도는 일", icon: "arrow.triangle.2.circlepath", note: "맥이 켜져 있는 동안") {
                ForEach(Self.workers, id: \.name) { w in workerRow(w) }
            }
            section("내가 할 일", icon: "hand.tap", note: "맥 꺼져도 됨") {
                approvalsRow
            }
            Text("게시·발행(위키·인스타·Threads)은 실패해도 다시 하지 않아요. 승인 없이 올리는 것도 없어요.")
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
            Text("한국 시간 · 맥이 이 시간표대로 일해요").font(.system(size: 12)).foregroundStyle(JARVISPalette.muted)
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

    private var lockScreenCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.iphone").font(.system(size: 18)).foregroundStyle(JARVISPalette.gold)
            VStack(alignment: .leading, spacing: 2) {
                Text("잠금화면에 이디스").font(.system(size: 14, weight: .semibold))
                Text(liveNote.isEmpty ? (snap?["liveActivity"] as? String ?? "밤 사슬이 시작되면 저절로 떠요") : liveNote)
                    .font(.system(size: 11)).foregroundStyle(JARVISPalette.muted)
            }
            Spacer()
            Button(liveOn ? "내리기" : "띄우기") {
                if liveOn {
                    JARVISLiveWork.shared.endAll()
                    liveOn = false
                    liveNote = "내렸어요"
                } else {
                    let ok = JARVISLiveWork.shared.startLocal(Self.state(from: snap))
                    liveOn = ok
                    liveNote = ok ? "떠 있어요 · 맥이 상태를 계속 고쳐요" : "아이폰 설정에서 이디스 실시간 현황을 켜 주세요"
                }
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(JARVISPalette.black)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Capsule().fill(JARVISPalette.gold))
        }
        .padding(14)
        .roomGlass(RoundedRectangle(cornerRadius: 20, style: .continuous))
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
        return line(time: "아무 때", name: "승인 탭 · 레터 탭에서 승인",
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
        liveOn = JARVISLiveWork.shared.isRunning
        if liveOn { JARVISLiveWork.shared.update(Self.state(from: obj)) }
    }

    private static func cached() -> [String: Any]? {
        JARVISReplyCache.load("workSnapshot").flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
    }

    static func state(from snap: [String: Any]?) -> EidisWorkAttributes.ContentState {
        let chain = (snap?["chain"] as? [[String]]) ?? []
        let steps = chain.count == 12 ? Array(chain[2..<10]) : []
        let step = (steps.firstIndex { $0[eidis: 2] == "run" }).map { $0 + 1 } ?? 0
        let log = (snap?["log"] as? [String]) ?? []
        return .init(head: String((snap?["head"] as? String ?? "이디스").prefix(40)),
                     sub: String((log.last ?? snap?["sub"] as? String ?? "").prefix(60)),
                     tone: snap?["tone"] as? String ?? "idle",
                     done: snap?["chainDone"] as? Int ?? 0, total: 8, step: step,
                     at: Date().timeIntervalSince1970)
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

// MARK: - 잠금화면 "이디스 지금" (Live Activity)

/// 토큰은 맥으로 보낸다 (보내기 대기함 → 근거리·Tailscale). 맥이 꺼져 있으면 담아 뒀다가 켜질 때 보낸다.
/// - start: 맥이 밤 사슬 시작 때 잠금화면을 켤 수 있는 토큰 (push-to-start)
/// - update: 켜진 활동을 맥이 고칠 수 있는 토큰
@MainActor
final class JARVISLiveWork {
    static let shared = JARVISLiveWork()
    private var watching: Set<String> = []
    private var observing = false

    #if DEBUG
    private let environment = "sandbox"
    #else
    private let environment = "production"
    #endif

    var isRunning: Bool { Activity<EidisWorkAttributes>.activities.contains { $0.activityState == .active || $0.activityState == .stale } }

    /// 앱이 켜질 때(백그라운드로 깨워졌을 때 포함) 한 번
    func observe() {
        guard !observing else { return }
        observing = true
        if #available(iOS 17.2, *) {
            Task {
                for await data in Activity<EidisWorkAttributes>.pushToStartTokenUpdates {
                    send(type: "start", token: data, id: "start")
                }
            }
        }
        for activity in Activity<EidisWorkAttributes>.activities { watch(activity) }
        Task {
            for await activity in Activity<EidisWorkAttributes>.activityUpdates { watch(activity) }
        }
    }

    private func watch(_ activity: Activity<EidisWorkAttributes>) {
        guard !watching.contains(activity.id) else { return }
        watching.insert(activity.id)
        Task {
            for await data in activity.pushTokenUpdates { send(type: "update", token: data, id: activity.id) }
        }
        Task {
            for await state in activity.activityStateUpdates where state == .ended || state == .dismissed {
                send(type: "ended", token: nil, id: activity.id)
            }
        }
    }

    private func send(type: String, token: Data?, id: String) {
        let hex = token.map { $0.map { String(format: "%02x", $0) }.joined() } ?? ""
        let sentKey = "eidis.live.sent.\(type).\(id)"
        if !hex.isEmpty, UserDefaults.standard.string(forKey: sentKey) == hex { return }
        var object: [String: Any] = ["kind": "liveActivityToken", "type": type, "id": id, "environment": environment]
        if !hex.isEmpty { object["token"] = hex }
        JARVISOutbox.add(object, expect: "liveActivityTokenSaved", label: "잠금화면 이디스 연결")
        if !hex.isEmpty { UserDefaults.standard.set(hex, forKey: sentKey) }
        JARVISOutbox.flush { _, _ in }
    }

    @discardableResult
    func startLocal(_ state: EidisWorkAttributes.ContentState) -> Bool {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return false }
        if isRunning { update(state); return true }
        do {
            let activity = try Activity.request(attributes: EidisWorkAttributes(title: "이디스"),
                                                content: .init(state: state, staleDate: nil), pushType: .token)
            watch(activity)
            return true
        } catch {
            return false
        }
    }

    func update(_ state: EidisWorkAttributes.ContentState) {
        for activity in Activity<EidisWorkAttributes>.activities {
            let old = activity.content.state
            guard old.head != state.head || old.sub != state.sub || old.tone != state.tone || old.done != state.done else { continue }
            Task { await activity.update(.init(state: state, staleDate: nil)) }
        }
    }

    func endAll() {
        for activity in Activity<EidisWorkAttributes>.activities {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }
}

private extension Array {
    subscript(eidis index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
