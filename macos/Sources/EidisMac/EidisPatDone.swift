import Foundation

/// 2026-12-11 DECHIVE: "작업이 끝나면 핸드폰 어플로 '주인님 낮에 할 일을 끝냈어요! 쓰담쓰담해주세요' 라고 알림오게 하자"
/// - 한 줄(수집 → AI Update → Knowledge → 레터 → 위키 초안 → 위키 검증)이 다 끝나고 도는 일이 하나도 없으면 폰에 한 번 알린다.
/// - 줄마다 한 번만 (UserDefaults eidis.patDone.<줄이름>). 오래된 줄(시작 14시간 넘음)은 알리지 않는다 — 앱을 다시 켰을 때 옛 줄로 울리지 않게.
/// - 밤 줄(00:00 수집)은 새벽에 깨우지 않게 07:00이 지나서 보낸다.
/// - 알림을 누르면 폰 '이디스의 하루'(쓰담쓰담 버튼이 있는 곳)로 간다.
/// 이 알림은 폰 대화처럼 DECHIVE가 직접 정한 '주인님' 호칭을 쓴다.
enum EidisPatDone {
    nonisolated static let maxAge: TimeInterval = 14 * 3600
    nonisolated static let quietUntilMinute = 7 * 60

    /// 낮 줄이면 "낮에", 밤 줄이면 "밤에"
    nonisolated static func when(lineKey: String) -> String { lineKey.hasSuffix("-1200") ? "낮에" : (lineKey.contains("-") ? "아까" : "밤에") }

    nonisolated static func title(lineKey: String) -> String {
        "주인님, \(when(lineKey: lineKey)) 할 일을 끝냈어요! 쓰담쓰담해 주세요 🥹"
    }

    nonisolated static func body(waiting: Int) -> String {
        (waiting > 0 ? "승인할 초안 \(waiting)개가 기다려요. " : "") + "눌러서 쓰담쓰담 →"
    }

    /// 보낼 때인가 (순수 판단 — 시험용)
    nonisolated static func due(lineKey: String, startedAt: Date, now: Date, minute: Int,
                                stepsDone: Bool, anythingRunning: Bool, alreadySent: Bool) -> Bool {
        guard !alreadySent, stepsDone, !anythingRunning else { return false }
        guard now.timeIntervalSince(startedAt) < maxAge, now.timeIntervalSince(startedAt) > 5 * 60 else { return false }
        if minute < quietUntilMinute { return false }     // 새벽엔 기다렸다가 07:00 넘어서
        return true
    }

    /// 2026-12-12 DECHIVE "작업 끝나면 작업 끝나면서 원래 화면 첫화면으로 돌아가게 해":
    /// 한 줄이 다 끝나면(도는 일 없음) 작업실·수집실 화면을 닫고 방 첫 화면으로 — 줄마다 한 번, 새벽에도 바로.
    nonisolated static func homeDue(startedAt: Date, now: Date, stepsDone: Bool, anythingRunning: Bool, alreadyDone: Bool) -> Bool {
        guard !alreadyDone, stepsDone, !anythingRunning else { return false }
        return now.timeIntervalSince(startedAt) < maxAge && now.timeIntervalSince(startedAt) > 5 * 60
    }

    @MainActor
    static func goHome(line: (key: String, startedAt: Date), now: Date, stepsDone: Bool, running: Bool) {
        let key = "eidis.homeAfter." + line.key
        guard homeDue(startedAt: line.startedAt, now: now, stepsDone: stepsDone, anythingRunning: running,
                      alreadyDone: UserDefaults.standard.bool(forKey: key)) else { return }
        UserDefaults.standard.set(true, forKey: key)
        NSLog("EIDIS line %@ done → back to the room's first screen", line.key)
        EidisStudio.shared.close()
        JarvisRoomScene.Bridge.run("eidis.collect && eidis.collect.state && eidis.collect.state() !== 'off' && eidis.collect.leave()")
    }

    @MainActor
    static func tick(now: Date = Date()) {
        guard let line = EidisNightChain.line() else { return }
        let stepsDoneNow = [EidisNightChain.Step.letter, .wikiDraft, .wikiVerify].allSatisfy { EidisNightChain.done($0, now: now) }
        let runningNow = !EidisWorkroom.report(video: nil, now: now).now.filter { !$0.name.contains("영상") }.isEmpty
        goHome(line: line, now: now, stepsDone: stepsDoneNow, running: runningNow)
        let key = "eidis.patDone." + line.key
        let sent = UserDefaults.standard.bool(forKey: key)
        guard !sent else { return }
        let stepsDone = [EidisNightChain.Step.letter, .wikiDraft, .wikiVerify].allSatisfy { EidisNightChain.done($0, now: now) }
        let report = EidisWorkroom.report(video: nil, now: now)
        let running = !report.now.filter { !$0.name.contains("영상") }.isEmpty
        guard due(lineKey: line.key, startedAt: line.startedAt, now: now, minute: JarvisWikiNightShift.minutes(now),
                  stepsDone: stepsDone, anythingRunning: running, alreadySent: sent) else { return }
        UserDefaults.standard.set(true, forKey: key)
        let waiting = report.waiting     // 폰 승인 탭과 같은 수
        NSLog("EIDIS pat-done push for line %@", line.key)
        JarvisPushNotifier.shared.send(title: title(lineKey: line.key), body: body(waiting: waiting), page: "eidisday")
    }
}
