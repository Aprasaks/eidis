"""EIDIS YouTube 수집기 계약 테스트 — 네트워크 없이 가짜 응답으로만 검증."""
from datetime import datetime, timedelta, timezone
import json
import os
from pathlib import Path
import stat
import tempfile
import time
import unittest
from unittest.mock import patch

from jarvis import youtube_collector as yc
from jarvis.google_youtube import YouTubeConnectionError

ROOT = Path(__file__).resolve().parents[1]
CH = "UCtestchannel"


def _iso(days_ago):
    return (datetime.now(timezone.utc) - timedelta(days=days_ago)).strftime("%Y-%m-%dT%H:%M:%SZ")


class FakeConnection:
    def __init__(self, connected=True):
        self.connected = connected
        self.detail_cache = None
        self.reports = []

    def status(self):
        return {"connected": self.connected}

    def _access(self):
        return "fake-access"

    def detail(self):
        return {"totals": {"views": 10}}

    def _report(self, access, start, end, metrics, **extra):
        self.reports.append((metrics, extra))
        if extra.get("dimensions") == "video":
            return [{"video": "v1", "views": 100, "averageViewPercentage": 30.0},
                    {"video": "v2", "views": 50, "averageViewPercentage": 80.0}]
        if extra.get("dimensions") == "elapsedVideoTimeRatio":
            return [{"elapsedVideoTimeRatio": r / 100, "audienceWatchRatio": 1 - r / 120,
                     "relativeRetentionPerformance": 0.5} for r in range(1, 101)]
        return []


def fake_request(url, *, post=None, token=None):
    assert token == "fake-access"
    if "channels?" in url:
        return {"items": [{"id": CH, "snippet": {"title": "DECHIVE", "publishedAt": "2025-01-01T00:00:00Z"},
                           "statistics": {"subscriberCount": "141", "viewCount": "39000", "videoCount": "2"},
                           "contentDetails": {"relatedPlaylists": {"uploads": "UUtest"}}}]}
    if "playlistItems?" in url:
        return {"items": [{"contentDetails": {"videoId": "v1"}}, {"contentDetails": {"videoId": "v2"}}]}
    if "videos?" in url:
        return {"items": [
            {"id": "v1", "snippet": {"title": "긴 영상", "publishedAt": _iso(10)},
             "statistics": {"viewCount": "100", "likeCount": "3", "commentCount": "1"},
             "contentDetails": {"duration": "PT5M21S"}, "status": {"privacyStatus": "public"}},
            {"id": "v2", "snippet": {"title": "짧은 영상 #shorts", "publishedAt": _iso(1)},
             "statistics": {"viewCount": "50", "likeCount": "1", "commentCount": "0"},
             "contentDetails": {"duration": "PT1M30S"}, "status": {"privacyStatus": "public"}}]}
    if "commentThreads?" in url:
        return {"items": [{"id": "c1", "snippet": {"videoId": "v1", "totalReplyCount": 0,
                "topLevelComment": {"snippet": {"authorDisplayName": "viewer", "textDisplay": "좋아요",
                                                "likeCount": 2, "publishedAt": _iso(1),
                                                "authorChannelId": {"value": "other"}}}}}]}
    raise AssertionError("unexpected url")


