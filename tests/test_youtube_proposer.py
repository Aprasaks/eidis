"""2026-12-03 DECHIVE: 이디스가 데이터 + Claude로 제목을 골라 "제안"까지만 올린다 (적용은 말로만)."""
from datetime import datetime, timedelta, timezone
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from jarvis import youtube_proposer as yp

ROOT = Path(__file__).resolve().parents[1]
NOW = datetime(2026, 12, 3, 3, 0, tzinfo=timezone.utc)


def _video(i, views, days, short=False, privacy="public"):
    return {"id": "v%d" % i, "title": "제목 %d" % i, "published_at": (NOW - timedelta(days=days)).isoformat(),
            "views": views, "short": short, "privacy": privacy}


class Picking(unittest.TestCase):
    def test_below_median_old_public_and_not_recently_tried(self):
        snap = {"videos": [_video(1, 100, 10), _video(2, 10, 10), _video(3, 50, 10), _video(4, 5, 3),
                           _video(5, 1, 20, privacy="private"), _video(6, 2, 10)]}
        exps = [{"video": "v6", "status": "applied"}]
        ids = [r["id"] for r in yp.pick_candidates(snap, exps, NOW)]
        self.assertEqual(ids, ["v2"])        # v4 너무 새것, v5 비공개, v6 실험 중, v1·v3 중간값 이상
        # 뺀 제안은 다음 후보에서 막지 않는다
        ids = [r["id"] for r in yp.pick_candidates(snap, [{"video": "v6", "status": "rejected",
                                                             "rejected_at": NOW.isoformat()}], NOW)]
        self.assertIn("v6", ids)

    def test_parse_first_json_object(self):
        text = '설명 {"proposals":[{"video":"v2","title":"새 제목","reason":"검색어"}]} 끝'
        self.assertEqual(yp.parse_proposals(text)[0]["title"], "새 제목")
        self.assertEqual(yp.parse_proposals("답 없음"), [])

    def test_prompt_forbids_invented_content(self):
        p = yp.build_prompt([{"id": "v1", "title": "t", "short": False}],
                            {"v1": {"description": "d", "audio_language": "en-US"}}, [], [], [], "")
        self.assertIn('"audio_language": "en-US"', p)
        self.assertIn("영어 제목만 제안한다", p)
        self.assertIn("지어내지 않는다", p)
        self.assertIn("vidiq_notes", p)

    def test_prompt_carries_benchmark_notes(self):
        args = ([{"id": "v1", "title": "t", "short": False}], {}, [], [], [], "")
        self.assertIn('"benchmark_notes": "(아직 없음)"', yp.build_prompt(*args))
        p = yp.build_prompt(*args, "다른 채널: 숫자+1인칭 체험 제목")
        self.assertIn("숫자+1인칭 체험 제목", p)
        self.assertIn("방식만 빌리고", p)


class FakeExperiments:
    def __init__(self):
        self.items, self.proposed = [], []

    def list(self):
        return self.items

    def status(self, *a):
        return {"experiments": self.items}

    def propose(self, vid, title, reason=""):
        self.proposed.append((vid, title, reason))
        return {"id": "t" + vid}


class Running(unittest.TestCase):
    def test_only_candidate_videos_become_proposals_and_never_apply(self):
        with tempfile.TemporaryDirectory() as d:
            exp = FakeExperiments()
            collector = type("C", (), {"latest": lambda self: {"videos": [_video(1, 100, 10), _video(2, 10, 10), _video(3, 50, 10)]},
                                       "comments_path": Path(d) / "none.json"})()
            p = yp.YouTubeTitleProposer(object(), collector, exp, root=Path(d))
            answer = '{"proposals":[{"video":"v2","title":"ChatGPT 새 제목","reason":"검색어"},{"video":"v1","title":"x","reason":"y"}]}'
            with patch.object(p, "_descriptions", return_value={}), patch.object(p, "_ask_claude", return_value=answer), \
                 patch.object(yp, "_now", return_value=NOW):
                out = p.run()
            self.assertEqual(out["proposed"], ["tv2"])
            self.assertEqual(exp.proposed[0][:2], ("v2", "ChatGPT 새 제목"))
            self.assertIn("후보가 아닌 영상", out["skipped"])

    def test_source_never_calls_apply_and_claude_has_no_tools(self):
        src = (ROOT / "jarvis/youtube_proposer.py").read_text(encoding="utf-8")
        self.assertNotIn(".apply(", src)
        self.assertNotIn(".revert(", src)
        self.assertIn('"--disallowedTools", "Bash,Edit,Write,Read,Glob,Grep,WebFetch,WebSearch,Task,NotebookEdit"', src)
        self.assertIn('"--max-turns", "1"', src)

    def test_auto_schedule(self):
        with tempfile.TemporaryDirectory() as d:
            exp = FakeExperiments()
            p = yp.YouTubeTitleProposer(object(), object(), exp, root=Path(d))
            self.assertTrue(p.due(NOW))                                   # 12:00 KST, 처음
            self.assertTrue(p.due(datetime(2026, 12, 2, 17, 0, tzinfo=timezone.utc)))    # 02:00 KST: 밤 사슬에서 돈다 (2026-12-04)
            p._save_state(last_run_at=(NOW - timedelta(days=1)).isoformat())
            self.assertFalse(p.due(NOW))                                  # 3일에 한 번
            p._save_state(last_run_at=None)
            exp.items = [{"status": "proposed"}] * 3
            self.assertFalse(p.due(NOW))                                  # 제안이 3개 쌓여 있으면 쉬기


if __name__ == "__main__":
    unittest.main()


class VidIQ(unittest.TestCase):
    def test_placeholder_rows_dropped(self):
        kw, err = yp.parse_vidiq('{"keywords":[{"term":"AI 직원","score":68,"volume":"77,425","related":'
                                 '[["ai 에이전트 활용","20,959",65],["Trending keyword1","25000000",99],["keyword2","1",99]]}],"error":null}')
        self.assertEqual([r[0] for r in kw[0]["related"]], ["ai 에이전트 활용"])
        self.assertIsNone(err)

    def test_fresh_memo_skips_chrome(self):
        from jarvis.youtube_collector import _write_json
        with tempfile.TemporaryDirectory() as d:
            p = yp.YouTubeTitleProposer(object(), object(), FakeExperiments(), root=Path(d))
            (Path(d) / "vidiq.md").write_text("메모")
            _write_json(Path(d) / "vidiq.json", {"at": datetime.now(timezone.utc).isoformat()})
            with patch.object(p, "_ask_claude", side_effect=AssertionError("Chrome을 열면 안 됨")):
                self.assertIn("vidIQ 메모 사용", p.read_vidiq([]))

    def test_chrome_reader_cannot_click_or_type(self):
        src = (ROOT / "jarvis/youtube_proposer.py").read_text(encoding="utf-8")
        self.assertIn("mcp__claude-in-chrome__computer,mcp__claude-in-chrome__javascript_tool,mcp__claude-in-chrome__form_input", src)
        self.assertIn('"--allowedTools", VIDIQ_TOOLS', src)
