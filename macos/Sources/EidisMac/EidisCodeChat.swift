import AppKit
import Carbon.HIToolbox
import SwiftUI

/// 2026-12-06 DECHIVE: "이디스 안에 채팅창을 만들고, 말 안 하고 채팅으로 '작업실 열어줘'라고 쳐도 이해하는."
///
/// - 이디스 화면 안 오른쪽 유리 패널. 여기서 친 글은 음성과 똑같은 길(JarvisOverlayConversation.submitTyped)로 가서
///   같은 머리(Claude Opus 5.5 낮음)가 듣고, "작업실 열어줘" 같은 명령도 음성과 똑같이 실행한다.
/// - 채팅으로 물은 답은 소리 내지 않고 글로만 보여 준다 (textChatSilent).
/// - ⌥⌘K: 이디스가 꺼져 있으면 띄우면서 열고, 떠 있으면 패널만 열고 닫는다. 방 오른쪽 아래 버튼으로도 연다.
@MainActor
final class EidisCodeChat: ObservableObject {
    static let shared = EidisCodeChat()

    /// 이디스 화면 안에서 패널이 열려 있나
    @Published var roomOpen = false
    /// 앱이 넣어 준다: 이디스가 떠 있나 · 이디스 띄우기
    var eidisVisible: () -> Bool = { false }
    var openEidis: () -> Void = {}
    private var hotkey: EventHotKeyRef?
    private var handler: EventHandlerRef?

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
}

/// 이디스 채팅 패널: 음성 대화와 같은 기록(dialogueTurns)을 말풍선으로 보여 주고, 친 글은 이디스에게 그대로 말한 것처럼 보낸다.
struct EidisChatPanel: View {
    /// 저장해 둔 패널 위치
    static func savedOffset() -> CGSize {
        let v = UserDefaults.standard.array(forKey: "eidis.chat.panel.offset") as? [Double] ?? []
        return v.count == 2 ? CGSize(width: v[0], height: v[1]) : .zero
    }

    @ObservedObject var dialogue: JarvisOverlayConversation
    @ObservedObject var chat: EidisCodeChat
    /// 이디스 화면 안에서 옮긴 거리 (머리줄을 끌어서 옮긴다)
    @Binding var offset: CGSize
    @State private var dragStart: CGSize?
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "line.3.horizontal").font(.eidis(size: 16)).foregroundStyle(.secondary)
                Text("이디스와 채팅").font(.eidis(size: 19, weight: .semibold))
                Spacer()
                if dialogue.isThinking { ProgressView().controlSize(.regular) }
                Button { chat.roomOpen = false } label: { Image(systemName: "xmark").font(.eidis(size: 18)) }.buttonStyle(.plain)
            }
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 8)
            .contentShape(Rectangle())
            // 2026-12-07 DECHIVE "움직일 수 있게 해줘 이디스 안에서": 머리줄을 끌면 패널이 따라온다
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { v in
                    let start = dragStart ?? offset
                    if dragStart == nil { dragStart = offset }
                    offset = CGSize(width: start.width + v.translation.width, height: start.height + v.translation.height)
                }
                .onEnded { _ in
                    dragStart = nil
                    UserDefaults.standard.set([offset.width, offset.height], forKey: "eidis.chat.panel.offset")
                })
            Divider().opacity(0.3)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        if dialogue.dialogueTurns.isEmpty {
                            Text("말 대신 여기 쳐도 똑같이 알아들어요. 예: 작업실 열어줘 · 오늘 뭐 했어 · 날씨 어때")
                                .font(.eidis(size: 16)).foregroundStyle(.secondary)
                        }
                        ForEach(dialogue.dialogueTurns) { turn in bubble(turn).id(turn.id) }
                        if dialogue.isThinking {
                            Text(dialogue.streamingAnswer.isEmpty ? "생각 중…" : dialogue.streamingAnswer)
                                .font(.eidis(size: 18)).foregroundStyle(.secondary).id("live")
                        }
                    }.padding(16)
                }
                .onChange(of: dialogue.dialogueTurns.count) { _, _ in
                    if let last = dialogue.dialogueTurns.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
                .onChange(of: dialogue.streamingAnswer) { _, _ in proxy.scrollTo("live", anchor: .bottom) }
            }
            Divider().opacity(0.3)
            HStack(alignment: .bottom, spacing: 8) {
                TextField("이디스에게…", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain).font(.eidis(size: 18)).lineLimit(1...6)
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14)).focused($focused)
                    .onSubmit { submit() }
                    .onChange(of: focused) { _, f in dialogue.textInputFocused = f }
                Button(action: submit) { Image(systemName: "arrow.up.circle.fill").font(.eidis(size: 30)) }
                    .buttonStyle(.plain).disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(14)
        }
        .onAppear { focused = true; dialogue.setChatPanelOpen(true) }
        .onDisappear { dialogue.setChatPanelOpen(false); dialogue.textInputFocused = false }
    }

    private func submit() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        dialogue.submitTyped(text)
    }

    @ViewBuilder private func bubble(_ turn: JarvisLiveDialogueTurn) -> some View {
        if turn.role == "YOU" {
            HStack { Spacer(minLength: 50)
                Text(turn.content).font(.eidis(size: 18)).textSelection(.enabled).padding(12)
                    .background(Color(red: 0.55, green: 0.45, blue: 0.95).opacity(0.45), in: RoundedRectangle(cornerRadius: 14)) }
        } else {
            Text(turn.content).font(.eidis(size: 18)).lineSpacing(4).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
