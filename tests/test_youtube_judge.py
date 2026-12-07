"""2026-12-03 DECHIVE: 운영을 맡김 → 이디스 판정기가 제안을 적용·빼고, 7일 뒤 유지·되돌린다."""
from datetime import datetime, timedelta, timezone
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from jarvis import youtube_judge as yj

ROOT = Path(__file__).resolve().parents[1]


def applied(**kw):
    e = {"id": "t1", "video": "v1", "status": "applied", "after": "새", "before": "옛",
         "applied_at": (datetime.now(timezone.utc) - timedelta(days=8)).isoformat(),
         "per_day_before": 20.0, "per_day_expected": 2.0, "per_day_after": 2.0, "days_after": 8.0}
    e.update(kw)
    return e


class ResultVerdict(unittest.TestCase):
    def test_drop_reverts_only_when_real_views_lost(self):
        self.assertEqual(yj.result_verdict(applied(per_day_after=1.0))[0], "revert")     # -50%, 8회 덜 봄
        self.assertIsNone(yj.result_verdict(applied(per_day_expected=0.4, per_day_after=0.2)))  # 1.6회: 잡음

    def test_rise_wins_and_flat_waits_until_14_days(self):
        self.assertEqual(yj.result_verdict(applied(per_day_after=3.0))[0], "win")
        self.assertIsNone(yj.result_verdict(applied(per_day_after=2.1)))
        self.assertEqual(yj.result_verdict(applied(per_day_after=2.1, days_after=14.0))[0], "flat")

    def test_not_before_7_days_or_twice(self):
        self.assertIsNone(yj.result_verdict(applied(days_after=6.0, per_day_after=0.1)))
        self.assertIsNone(yj.result_verdict(applied(per_day_after=0.1, verdict="win")))

    def test_baseline_is_expected_not_lifetime(self):
        """2026-12-07: 평생 평균(업로드 직후 몰린 조회 포함)과 비교하면 옛 영상은 다 '떨어짐' → 되돌려졌다."""
        e = applied(per_day_before=9.4, per_day_expected=0.6, per_day_after=0.6)
        self.assertIsNone(yj.result_verdict(e))                       # 평생 평균 대비 -94%여도 되돌리지 않는다
        self.assertIsNone(yj.result_verdict(applied(per_day_expected=None)))  # 기대값 없으면 판정 안 함

    def test_language_clash(self):
        self.assertTrue(yj.language_clash({"after": "ChatGPT가 대신 공부해 줘도"}, "en-US"))
        self.assertFalse(yj.language_clash({"after": "Can AI replace learning?"}, "en-US"))
        self.assertFalse(yj.language_clash({"after": "AI 공부법"}, "ko"))


class FakeExp:
    def __init__(self, items):
        self.items, self.calls = items, []

    def status(self, *a):
        return {"experiments": self.items}

    def apply(self, i, confirm, title, by):
        self.calls.append(("apply", i, title, by))

    def reject(self, i, by, why=""):
        self.calls.append(("reject", i, by))

    def revert(self, i, by):
        self.calls.append(("revert", i, by))

    def note(self, i, **f):
        self.calls.append(("note", i, sorted(f)))


class Run(unittest.TestCase):
    def make(self, items, answer):
        d = tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        exp = FakeExp(items)
        collector = type("C", (), {"latest": lambda s: {"videos": []}, "latest_views": lambda s: (None, {}), "views_log": lambda s: []})()
        proposer = type("P", (), {"running": False, "_descriptions": lambda s, ids: {
            "en1": {"description": "", "audio_language": "en-US"}, "ko1": {"description": "", "audio_language": "ko"},
            "ko2": {"description": "", "audio_language": "ko"}},
            "_ask_claude": lambda s, prompt: answer})()
        return yj.YouTubeTitleJudge(exp, proposer, collector, root=Path(d.name)), exp

    def test_pending_decisions_language_rule_first(self):
        items = [{"id": "a", "video": "en1", "status": "proposed", "before": "x", "after": "한글 제목"},
                 {"id": "b", "video": "ko1", "status": "proposed", "before": "x", "after": "AI 직원"},
                 {"id": "c", "video": "ko2", "status": "proposed", "before": "x", "after": "모호한 제목"},
                 applied(id="old", per_day_after=0.5)]
        judge, exp = self.make(items, '{"decisions":[{"id":"b","decision":"apply","why":"검색어"},'
                                      '{"id":"c","decision":"reject","why":"모호"}]}')
        actions = judge.run()
        self.assertIn(("reject", "a", yj.JUDGE), exp.calls)                 # 영어 영상 + 한글 제목
        self.assertIn(("apply", "b", "AI 직원", yj.JUDGE), exp.calls)
        self.assertIn(("reject", "c", yj.JUDGE), exp.calls)
        self.assertIn(("revert", "old", yj.JUDGE), exp.calls)              # -75%, 8일
        self.assertEqual({a["action"] for a in actions}, {"rejected", "applied", "reverted"})
        self.assertTrue((Path(judge.root) / "judge.jsonl").exists())

    def test_apply_limit_turns_extra_into_hold(self):
        items = [{"id": str(i), "video": "ko1", "status": "proposed", "before": "x", "after": "t%d" % i} for i in range(5)]
        answer = '{"decisions":[' + ",".join('{"id":"%d","decision":"apply","why":"y"}' % i for i in range(5)) + "]}"
        judge, exp = self.make(items, answer)
        judge.run()
        self.assertEqual(sum(1 for c in exp.calls if c[0] == "apply"), yj.MAX_APPLY_PER_RUN)

    def test_schedule_and_safety(self):
        judge, _ = self.make([], "{}")
        self.assertTrue(judge.due(datetime(2026, 12, 3, 0, 0, tzinfo=timezone.utc)))    # 09:00 KST
        self.assertFalse(judge.due(datetime(2026, 12, 2, 22, 0, tzinfo=timezone.utc)))  # 07:00 KST
        src = (ROOT / "jarvis/youtube_judge.py").read_text(encoding="utf-8")
        for word in ("_put_json", "urlopen", "videos.update", "delete"):
            self.assertNotIn(word, src)          # YouTube는 youtube_editor의 apply/revert로만 바꾼다
        server = (ROOT / "jarvis/server.py").read_text(encoding="utf-8")
        self.assertIn("server.youtube_proposer.after_run = server.youtube_judge.start", server)


if __name__ == "__main__":
    unittest.main()
