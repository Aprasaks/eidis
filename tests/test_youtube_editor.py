"""EIDIS YouTube 제목 실험 — 제안은 기록만, 적용·되돌리기는 확인과 안전 검사를 거쳐서만 (네트워크 없음)."""
import os
from pathlib import Path
import stat
import tempfile
import unittest
from unittest.mock import patch

from jarvis import youtube_editor as ed
from jarvis.google_youtube import YouTubeConnectionError

ROOT = Path(__file__).resolve().parents[1]
MINE = "UCmine"


class FakeConn:
    def __init__(self):
        self.granted = None

    def _access(self):
        return "tok"

    def can_edit(self):
        return True


class FakeYouTube:
    """videos.list / channels.list / videos.update 흉내."""
    def __init__(self):
        self.videos = {"v1": {"id": "v1", "snippet": {"title": "옛 제목", "description": "설명", "tags": ["AI"],
                                                     "categoryId": "28", "channelId": MINE},
                              "statistics": {"viewCount": "100"}},
                       "other": {"id": "other", "snippet": {"title": "남의 영상", "categoryId": "1", "channelId": "UCx"},
                                 "statistics": {"viewCount": "5"}}}
        self.puts = []

    def get(self, url, *, post=None, token=None):
        if "channels?" in url:
            return {"items": [{"id": MINE}]}
        vid = url.split("id=")[-1]
        return {"items": [self.videos[vid]] if vid in self.videos else []}

    def put(self, url, body, token):
        self.puts.append(body)
        v = self.videos[body["id"]]
        v["snippet"] = {**v["snippet"], **body["snippet"]}
        return {"snippet": dict(v["snippet"])}


