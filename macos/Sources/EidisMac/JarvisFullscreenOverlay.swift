import AppKit
import AVFoundation
import Carbon
import SwiftUI
import Combine

// Keyboard invocation remains available independently of the opt-in DEKA experiment.
private final class JarvisOverlayHotkey {
    private var hotkey: EventHotKeyRef?
    private var escapeHotkey: EventHotKeyRef?
    private var microphoneHotkey: EventHotKeyRef?
    private var miniHotkey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    var onPress: (() -> Void)?
    var onEscape: (() -> Void)?
    var onMicrophone: (() -> Void)?
    var onMini: (() -> Void)?

    func install() -> Bool {
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                  eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let userData, let event else { return OSStatus(eventNotHandledErr) }
            let key = Unmanaged<JarvisOverlayHotkey>.fromOpaque(userData).takeUnretainedValue()
            var pressed = EventHotKeyID()
            let outcome = GetEventParameter(event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID), nil,
                MemoryLayout<EventHotKeyID>.size, nil, &pressed)
            guard outcome == noErr, pressed.signature == 0x4A415256 else {
                return OSStatus(eventNotHandledErr)
            }
            let hotkeyID = pressed.id
            DispatchQueue.main.async {
                switch hotkeyID {
                case 51: key.onPress?()
                case 52: key.onEscape?()
                case 53: key.onMicrophone?()
                case 54: key.onMini?()
                default: break
                }
            }
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard result == noErr else { return false }
        let identifier = EventHotKeyID(signature: 0x4A415256, id: 51) // JARV
        let registration = RegisterEventHotKey(UInt32(kVK_ANSI_J),
            UInt32(cmdKey | optionKey), identifier, GetApplicationEventTarget(), 0, &hotkey)
        if registration != noErr { uninstall(); return false }
        return true
    }

    /// Register Escape only while fullscreen JARVIS is visible. Unlike a local
    /// key monitor, Carbon receives Escape even if microphone permission UI
    /// or another app temporarily takes keyboard focus.
    func installEscape() -> Bool {
        guard escapeHotkey == nil else { return true }
        let identifier = EventHotKeyID(signature: 0x4A415256, id: 52)
        return RegisterEventHotKey(UInt32(kVK_Escape), 0, identifier,
            GetApplicationEventTarget(), 0, &escapeHotkey) == noErr
    }

    func installMini() -> Bool {
        guard miniHotkey == nil else { return true }
        let identifier = EventHotKeyID(signature: 0x4A415256, id: 54)
        return RegisterEventHotKey(UInt32(kVK_ANSI_S), UInt32(cmdKey | optionKey),
            identifier, GetApplicationEventTarget(), 0, &miniHotkey) == noErr
    }

    func uninstallEscape() {
        if let escapeHotkey { UnregisterEventHotKey(escapeHotkey) }
        escapeHotkey = nil
    }

    /// Opt-Space remains available when the embedded WebKit view owns focus.
    /// This shortcut is installed ONLY while the overlay is visible.
    func installMicrophone() -> Bool {
        guard microphoneHotkey == nil else { return true }
        let identifier = EventHotKeyID(signature: 0x4A415256, id: 53)
        return RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey), identifier,
            GetApplicationEventTarget(), 0, &microphoneHotkey) == noErr
    }

    func uninstallMicrophone() {
        if let microphoneHotkey { UnregisterEventHotKey(microphoneHotkey) }
        microphoneHotkey = nil
    }

    func uninstall() {
        uninstallEscape()
        uninstallMicrophone()
        if let miniHotkey { UnregisterEventHotKey(miniHotkey) }
        miniHotkey = nil
        if let hotkey { UnregisterEventHotKey(hotkey) }
        if let handler { RemoveEventHandler(handler) }
        hotkey = nil
        handler = nil
    }
    deinit { uninstall() }
}

private final class JarvisOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class JarvisVideoSurface: NSView {
    override func makeBackingLayer() -> CALayer { AVPlayerLayer() }
    var playerLayer: AVPlayerLayer? { layer as? AVPlayerLayer }
    override func layout() {
        super.layout()
        playerLayer?.frame = bounds
    }
}

// Keep fullscreen playback separate from the SwiftUI surface. Opening casual
// chat can invalidate or remount the video NSView; it must not restart the film.
final class JarvisVideoPlayback {
    let player = AVQueuePlayer()
    private let url: URL
    private var looper: AVPlayerLooper?
    private weak var activeSurface: JarvisVideoSurface?
    private var healthTimer: Timer?
    private var previousTime: Double?
    private var lastHealthyAt = Date()
    private var repairStage = 0
    private var lastRebuildAt = Date.distantPast

    init(url: URL) {
        self.url = url
        player.isMuted = true
        player.actionAtItemEnd = .none
        player.automaticallyWaitsToMinimizeStalling = false
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        // Long-lived fullscreen playback can lose its visible video while the
        // SwiftUI overlay and all APIs remain responsive. Observe the *real*
        // AVPlayer timeline and display layer instead of animating a fake core.
        healthTimer = Timer.scheduledTimer(withTimeInterval: 4.3, repeats: true) { [weak self] _ in
            self?.restorePlaybackIfStalled()
        }
    }

    func attach(surface: JarvisVideoSurface) {
        activeSurface = surface
        if surface.playerLayer?.player !== player {
            surface.playerLayer?.player = player
        }
        previousTime = nil
        lastHealthyAt = Date()
        repairStage = 0
        player.play()
    }

    private func restorePlaybackIfStalled() {
        guard let surface = activeSurface, surface.window?.isVisible == true else {
            // Do not start or rebuild the player when fullscreen is hidden.
            lastHealthyAt = Date()
            previousTime = nil
            repairStage = 0
            return
        }
        let now = Date()
        let time = CMTimeGetSeconds(player.currentTime())
        let progressed: Bool
        if time.isFinite, let previousTime {
            // 10-second source loops, so backward wrap is healthy progress.
            progressed = abs(time - previousTime) > 0.08
        } else {
            progressed = false
        }
        previousTime = time.isFinite ? time : nil
        let ready = surface.playerLayer?.isReadyForDisplay == true
        if progressed && ready {
            lastHealthyAt = now
            repairStage = 0
            return
        }
        guard now.timeIntervalSince(lastHealthyAt) >= 13 else { return }

        if repairStage == 0 {
            // Recover a lost display layer and a merely paused queue first.
            surface.playerLayer?.player = nil
            surface.playerLayer?.player = player
            player.play()
            repairStage = 1
            lastHealthyAt = now
            NSLog("JARVIS: core video recovery: reattached player layer")
            return
        }
        // If the AVPlayerLooper has stopped producing items after the first
        // repair, rebuild only its queue. Never recreate the SwiftUI window.
        guard now.timeIntervalSince(lastRebuildAt) >= 60 else { return }
        lastRebuildAt = now
        looper?.disableLooping()
        player.removeAllItems()
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        player.play()
        repairStage = 0
        lastHealthyAt = now
        previousTime = nil
        NSLog("JARVIS: core video recovery: rebuilt stopped looping queue")
    }

    deinit {
        healthTimer?.invalidate()
        player.pause()
    }
}

struct JarvisLoopingCore: NSViewRepresentable {
    let videoURL: URL
    let compact: Bool
    // Owned by the fullscreen view, not by the ephemeral NSView coordinator.
    var persistentPlayback: JarvisVideoPlayback? = nil

    final class Coordinator {
        let playback: JarvisVideoPlayback
        let persistent: Bool

        init(url: URL, persistentPlayback: JarvisVideoPlayback?) {
            self.persistent = persistentPlayback != nil
            self.playback = persistentPlayback ?? JarvisVideoPlayback(url: url)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(url: videoURL, persistentPlayback: persistentPlayback)
    }

    func makeNSView(context: Context) -> JarvisVideoSurface {
        let view = JarvisVideoSurface(frame: .zero)
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.clear.cgColor
        view.playerLayer?.backgroundColor = NSColor.clear.cgColor
        view.playerLayer?.isOpaque = false
        // 코어 영상의 검은 배경이 뒤의 금빛 잔해 위에 네모로 보이지 않게 '스크린' 합성 (검정 = 투명)
        view.playerLayer?.compositingFilter = "screenBlendMode"
        view.playerLayer?.videoGravity = compact ? .resizeAspectFill : .resizeAspect
        context.coordinator.playback.attach(surface: view)
        return view
    }

