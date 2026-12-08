"""Mac JARVIS casual text chat and opt-in background learning contracts."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
CHAT = (ROOT / "macos/Sources/EidisMac/JarvisOverlayConversation.swift").read_text()
SCREEN = (ROOT / "macos/Sources/EidisMac/JarvisFullscreenOverlay.swift").read_text()
LEARN = (ROOT / "macos/Sources/EidisMac/JarvisLearningMemory.swift").read_text()
STREAM = (ROOT / "macos/Sources/EidisMac/JarvisOllamaTextStream.swift").read_text()


class CasualConversationContract(unittest.TestCase):

    def test_text_chat_is_nonexecuting_and_uses_genuine_ollama(self):
        for marker in (
            "enum JarvisCasualChatIntent",
            "case start, stop",
            "func setCasualChatMode(_ enabled: Bool)",
            "if let intent = JarvisCasualChatIntent.parse(command)",
            "else if casualChatMode {",
            "response = try await respondCasually(command, token: token)",
            'private func respondCasually(_ prompt: String, token: UUID)',
            'let profile = await personalProfile.contextForQwen()',
            'let related = await thinkingCore.context(for: prompt, mode: .contextual)',
            'conversation.suffix(Self.historyLimit)',
            '"model": JarvisLocalModelConfiguration.selectedModel',
            'maxReplyChars: 1000',
            'if typed && (casualChatMode || textChatSilent) {',
            'isSpeaking = false',
        ):
            self.assertIn(marker, CHAT)
        casual = CHAT.split("private func respondCasually(", 1)[1].split(
            "private func planAndRespond(", 1)[0]
        self.assertNotIn('"tools"', casual)
        self.assertNotIn('execute(', casual)
        self.assertNotIn('notYetConnectedResponse', casual)
        self.assertNotIn('conversation.removeAll()', casual)
        self.assertIn('maxChars: max(1, min(maxReplyChars, 1200))', STREAM)

    def test_learning_from_casual_chat_is_opt_in_and_reviewed(self):
        for marker in (
            "await learning.observe(prompt, casualChat: fromChat)",
            "func observe(_ utterance: String, casualChat: Bool = false)",
            "if casualChat { return true }",
            "guard enabled, Self.shouldExtract(utterance, casualChat: casualChat)",
            "private var pendingSamples: [String] = []",
            "if pendingSamples.count > 8",
            "guard !Task.isCancelled else { return }",
            "pendingSamples.removeAll()",
            'api/learning/candidate',
            '"source_excerpt": String(utterance.prefix(500))',
            "let suggestion = try JSONDecoder().decode(JarvisQwenExtraction.self, from: json)",
        ):
            self.assertIn(marker, CHAT + LEARN)
        self.assertNotIn("UserDefaults.standard.set(utterance", LEARN)
        self.assertNotIn('"api.openai.com"', LEARN)
        self.assertNotIn('"api.anthropic.com"', LEARN)


if __name__ == "__main__":
    unittest.main()
