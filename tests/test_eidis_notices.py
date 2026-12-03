"""2026-12-03 이디스가 먼저 말 걸기: 서버 일꾼이 바꾼 것 → notices.jsonl → 앱이 말한다."""
from pathlib import Path
import tempfile
import unittest

from jarvis import notices, radio
from jarvis.youtube_judge import judge_notice

ROOT = Path(__file__).resolve().parents[1]


class NoticeFeedTest(unittest.TestCase):
    def test_post_once_per_key_and_read_after_seq(self):
        path = Path(tempfile.mkdtemp()) / "n.jsonl"
        a = notices.post("youtube", "제목 2개 적용", "judge-1", path)
        self.assertIsNone(notices.post("youtube", "다시", "judge-1", path))
        b = notices.post("radio", "후보 3개", "radio-1", path)
        self.assertEqual((a["seq"], b["seq"]), (1, 2))
        feed = notices.since(1, path)
        self.assertEqual(feed["latest"], 2)
        self.assertEqual([i["text"] for i in feed["items"]], ["후보 3개"])

    def test_judge_speaks_only_when_youtube_changed(self):
        self.assertEqual(judge_notice([{"action": "rejected"}, {"action": "held"}]), "")
        talk = judge_notice([{"action": "applied"}, {"action": "applied"}, {"action": "reverted"}])
        self.assertIn("새 제목 2개를 적용", talk)
        self.assertIn("1개는 조회수가 떨어져서 원래 제목으로 되돌렸어요", talk)

    def test_retention_compares_new_structure_with_old_median(self):
        vids = [{"id": f"o{i}", "title": f"x | AI 라디오 EP.0{30 + i}", "privacy": "public", "views": 100,
                 "retention": {"at_30s": 0.48}} for i in range(6)]
        self.assertIsNone(radio.retention_notice({"videos": vids}))
        vids.append({"id": "n", "title": "y | AI 라디오 EP.039", "privacy": "public", "views": 10, "retention": {"at_30s": 0.7}})
        self.assertIsNone(radio.retention_notice({"videos": vids}))      # 30회 미만은 말하지 않는다
        vids[-1]["views"] = 50
        key, text = radio.retention_notice({"videos": vids})
        self.assertEqual(key, "retention-n")
        self.assertIn("70%", text)
        self.assertIn("48%", text)
        self.assertIn("덜 나가요", text)

    def test_app_reads_feed_and_holds_night_news(self):
        w = (ROOT / "macos/Sources/EidisMac/JarvisWatchers.swift").read_text(encoding="utf-8")
        self.assertIn("/api/notices?after=", w)
        self.assertIn("isQuietHours()", w)
        self.assertIn('"밤사이 소식이에요. "', w)
        self.assertIn("push: false", w)
        server = (ROOT / "jarvis/server.py").read_text(encoding="utf-8")
        self.assertIn('"/api/notices"', server)


if __name__ == "__main__":
    unittest.main()