    func updateNSView(_ view: JarvisVideoSurface, context: Context) {
        view.playerLayer?.frame = view.bounds
        // SwiftUI updates may alter the crop, but never replace the player.
        view.playerLayer?.videoGravity = compact ? .resizeAspectFill : .resizeAspect
        if view.playerLayer?.player !== context.coordinator.playback.player {
            context.coordinator.playback.attach(surface: view)
        }
    }

    static func dismantleNSView(_ view: JarvisVideoSurface, coordinator: Coordinator) {
        view.playerLayer?.player = nil
        // Only transient secondary cores end playback on view teardown.
        // The fullscreen core keeps playing across chat/overview transitions.
        if !coordinator.persistent { coordinator.playback.player.pause() }
    }
}


/// The mini companion is intentionally just the gold core. It opens its
/// conversation on click and stays visible as a wake-word standby surface.
/// Dragging works on the core itself; hiding uses the existing mini shortcut.
private struct JarvisMiniCoreView: View {
    let videoURL: URL
    let diameter: CGFloat
    let openChat: () -> Void
    let dragCore: (CGSize) -> Void
    @State private var lastDragTranslation: CGSize = .zero

    var body: some View {
        Button(action: openChat) {
            JarvisLoopingCore(videoURL: videoURL, compact: true)
                .frame(width: diameter, height: diameter)
                .clipShape(Circle())
                .contentShape(Circle())
                .allowsHitTesting(false)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("이디스 일상 채팅 열기")
        .accessibilityIdentifier("jarvis-mini-open-chat")
        .frame(width: diameter, height: diameter)
        // A drag is different from a click; no visible handle is needed.
        .simultaneousGesture(
            DragGesture(minimumDistance: 9)
                .onChanged { value in
                    let delta = CGSize(
                        width: value.translation.width - lastDragTranslation.width,
                        height: value.translation.height - lastDragTranslation.height
                    )
                    lastDragTranslation = value.translation
                    dragCore(delta)
                }
                .onEnded { _ in lastDragTranslation = .zero }
        )
        .accessibilityIdentifier("jarvis-mini-core")
    }
}

private struct JarvisSummonedView: View {
    let videoURL: URL
    let corePlayback: JarvisVideoPlayback
    let dismiss: () -> Void
    let moveToAdjacentScreen: (Int) -> Void
    @ObservedObject var dialogue: JarvisOverlayConversation
    @ObservedObject var wake: JarvisDekaWake
    @ObservedObject var dashboard: JarvisOverlayDashboard
    @ObservedObject var browser: JarvisOverlayBrowser
    @ObservedObject var vault: JarvisKnowledgeVault
    @ObservedObject var liveDashboard: JarvisLiveDashboard
    @ObservedObject var stockBoard: JarvisStockBoard
    @ObservedObject var weatherCenter: JarvisWeatherCenter
    @ObservedObject var calendar: JarvisMacCalendarStore
    /// 프로젝트 보드 (창유리) — 내용이 모이면 다시 그린다
    @ObservedObject private var projectBoard = JarvisProjectBoard.shared
    @State private var typedText = ""
    @FocusState private var isInputFocused: Bool
    @State private var appeared = false
    /// 소환할 때 한 번: 설계도 선이 그어지며 금색 코어가 생기는 연출 (DECHIVE_Core_Form, 3초)
    @State private var formPlaying = JarvisCinematics.form != nil
    @State private var controlsHovered = false
    @State private var closeHovered = false
    @State private var showDiagnostics = false
    @State private var showChatMemoryReview = false
    /// 2026-12-06 DECHIVE "이디스 안에 채팅창": 채팅 패널 (⌥⌘K · 오른쪽 아래 버튼)
    @ObservedObject private var codeChat = EidisCodeChat.shared
    @State private var chatOffset = EidisChatPanel.savedOffset()
    /// 끌어 옮긴 채팅 패널이 이디스 화면 밖으로 나가지 않게
    private static func clampedChatOffset(_ o: CGSize, area: CGSize, width: CGFloat) -> CGSize {
        let minX: CGFloat = -(area.width - width - 56)
        let limitY: CGFloat = area.height * 0.09
        return CGSize(width: min(0, max(minX, o.width)), height: min(limitY, max(-limitY, o.height)))
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View { standardBody }

    private var standardBody: some View {
        GeometryReader { area in
            // EIDIS의 방 (2026-12-02): 날씨 · 일정 · 주식 · 프로젝트 보드는 방의 창유리에 피어난다 (JarvisRoomBoards).
            // 2026-12-03: 까만 배경의 예전 대시보드(전체 현황 · 오른쪽 작업 패널 · Chrome 사이드바)는 지웠다.
            let roomGlass = JarvisRoom.enabled && (!browser.isVisible || browser.roomDetail)
                && JarvisRoomBoards.handles(calendar: calendar, weather: weatherCenter, stock: stockBoard)
            // EIDIS의 방 (2026-12-02): 화면 전체가 방이다. 켜져 있으면 뉴런·금빛 코어 대신 방을 그린다 (JarvisRoom.swift).
            let roomMode = JarvisRoom.enabled
            let neuronMode = JarvisNeuron.enabled && !roomMode
            let fullBrain = min(area.size.width * 0.62, area.size.height * 0.95)
            let neuronHome = CGRect(x: (area.size.width - fullBrain) / 2, y: (area.size.height - fullBrain * 0.8) / 2,
                                    width: fullBrain, height: fullBrain * 0.8)
            ZStack {
                // Full-HD original has a black backdrop. Match it without
                // chroma-key artifacts or a visibly scaled transparency matte.
                Color.black.opacity(appeared ? 1 : 0)
                    .ignoresSafeArea()
                // 소환 연출: 코어 루프 자리에 생성 영상을 먼저 틀고, 끝나면 루프를 처음부터 이어 튼다
                if roomMode {
                    JarvisRoomBackdrop(wakeToken: dialogue.formReplay, rewakeToken: dialogue.rewakeCount,
                                       engaged: roomGlass || dialogue.isListening || dialogue.isThinking || dialogue.isSpeaking,
                                       board: roomGlass ? JarvisRoomBoards.payload(calendar: calendar, weather: weatherCenter, stock: stockBoard,
                                                                                    focus: dialogue.roomFocus) : nil,
                                       voice: JarvisRoomVoice.payload(listening: dialogue.isListening, thinking: dialogue.isThinking,
                                                                      speaking: dialogue.isSpeaking, heard: dialogue.liveTranscript,
                                                                      question: dialogue.question,
                                                                      reply: dialogue.streamingAnswer.isEmpty ? dialogue.answer : dialogue.streamingAnswer),
                                       level: { [weak d = dialogue] in d?.inputAmplitude ?? 0 },
                                       onMonitor: {
                                           // 2026-12-06: 책상 위 모니터를 누르면 작업실 상세 화면
                                           Task { @MainActor in
                                               let board = JarvisProjectBoard.shared
                                               _ = await board.open(.workroom)
                                               if board.project == .workroom { board.detailOpen = true }
                                           }
                                       })
                        .frame(width: area.size.width, height: area.size.height)
                        .position(x: area.size.width / 2, y: area.size.height / 2)
                        .opacity(appeared ? 1 : 0)
                    // 프로젝트 보드의 상세페이지: 방 안 밝은 유리 창 (방은 그대로 밝게, 보드는 뒤로 물러난다)
                    if roomGlass && browser.roomDetail, let url = browser.currentURL {
                        roomDetailPanel(url: url)
                            .frame(width: min(area.size.width * 0.60, 1240), height: area.size.height * 0.74)
                            .position(x: area.size.width * 0.56, y: area.size.height * 0.43)
                            .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.94)),
                                                    removal: .opacity.combined(with: .scale(scale: 0.97))))
                            .zIndex(6)
                    }
                    // 위키 "상태 보여 줘": 지식 계층(세포 지도)을 방 위 투명 유리에
                    if roomGlass && projectBoard.project == .wiki && projectBoard.hierarchyOpen {
                        JarvisWikiHierarchyLayer { _ = dialogue.closeWikiHierarchy() }
                            .frame(width: min(area.size.width * 0.86, 1500), height: area.size.height * 0.80)
                            .position(x: area.size.width / 2, y: area.size.height * 0.46)
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                            .zIndex(7)
                    }
                }
                if !roomMode && !neuronMode && formPlaying, let form = JarvisCinematics.form {
                    JarvisCinematicClip(url: form) {
                        corePlayback.player.seek(to: .zero)
                        withAnimation(.easeOut(duration: 0.2)) { formPlaying = false }
                    }
                    .frame(width: area.size.width, height: area.size.height)
                    .position(x: area.size.width / 2, y: area.size.height / 2)
                    .zIndex(10)
                    .allowsHitTesting(false)
                }
                if neuronMode {
                    JarvisNeuronField(home: neuronHome, target: nil,
                                      activity: dialogue.isThinking ? 1 : (dialogue.isSpeaking ? 0.7 : (dialogue.isListening ? 0.55 : 0.12)),
                                      igniteToken: dialogue.formReplay)
                        .frame(width: area.size.width, height: area.size.height)
                        .position(x: area.size.width / 2, y: area.size.height / 2)
                        .opacity(appeared ? 1 : 0)
                } else if !roomMode {
                JarvisLoopingCore(videoURL: videoURL, compact: false,
                                  persistentPlayback: corePlayback)
                    .onChange(of: dialogue.formReplay) { _, _ in
                        guard JarvisCinematics.form != nil else { return }
                        formPlaying = false
                        DispatchQueue.main.async { formPlaying = true }
                    }
                    .frame(width: area.size.width, height: area.size.height)
                    .position(x: area.size.width / 2, y: area.size.height / 2)
                    .opacity(formPlaying ? 0 : (appeared ? 1 : 0))
                    .allowsHitTesting(false)
                }
                // 2026-12-06: 이디스 안의 채팅 (음성과 같은 머리·명령, 어느 화면 위에서도 맨 앞)
                let chatWidth = min(area.size.width * 0.40, 720)
                if codeChat.roomOpen {
                    EidisChatPanel(dialogue: dialogue, chat: codeChat, offset: $chatOffset)
                        .frame(width: chatWidth, height: area.size.height * 0.80)
                        .background(Color(red: 0.05, green: 0.045, blue: 0.08).opacity(0.97),
                                    in: RoundedRectangle(cornerRadius: 22))
                        .overlay(RoundedRectangle(cornerRadius: 22).stroke(Color.white.opacity(0.18), lineWidth: 1))
                        .position(x: area.size.width - chatWidth / 2 - 28, y: area.size.height * 0.5)
                        // 끌어서 옮긴 만큼 (화면 밖으로는 못 나가게)
                        .offset(Self.clampedChatOffset(chatOffset, area: area.size, width: chatWidth))
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                        .zIndex(20)
                } else {
                    Button { withAnimation(.easeOut(duration: 0.25)) { codeChat.roomOpen = true } } label: {
                        Label("채팅", systemImage: "text.bubble").font(.eidis(size: 13))
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            .background(Color.black.opacity(0.45), in: Capsule())
                            .overlay(Capsule().stroke(Color.white.opacity(0.25), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .help("⌥⌘K")
                    .position(x: area.size.width - 100, y: area.size.height - 44)
                    .zIndex(20)
                }

            }
            .frame(width: area.size.width, height: area.size.height)
            // Drag the hologram left/right to move it between physical screens.
            // This never changes the user's macOS Spaces or rearranges windows.
            .simultaneousGesture(
                DragGesture(minimumDistance: 80)
                    .onEnded { value in
                        // Browsing gestures inside the right-side panel must
                        // navigate that page, not move JARVIS to another monitor.
                        // Dragging the fixed conversation workspace should
                        // never move the entire fullscreen panel away.
                        if abs(value.translation.width) > 100 &&
                           abs(value.translation.width) > abs(value.translation.height) * 1.25 {
                            moveToAdjacentScreen(value.translation.width < 0 ? 1 : -1)
                        }
                    }
            )
        }
        .onAppear {
            if reduceMotion { appeared = true }
            else { withAnimation(.easeInOut(duration: 0.36)) { appeared = true } }
        }
    }

