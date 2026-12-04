import Foundation
import AppKit

/// 이디스 수리공을 부르는 쪽 (2026-12-05 DECHIVE: "오류 생기면 이제 혼자서 알아서 고쳐야지").
/// 5분마다 작업실 보고서를 보고, 새 오류가 있으면 서버 수리공(jarvis/repair.py)에게 하나씩 맡긴다.
/// - 도는 일이 있으면 기다린다 (밤 사슬 단계와 같은 파일을 동시에 만지지 않게).
/// - 같은 날 같은 역은 한 번만 맡긴다. 못 고치면 작업실에 "이디스가 못 고침"으로 남고 DECHIVE 몫이 된다.
/// - 수리공이 Swift를 고쳐 새 빌드를 만들었으면(install-pending.json) 도는 일이 없을 때 직접 설치한다.
@MainActor
final class EidisRepair {
    static let shared = EidisRepair()
    /// 켜자마자는 보지 않는다: 2026-12-05 설치 직후 서버가 뜨는 중이던 "로컬 서버 응답 없음"을 바로 수리로 보냈다.
    private var lastCheck = Date()
    /// 지난번(5분 전)에도 보였던 오류만 맡긴다 — 잠깐 스쳐 간 오류로 수리공을 부르지 않게.
    private var seenBefore: Set<String> = []

    nonisolated static let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-lab/workroom")
    nonisolated static var repairsFile: URL { root.appendingPathComponent("repairs.json") }
    private static var installFile: URL { root.appendingPathComponent("install-pending.json") }
    private static let repo = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/JARVIS-FULLSCREEN-PREVIEW")

    func tick() async {
        guard Date().timeIntervalSince(lastCheck) > 300 else { return }
        lastCheck = Date()
        // 2026-12-05: video: nil 고정이면 서버가 살아있어도 "로컬 서버"가 항상 오류로 나와 수리공을 계속 불렀음.
        let video = await JarvisYouTubeExperiments.request("/api/workroom").json
        let r = EidisWorkroom.report(video: video)
        guard r.now.isEmpty else { seenBefore = []; return }      // 도는 일이 끝난 뒤에
        if installIfPending() { return }
        let running = Self.repairs().contains { $0["state"] as? String == "running" }
        guard !running else { return }
        let day = JarvisWikiNightShift.dayKey()
        let previous = seenBefore
        seenBefore = Set(r.problems.map(\.key))
        for p in r.problems where previous.contains(p.key) {
            let key = "eidis.repair.tried.\(day).\(p.key)"
            guard !UserDefaults.standard.bool(forKey: key) else { continue }
            let (reply, error) = await JarvisYouTubeExperiments.request("/api/workroom/repair",
                ["name": p.key, "detail": p.detail, "day": day, "time": p.time])
            if reply?["started"] as? Bool == true {
                UserDefaults.standard.set(true, forKey: key)
                NSLog("EIDIS repair started: \(p.key)")
            } else {
                NSLog("EIDIS repair not started: \(p.key) · \(error ?? "?")")
            }
            return                                                // 한 번에 하나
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
