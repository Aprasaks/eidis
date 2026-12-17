import json
from datetime import datetime
from pathlib import Path
import tempfile
import unittest

from jarvis import naver_blog as nb

ROOT = Path(__file__).resolve().parent.parent

VIS = """<?xml version="1.0" encoding="UTF-8"?><visitorcnts>
<visitorcnt id="20261130" cnt="11" /><visitorcnt id="20261201" cnt="24" />
<visitorcnt id="20261202" cnt="25" /><visitorcnt id="20261203" cnt="20" />
<visitorcnt id="20261204" cnt="3" /></visitorcnts>"""
RSS = """<rss><channel><title>DECHIVE</title>
<item><title>글 하나</title><link>https://blog.naver.com/dechive-ai/224499045373?fromRss=true</link>
<category>ChatGPT</category><pubDate>Tue, 01 Dec 2026 10:00:00 +0900</pubDate></item>
</channel></rss>"""


def at(y, m, d, h):
    return datetime(y, m, d, h, tzinfo=nb.KST)


class NaverBlogLogTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.said = []
        self.feeds = {nb.VISITOR_URL: VIS, nb.RSS_URL: RSS, nb.INFO_URL: ''}
        self.log = nb.NaverBlogLog(root=Path(self.tmp.name), fetch=lambda u: self.feeds[u],
                                   post=lambda area, text, key: self.said.append((area, key, text)))

    def tearDown(self):
        self.tmp.cleanup()

    def test_parse(self):
        self.assertEqual(nb.parse_visitors(VIS)["2026-12-01"], 24)
        self.assertEqual(nb.parse_rss(RSS)[0]["id"], "224499045373")

    def test_accumulates_beyond_five_days_and_stays_quiet_early(self):
        self.log.visitors_path.parent.mkdir(parents=True, exist_ok=True)
        nb._write_json(self.log.visitors_path, {"2026-11-20": 9})
        self.log.run(at(2026, 12, 4, 10))
        days = self.log.visitors()
        self.assertEqual(days["2026-11-20"], 9)
        self.assertEqual(days["2026-12-03"], 20)
        self.assertEqual(len(days), 6)
        self.assertEqual(self.said, [])  # 7일이 안 쌓였으면 말하지 않는다
        self.assertEqual(len(nb._read_json(self.log.posts_path, [])), 1)

    def week(self, base=20):
        return {f"2026-11-{d:02d}": base for d in range(25, 31)} | {"2026-12-01": base, "2026-12-02": base}

    def test_record_spoken_once(self):
        nb._write_json(self.log.visitors_path, self.week())
        self.feeds[nb.VISITOR_URL] = '<visitorcnt id="20261203" cnt="20" /><visitorcnt id="20261204" cnt="31" />'
        self.log.run(at(2026, 12, 4, 8))
        self.log.run(at(2026, 12, 4, 8))
        self.assertEqual([k for _, k, _ in self.said], ["naver-record-2026-12-04"] * 2)  # notices.post가 key로 걸러 준다
        self.assertTrue(all(a == "naver" for a, _, _ in self.said))

    def test_swing_after_nine(self):
        nb._write_json(self.log.visitors_path, self.week())
        self.feeds[nb.VISITOR_URL] = '<visitorcnt id="20261203" cnt="50" /><visitorcnt id="20261204" cnt="2" />'
        self.log.run(at(2026, 12, 4, 8))
        self.assertNotIn("naver-swing-2026-12-03", [k for _, k, _ in self.said])
        self.log.run(at(2026, 12, 4, 9))
        self.assertIn("naver-swing-2026-12-03", [k for _, k, _ in self.said])

    def test_normal_day_quiet(self):
        nb._write_json(self.log.visitors_path, self.week())
        self.feeds[nb.VISITOR_URL] = '<visitorcnt id="20261203" cnt="22" /><visitorcnt id="20261204" cnt="5" />'
        self.log.run(at(2026, 12, 4, 12))
        self.assertEqual(self.said, [])

    def test_failure_recorded_without_body(self):
        def boom(url):
            raise OSError("secret body")
        self.log.fetch = boom
        self.log._run_safely()
        self.assertEqual(self.log.state()["last_error"], "OSError")
        self.assertFalse(self.log.due())

    def test_first_network_failure_is_soft(self):
        """2026-12-17: 잠에서 깬 직후 망 오류 한 번은 작업실에 안 띄우고 5분 뒤 다시, 두 번 연속이면 오류"""
        import time
        import urllib.error
        def offline(url):
            raise urllib.error.URLError("offline")
        self.log.fetch = offline
        self.log._run_safely()
        self.assertIsNone(self.log.state().get("last_error"))
        self.assertFalse(self.log.due())  # 바로는 안 돈다
        self.log._save_state(soft_failure_epoch=time.time() - nb.SOFT_RETRY_AFTER - 1)
        self.assertTrue(self.log.due())   # 5분 뒤엔 다시
        self.log._run_safely()
        self.assertEqual(self.log.state()["last_error"], "URLError")
        self.assertFalse(self.log.due())
        self.log.fetch = lambda u: self.feeds[u]
        self.log._save_state(last_failure_epoch=0)
        self.log._run_safely()
        self.assertIsNone(self.log.state().get("last_error"))
        self.assertIsNone(self.log.state().get("soft_failure_epoch"))

    def test_fetch_retries_transient_url_error(self):
        """2026-12-07: 잠깐 끊긴 연결(URLError)은 다시 받아 본다, 404 같은 건 바로 실패"""
        from unittest import mock
        import urllib.error

        class Resp:
            def __enter__(self): return self
            def __exit__(self, *a): return False
            def read(self): return VIS.encode()

        calls, waits = [], []
        def flaky(req, timeout):
            calls.append(1)
            if len(calls) < 3:
                raise urllib.error.URLError("offline")
            return Resp()
        with mock.patch("urllib.request.urlopen", flaky):
            self.assertIn("visitorcnt", nb._fetch(nb.VISITOR_URL, sleep=waits.append))
        self.assertEqual(waits, list(nb.FETCH_RETRY_DELAYS))

        def notfound(req, timeout):
            raise urllib.error.HTTPError(req.full_url, 404, "nf", {}, None)
        with mock.patch("urllib.request.urlopen", notfound):
            with self.assertRaises(urllib.error.HTTPError):
                nb._fetch(nb.VISITOR_URL, sleep=lambda s: self.fail("no retry on 404"))

    def test_empty_feed_not_error(self):
        """204 No Content(빈 피드)는 오류 아님—last_error 없이 성공 처리"""
        self.feeds[nb.VISITOR_URL] = ''
        self.log._run_safely()
        self.assertIsNone(self.log.state().get("last_error"))
        self.assertFalse(self.log.due())

    def test_info_fallback_when_old_feed_empty(self):
        """2026-12-07: 옛 방문자 주소가 204면 모바일 블로그 정보에서 오늘·누적 방문자를 받는다"""
        self.feeds[nb.VISITOR_URL] = ''
        self.feeds[nb.INFO_URL] = ")]}',\n" + '{"result":{"blogId":"dechive-ai","dayVisitorCount":12,"totalVisitorCount":1930}}'
        out = self.log.run(now=at(2026, 12, 7, 16))
        self.assertEqual(out["today"], 12)
        self.assertEqual(self.log.visitors()["2026-12-07"], 12)
        totals = json.loads((Path(self.tmp.name) / "totals.json").read_text())
        self.assertEqual(totals["2026-12-07"], 1930)
        self.assertEqual(nb.parse_info("garbage"), {})

    def test_wired_into_server(self):
        src = (ROOT / "jarvis/server.py").read_text(encoding="utf-8")
        self.assertIn("self.naver_blog.tick()", src)
        self.assertIn("server.naver_blog = NaverBlogLog()", src)


if __name__ == "__main__":
    unittest.main()
