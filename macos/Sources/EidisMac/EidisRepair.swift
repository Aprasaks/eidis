import Foundation
import AppKit

/// 이디스 수리공을 부르는 쪽 (2026-12-05 DECHIVE: "오류 생기면 이제 혼자서 알아서 고쳐야지").
/// 2분마다 작업실 보고서를 보고, 오류가 있으면 먼저 그 단계를 한 번 더 하고(EidisRetry), 그래도 실패하면 서버 수리공(jarvis/repair.py)에게 하나씩 맡긴다. 수리공이 고치면 한 번 더 한다.
/// - 도는 일이 있으면 기다린다 (밤 사슬 단계와 같은 파일을 동시에 만지지 않게).
/// - 같은 날 같은 역은 한 번만 맡긴다. 못 고치면 작업실에 "이디스가 못 고침"으로 남고 DECHIVE 몫이 된다.
/// - 수리공이 Swift를 고쳐 새 빌드를 만들었으면(install-pending.json) 도는 일이 없을 때 직접 설치한다.
@MainActor
final class EidisRepair {
    static let shared = EidisRepair()
    /// 켜자마자는 보지 않는다: 2026-12-05 설치 직후 서버가 뜨는 중이던 "로컬 서버 응답 없음"을 바로 수리로 보냈다.
    private var lastCheck = Date()
    /// 지난번(2분 전)에도 보였던 오류만 맡긴다 — 잠깐 스쳐 간 오류로 수리공을 부르지 않게.
    private var seenBefore: Set<String> = []

    nonisolated static let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-lab/workroom")
    nonisolated static var repairsFile: URL { root.appendingPathComponent("repairs.json") }
    private static var installFile: URL { root.appendingPathComponent("install-pending.json") }
    private static let repo = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/JARVIS-FULLSCREEN-PREVIEW")

    func tick() async {
        // 2026-12-05: 5분 → 2분. "그냥 한 번 더"가 빨리 돌아야 사슬이 덜 밀린다.
        guard Date().timeIntervalSince(lastCheck) > 120 else { return }
        lastCheck = Date()
        // 2026-12-05: video: nil 고정이면 서버가 살아있어도 "로컬 서버"가 항상 오류로 나와 수리공을 계속 불렀음.
        let video = await JarvisYouTubeExperiments.request("/api/workroom").json
        let r = EidisWorkroom.report(video: video)
        guard r.now.isEmpty else { seenBefore = []; return }      // 도는 일이 끝난 뒤에
        if installIfPending() { return }
        guard !Self.repairRunning() else { return }
        let day = JarvisWikiNightShift.dayKey()

        // ③ 수리공이 고쳤다고 하면 그 단계를 한 번 더 → 사슬이 이어진다
        for rep in Self.repairs() where rep["day"] as? String == day && rep["state"] as? String == "fixed" {
            guard let key = rep["name"] as? String, EidisRetry.keys.contains(key),
                  !EidisRetry.did(key, day: day, by: "repair"), EidisRetry.stillFailed(key, day: day) else { continue }
            if await EidisRetry.run(key, day: day, by: "repair", detail: rep["note"] as? String ?? "") { return }
        }

        let previous = seenBefore
        seenBefore = Set(r.problems.map(\.key))
        // 2026-12-09 오류함: 두 번 연속 보인 실패는 오류함에 · 사라진 것은 '해결'로 닫는다 (Knowledge는 작업대가 직접 적는다)
        EidisErrorBox.resolveGone(stillFailing: seenBefore, day: day)
        for p in r.problems where previous.contains(p.key) && p.key != "Knowledge" {
            let open = EidisErrorBox.get(EidisErrorBox.area(p.key), EidisErrorBox.key(p.key, day: day))
            if open == nil || open?["state"] as? String == "resolved" || open?["reason"] as? String != p.detail {
                if open?["state"] as? String != "escalated" { EidisErrorBox.fail(name: p.key, day: day, reason: p.detail) }
            }
        }
        for p in r.problems where previous.contains(p.key) {
            // Codex 한도 때문이면 고칠 게 아니라 기다릴 일 (2026-12-05)
            if EidisCodexLimit.codexKeys.contains(p.key), EidisCodexLimit.active() { continue }
            // ① 처음 실패면 그냥 한 번 더 (코드는 안 건드린다: 한도·잠깐 끊김·명령 실수는 대부분 여기서 끝난다)
            if EidisRetry.keys.contains(p.key), !EidisRetry.did(p.key, day: day, by: "auto"),
               await EidisRetry.run(p.key, day: day, by: "auto", detail: p.detail) {
                EidisErrorBox.note(name: p.key, day: day, ev: "다시", text: "그대로 한 번 더 돌림", state: "retrying")
                return
            }
            // ② 한 번 더 해도 실패(또는 다시 할 수 없는 역)면 수리공
            // 2026-12-11: 예전엔 '오늘 이 역 수리함' 한 칸이라, 12/10 14시 망 오류를 고친 뒤 20:41에 난 다른 오류(400)가
            // 다시·수리 없이 바로 넘김이 됐다 → 오류 내용마다 따로 센다. 같은 역은 하루 최대 3번까지만 수리공을 부른다.
            let key = "eidis.repair.tried.\(day).\(p.key)"
            let triedList = UserDefaults.standard.stringArray(forKey: key + ".errors") ?? []
            guard !Self.alreadyRepaired(detail: p.detail, tried: triedList,
                                         legacy: UserDefaults.standard.object(forKey: key) as? Bool == true) else {
                // 수리까지 했는데 또 실패 → DECHIVE 몫 (한 번만)
                let box = EidisErrorBox.get(EidisErrorBox.area(p.key), EidisErrorBox.key(p.key, day: day))
                if p.key != "Knowledge", !Self.repairRunning(), let st = box?["state"] as? String, st != "escalated", st != "resolved" {
                    EidisErrorBox.escalate(name: p.key, day: day, why: "다시 하고 고쳐도 실패 · " + p.detail)
                    EidisErrorBox.speak(text: "\(p.key)는 다시 하고 고쳐도 안 됐어요. 폰 승인 탭 오류함에 남겨 뒀어요.",
                                       key: "box-escalate-\(day)-\(p.key)")
                }
                continue
            }
            // 2026-12-16: 이유가 빈 오류는 수리공이 "name, detail, day가 필요해요"로 거절해 2분마다 헛돌았다 → 빈 이유를 채워 보낸다.
            let detail = Self.repairDetail(name: p.key, detail: p.detail)
            let (reply, error) = await JarvisYouTubeExperiments.request("/api/workroom/repair",
                ["name": p.key, "detail": detail, "day": day, "time": p.time])
            if reply?["started"] as? Bool == true {
                UserDefaults.standard.set(triedList + [Self.errorMark(p.detail)], forKey: key + ".errors")
                NSLog("EIDIS repair started: \(p.key)")
            } else {
                NSLog("EIDIS repair not started: \(p.key) · \(error ?? "?")")
                // 2026-12-16: 못 부른 것도 한 번 센다 → 같은 오류로 끝없이 다시 부르지 않고, 다음엔 DECHIVE 몫으로 넘긴다.
                UserDefaults.standard.set(triedList + [Self.errorMark(p.detail)], forKey: key + ".errors")
                if p.key != "Knowledge" {
                    EidisErrorBox.note(name: p.key, day: day, ev: "수리 못 부름", text: error ?? "서버 응답 없음")
                }
            }
            return                                                // 한 번에 하나
        }
    }

