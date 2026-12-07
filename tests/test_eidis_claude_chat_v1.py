"""2026-12-06: 아이폰 대화창 → Claude Opus 5.5 (effort medium) + 사진, 안 되면 로컬 Qwen."""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MAC = ROOT / "macos/Sources/EidisMac"
IOS = ROOT / "ios/JARVIS/Sources"


def read(path: Path) -> str:
    return path.read_text(encoding="utf-8")


class EidisClaudeChatTests(unittest.TestCase):
    def test_model_effort_and_budget(self):
        src = read(MAC / "EidisClaudeChat.swift")
        self.assertIn('static let opus = "claude-opus-5-5"', src)
        self.assertIn('"output_config": ["effort": "low"]', src)
        self.assertIn("static let sonnetFromUSD = 80.0", src)
        self.assertIn("static let stopAtUSD = 97.0", src)
        self.assertIn(".jarvis-lab/secrets/anthropic_api_key", src)
        self.assertIn('"anthropic-version"', src)
        # Opus 5.5는 temperature·thinking 끄기를 받지 않는다
        self.assertNotIn("temperature", src)
        self.assertNotIn('"disabled"', src)

    def test_key_never_logged(self):
        src = read(MAC / "EidisClaudeChat.swift")
        for line in src.splitlines():
            if "NSLog" in line:
                self.assertNotIn("key", line.replace("x-api-key", ""))

    def test_phone_chat_is_claude_only(self):
        # 2026-12-07 DECHIVE "qwen 전부 지워": 맥 Qwen 대체 없음
        src = read(MAC / "JarvisPhoneChat.swift")
        self.assertIn("EidisClaudeChat.ask(", src)
        self.assertNotIn("127.0.0.1:11434", src)
        self.assertIn('request["image"] as? String', src)
        self.assertIn('result["engine"]', src)

    def test_iphone_sends_photo(self):
        home = read(IOS / "JARVISHomeView.swift")
        self.assertIn("PhotosPicker(selection: $photoItem, matching: .images)", home)
        self.assertIn("text.count <= 340_000", home)
        nearby = read(IOS / "JARVISMobileNearbyCalendar.swift")
        self.assertIn('if let image { object["image"] = image }', nearby)
        self.assertIn('expect: "chatReply", timeout: 90', nearby)

    def test_phone_calls_user_master(self):
        src = read(MAC / "JarvisPhoneChat.swift")
        self.assertIn("호칭은 '주인님'이에요", src)
        self.assertIn("koreanDirective + phoneAddress", src)
        self.assertIn("phoneName(tidy(", src)
        # 맥 공통 호칭(영어 음성, Hey JARVIS 깨우기)은 그대로
        self.assertIn('static let preferredAddress = "DECHIVE"', read(MAC / "JarvisPersona.swift"))

    def test_chat_opens_at_bottom(self):
        home = read(IOS / "JARVISHomeView.swift")
        self.assertIn(".defaultScrollAnchor(selectedPage == .core && chatOpen ? .bottom : .top)", home)
        self.assertIn('Text(line.fromOwner ? "주인님" :', home)

    def test_spend_shown_atop_chat(self):
        self.assertIn('"spend": EidisClaudeChat.spendSummary()', read(MAC / "JarvisPhoneChat.swift"))
        home = read(IOS / "JARVISHomeView.swift")
        self.assertIn("struct JARVISChatSpend: View", home)
        self.assertIn("if selectedPage == .core && chatOpen { JARVISChatSpend() }", home)
        self.assertIn('forKey: "eidis.chat.spend.usd"', read(IOS / "JARVISMobileNearbyCalendar.swift"))


if __name__ == "__main__":
    unittest.main()
