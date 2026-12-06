import AppKit
import Carbon.HIToolbox
import SwiftUI

/// 2026-12-06 DECHIVE: "음성으로 안 해도 채팅창만으로 작업할 수 있게, 어디서나 띄울 수 있는 채팅창에 클로드 코드를."
///
/// - 2026-12-06 고침 (DECHIVE "이디스 안에 채팅창을"): 따로 뜨는 창이 아니라 이디스 화면 안 오른쪽 유리 패널.
///   ⌥⌘K 를 누르면 어디서나 이디스가 뜨면서 패널이 열리고, 이디스가 떠 있으면 패널만 열고 닫는다. 방 오른쪽 아래 버튼으로도 연다.
/// - 보낸 말은 `claude -p … --output-format stream-json`으로 Claude Code에 간다. 첫 답의 session_id를 기억해
///   다음 말부터 `--resume`으로 같은 대화를 이어 간다. 요금은 Claude Code 로그인(구독) 몫이고 API 크레딧은 안 쓴다.
/// - 권한: 파일 수정은 허용(acceptEdits), 그 밖에 허락이 필요한 명령은 Claude Code가 하지 않고 그렇다고 말한다.
/// - 작업 폴더는 창 위에서 고른다 (기본 ~/Desktop).
@MainActor
final class EidisCodeChat: ObservableObject {
    static let shared = EidisCodeChat()

    struct Line: Identifiable { let id = UUID(); let who: Who; var text: String }
    enum Who { case me, claude, tool, note }

    @Published var lines: [Line] = []
    @Published var running = false
    /// 이디스 화면 안에서 패널이 열려 있나
    @Published var roomOpen = false
    /// 앱이 넣어 준다: 이디스가 떠 있나 · 이디스 띄우기
    var eidisVisible: () -> Bool = { false }
    var openEidis: () -> Void = {}
    @Published var folder: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
    private var sessionID: String?
    private var process: Process?
    private var hotkey: EventHotKeyRef?
    private var handler: EventHandlerRef?