class TitleExperiments(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.fake = FakeYouTube()
        self.exp = ed.YouTubeTitleExperiments(FakeConn(), root=Path(self.tmp.name))
        self.p1 = patch.object(ed, "_request_json", side_effect=self.fake.get)
        self.p2 = patch.object(ed, "_put_json", side_effect=self.fake.put)
        self.p1.start(); self.p2.start()

    def tearDown(self):
        self.p1.stop(); self.p2.stop(); self.tmp.cleanup()

    def test_propose_records_only(self):
        item = self.exp.propose("v1", "  새   제목 ", "브랜드명 앞으로")
        self.assertEqual((item["before"], item["after"], item["status"]), ("옛 제목", "새 제목", "proposed"))
        self.assertEqual(self.fake.puts, [])
        self.assertEqual(stat.S_IMODE(os.stat(self.exp.path).st_mode) & 0o077, 0)
        with self.assertRaises(ValueError):
            self.exp.propose("v1", "다른 제목")      # 진행 중인 실험이 있으면 또 못 만든다

    def test_rules(self):
        for bad in ("", "a" * 101, "<script>", None):
            with self.assertRaises(ValueError):
                ed.clean_title(bad)
        with self.assertRaises(ValueError):
            self.exp.propose("other", "남의 영상 바꾸기")   # 내 채널 영상만
        with self.assertRaises(ValueError):
            self.exp.propose("../x", "제목")
        with self.assertRaises(ValueError):
            self.exp.propose("v1", "옛 제목")             # 같은 제목

    def test_apply_needs_confirm_and_exact_title(self):
        item = self.exp.propose("v1", "새 제목")
        for kwargs in ({}, {"confirm": True}, {"confirm": "yes", "title": "새 제목"}, {"confirm": True, "title": "새 제목!"}):
            with self.assertRaises(ValueError):
                self.exp.apply(item["id"], **kwargs)
        self.assertEqual(self.fake.puts, [])
        done = self.exp.apply(item["id"], confirm=True, title="새 제목")
        self.assertEqual(done["status"], "applied")
        self.assertEqual(done["views_at_apply"], 100)
        sent = self.fake.puts[0]["snippet"]
        self.assertEqual(sent["title"], "새 제목")
        self.assertEqual((sent["description"], sent["tags"], sent["categoryId"]), ("설명", ["AI"], "28"))  # 나머지는 그대로

    def test_apply_stops_if_title_changed_elsewhere(self):
        item = self.exp.propose("v1", "새 제목")
        self.fake.videos["v1"]["snippet"]["title"] = "누가 바꾼 제목"
        with self.assertRaises(ValueError):
            self.exp.apply(item["id"], confirm=True, title="새 제목")
        self.assertEqual(self.fake.puts, [])

    def test_revert_restores_before(self):
        item = self.exp.propose("v1", "새 제목")
        self.exp.apply(item["id"], confirm=True, title="새 제목")
        back = self.exp.revert(item["id"])
        self.assertEqual(back["status"], "reverted")
        self.assertEqual(self.fake.videos["v1"]["snippet"]["title"], "옛 제목")
        with self.assertRaises(ValueError):
            self.exp.revert(item["id"])

    def test_reject(self):
        item = self.exp.propose("v1", "새 제목")
        self.assertEqual(self.exp.reject(item["id"])["status"], "rejected")
        self.assertEqual(self.fake.puts, [])

    def test_forbidden_surfaces_reconnect_message(self):
        item = self.exp.propose("v1", "새 제목")
        with patch.object(ed, "_put_json", side_effect=YouTubeConnectionError("수정 권한이 없습니다.")):
            with self.assertRaises(YouTubeConnectionError):
                self.exp.apply(item["id"], confirm=True, title="새 제목")
        self.assertEqual(self.exp.list()[0]["status"], "proposed")


class EditorSurface(unittest.TestCase):
    SRC = (ROOT / "jarvis/youtube_editor.py").read_text(encoding="utf-8")

    def test_only_title_update_exists(self):
        self.assertEqual(self.SRC.count('method="PUT"'), 1)
        for word in ("DELETE", "method=\"POST\"", "videos.insert", "privacyStatus", "commentThreads", "comments?",
                     "thumbnails/set", "upload"):
            self.assertNotIn(word, self.SRC)

    def test_server_routes(self):
        server = (ROOT / "jarvis/server.py").read_text(encoding="utf-8")
        for route in ("/api/youtube/experiments/propose", "/api/youtube/experiments/apply",
                      "/api/youtube/experiments/revert", "/api/youtube/experiments/reject"):
            self.assertIn(route, server)
        self.assertIn('if set(data) != {"id", "confirm", "title"}:', server)


if __name__ == "__main__":
    unittest.main()


class ExperimentReport(unittest.TestCase):
    def test_per_day_before_and_after(self):
        from datetime import datetime, timedelta, timezone
        with tempfile.TemporaryDirectory() as d:
            exp = ed.YouTubeTitleExperiments(FakeConn(), root=Path(d))
            now = datetime.now(timezone.utc)
            exp._save([{"id": "t1", "video": "v1", "status": "applied", "views_at_apply": 20,
                        "applied_at": (now - timedelta(days=2)).isoformat(), "after": "x", "before": "y"},
                       {"id": "t2", "video": "v2", "status": "applied", "views_at_apply": 5,
                        "applied_at": (now - timedelta(hours=2)).isoformat(), "after": "x", "before": "y"}])
            out = exp.status({"v1": 40, "v2": 6}, {"v1": (now - timedelta(days=12)).isoformat(),
                                                   "v2": (now - timedelta(days=3)).isoformat()}, now.isoformat())
            a, b = out["experiments"]
            self.assertEqual(a["per_day_before"], 2.0)          # 20회 / 10일
            self.assertEqual(a["per_day_after"], 10.0)          # 20회 / 2일
            self.assertEqual(a["views_now"], 40)
            self.assertNotIn("per_day_after", b)                # 반나절이 안 지나면 비교하지 않는다


class ControlRatio(unittest.TestCase):
    """2026-12-07: 같은 기간 제목을 안 바꾼 옛 영상들의 '지금 하루 ÷ 평생 하루'."""

    def test_ratio_from_untouched_old_videos(self):
        from datetime import datetime, timedelta, timezone
        from jarvis.youtube_editor import control_ratio
        t0 = datetime(2026, 12, 3, tzinfo=timezone.utc)
        pub = {"old": (t0 - timedelta(days=100)).isoformat(), "exp": (t0 - timedelta(days=100)).isoformat(),
               "new": (t0 - timedelta(days=3)).isoformat()}
        log = [(t0.isoformat(), {"old": 1000, "exp": 500, "new": 900}),
               ((t0 + timedelta(days=4)).isoformat(), {"old": 1004, "exp": 500, "new": 2000})]
        r = control_ratio(log, pub, t0, t0 + timedelta(days=4), {"exp"})
        self.assertAlmostEqual(r, 1.0 / 10.0)        # 평생 하루 10회 → 지금 하루 1회 (새 영상·실험 영상은 빼고)
        self.assertIsNone(control_ratio(log[:1], pub, t0, t0 + timedelta(days=4), set()))
