"""이디스 오류함 (jarvis/errorbox.py) — 2026-12-09."""
import json
import tempfile
import unittest
from pathlib import Path

from jarvis import errorbox as eb


class ErrorBoxTests(unittest.TestCase):
    def test_classify(self):
        for t in ("Error: fetch failed", "ECONNRESET", "Error: 10분 안에 끝나지 않았어요", "status 503", "429 Too Many Requests"):
            self.assertEqual(eb.classify(t), "transient", t)
        for t in ("Error: Invalid official_link_label", "Error: Category not unique or not found", "Error: Missing or failed review"):
            self.assertEqual(eb.classify(t), "content", t)

    def test_lifecycle_and_phone_order(self):
        with tempfile.TemporaryDirectory() as d:
            p = Path(d) / "errors.json"
            eb.fail("Knowledge", "a", "Error: fetch failed", title="A", path=p)
            eb.fail("Knowledge", "b", "Error: Invalid x", title="B", path=p)
            eb.escalate("Knowledge", "b", "못 고침", path=p)
            eb.resolve("Knowledge", "a", "다시 올려서 됨", path=p)
            items = eb.items(path=p)
            self.assertEqual([i["key"] for i in items], ["b", "a"])          # DECHIVE 몫이 맨 위
            self.assertEqual(items[1]["state"], "resolved")
            again = eb.fail("Knowledge", "a", "Error: fetch failed", path=p)  # 해결된 뒤 새로 실패하면 새 항목
            self.assertEqual(again["attempts"], 1)
            self.assertEqual(len(json.loads(p.read_text())), 2)


if __name__ == "__main__":
    unittest.main()