class CollectorContract(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name) / "youtube"
        self.yt = FakeConnection()
        self.c = yc.YouTubeCollector(self.yt, root=self.root)

    def tearDown(self):
        self.tmp.cleanup()

    def test_collector_never_writes(self):
        # 수집기는 읽기만 한다 (쓰기는 youtube_editor.py 하나로 제한)
        src = (ROOT / "jarvis/youtube_collector.py").read_text()
        for word in ("youtube.upload", "videos.update", "method=\"PUT\"", "force-ssl\""):
            self.assertNotIn(word, src)

    def test_live_counts_today_from_midnight_baseline(self):
        """2026-12-07 실시간: 자정 뒤 첫 기록을 기준으로 '오늘 조회수·구독' + live.json"""
        now = yc._now_kst()
        midnight = now.replace(hour=0, minute=0, second=0, microsecond=0).astimezone(timezone.utc)
        self.root.mkdir(parents=True, exist_ok=True)
        with open(self.c.stats_log, "w", encoding="utf-8") as fh:
            for at, subs, v1 in ((midnight - timedelta(hours=3), 130, 10), (midnight + timedelta(minutes=5), 139, 60)):
                fh.write(json.dumps({"at": at.isoformat(), "subscribers": subs,
                                     "videos": {"v1": [v1, 0, 0]}}) + "\n")
        with patch.object(yc, "_request_json", side_effect=fake_request):
            live = self.c.live(now)
        self.assertEqual(live["subscribers"], 141)
        self.assertEqual(live["videos"], {"v1": 100, "v2": 50})
        self.assertEqual(live["today_views"], (100 - 60) + 50)   # 새 영상(v2)은 통째로
        self.assertEqual(live["today_subscribers"], 2)
        self.assertTrue((self.root / "live.json").exists())
        # 60초 캐시: 두 번째는 API를 다시 부르지 않는다
        with patch.object(yc, "_request_json", side_effect=AssertionError("no call")):
            self.assertEqual(self.c.live(now)["today_views"], 90)

    def test_light_snapshot_right_after_midnight(self):
        now = yc._now_kst().replace(hour=0, minute=5)
        self.c._save_state(last_light_epoch=(now - timedelta(hours=1)).timestamp())
        with patch.object(yc.time, "time", return_value=now.timestamp()):
            self.assertEqual(self.c.due(now), "light")

    def test_daily_run_writes_private_snapshot(self):
        with patch.object(yc, "_request_json", side_effect=fake_request):
            result = self.c.run_daily()
        self.assertEqual(result["videos"], 2)
        self.assertEqual(result["new_comments"], 1)
        self.assertEqual(result["retention_refreshed"], 1)  # v2는 이틀이 안 돼 건너뜀
        snap = self.c.latest()
        self.assertEqual(snap["channel"]["subscribers"], 141)
        self.assertNotIn("uploads", snap["channel"])
        by_id = {v["id"]: v for v in snap["videos"]}
        self.assertFalse(by_id["v1"]["short"])
        self.assertTrue(by_id["v2"]["short"])
        self.assertEqual(by_id["v1"]["duration_seconds"], 321)
        self.assertEqual(by_id["v1"]["analytics"]["views"], 100)
        self.assertIsNotNone(by_id["v1"]["retention"]["at_30s"])
        for path in [self.root, self.root / "snapshots", self.c.snapshot_path(
                datetime.fromisoformat(snap["date"]).date()), self.c.comments_path]:
            mode = stat.S_IMODE(os.stat(path).st_mode)
            self.assertEqual(mode & 0o077, 0, path)

    def test_failed_section_keeps_rest_of_snapshot(self):
        def no_comments(url, **kw):
            if "commentThreads?" in url:
                raise YouTubeConnectionError("Google API 연결 실패 (403).")
            return fake_request(url, **kw)
        with patch.object(yc, "_request_json", side_effect=no_comments):
            result = self.c.run_daily()
        self.assertIn("comments", result["errors"])
        self.assertEqual(len(self.c.latest()["videos"]), 2)

    def test_retention_not_refetched_within_a_week(self):
        with patch.object(yc, "_request_json", side_effect=fake_request):
            self.c.run_daily()
            self.yt.reports.clear()
            self.assertEqual(self.c.run_daily()["retention_refreshed"], 0)

    def test_light_run_appends_stats_and_early_reads_them(self):
        with patch.object(yc, "_request_json", side_effect=fake_request):
            self.c.run_light()
            self.c.run_light()
        rows = self.c.early("v1")
        self.assertEqual(len(rows), 2)
        self.assertEqual(rows[0][1:], [100, 3, 1])
        self.assertEqual(stat.S_IMODE(os.stat(self.c.stats_log).st_mode) & 0o077, 0)

    def test_schedule(self):
        kst = yc.KST
        early = datetime(2026, 12, 3, 5, 0, tzinfo=kst)
        late = datetime(2026, 12, 3, 7, 0, tzinfo=kst)
        # 2026-12-04: 하루 수집은 밤 사슬(youtube_night)이 부른다. 자동은 6시간마다 light만.
        self.assertEqual(self.c.due(late), "light")
        self.assertEqual(self.c.due(early), "light")
        self.c._save_state(last_daily="2026-12-03", last_light_epoch=time.time())
        self.assertIsNone(self.c.due(late))
        self.c._save_state(last_daily=None, last_failure_epoch=time.time())
        self.assertIsNone(self.c.due(late))  # 실패 직후 30분은 쉰다

    def test_tick_waits_after_startup_and_skips_when_disconnected(self):
        with patch.object(self.c, "start") as start:
            self.c.tick()
            start.assert_not_called()  # 서버 시작 직후 1분은 대기
            self.c._next_check = 0
            self.yt.connected = False
            self.c.tick()
            start.assert_not_called()

    def test_failure_records_reason_without_raising(self):
        with patch.object(self.c, "run_daily", side_effect=YouTubeConnectionError("먼저 Google 계정을 연결해 주세요.")):
            self.c._run_safely("daily")
        state = self.c.state()
        self.assertEqual(state["last_error"], "먼저 Google 계정을 연결해 주세요.")
        self.assertFalse(self.c.running)
        with self.assertRaises(ValueError):
            self.c.start("delete")

    def test_history_and_summary_helpers(self):
        with patch.object(yc, "_request_json", side_effect=fake_request):
            self.c.run_daily()
        hist = self.c.history()
        self.assertEqual(hist[-1]["subscribers"], 141)
        self.assertEqual(yc._seconds("PT1H2M3S"), 3723)
        self.assertIsNone(yc.retention_summary([], 100))

    def test_server_exposes_collector_routes(self):
        src = (ROOT / "jarvis/server.py").read_text()
        for route in ("/api/youtube/collector", "/api/youtube/history",
                      "/api/youtube/videos", "/api/youtube/early", "/api/youtube/collect"):
            self.assertIn(route, src)
        self.assertIn("self.youtube_collector.tick()", src)


if __name__ == "__main__":
    unittest.main()