    private var restingControls: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Button { dialogue.toggleMicrophone() } label: {
                    Label(dialogue.isListening ? "질문 마치기" :
                          (dialogue.isThinking || dialogue.isSpeaking ? "끼어들기" : "대화 시작"),
                          systemImage: dialogue.isListening ? "stop.circle.fill" : "mic.fill")
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("jarvis-overlay-microphone")
                TextField("이디스에게 이야기하기", text: $typedText)
                    .textFieldStyle(.roundedBorder)
                    .font(.eidis(size: 12))
                    .focused($isInputFocused)
                    .onChange(of: isInputFocused) { _, focused in
                        dialogue.textInputFocused = focused
                    }
                    .onSubmit { sendTyped() }
                    .disabled(dialogue.isListening)
                    .accessibilityIdentifier("jarvis-overlay-text-input")
                Button("보내기") { sendTyped() }
                    .buttonStyle(.bordered)
                    .disabled(typedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || dialogue.isListening)
                    .accessibilityIdentifier("jarvis-overlay-send")
                Button { showDiagnostics.toggle() } label: {
                    Image(systemName: "terminal")
                }
                .help("시스템 진단")
                .accessibilityLabel("시스템 진단")
                .popover(isPresented: $showDiagnostics, arrowEdge: .top) {
                    diagnosticsPanel
                }
            }
            .frame(maxWidth: 720)
            .padding(12)
            .background(.black.opacity(0.88), in: RoundedRectangle(cornerRadius: 12))
            // Text chat must be discoverable without hunting for a hover area.
            .opacity(controlsHovered || isInputFocused || showDiagnostics || !typedText.isEmpty ? 1 : 0.93)
        }
        .frame(maxWidth: 760)
        .padding(.vertical, 14)
        .contentShape(Rectangle())
        .onHover { controlsHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: controlsHovered)
    }

