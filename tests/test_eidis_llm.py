"""2026-12-06 DECHIVE: "Qwen이 하는 일이 거의 없다" → 대화는 Opus 5.5 낮음, 잔일은 Haiku 5.5, Qwen은 예비(상주 안 함)."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "macos/Sources/EidisMac"


def read(name):
    return (SRC / name).read_text(encoding="utf-8")


class EidisLLMRouting(unittest.TestCase):
    def test_models_and_fallback(self):
        llm = read("EidisLLM.swift")
        self.assertIn('static let haiku = "claude-haiku-5-5"', llm)
        self.assertIn('"output_config": ["effort": "low"]', llm)
        self.assertNotIn("return try await session.data(for: ollama)", llm)    # 2026-12-07 Qwen 대체 없음
        self.assertIn("throw URLError(.cannotConnectToHost)", llm)
        self.assertIn("EidisClaudeChat.addSpend(", llm)                        # 같은 장부
        self.assertNotIn("print(key", llm)

    def test_call_sites(self):
        # 대화 안에서 부르는 잔일만 API(Haiku)
        for name in ["JarvisEnglishCommand.swift", "JarvisPhoneTools.swift", "JarvisSkills.swift"]:
            self.assertIn("tier: .haiku", read(name), name)
        # 2026-12-07 "API는 채팅창에서만": 백그라운드 잔일은 Claude Code(구독)
        for name in ["JarvisCompletionNotices.swift", "JarvisDaySummary.swift", "JarvisStockSavings.swift",
                     "JarvisResearchVerification.swift", "JarvisThinkingCore.swift", "JarvisLearningMemory.swift",
                     "JarvisWikiSocialStudio.swift"]:
            self.assertIn("tier: .code)", read(name), name)
            self.assertNotIn("tier: .haiku", read(name), name)
        llm = read("EidisLLM.swift")
        self.assertIn("if tier == .code {", llm)
        self.assertIn("await EidisClaudeCode.ask(prompt", llm)
        # 2026-12-07 "API는 채팅창에서만": 밤 새 주제는 Claude Code(구독)로
        self.assertNotIn("EidisLLM.data", read("JarvisKnowledgeStats.swift"))
        self.assertIn("await EidisClaudeCode.ask(", read("JarvisKnowledgeStats.swift"))
        self.assertIn('"ANTHROPIC_API_KEY"', read("EidisClaudeCode.swift"))
        self.assertIn("tier: .opusLow", read("JarvisOverlayConversation.swift"))
        self.assertIn("EidisLLM.stream(request, tier: .opusLow", read("JarvisOllamaTextStream.swift"))

    def test_qwen_not_resident(self):
        warm = read("JarvisLocalModelWarmup.swift")             # 2026-12-07 Qwen 지움: 예열은 빈 껍데기
        self.assertNotIn("11434", warm)
        self.assertIn("func start() {}", warm)
        self.assertIn("guard !EidisLLM.claudeReady, false else { return }", read("JarvisOverlayConversation.swift"))
        self.assertNotIn("session.bytes(for:request)", read("JarvisOllamaTextStream.swift"))

    def test_haiku_price_in_ledger(self):
        chat = read("EidisClaudeChat.swift")
        self.assertIn('if model.hasPrefix("claude-haiku") { return (0.10, 0.01, 0.125, 0.50) }', chat)
        self.assertIn("ledgerLock.lock()", chat)


if __name__ == "__main__":
    unittest.main()


class PhoneWithoutMac(unittest.TestCase):
    """2026-12-06 DECHIVE: "밖에서 맥북이 꺼져도 채팅을 좀 치려고" — 폰이 맥에서 받아 둔 기억으로 Claude에 직접 묻는다."""

    def test_phone_direct_claude(self):
        ios = ROOT / "ios/JARVIS/Sources"
        direct = (ios / "JARVISDirectClaude.swift").read_text(encoding="utf-8")
        home = (ios / "JARVISHomeView.swift").read_text(encoding="utf-8")
        nearby = (ios / "JARVISMobileNearbyCalendar.swift").read_text(encoding="utf-8")
        pbx = (ROOT / "ios/JARVIS.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
        self.assertIn("kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly", direct)     # 키는 키체인에만
        self.assertIn('"output_config": ["effort": "low"]', direct)
        self.assertIn("if spent >= 97 { return nil }", direct)
        self.assertIn("if JARVISDirectClaude.looksLikeKey(text) {", home)                # 키는 대화 기록에 안 남김
        self.assertIn("askDirect(input, history: history, image: image)", home)
        self.assertIn('"op": "context"', nearby)
        self.assertIn('"op": "sync"', nearby)
        self.assertIn("try? await Task.sleep(for: .seconds(10))", nearby)
        self.assertIn("JARVISDirectClaude.swift in Sources", pbx)

    def test_mac_context_and_sync(self):
        chat = read("JarvisPhoneChat.swift")
        self.assertIn('case "context": return await contextPack(requestID: requestID)', chat)
        self.assertIn('case "sync": return syncOffline(request, requestID: requestID)', chat)
        self.assertNotIn("apiKey", chat.split("static func contextPack")[1].split("static func syncOffline")[0])


class ChatInsideEidis(unittest.TestCase):
    """2026-12-06 DECHIVE: "이디스 안에 채팅창 — 말 안 하고 채팅으로 '작업실 열어줘'라고 쳐도 이해하는" (Claude Code 아님)."""

    def test_wiring(self):
        src = read("EidisCodeChat.swift")
        self.assertIn("RegisterEventHotKey(UInt32(kVK_ANSI_K), UInt32(cmdKey | optionKey)", src)
        self.assertIn("dialogue.submitTyped(text)", src)                 # 음성과 같은 길
        self.assertNotIn("claude -p", src.split("@MainActor")[1])
        self.assertIn("EidisChatPanel(dialogue: dialogue, chat: codeChat, offset: $chatOffset)", read("JarvisFullscreenOverlay.swift"))
        conv = read("JarvisOverlayConversation.swift")
        self.assertIn("if typed && (casualChatMode || textChatSilent) {", conv)
        self.assertIn("EidisCodeChat.shared.installHotkey()", read("JarvisBundledServer.swift"))

    def test_typed_wins_over_mic_and_panel_moves(self):
        """2026-12-07: 마이크가 듣는 중이어도 친 글을 받고, 채팅 중엔 마이크를 쉬고, 머리줄로 패널을 옮긴다."""
        conv = read("JarvisOverlayConversation.swift")
        typed = conv.split("func submitTyped(")[1].split("dialogueTask = Task")[0]
        self.assertNotIn("!isListening else { return }", typed)
        self.assertIn("interruptCurrentReply()", typed)
        self.assertIn("guard !chatPanelOpen else { return }", conv)
        src = read("EidisCodeChat.swift")
        self.assertIn("dialogue.setChatPanelOpen(true)", src)
        self.assertIn("DragGesture(", src)
        self.assertIn("eidis.chat.panel.offset", src)
