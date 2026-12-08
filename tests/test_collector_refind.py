"""2026-12-08 거르기 고침: 날짜 없는 공식 소식은 버리지 않고, '확인 필요'는 다시 찾아본다.
DECHIVE "공식 소식이 없다고 하더라도 다시 찾으면 있을 수 있는 거잖아"."""
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools/collector"))
sys.argv = sys.argv[:1]
import run_collect as rc  # noqa: E402
import sort_review as sr  # noqa: E402

NOTES = "https://help.openai.com/en/articles/6825453-chatgpt-release-notes"


class Junk(unittest.TestCase):
    def test_undated_official_news_is_kept(self):
        c = {"title": "GPT-6.2, now in the chat tab", "url": NOTES, "category": "일반인 AI 소식"}
        self.assertFalse(rc.junk(c, NOTES))
        c = {"title": "Claude Tag now supports read-only GitHub access", "url": "https://support.claude.com/en/articles/release-notes"}
        self.assertFalse(rc.junk(c, "https://support.claude.com/en/articles/release-notes"))

    def test_date_headers_and_page_names_are_junk(self):
        self.assertTrue(rc.junk({"title": "November 23, 2026", "url": NOTES}, NOTES))
        self.assertTrue(rc.junk({"title": "Articles", "url": "https://a.example/blog"}, "https://a.example/blog"))

    def test_price_lines_become_one_candidate(self):
        trash = [{"source": "gpt-pricing", "title": "ChatGPT 구독 요금: ₩29,000", "category": "구독 요금"},
                 {"source": "gpt-pricing", "title": "ChatGPT 구독 요금: ₩0", "category": "구독 요금"},
                 {"source": "x", "title": "Articles", "category": "일반인 AI 소식"}]
        self.assertTrue(rc.junk({"title": "ChatGPT 구독 요금: ₩29,000", "url": "https://p", "category": "구독 요금"}, "https://p"))
        g = rc.group_prices(trash)
        self.assertEqual(len(g), 1)
        self.assertIn("새 요금 줄 2개", g[0]["title"])
        self.assertIn("확인 필요", g[0]["note"])


class Refind(unittest.TestCase):
    item = {"id": "c0", "title": "GPT-6.2", "name": "ChatGPT Release Notes", "url": NOTES, "date": ""}

    def test_solved_only_with_opened_url(self):
        sr.ask_claude_web = lambda p, timeout=0: {"found": True, "solved": True, "url": NOTES, "date": "2026-11-23", "note": "있음", "checked": [NOTES]}
        self.assertTrue(sr.refind(self.item, "날짜 없음")["solved"])
        sr.ask_claude_web = lambda p, timeout=0: {"found": True, "solved": True, "url": NOTES, "date": "2026-11-23", "note": "", "checked": []}
        self.assertFalse(sr.refind(self.item, "날짜 없음")["solved"])

    def test_failure_is_not_solved(self):
        def boom(p, timeout=0):
            raise RuntimeError("timeout")
        sr.ask_claude_web = boom
        r = sr.refind(self.item, "x")
        self.assertFalse(r["solved"])
        self.assertIn("다시 찾기 실패", r["note"])

    def test_studio_shows_refind_step(self):
        live = (ROOT / "macos/Sources/EidisMac/EidisStudioLive.swift").read_text()
        self.assertIn('"다시 찾기"', live)
        self.assertIn('"refind"', live)
        self.assertIn("refind", (ROOT / "macos/Resources/Art/EIDISRoom/eidis-room.html").read_text())


if __name__ == "__main__":
    unittest.main()
