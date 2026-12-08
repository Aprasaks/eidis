"""2026-12-09 DECHIVE: 수집 끝 확인(다시 찾기·빈 칸 제안) 동안 화면 전체에 '작업 준비중'."""
import unittest
from pathlib import Path

HTML = (Path(__file__).resolve().parents[1] / "macos/Resources/Art/EIDISRoom/eidis-room.html").read_text()


class CollectPrepScreenTests(unittest.TestCase):
    def test_overlay_markup(self):
        self.assertIn('<div id="cprep"><h2>작업 준비중<i></i></h2>', HTML)

    def test_shown_while_waiting_and_hidden_after(self):
        self.assertIn("prep(true); show(\"typeSide\");\n      await until(() => P2.distributed || P2.error, me, 900);", HTML)
        self.assertIn("if (!P2.proposed) prep(true);", HTML)
        self.assertIn("prep(false); if (me !== runId) return;", HTML)
        self.assertIn('if (ev.event === "refind_start") P2.refind = ev;', HTML)

    def test_cleared_on_reset_paths(self):
        for marker in ('runId++; state = "off"; prep(false);', "P2 = { checks: {} }; prep(false);", "prep(false); status(msg);"):
            self.assertIn(marker, HTML)


if __name__ == "__main__":
    unittest.main()
