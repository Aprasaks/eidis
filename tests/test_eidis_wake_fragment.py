"""2026-12-07 DECHIVE "헤이 이디스를 잘 못 받아적네": 호출어 조각은 질문이 아니다 · 다시 부르면 방의 E가 반응."""
import pathlib, unittest

SRC = pathlib.Path(__file__).resolve().parents[1] / "macos/Sources/EidisMac"
ROUTING = (SRC / "JarvisLocalClockAndRouting.swift").read_text()
CHAT = (SRC / "JarvisOverlayConversation.swift").read_text()
ROOM = (SRC / "JarvisRoom.swift").read_text()
OVERLAY = (SRC / "JarvisFullscreenOverlay.swift").read_text()


class WakeFragmentTests(unittest.TestCase):
    def test_fragment_rule_exists(self):
        self.assertIn("static func isWakeFragment(_ text: String, justWoken: Bool) -> Bool", ROUTING)
        for w in ('"헤이"', '"예스"', '"이디스"', '"헤이예스"'):
            self.assertIn(w, ROUTING)

    def test_voice_path_drops_fragments_and_relistens(self):
        i = CHAT.index("JarvisDialogueInput.isWakeFragment(questionText")
        self.assertLess(i, CHAT.index("await self.handleQuestion(questionText, token: token)"))
        self.assertIn("dropped wake-word fragment transcript", CHAT)

    def test_rewake_reaches_room_e(self):
        self.assertIn("rewakeCount += 1", CHAT)
        self.assertIn("rewakeToken: dialogue.rewakeCount", OVERLAY)
        self.assertIn('eidis.e.attend()', ROOM)

    def test_command_strips_spoken_hey(self):
        self.assertIn("(?:헤이|해이|hey)", ROUTING)


if __name__ == "__main__":
    unittest.main()