    private var diagnosticsPanel: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("SYSTEM / VOICE", systemImage: "terminal")
                .font(.eidis(size: 12, weight: .semibold, design: .monospaced))
            Text(dialogue.status)
            if !dialogue.activeMicrophone.isEmpty {
                Text(dialogue.activeMicrophone)
                    .accessibilityIdentifier("jarvis-active-microphone")
            }
            if !dialogue.speechCaptureNotice.isEmpty {
                Text(dialogue.speechCaptureNotice)
                    .accessibilityIdentifier("jarvis-speech-evidence")
            }
            voicePauseMenu
        }
        .font(.eidis(size: 11, design: .monospaced))
        .padding(16)
        .frame(width: 340, alignment: .leading)
    }

    private var voicePauseMenu: some View {
        Menu {
            Button("빠르게 · 1.2초") {
                dialogue.silenceWaitSeconds = 1.2
                dialogue.autoTurnEnabled = true
            }
            Button("여유 있게 · 1.8초") {
                dialogue.silenceWaitSeconds = 1.8
                dialogue.autoTurnEnabled = true
            }
            Button("보통 · 2.8초") {
                dialogue.silenceWaitSeconds = 2.8
                dialogue.autoTurnEnabled = true
            }
            Button("천천히 · 4.0초") {
                dialogue.silenceWaitSeconds = 4.0
                dialogue.autoTurnEnabled = true
            }
            Divider()
            Button("수동 종료 · Space") {
                dialogue.autoTurnEnabled = false
            }
        } label: {
            Text(dialogue.autoTurnEnabled ?
                "자동 \(dialogue.silenceWaitSeconds.formatted(.number.precision(.fractionLength(1))))초" :
                "수동")
                .font(.eidis(size: 9, weight: .medium))
                .foregroundStyle(.orange.opacity(0.87))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("질문 자동 종료 시간 선택")
        .accessibilityIdentifier("jarvis-voice-silence-control")
    }

    /// 방 안 유리 창의 상세페이지 (밝은 유리 · 진한 글자). 닫으면 보드로 돌아간다.
    private func roomDetailPanel(url: URL) -> some View {
        let ink = Color(red: 0.10, green: 0.15, blue: 0.25)
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Circle()
                    .fill(RadialGradient(colors: [.white, Color(red: 1, green: 0.82, blue: 0.58), .clear],
                                         center: .center, startRadius: 0, endRadius: 7))
                    .frame(width: 14, height: 14)
                Text(browser.title)
                    .font(.eidis(size: 14, weight: .semibold))
                    .foregroundStyle(ink.opacity(0.85))
                Text(browser.pageTitle.isEmpty ? (browser.currentURL?.host ?? "") : browser.pageTitle)
                    .font(.eidis(size: 13))
                    .foregroundStyle(ink.opacity(0.55))
                    .lineLimit(1)
                Spacer(minLength: 8)
                if browser.isLoading { ProgressView().controlSize(.small) }
                Button { browser.back() } label: { Image(systemName: "chevron.left") }
                    .disabled(!browser.canGoBack)
                Button { _ = dialogue.closeProjectDetail() } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("상세페이지 닫고 보드로")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(ink.opacity(0.75))
            .padding(.horizontal, 18)
            .frame(height: 46)
            if let error = browser.errorText {
                Text(error).font(.eidis(size: 13)).foregroundStyle(ink).padding(10)
            }
            JarvisEmbeddedBrowser(browser: browser, url: url)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .padding([.horizontal, .bottom], 10)
                .accessibilityIdentifier("eidis-room-detail-web-view")
        }
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26))
        .background(Color.white.opacity(0.28), in: RoundedRectangle(cornerRadius: 26))
        .environment(\.colorScheme, .light)
        .overlay(RoundedRectangle(cornerRadius: 26).stroke(Color.white.opacity(0.75), lineWidth: 1))
        .shadow(color: Color(red: 1, green: 0.92, blue: 0.82).opacity(0.35), radius: 40)
        .accessibilityIdentifier("eidis-room-detail")
    }

    private func sendTyped() {
        let text = typedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        typedText = ""
        dialogue.submitTyped(text)
    }
}

@MainActor
final class JarvisFullscreenOverlay: ObservableObject {
    @Published private(set) var miniEnabled =
        UserDefaults.standard.bool(forKey: "jarvis.mini.enabled")
    // Persistent opt-in: launch and wake restore the user-selected preference.
    @Published private(set) var dekaEnabled = false
    @Published private(set) var dekaArmed = false
    @Published private(set) var dekaStatus = "Jarvis 상시 대기 꺼짐"
    private let deka = JarvisDekaWake()
    private let dekaPreferenceKey = "jarvis.deka.autoStandby"
    // One-time transition to mini-owned wake standby. The menu's subsequent
    // explicit off selection is respected on future launches.
    private let miniWakeMigrationKey = "jarvis.mini.autoWakeV1"
    private var dekaSleepObserver: NSObjectProtocol?
    private var dekaWakeObserver: NSObjectProtocol?
    private var dekaResumeTask: Task<Void,Never>?
    private var dekaSleeping = false
    private var dekaMonitorTask: Task<Void, Never>?
    private var dekaNotBefore = Date.distantPast

