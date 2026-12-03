"""2026-12-03 DECHIVE: "듣기 꺼줘" 하면 듣고 있는 마이크가 꺼진다 (Hey EIDIS 호출은 남는다)."""
import unittest
from pathlib import Path

MAC = Path(__file__).resolve().parents[1] / "macos/Sources/EidisMac"
ROUTE = (MAC / "JarvisLocalClockAndRouting.swift").read_text(encoding="utf-8")
CHAT = (MAC / "JarvisOverlayConversation.swift").read_text(encoding="utf-8")


class StopListening(unittest.TestCase):
    def test_phrases(self):
        self.assertIn("static func stopsListening(", ROUTE)
        for phrase in ('"듣기꺼줘"', '"듣는거꺼줘"', '"듣고있는거꺼줘"', '"마이크꺼줘"'):
            self.assertIn(phrase, ROUTE)
        self.assertIn("if stopsListening(text) { return (stopListeningReply,true) }", ROUTE)

    def test_router_does_not_rewrite_it(self):
        self.assertIn("!JarvisDialogueInput.stopsListening(stripped)", CHAT)

    def test_never_listens_again_after_reply(self):
        block = CHAT.split("if JarvisDialogueInput.stopsListening(command) {", 1)[1].split("} else if", 1)[0]
        self.assertIn("pauseMicrophone()", block)
        self.assertIn("dashboardDictationEnabled = false", block)
        self.assertNotIn("activateListening()", block)
        self.assertIn('"sayStopListening": "듣기 꺼줘"', CHAT)


if __name__ == "__main__":
    unittest.main()
