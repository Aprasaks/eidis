"""2026-12-11 DECHIVE: 일이 끝나면 폰에 '주인님 낮에 할 일을 끝냈어요! 쓰담쓰담해주세요' + 폰의 쓰담쓰담 버튼."""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PAT = (ROOT / "macos/Sources/EidisMac/EidisPatDone.swift").read_text(encoding="utf-8")
CHAIN = (ROOT / "macos/Sources/EidisMac/EidisNightChain.swift").read_text(encoding="utf-8")
DAY = (ROOT / "ios/JARVIS/Sources/JARVISEidisDayView.swift").read_text(encoding="utf-8")


class PatDonePush(unittest.TestCase):
    def test_message_and_once_per_line(self):
        self.assertIn('"주인님, \\(when(lineKey: lineKey)) 할 일을 끝냈어요! 쓰담쓰담해 주세요 🥹"', PAT)
        self.assertIn('"eidis.patDone." + line.key', PAT)
        self.assertIn('page: "eidisday"', PAT)
        self.assertIn("EidisPatDone.tick()", CHAIN)

    def test_waits_for_whole_line_and_quiet_night(self):
        self.assertIn("[EidisNightChain.Step.letter, .wikiDraft, .wikiVerify].allSatisfy", PAT)
        self.assertIn("guard !alreadySent, stepsDone, !anythingRunning else { return false }", PAT)
        self.assertIn("if minute < quietUntilMinute { return false }", PAT)
        self.assertIn("quietUntilMinute = 7 * 60", PAT)
        self.assertIn("maxAge: TimeInterval = 14 * 3600", PAT)


class PatButton(unittest.TestCase):
    def test_card_on_day_view(self):
        self.assertIn("JARVISEidisPatCard(flow: snap?[\"flow\"] as? [String: Any])", DAY)
        for k in ['Label("쓰담쓰담"', "DragGesture(minimumDistance: 0)", ".sensoryFeedback(", "부, 부끄럽게 왜 이래요",
                  '@AppStorage("eidis.pat.lastLine")', '["letter", "wikiDraft", "wikiVerify"]']:
            self.assertIn(k, DAY)


if __name__ == "__main__":
    unittest.main()


class HomeAfterLine(unittest.TestCase):
    """2026-12-12 DECHIVE: 작업이 끝나면 원래 첫 화면(방)으로 돌아간다."""
    def test_line_done_closes_work_screens(self):
        src = (ROOT / "macos/Sources/EidisMac/EidisPatDone.swift").read_text(encoding="utf-8")
        self.assertIn('"eidis.homeAfter." + line.key', src)          # 줄마다 한 번
        self.assertIn("EidisStudio.shared.close()", src)
        self.assertIn("eidis.collect.leave()", src)
        self.assertIn("goHome(line: line, now: now", src)
        home = src.split("static func homeDue")[1].split("}")[0]
        self.assertNotIn("quietUntilMinute", home)                  # 새벽 줄도 끝나면 바로