    // Pause capture without revoking the opt-in during a normal dialogue.
    private func pauseDeka(_ reason: String = "대화 중 · 호출 감지 일시정지") {
        if deka.armed { deka.stop(reason) }
        else if dekaEnabled && dekaStatus != reason { dekaStatus = reason }
        dekaNotBefore = Date().addingTimeInterval(0.6)
    }
    func stopDeka(_ reason: String = "Jarvis 상시 대기 꺼짐") {
        dekaEnabled = false
        dekaMonitorTask?.cancel()
        dekaMonitorTask = nil
        dialogue?.endWakeSession()
        miniDialogue?.endWakeSession()
        dialogue?.wakeStandbyEnabled = false
        miniDialogue?.wakeStandbyEnabled = false
        if deka.armed { deka.stop(reason) }
        dekaStatus = reason
    }
    private func bindDeka(_ voice: JarvisOverlayConversation) {
        voice.wakeStandbyEnabled = dekaEnabled
        voice.onBeforeQuestion = { [weak self] in self?.pauseDeka() }
    }
    func toggleDeka() {
        if dekaEnabled {
            UserDefaults.standard.set(false, forKey: dekaPreferenceKey)
            dekaResumeTask?.cancel()
            stopDeka()
            return
        }
        UserDefaults.standard.set(true, forKey: dekaPreferenceKey)
        startPreferredDeka()
    }
    private func startPreferredDeka() {
        guard !dekaEnabled, !dekaSleeping,
              UserDefaults.standard.bool(forKey: dekaPreferenceKey) else { return }
        // Local wake detection is independent of the app currently in front.
        // Other macOS windows must not prevent standby.
        // At the three-screen desk the full HOME is the visible companion.
        // Don't spawn a second floating core just to arm the microphone.
        let atHomeDesk = JarvisDisplayRoles.hasHouseholdArrangement()
        if !atHomeDesk && !miniEnabled {
            miniEnabled = true
            UserDefaults.standard.set(true, forKey: "jarvis.mini.enabled")
        }
        if panel == nil && miniPanel == nil {
            if atHomeDesk {
                dekaStatus = "HOME 화면 연결 대기 중…"
                return
            }
            showMini()
        }
        guard let voice = dialogue ?? miniDialogue else {
            dekaStatus = "코어를 열 수 없습니다."; return
        }
        dekaEnabled = true
        bindDeka(voice)
        // Explicitly switch an empty continuous-listening turn into wake
        // standby. A turn containing words is allowed to finish normally.
        if voice.isListening && voice.liveTranscript.isEmpty { voice.pauseMicrophone() }
        dekaStatus = "Jarvis 상시 대기 준비 중…"
        dekaNotBefore = Date()
        dekaMonitorTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.dekaEnabled else { return }
                await self.reconcileDeka()
                do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            }
        }
    }
    private func reconcileDeka() async {
        guard dekaEnabled, !Task.isCancelled else { return }
        guard let voice = dialogue ?? miniDialogue else {
            pauseDeka("코어 전환 중"); return
        }
        // Keep wake detection active while the AI thinks, invokes tools or
        // speaks. Otherwise a fresh "자비스" would be ignored precisely
        // when the user is trying to interrupt it.
        // Yield ONLY when full microphone transcription is underway.
        if voice.microphoneCaptureBusy {
            pauseDeka("음성 받아쓰기 중 · 이디스 호출은 받아쓰기로 감지")
            return
        }
        guard Date() >= dekaNotBefore, !deka.armed else { return }
        await deka.start()
    }

    private var hotkey: JarvisOverlayHotkey?
    private var panel: JarvisOverlayPanel?
    private var detachedChatPanel: JarvisOverlayPanel?
    private var detachedChatCloseObserver: NSObjectProtocol?
    private var miniPanel: JarvisOverlayPanel?
    private var miniDialogue: JarvisOverlayConversation?
    private var miniObservers: [NSObjectProtocol] = []
    private var miniDiameter: CGFloat = 190
    private var lastMiniToggle = Date.distantPast
    private var interactionMonitor: Any?
    private var lastScrollInput = Date.distantPast
    private var horizontalScrollTotal: CGFloat = 0
    private var lastMove = Date.distantPast
    private var lastToggle = Date.distantPast
    private var lastMicrophoneShortcut = Date.distantPast
    private var hiddenAppWindows: [NSWindow] = []
    private let greetingFallback = JarvisVoiceService()
    private var greetingTask: Task<Void, Never>?
    private var dialogue: JarvisOverlayConversation?
    var onPresentationChanged: ((Bool) -> Void)?

    func start() {
        JarvisDisplayRoles.registerConnectedScreens()
        deka.onStatus = { [weak self] text in
            guard let self else { return }
            self.dekaArmed = self.deka.armed
            self.dekaStatus = text
            NSLog("DEKA standby: %@", text)
            // System telemetry belongs in the menu, not the core caption.
        }
        deka.onFailure = { [weak self] reason in self?.stopDeka(reason) }
        deka.onHit = { [weak self] in
            guard let self, self.dekaEnabled,
                  let voice=self.dialogue ?? self.miniDialogue else { return }
            // The wake has priority over current speech or unfinished replies.
            self.greetingTask?.cancel()
            self.greetingTask = nil
            self.greetingFallback.stop()
            ElevenLabsVoiceService.shared.stopSpeakingNow()
            // The small always-on core opens only its companion chat.
            // A wake event never promotes the mini into fullscreen.
            if self.panel == nil && self.miniPanel != nil {
                self.openMiniCasualChat()
            }
            self.onPresentationChanged?(true)
            voice.beginDekaWakeTurn()
        }
        LocalSpeechListener.beforeCapture = { [weak self] in self?.pauseDeka("질문 듣는 중 · 받아쓰기로 호출 감지") }
        dekaSleepObserver = NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.willSleepNotification,object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.dekaSleeping = true
                self.dekaResumeTask?.cancel()
                self.stopDeka("절전으로 상시 대기 일시정지")
            }
        }
        dekaWakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didWakeNotification,object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.dekaSleeping = false
                self.dekaResumeTask?.cancel()
                self.dekaResumeTask = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    self?.startPreferredDeka()
                }
            }
        }
        NSLog("JARVIS: overlay start, args=%@", ProcessInfo.processInfo.arguments.joined(separator: ","))
        let key = JarvisOverlayHotkey()
        key.onPress = { [weak self] in self?.toggle() }
        key.onEscape = { [weak self] in self?.escapeOneStep() }
        key.onMicrophone = { [weak self] in self?.handleMicrophoneShortcut() }
        key.onMini = { [weak self] in self?.toggleMini() }
        if key.install() {
            hotkey = key
            NSLog("JARVIS: Command-Option-J fullscreen shortcut registered")
            NSLog("JARVIS: Command-Option-S mini shortcut registered=%@", key.installMini().description)
        } else {
            NSLog("JARVIS: Command-Option-J shortcut unavailable; overlay not activated")
        }
        if miniEnabled {
            // The user opted into an always-ready mini companion. Adopt wake
            // standby once, preserving any later manual microphone opt-out.
            if !UserDefaults.standard.bool(forKey: miniWakeMigrationKey) &&
               !ProcessInfo.processInfo.arguments.contains("--overlay-preview") {
                UserDefaults.standard.set(true, forKey: miniWakeMigrationKey)
                UserDefaults.standard.set(true, forKey: dekaPreferenceKey)
            }
            showMini()
        }
        if !ProcessInfo.processInfo.arguments.contains("--overlay-preview") {
            startPreferredDeka()
        }
        // A real three-screen home desk starts HOME on the verified left LG,
        // but a MacBook-only launch remains unobtrusive. Explicit inspection
        // and preview launch modes retain their specialized behavior.
        if JarvisDisplayRoles.hasHouseholdArrangement() &&
           !ProcessInfo.processInfo.arguments.contains("--overlay-preview") &&
           !ProcessInfo.processInfo.arguments.contains("--dashboard-inspection") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                guard let self, self.panel == nil else { return }
                self.show()
            }
        }
        // Manual invocation used only for test builds; production launch remains quiet.
        if ProcessInfo.processInfo.arguments.contains("--overlay-preview") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [self] in
                NSLog("JARVIS: demo timer fired")
                self.show()
            }
        }
    }

    /// 2026-12-06: Claude Code 채팅 패널이 이디스가 떠 있는지 물어본다
    var isPresented: Bool { panel != nil }

    func toggle() {
        guard Date().timeIntervalSince(lastToggle) > 0.45 else { return }
        lastToggle = Date()
        if panel == nil { show() } else { dismiss() }
    }

    func toggleMini() {
        guard Date().timeIntervalSince(lastMiniToggle) > 0.35 else { return }
        lastMiniToggle = Date()
        miniEnabled.toggle()
        UserDefaults.standard.set(miniEnabled, forKey: "jarvis.mini.enabled")
        if miniEnabled {
            // Turning on the companion is the user's explicit standby choice.
            UserDefaults.standard.set(true, forKey: miniWakeMigrationKey)
            UserDefaults.standard.set(true, forKey: dekaPreferenceKey)
            if panel == nil { showMini() }
            startPreferredDeka()
        } else {
            if panel == nil {
                UserDefaults.standard.set(false, forKey: dekaPreferenceKey)
                stopDeka("작은 코어 숨김 · 상시 대기 종료")
            }
            hideMini()
        }
    }

    private func showMini() {
        guard miniEnabled, panel == nil else { return }
        if let miniPanel { miniPanel.orderFrontRegardless(); return }
        guard let screen = NSScreen.main ?? NSScreen.screens.first,
              let url = Bundle.main.url(forResource: "DECHIVE_FullHD_Loop",
                                        withExtension: "mp4") else { return }
        let preferences = UserDefaults.standard
        let savedSize = preferences.object(forKey: "jarvis.mini.diameter") as? Double ?? 190
        miniDiameter = CGFloat(savedSize.isFinite ? min(max(savedSize, 160), 340) : 190)
        let size = NSSize(width: miniDiameter, height: miniDiameter)
        var frame = Self.miniFrame(visible: screen.visibleFrame, size: size)
        if let saved = preferences.string(forKey: "jarvis.mini.frame") {
            let old = NSRectFromString(saved)
            if let destination = NSScreen.screens.first(where: { $0.visibleFrame.intersects(old) }) {
                frame = Self.clampMini(NSRect(x: old.minX, y: old.maxY-size.height,
                    width: size.width, height: size.height), visible: destination.visibleFrame)
            }
        }
        let mini = JarvisOverlayPanel(contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        mini.isOpaque = false
        mini.backgroundColor = .clear
        mini.hasShadow = false
        mini.hidesOnDeactivate = false
        mini.level = .floating
        mini.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        mini.isMovableByWindowBackground = true
        let voice = JarvisOverlayConversation()
        voice.miniSingleTurn = true
        bindDeka(voice)
        voice.prepareMiniStandby()
        voice.onMiniTurnEnded = { [weak self] in
            if self?.panel == nil { self?.onPresentationChanged?(false) }
        }
        voice.onWorkspaceRequested = { [weak self] in self?.promoteMini() }
        voice.onCasualChatModeChanged = { [weak self] enabled in
            if enabled { self?.showDetachedChat() }
            else { self?.closeDetachedChat() }
        }
        miniDialogue = voice
        miniPanel = mini
        mountMini(url: url)
        miniObservers.append(NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification, object: mini, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.saveMiniFrame() }
        })
        miniObservers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.layoutMini() }
        })
        mini.orderFrontRegardless()
        if hotkey?.installMicrophone() != true {
            NSLog("JARVIS: mini Option-Space unavailable; chat microphone is available when opened")
        }
        NSLog("JARVIS: opt-in mini core shown")
    }

    private func mountMini(url: URL) {
        guard let miniPanel, miniDialogue != nil else { return }
        miniPanel.contentView = NSHostingView(rootView: JarvisMiniCoreView(
            videoURL: url, diameter: miniDiameter,
            openChat: { [weak self] in self?.openMiniCasualChat() },
            dragCore: { [weak self] delta in self?.dragMiniCore(by: delta) }))
    }

    private func dragMiniCore(by delta: CGSize) {
        guard let miniPanel else { return }
        let frame = miniPanel.frame
        let visible = (miniPanel.screen ?? NSScreen.main)?.visibleFrame ?? frame
        let moved = NSRect(x: frame.minX + delta.width,
                           y: frame.minY - delta.height,
                           width: frame.width, height: frame.height)
        miniPanel.setFrame(Self.clampMini(moved, visible: visible), display: true)
    }

    static func clampMini(_ frame: NSRect, visible: NSRect) -> NSRect {
        NSRect(x: min(max(frame.minX,visible.minX),max(visible.minX,visible.maxX-frame.width)),
               y: min(max(frame.minY,visible.minY),max(visible.minY,visible.maxY-frame.height)),
               width: frame.width, height: frame.height)
    }

    static func miniFrame(visible: NSRect, size: NSSize) -> NSRect {
        clampMini(NSRect(x: visible.maxX-size.width-22, y: visible.minY+24,
                         width:size.width,height:size.height), visible:visible)
    }

    private func saveMiniFrame() {
        guard let miniPanel else { return }
        UserDefaults.standard.set(NSStringFromRect(miniPanel.frame), forKey: "jarvis.mini.frame")
        UserDefaults.standard.set(Double(miniDiameter), forKey: "jarvis.mini.diameter")
    }

    private func layoutMini() {
        guard let miniPanel else { return }
        let old=miniPanel.frame
        let height = miniDiameter
        let proposed = NSRect(x:old.minX,y:old.maxY-height,width:miniDiameter,height:height)
        let visible=(miniPanel.screen ?? NSScreen.main)?.visibleFrame ?? old
        miniPanel.setFrame(Self.clampMini(proposed,visible:visible),display:true)
        saveMiniFrame()
    }

    private func hideMini(preserveDialogue: Bool = false) {
        pauseDeka("코어 전환 중")
        guard let miniPanel else { return }
        miniDialogue?.onCasualChatModeChanged = nil
        miniDialogue?.setCasualChatMode(false)
        closeDetachedChat()
        saveMiniFrame()
        for observer in miniObservers { NotificationCenter.default.removeObserver(observer) }
        miniObservers.removeAll()
        if !preserveDialogue {
            miniDialogue?.cancel()
            onPresentationChanged?(false)
        }
        miniDialogue = nil
        miniPanel.orderOut(nil)
        // K4 크래시: 버튼 동작 안에서 창 내용을 바로 지우면 SwiftUI가 클릭 처리를 끝내기 전에
        // 버튼이 사라져 _ButtonGesture → MainActor.assumeIsolated 에서 죽었다. 다음 차례에 비운다.
        DispatchQueue.main.async { miniPanel.contentView = nil }
        self.miniPanel = nil
        hotkey?.uninstallMicrophone()
    }

    private func promoteMini() {
        guard panel == nil, let voice = miniDialogue else { return }
        present(fullscreenDialogue: voice)
    }

    private func handleMicrophoneShortcut() {
        pauseDeka("수동 마이크 전환")
        guard panel != nil || miniPanel != nil, Date().timeIntervalSince(lastMicrophoneShortcut) > 0.25 else {
            return
        }
        lastMicrophoneShortcut = Date()
        if greetingTask != nil {
            greetingTask?.cancel()
            greetingTask = nil
            ElevenLabsVoiceService.shared.stopSpeakingNow()
            greetingFallback.stop()
        }
        if let dialogue { dialogue.toggleMicrophone() }
        else if let miniDialogue {
            onPresentationChanged?(true)
            miniDialogue.toggleMicrophone()
        }
    }

    func show() {
        if miniDialogue != nil { promoteMini() }
        else { present(fullscreenDialogue: nil) }
    }

    /// "Hey JARVIS" 백그라운드 호출 (jarvis-mac://wake-dashboard · tools/wakeword/jarvis_wake_daemon.py).
    /// 자비스가 꺼져 있었으면 macOS가 앱을 켜고 이 함수로 들어온다.
    /// 2026-11-28 사용자 지정 순서: 코어 소환 → 흰빛에서 금빛으로 (DECHIVE_Core_Form 3초)
    /// → 금빛이 될 때 "Welcome home, DECHIVE." → 바로 듣기 (2026-12-02부터 전체 대시보드는 열지 않음).
    private var wakeTask: Task<Void, Never>?
    /// 호출 인사 전용 목소리. 말하는 동안 해제되지 않도록 붙잡아 둔다.
    private lazy var wakeVoice = JarvisVoiceService()
    func wakeToDashboard() {
        guard wakeTask == nil else { return }
        // 이미 켜져 있으면 (2026-12-02 DECHIVE): 처음부터 다시 움직이지 않는다 — 연출 · 인사 없이 듣기 상태로만
        if let dialogue, panel?.isVisible == true {
            NSLog("EIDIS: wake word while on → listen only")
            NSApp.activate(ignoringOtherApps: true)
            dialogue.listenAfterRewake()
            return
        }
        NSLog("JARVIS: wake word → core form → dashboard")
        let started = Date()
        show()
        NSApp.activate(ignoringOtherApps: true)
        // 대시보드가 이미 떠 있으면 내리고, 코어 생성 연출을 처음부터 다시 튼다.
        if let dialogue, dialogue.liveDashboard.isVisible { _ = dialogue.liveDashboard.hide() }
        dialogue?.formReplay += 1
        dialogue?.lastWakeAt = Date()
        wakeTask = Task { @MainActor [weak self] in
            defer { self?.wakeTask = nil }
            // 생성 영상은 약 2초에 금빛으로 바뀐다. 그 순간에 맞춰 인사한다.
            try? await Task.sleep(for: .milliseconds(1_700))
            let line = JarvisConversationLanguage.homeGreeting
            let voice = self?.wakeVoice
            if JarvisConversationLanguage.english, await JarvisKokoroVoice.shared.speak(line) {
            } else {
                voice?.speak(line)
            }
            // 이디스가 말을 끝낸 뒤에 대시보드를 연다 — 대시보드 받아쓰기가 이디스 목소리를 듣지 않도록
            try? await Task.sleep(for: .milliseconds(150))
            for _ in 0..<60 where voice?.isSpeaking == true {
                try? await Task.sleep(for: .milliseconds(100))
            }
            // 2026-12-02 DECHIVE 결정: 호출하면 전체 대시보드를 열지 않는다 (전체 현황은 CPU ~28%이고, 이제 거의 쓰지 않음).
            // 인사 뒤 바로 듣고, 필요한 보드만 말로 연다. (전체 현황은 2026-12-03에 지웠다.)
            let shown = Date().timeIntervalSince(started)
            if shown < 3.6 { try? await Task.sleep(for: .milliseconds(Int((3.6 - shown) * 1000))) }
            guard let dialogue = self?.dialogue else { return }
            try? await Task.sleep(for: .milliseconds(350))
            dialogue.activateListening()
        }
    }

    /// 보드 열기 시험용 (jarvis-mac://board?name=weather · 2026-12-01 뉴런 세포 확인용).
    /// 아무 명령이나 받지 않고 정해진 보드 이름만 연다.
    func openBoard(named name: String) {
        if JarvisPhoneChatTest.phrases[name] != nil { JarvisPhoneChatTest.run(name); return }   // 폰 대화 시험은 화면을 띄우지 않는다
        guard ["weather", "stocks", "calendar", "close", "unfocus", "focus1", "focus2", "focus3", "focus4", "focus5", "focus6",
               "dev", "letter", "gunsan", "tableTennis", "wiki", "youtube", "sns", "detail", "detail2", "back", "bargeTest", "dash", "dashClose", "scoutTest", "aiUpdateRun", "workroom", "wkDrive", "wkThreads", "wkInsta", "wkDown"].contains(name)
                || JarvisOverlayConversation.testPhrases[name] != nil else { return }
        show()
        dialogue?.openBoardForTest(name)
    }

    /// "이디스" 호출어 (jarvis-mac://wake-eidis · tools/wakeword/eidis_wake.onnx, P8 E3).
    /// 대시보드를 열지 않고 코어 앞에서 "What can I help you with?"라고 묻고 바로 듣는다.
    func wakeToListen() {
        guard wakeTask == nil else { return }
        NSLog("EIDIS: name wake → listen")
        show()
        NSApp.activate(ignoringOtherApps: true)
        wakeTask = Task { @MainActor [weak self] in
            defer { self?.wakeTask = nil }
            try? await Task.sleep(for: .milliseconds(400))
            let line = JarvisConversationLanguage.english ? "What can I help you with?" : "네, DECHIVE. 뭘 도와드릴까요?"
            let voice = self?.wakeVoice
            if JarvisConversationLanguage.english, await JarvisKokoroVoice.shared.speak(line) {
            } else {
                voice?.speak(line)
            }
            try? await Task.sleep(for: .milliseconds(150))
            for _ in 0..<60 where voice?.isSpeaking == true {
                try? await Task.sleep(for: .milliseconds(100))
            }
            // 이디스 목소리가 끝난 뒤에 듣기 시작한다 (자기 목소리를 받아 적지 않도록)
            try? await Task.sleep(for: .milliseconds(350))
            self?.dialogue?.activateListening()
        }
    }

    private func present(fullscreenDialogue: JarvisOverlayConversation?) {
        NSLog("JARVIS: show requested")
        guard panel == nil,
              let screen = JarvisDisplayRoles.screen(for: .home),
              let url = Bundle.main.url(forResource: "DECHIVE_FullHD_Loop", withExtension: "mp4")
        else {
            NSLog("JARVIS: fullscreen video asset or active screen missing")
            return
        }
        // Release the small video player before the fullscreen player starts.
        // The opt-in preference is retained and the mini recreates on dismiss.
        let continuingActiveTurn = fullscreenDialogue?.wakeCaptureBusy == true
        hideMini(preserveDialogue: fullscreenDialogue != nil)
        // Cancel a background study request before starting live interaction.
        onPresentationChanged?(true)
        let window = JarvisOverlayPanel(contentRect: screen.frame,
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        // NSPanel hides on app deactivation by default; this overlay must
        // remain onscreen even when Chrome/Finder is the frontmost application.
        window.hidesOnDeactivate = false
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isMovable = false
        window.setFrame(screen.frame, display: true)
        let dialogue = fullscreenDialogue ?? JarvisOverlayConversation()
        dialogue.miniSingleTurn = false
        bindDeka(dialogue)
        dialogue.onWorkspaceRequested = nil
        dialogue.onMiniTurnEnded = nil
        // DevTools auto-connect asks the human through a Chrome-owned dialog.
        // Temporarily lower the screenSaver overlay so the user can see and
        // approve/deny that dialog. Never click or bypass it programmatically.
        dialogue.onChromeVerificationBegin = { [weak self] in
            self?.panel?.level = .normal
            if let chrome = NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").first {
                chrome.activate(options: [.activateAllWindows])
            }
        }
        dialogue.onChromeVerificationEnd = { [weak self] in
            guard let panel = self?.panel else { return }
            panel.level = .screenSaver
            panel.orderFrontRegardless()
        }
        self.dialogue = dialogue
        // Fullscreen is a task dashboard, not a second casual-chat entrypoint.
        // This player survives SwiftUI chat rebuilds; releasing the root view
        // at fullscreen dismissal releases the player and AVPlayerLooper.
        let corePlayback = JarvisVideoPlayback(url: url)
        window.contentView = NSHostingView(rootView: JarvisSummonedView(
            videoURL: url,
            corePlayback: corePlayback,
            dismiss: { [weak self] in self?.dismiss() },
            moveToAdjacentScreen: { [weak self] direction in self?.moveToAdjacentScreen(direction) },
            dialogue: dialogue,
            wake: deka,
            dashboard: dialogue.dashboard,
            browser: dialogue.browser,
            vault: dialogue.vault,
            liveDashboard: dialogue.liveDashboard, stockBoard: dialogue.stockBoard,
            weatherCenter: dialogue.weatherCenter, calendar: dialogue.calendar))
        // Do not show the old JARVIS dashboard behind the cinematic veil.
        // orderOut keeps its state and project data intact; the Dock can reopen it.
        hiddenAppWindows = NSApp.windows.filter { $0 !== window && $0.isVisible }
        for oldWindow in hiddenAppWindows { oldWindow.orderOut(nil) }
        panel = window
        // HOME owns the only wake listener when no floating mini is present.
        if !dekaEnabled && UserDefaults.standard.bool(forKey: dekaPreferenceKey) {
            startPreferredDeka()
        }
        // JARVIS HOME is always-on beside the primary workspace: do not
        // capture global Escape while GPT, Codex or Finder have keyboard focus.
        // Command-Option-J still dismisses this window explicitly.
        if hotkey?.installMicrophone() != true {
            NSLog("JARVIS: global Option-Space hotkey unavailable; local key monitor remains enabled")
        }
        NSLog("JARVIS: panel created, frame=%@", NSStringFromRect(window.frame))
        interactionMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel]) { [weak self] event in
            guard let self, self.panel != nil else { return event }
            // Text editing and scrolling in the detached chat belong only to
            // that window, never to fullscreen navigation or core hotkeys.
            if event.window === self.detachedChatPanel { return event }
            if event.type == .keyDown {
                // Escape must win over animation, dialogue and other overlay states.
                if event.keyCode == 53 {
                    self.escapeOneStep()
                    return nil
                }
                // Option-Space is always voice-first, even when WKWebView has
                // key focus. Normal Space is typing when an editable field is
                // focused (either local composer or the embedded website).
                let nativeEditorFocused = event.window?.firstResponder is NSTextView ||
                    event.window?.firstResponder is NSTextField
                if JarvisVoiceShortcutPolicy.handles(
                    keyCode: event.keyCode,
                    modifiers: event.modifierFlags,
                    composerEditing: self.dialogue?.textInputFocused == true || nativeEditorFocused,
                    browserEditing: self.dialogue?.browser.isEditingWebText == true,
                    isRepeat: event.isARepeat
                ) {
                    self.handleMicrophoneShortcut()
                    return nil
                }
                // Reliable fallback when trackpad gestures are unavailable.
                if (event.keyCode == 123 || event.keyCode == 124) &&
                   self.dialogue?.browser.isVisible != true {
                    self.moveToAdjacentScreen(event.keyCode == 123 ? -1 : 1)
                    return nil
                }
            } else if event.type == .scrollWheel {
                self.handleHorizontalScroll(event)
                // 2026-12-07 작업실 v4: 세로 휠·트랙패드는 떠 있는 작업실 상세를 위아래로 (유리는 마우스를 직접 받지 않는다)
                let dy = event.scrollingDeltaY, dx = event.scrollingDeltaX
                if abs(dy) > abs(dx), abs(dy) > 0.1, self.dialogue?.projectBoard.project == .workroom, self.dialogue?.projectBoard.detailOpen == true {
                    // 커서 자리(웹뷰 좌표, 위가 0)로 왼쪽 흐름/오른쪽 카드 줄 중 어느 쪽을 굴릴지 고른다
                    let h = event.window?.contentView?.bounds.height ?? 0
                    let p = event.locationInWindow
                    JarvisRoomScene.Bridge.run(String(format: "eidis.scrollDash(%.1f, %.1f, %.1f)", dy * (event.hasPreciseScrollingDeltas ? 1 : 12), p.x, h - p.y))
                }
            }
            return event
        }
        // A restored hidden SwiftUI scene can prevent ordinary orderFront from
        // raising a new panel. Explicitly unhide the app and raise the panel.
        NSApp.unhide(nil)
        // Do not activate JARVIS or steal keyboard focus from the work monitor.
        // The panel remains interactive when the user clicks its dashboard.
        // Keep window opacity at 1; animate SwiftUI contents instead. Fading the
        // window itself can leave a background NSPanel offscreen on macOS.
        window.alphaValue = 1
        window.orderFrontRegardless()
        NSLog("JARVIS: overlay ordered front, isVisible=%@ alpha=%.2f appHidden=%@",
              window.isVisible.description, window.alphaValue, NSApp.isHidden.description)
        // Quiet HOME standby: no automatic greeting, Qwen request or speech
        // recognition session when the large gold core first appears.
        // The shared local wake engine handles "자비스".
        greetingTask?.cancel()
        if continuingActiveTurn {
            dialogue.resumeFullWorkspace()
        } else {
            dialogue.prepareHomeStandby()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            NSLog("JARVIS: overlay stable, isVisible=%@ alpha=%.2f appHidden=%@",
                  window.isVisible.description, window.alphaValue, NSApp.isHidden.description)
        }
    }

    /// A standalone chat anchored to the MINI core. A wake hit opens this
    /// panel but does not change the core window or promote fullscreen.
    private func openMiniCasualChat() {
        guard panel == nil, miniPanel != nil, let miniDialogue else { return }
        miniDialogue.setCasualChatMode(true)
    }

    private func showDetachedChat() {
        guard panel == nil, let miniPanel, let miniDialogue else { return }
        if let existing = detachedChatPanel {
            existing.orderFrontRegardless()
            existing.makeKey()
            return
        }
        guard let screen = miniPanel.screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let size = NSSize(width: min(550, max(390, visible.width * 0.37)),
                          height: min(720, max(390, visible.height * 0.78)))
        // Prefer the space to the left of the mini core. On narrow screens,
        // use the opposite side and clamp to the visible desktop work area.
        let left = miniPanel.frame.minX - size.width - 14
        let right = miniPanel.frame.maxX + 14
        let preferredX = left >= visible.minX + 8 ? left : right
        let x = min(max(preferredX, visible.minX + 8),
                    max(visible.minX + 8, visible.maxX - size.width - 8))
        let y = min(max(miniPanel.frame.midY - size.height / 2, visible.minY + 8),
                    max(visible.minY + 8, visible.maxY - size.height - 8))
        let frame = NSRect(x: x, y: y, width: size.width, height: size.height)
        let chat = JarvisOverlayPanel(contentRect: frame,
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered, defer: false)
        chat.title = "EIDIS / 일상 채팅"
        chat.titlebarAppearsTransparent = true
        chat.titleVisibility = .hidden
        chat.backgroundColor = NSColor(calibratedRed: 0.035, green: 0.042, blue: 0.055, alpha: 1)
        chat.isOpaque = true
        chat.hasShadow = true
        chat.hidesOnDeactivate = false
        chat.isReleasedWhenClosed = false
        chat.minSize = NSSize(width: 360, height: 390)
        chat.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        chat.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        chat.contentView = NSHostingView(rootView: JarvisDetachedCasualChatView(dialogue: miniDialogue))
        detachedChatPanel = chat
        detachedChatCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: chat, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.detachedChatPanel === chat else { return }
                self.miniDialogue?.setCasualChatMode(false)
            }
        }
        chat.orderFrontRegardless()
        chat.makeKey()
        NSLog("JARVIS: mini casual chat opened beside active gold core")
    }

    private func closeDetachedChat() {
        if let observer = detachedChatCloseObserver {
            NotificationCenter.default.removeObserver(observer)
            detachedChatCloseObserver = nil
        }
        guard let chat = detachedChatPanel else { return }
        detachedChatPanel = nil
        chat.orderOut(nil)
        DispatchQueue.main.async { chat.contentView = nil }   // K4: 클릭 처리가 끝난 뒤 비운다
        miniDialogue?.textInputFocused = false
        NSLog("JARVIS: mini casual chat closed; mini core remains active")
    }

    /// Two-finger horizontal trackpad swipe. Ignore vertical or small scrolls.
    private func handleHorizontalScroll(_ event: NSEvent) {
        let horizontal = CGFloat(event.scrollingDeltaX)
        let vertical = CGFloat(event.scrollingDeltaY)
        guard abs(horizontal) > 0.7, abs(horizontal) > abs(vertical) * 1.15 else { return }
        if Date().timeIntervalSince(lastScrollInput) > 0.4 { horizontalScrollTotal = 0 }
        lastScrollInput = Date()
        horizontalScrollTotal += horizontal
        guard abs(horizontalScrollTotal) > 80 else { return }
        let direction = horizontalScrollTotal > 0 ? -1 : 1
        horizontalScrollTotal = 0
        moveToAdjacentScreen(direction)
    }

    /// Move the *same* playing panel between physical displays, preserving the core.
    func moveToAdjacentScreen(_ direction: Int) {
        guard let panel, direction != 0,
              Date().timeIntervalSince(lastMove) > 0.65 else { return }
        let screens = NSScreen.screens.sorted {
            if abs($0.frame.midX - $1.frame.midX) > 1 { return $0.frame.midX < $1.frame.midX }
            return $0.frame.midY < $1.frame.midY
        }
        guard screens.count > 1 else { return }
        let middle = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
        let current = screens.firstIndex(where: { $0.frame.contains(middle) }) ??
            screens.enumerated().min(by: {
                abs($0.element.frame.midX - middle.x) < abs($1.element.frame.midX - middle.x)
            })?.offset ?? 0
        let next = current + (direction > 0 ? 1 : -1)
        guard screens.indices.contains(next) else { return }
        lastMove = Date()
        panel.setFrame(screens[next].frame, display: true, animate: false)
        panel.orderFrontRegardless()
        panel.makeKey()
        NSLog("JARVIS: moved core display %ld -> %ld", current, next)
    }

    /// Immediate dismissal: do not wait for a fade when the user presses Esc.
    /// 2026-12-03: 한 단계씩 물러날 예전 대시보드(작업실·전체 현황·Chrome 작업 공간)를 지워서 Esc는 바로 닫는다.
    func escapeOneStep() {
        dismiss()
    }

    /// 2026-12-04 DECHIVE: "화면 끄고 다시 키면 항상 첫 화면으로 돌아가게."
    /// Esc로 끌 때 떠 있던 보드(작업실 등)·패널을 다 닫아 둔다. 미니로 이어지는 대화도 다음에 켜면 첫 화면이다.
    private func resetToHome(_ dialogue: JarvisOverlayConversation) {
        JarvisProjectBoard.shared.hide()
        if dialogue.browser.isVisible || dialogue.browser.roomDetail { _ = dialogue.browser.hide() }
        if dialogue.dashboard.isVisible { _ = dialogue.dashboard.hide() }
        if dialogue.vault.isVisible { _ = dialogue.vault.hide() }
        _ = dialogue.liveDashboard.hide()
    }

    func dismiss() {
        guard let window = panel else { return }
        closeDetachedChat()
        dialogue?.onCasualChatModeChanged = nil
        pauseDeka("전체 화면 닫기 · 코어 전환")
        hotkey?.uninstallEscape()
        hotkey?.uninstallMicrophone()
        // Highest priority: stop audio and cancel outstanding greeting requests.
        greetingTask?.cancel()
        greetingTask = nil
        dialogue.map(resetToHome)
        dialogue?.cancel()
        dialogue = nil
        ElevenLabsVoiceService.shared.stopSpeakingNow()
        greetingFallback.stop()
        panel = nil
        hiddenAppWindows.removeAll()
        if let interactionMonitor { NSEvent.removeMonitor(interactionMonitor) }
        interactionMonitor = nil
        horizontalScrollTotal = 0
        window.orderOut(nil)
        // releases video layer and pauses AVPlayerLooper — K4: 닫기 버튼 클릭 처리가 끝난 뒤에 비운다
        DispatchQueue.main.async { window.contentView = nil }
        onPresentationChanged?(false)
        if miniEnabled { showMini() } else { stopDeka("코어 닫힘 · 상시 대기 종료") }
    }

    func stop() {
        closeDetachedChat()
        dialogue?.onCasualChatModeChanged = nil
        stopDeka()
        hideMini()
        LocalSpeechListener.beforeCapture = nil
        dekaResumeTask?.cancel()
        dekaResumeTask = nil
        if let dekaSleepObserver { NSWorkspace.shared.notificationCenter.removeObserver(dekaSleepObserver) }
        if let dekaWakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(dekaWakeObserver) }
        dekaSleepObserver = nil
        dekaWakeObserver = nil
        hotkey?.uninstallEscape()
        hotkey?.uninstallMicrophone()
        greetingTask?.cancel()
        greetingTask = nil
        dialogue?.cancel()
        dialogue = nil
        ElevenLabsVoiceService.shared.stopSpeakingNow()
        greetingFallback.stop()
        hotkey?.uninstall()
        hotkey = nil
        if let interactionMonitor { NSEvent.removeMonitor(interactionMonitor) }
        interactionMonitor = nil
        panel?.orderOut(nil)
        panel = nil
        hiddenAppWindows.removeAll()
    }
}