    /// 수리공에게 보낼 오류 문구 (빈 이유면 "결과 기록 없음"으로 채운다 · 서버는 빈 문구를 거절한다)
    nonisolated static func repairDetail(name: String, detail: String) -> String {
        let d = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        let bare = d.trimmingCharacters(in: CharacterSet(charactersIn: "·: -"))
        return bare.isEmpty ? "\(name) 실패 · 결과 기록 없음 (이유가 비어 있음)" : d
    }

    /// 하루에 같은 역을 수리공에게 맡기는 최대 횟수 (오류 내용이 매번 달라도 끝없이 부르지 않게)
    nonisolated static let maxRepairsPerDay = 3

    /// 오류 한 줄을 비교용으로 줄인다: 앞뒤 공백을 빼고 앞 160자만.
    nonisolated static func errorMark(_ detail: String) -> String {
        String(detail.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
    }

    /// 이 오류로 오늘 이미 수리공을 불렀나 (또는 오늘 한도를 다 썼나) → 그렇다면 다시 부르지 않고 DECHIVE 몫으로 넘긴다.
    /// legacy: 예전 방식(역마다 한 칸) 표시만 있는 날은 무슨 오류였는지 모르니 수리한 것으로 본다.
    nonisolated static func alreadyRepaired(detail: String, tried: [String], legacy: Bool) -> Bool {
        if tried.isEmpty { return legacy }
        return tried.contains(errorMark(detail)) || tried.count >= maxRepairsPerDay
    }

    /// 수리공이 도는 중이면 밤 사슬은 다음 단계를 시작하지 않는다 (같은 파일을 동시에 만지지 않게).
    nonisolated static func repairRunning(now: Date = Date()) -> Bool {
        repairs().contains { r in
            guard r["state"] as? String == "running" else { return false }
            // 수리 제한 시간(45분)보다 오래 "running"이면 끊긴 것으로 본다
            let at = (r["at"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) } ?? .distantPast
            return now.timeIntervalSince(at) < 50 * 60
        }
    }

    /// 수리 기록 (서버가 쓴다): [{id, day, name, state: running|fixed|failed, note, cause, doing, at}]
    nonisolated static func repairs() -> [[String: Any]] {
        (try? Data(contentsOf: repairsFile)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? []
    }

    /// 새 빌드가 준비돼 있으면 설치한다 (앱이 꺼졌다 다시 켜진다). 설치 스크립트는 앱과 따로 돈다.
    private func installIfPending() -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: Self.installFile.path) else { return false }
        try? fm.removeItem(at: Self.installFile)
        let script = Self.repo.appendingPathComponent("macos/scripts/install-app.sh").path
        guard fm.fileExists(atPath: script) else { return false }
        // 2026-12-05 01:48: 예전엔 자식 스크립트가 pkill로 앱을 끄려 했는데 앱이 꺼지지 않은 채 설치가 진행됐고,
        // 설치 스크립트가 로컬 서버만 끈 뒤 새 앱을 못 띄워 08:44까지 서버 없이 옛 앱이 돌았다.
        // 이제는 앱이 스스로 정상 종료하고, 따로 도는 스크립트가 앱이 완전히 꺼진 걸 확인한 뒤 설치·실행한다.
        let pid = ProcessInfo.processInfo.processIdentifier
        let app = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/JARVIS.app").path
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", """
            for i in $(seq 1 120); do /bin/kill -0 \(pid) 2>/dev/null || break; sleep 0.5; done
            sleep 1; /bin/bash "$0" >> "$1" 2>&1
            sleep 5; /usr/bin/pgrep -x EidisMac >/dev/null || /usr/bin/open -a "$2"
            """, script, Self.root.appendingPathComponent("install.log").path, app]
        p.currentDirectoryURL = Self.repo
        do { try p.run() } catch { return false }
        NSLog("EIDIS repair: quitting to install the new build")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { NSApp.terminate(nil) }
        return true
    }
}
