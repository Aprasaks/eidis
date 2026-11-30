"""2026-12-01: 이디스 음성 무한 반복(자기 목소리 되먹임) 방지 + EIDIS를 '이디스'로 발음."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "macos/Sources/EidisMac"
VOICE = (SRC / "JarvisVoiceService.swift").read_text()
TALK = (SRC / "JarvisOverlayConversation.swift").read_text()
LANG = (SRC / "JarvisConversationLanguage.swift").read_text()
TTS = (ROOT / "tools/kokoro/jarvis_tts_server.py").read_text()


class VoiceEcho(unittest.TestCase):
    def test_kokoro_synthesis_counts_as_speaking(self):
        # 음성을 만드는 동안에도 말하는 중 → 마이크가 먼저 켜지지 않는다
        self.assertIn("kokoroPending += 1", VOICE)
        self.assertIn("defer { self.kokoroPending -= 1 }", VOICE)
        self.assertIn("kokoroPending > 0", VOICE)
        self.assertLess(VOICE.index("kokoroPending += 1"), VOICE.index("Task { @MainActor in\n                defer"))

    def test_self_echo_is_dropped_and_listening_waits_for_tail(self):
        self.assertIn("Self.isSelfEcho(questionText, of: self.lastSpokenReply, spokenAt: self.lastSpokenAt)", TALK)
        self.assertIn("Double(overlap) / Double(heardWords.count) >= 0.7", TALK)
        self.assertIn("guard heardWords.count >= 3 else { return false }", TALK)
        dash = TALK.split("다음 질문은 자동으로 듣습니다", 1)[1][:400]
        self.assertIn("Task.sleep(for: .milliseconds(350))", dash)

    def test_eidis_is_pronounced_as_a_word(self):
        self.assertIn('EIDIS_IPA = "ˈidɪs"', TTS)
        self.assertIn('_EIDIS.sub(f"[Eidis](/{EIDIS_IPA}/)", text)', TTS)
        self.assertIn('with: "이디스"', LANG)


if __name__ == "__main__":
    unittest.main()
