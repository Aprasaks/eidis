import AppKit
import ScreenCaptureKit
import AVFoundation

/// 2026-12-08 DECHIVE "녹화 버튼을 하나 만들자 · 12시 되면 너가 녹화 버튼 누르고 수집하는 거야 · 수집 끝 하면 바로 녹화 종료"
///  - 이디스 화면(이 앱의 창만)과 이 앱 소리(이디스 혼잣말)를 ~/Movies/EIDIS/에 .mov로 녹화한다. 다른 앱 창·알림은 안 찍힌다.
///  - 방 오른쪽 아래(옛 채팅 버튼 자리) REC 버튼으로 켜고 끈다. 평소 회색, 켜면 E가 그 위에서 점프하고 빨간색이 된다.
///  - 12:00 정시 수집은 시작 전에 저절로 녹화를 켠다. 작업실에서 "오늘 수집 끝!" 말풍선이 사라지면 저절로 멈춘다.
///  - 화면 녹화 권한이 없으면 아무것도 안 찍고 상태만 남긴다(권한은 사용자가 시스템 설정에서 준다).
///  - 안전: 최대 25분이면 저절로 멈춘다. 끄기: defaults write <앱> eidis.recorder.autoNoon -bool false
@MainActor
final class EidisRecorder: NSObject, SCRecordingOutputDelegate, SCStreamDelegate {
    static let shared = EidisRecorder()

    private(set) var recording = false
    private(set) var status = ""
    private var stream: SCStream?
    private var output: SCRecordingOutput?
    private var fileURL: URL?
    private var startedAt: Date?
    private var guardTask: Task<Void, Never>?
    private var starting = false

    static let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/EIDIS")
    static let maxSeconds: Double = 25 * 60

    /// 정시 수집 중 12:00이면 녹화부터 (사유 "schedule 2026-12-08 12:00")
    nonisolated static func shouldAutoRecord(reason: String) -> Bool {
        reason.hasPrefix("schedule ") && reason.hasSuffix(" 12:00")
            && (UserDefaults.standard.object(forKey: "eidis.recorder.autoNoon") as? Bool ?? true)
    }

    func toggle() { recording || starting ? stop(reason: "버튼") : start(reason: "버튼") }

    func start(reason: String) { Task { @MainActor in _ = await begin(reason: reason) } }

    /// 녹화를 켜고, 방에서 E가 REC 위로 가서 점프하면 빨갛게 바뀐다 (2026-12-08 DECHIVE).
    /// 켜지면 인트로(약 5초)가 끝날 때까지 기다렸다 true. 수집은 이게 끝난 뒤 시작한다.
    @discardableResult
    func begin(reason: String) async -> Bool {
        guard !recording, !starting else { return false }
        starting = true
        defer { starting = false }
        do {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                let pid = ProcessInfo.processInfo.processIdentifier, bid = Bundle.main.bundleIdentifier
                let me = content.applications.filter { $0.processID == pid || (bid != nil && $0.bundleIdentifier == bid) }
                let screen = NSScreen.main ?? NSScreen.screens.first
                let shownID = (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
                guard let display = content.displays.first(where: { $0.displayID == shownID }) ?? content.displays.first, !me.isEmpty else {
                    note("녹화할 화면을 못 찾았어요"); return false
                }
                let scale = screen?.backingScaleFactor ?? 2
                let filter = SCContentFilter(display: display, including: me, exceptingWindows: [])
                let cfg = SCStreamConfiguration()
                cfg.width = Int(Double(display.width) * scale)
                cfg.height = Int(Double(display.height) * scale)
                cfg.minimumFrameInterval = CMTime(value: 1, timescale: 30)
                cfg.queueDepth = 6
                cfg.showsCursor = false
                cfg.capturesAudio = false                   // 2026-12-08 DECHIVE "음성도 싹 빼자": 소리 없이 화면만 (소리는 편집 때)

                try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
                let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"
                let url = Self.folder.appendingPathComponent("EIDIS-\(f.string(from: Date())).mov")
                let rc = SCRecordingOutputConfiguration()
                rc.outputURL = url
                rc.outputFileType = .mov
                rc.videoCodecType = .hevc

                let s = SCStream(filter: filter, configuration: cfg, delegate: self)
                let o = SCRecordingOutput(configuration: rc, delegate: self)
                try s.addRecordingOutput(o)
                try await s.startCapture()
                stream = s; output = o; fileURL = url; startedAt = Date(); recording = true
                note("녹화 시작 (\(reason)) → \(url.lastPathComponent)")
                // 회색 REC 위에서 E가 점프 → 빨간 REC (방이 아니면 바로 빨갛게)
                JarvisRoomScene.Bridge.run("eidis.recIntro ? eidis.recIntro() : (eidis.rec && eidis.rec(true))")
                guardTask?.cancel()
                guardTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(Self.maxSeconds))
                    guard !Task.isCancelled else { return }
                    self?.stop(reason: "최대 길이")
                }
                try? await Task.sleep(for: .milliseconds(5_200))   // 인트로(걸어가서 점프)가 끝날 때까지
                return true
            }
        } catch {
            note("녹화 못 함: \(error.localizedDescription) — 시스템 설정 › 개인정보 보호 › 화면 및 시스템 오디오 녹화에서 JARVIS를 켜 주세요")
            push()
            return false
        }
    }

    func stop(reason: String) {
        guard recording, let s = stream else { return }
        recording = false
        guardTask?.cancel(); guardTask = nil
        let url = fileURL, secs = Date().timeIntervalSince(startedAt ?? Date())
        stream = nil
        push()
        Task { @MainActor in
            try? await s.stopCapture()
            if let o = output { try? s.removeRecordingOutput(o) }
            output = nil
            note(String(format: "녹화 끝 (%@) %.0f초 → %@", reason, secs, url?.path ?? "-"))
        }
    }

    /// 장면(작업실 말풍선)이 "수집 끝"을 알리면 1초 뒤 멈춘다
    func collectDone() {
        guard recording else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            stop(reason: "수집 끝")
        }
    }

    /// 방 장면의 버튼 색을 맞춘다 (회색 = 대기 · 빨강 = 녹화 중)
    func push() {
        JarvisRoomScene.Bridge.run("eidis.rec && eidis.rec(\(recording ? "true" : "false"))")
    }

    private func note(_ t: String) {
        status = t
        NSLog("EIDIS recorder: %@", t)
        let log = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-lab/recorder.log")
        let line = ISO8601DateFormatter().string(from: Date()) + " " + t + "\n"
        if let h = try? FileHandle(forWritingTo: log) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
        else { try? line.write(to: log, atomically: true, encoding: .utf8) }
    }

    // MARK: 델리게이트 (어느 스레드에서든 온다)
    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        Task { @MainActor in self.note("녹화 실패: \(error.localizedDescription)"); self.recording = false; self.stream = nil; self.push() }
    }
    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            guard self.recording else { return }
            self.note("녹화가 멈췄어요: \(error.localizedDescription)"); self.recording = false; self.stream = nil; self.push()
        }
    }
}