    static let claudePath = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".nvm/versions/node/v24.7.0/bin/claude").path

    // MARK: 어디서나 부르기 (⌥⌘K)

    func installHotkey() {
        guard hotkey == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var pressed = EventHotKeyID()
            let ok = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                       nil, MemoryLayout<EventHotKeyID>.size, nil, &pressed)
            guard ok == noErr, pressed.signature == 0x45434F44 else { return OSStatus(eventNotHandledErr) } // ECOD
            DispatchQueue.main.async { EidisCodeChat.shared.toggle() }
            return noErr
        }, 1, &spec, nil, &handler)
        let id = EventHotKeyID(signature: 0x45434F44, id: 1)
        RegisterEventHotKey(UInt32(kVK_ANSI_K), UInt32(cmdKey | optionKey), id, GetApplicationEventTarget(), 0, &hotkey)
    }

    func toggle() {
        if eidisVisible() { roomOpen.toggle() } else { openEidis(); roomOpen = true }
    }

    // MARK: Claude Code에 보내기

    func send(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !running else { return }
        lines.append(Line(who: .me, text: text))
        guard FileManager.default.isExecutableFile(atPath: Self.claudePath) else {
            lines.append(Line(who: .note, text: "claude를 찾지 못했어요: \(Self.claudePath)")); return
        }
        var args = ["-p", text, "--output-format", "stream-json", "--verbose", "--permission-mode", "acceptEdits"]
        if let sessionID { args += ["--resume", sessionID] }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: Self.claudePath)
        p.arguments = args
        p.currentDirectoryURL = folder
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = (Self.claudePath as NSString).deletingLastPathComponent + ":/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env.removeValue(forKey: "ANTHROPIC_API_KEY")       // 구독 로그인으로 (API 크레딧 안 씀)
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out; p.standardError = err; p.standardInput = FileHandle.nullDevice
        running = true
        process = p
        var buffer = Data()
        out.fileHandleForReading.readabilityHandler = { h in
            let chunk = h.availableData
            guard !chunk.isEmpty else { return }
            DispatchQueue.main.async {
                buffer.append(chunk)
                while let nl = buffer.firstIndex(of: 0x0A) {
                    let line = buffer.subdata(in: buffer.startIndex..<nl)
                    buffer.removeSubrange(buffer.startIndex...nl)
                    EidisCodeChat.shared.handle(line)
                }
            }
        }
        p.terminationHandler = { proc in
            let tail = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            DispatchQueue.main.async {
                out.fileHandleForReading.readabilityHandler = nil
                let me = EidisCodeChat.shared
                me.running = false
                me.process = nil
                if proc.terminationStatus != 0, proc.terminationReason != .uncaughtSignal {
                    me.lines.append(Line(who: .note, text: "끝남(코드 \(proc.terminationStatus)) " + String(tail.suffix(300))))
                }
            }
        }
        do { try p.run() } catch {
            running = false
            lines.append(Line(who: .note, text: "실행 실패: \(error.localizedDescription)"))
        }
    }

    private func handle(_ data: Data) {
        guard let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let type = j["type"] as? String else { return }
        if let sid = j["session_id"] as? String { sessionID = sid }
        switch type {
        case "assistant":
            let content = (j["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
            for block in content {
                if block["type"] as? String == "text", let t = block["text"] as? String, !t.isEmpty {
                    lines.append(Line(who: .claude, text: t))
                } else if block["type"] as? String == "tool_use", let name = block["name"] as? String {
                    let input = block["input"] as? [String: Any] ?? [:]
                    let hint = (input["command"] ?? input["file_path"] ?? input["pattern"] ?? input["url"] ?? input["description"]) as? String ?? ""
                    lines.append(Line(who: .tool, text: "⚙︎ \(name) \(hint.prefix(120))"))
                }
            }
        case "result":
            if let cost = j["total_cost_usd"] as? Double, cost > 0, let turns = j["num_turns"] as? Int {
                lines.append(Line(who: .note, text: String(format: "끝 · %d단계", turns)))
                _ = cost
            }
            if (j["is_error"] as? Bool) == true, let r = j["result"] as? String { lines.append(Line(who: .note, text: r)) }
        default: break
        }
    }

    /// 2026-12-06 "멈춤도 안 되네": Claude Code가 띄운 명령까지 같이 끈다 (먼저 부드럽게, 1.5초 뒤에도 살아 있으면 강제로)
    func stop() {
        guard let p = process, p.isRunning else { running = false; return }
        let pid = p.processIdentifier
        let kids = Process(); kids.executableURL = URL(fileURLWithPath: "/usr/bin/pkill"); kids.arguments = ["-TERM", "-P", String(pid)]
        try? kids.run()
        p.interrupt(); p.terminate()
        running = false
        lines.append(Line(who: .note, text: "멈춤"))
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { if p.isRunning { kill(pid, SIGKILL) } }
    }

    func newConversation() {
        stop()
        sessionID = nil
        lines = [Line(who: .note, text: "새 대화 · 폴더 \(folder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))")]
    }

    func chooseFolder() {
        let open = NSOpenPanel()
        open.canChooseDirectories = true; open.canChooseFiles = false; open.directoryURL = folder
        open.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        if open.runModal() == .OK, let url = open.url { folder = url; newConversation() }
    }
}

struct EidisCodeChatView: View {
    @ObservedObject var chat: EidisCodeChat
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("Claude Code").font(.eidis(size: 13, weight: .semibold))
                Button { chat.chooseFolder() } label: {
                    Text("📁 " + chat.folder.lastPathComponent).font(.eidis(size: 12))
                }.buttonStyle(.plain).foregroundStyle(.secondary)
                Spacer()
                if chat.running { ProgressView().controlSize(.small); Button("멈춤") { chat.stop() } }
                Button("새 대화") { chat.newConversation() }
                Button { chat.roomOpen = false } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
            }
            .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 8)
            Divider().opacity(0.3)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        if chat.lines.isEmpty {
                            Text("⌥⌘K 로 어디서나 열고 닫아요. 말 대신 여기서 Claude Code에 일을 시켜요. 파일 고치기는 바로 하고, 승인이 필요한 명령은 못 한다고 말해요.")
                                .font(.eidis(size: 12)).foregroundStyle(.secondary)
                        }
                        ForEach(chat.lines) { line in row(line).id(line.id) }
                    }.padding(14)
                }
                .onChange(of: chat.lines.count) { _, _ in
                    if let last = chat.lines.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }
            Divider().opacity(0.3)
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Claude Code에게…", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain).lineLimit(1...6).focused($focused)
                    .onSubmit { submit() }
                Button(action: submit) { Image(systemName: "arrow.up.circle.fill").font(.eidis(size: 22)) }
                    .buttonStyle(.plain).disabled(chat.running || draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(12)
        }
        .onAppear { focused = true }
    }

    private func submit() { chat.send(draft); draft = "" }

    @ViewBuilder private func row(_ line: EidisCodeChat.Line) -> some View {
        switch line.who {
        case .me:
            HStack { Spacer(minLength: 40)
                Text(line.text).textSelection(.enabled).padding(10)
                    .background(Color.accentColor.opacity(0.25), in: RoundedRectangle(cornerRadius: 10)) }
        case .claude:
            Text(.init(line.text)).textSelection(.enabled).font(.eidis(size: 13))
                .frame(maxWidth: .infinity, alignment: .leading)
        case .tool:
            Text(line.text).font(.eidis(size: 11, design: .monospaced)).foregroundStyle(.secondary).lineLimit(2)
        case .note:
            Text(line.text).font(.eidis(size: 11)).foregroundStyle(.orange.opacity(0.8))
        }
    }
}
