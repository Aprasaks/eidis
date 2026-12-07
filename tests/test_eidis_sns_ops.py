"""이디스 SNS 운영실 (2026-12-05 DECHIVE: "이디스는 항상 열어놓을 거니까 알아서 동작하는 그런 거 만들자")."""
from datetime import datetime
import json
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from jarvis import notices, sns_ops

ROOT = Path(__file__).resolve().parent.parent


def at(h: int, m: int) -> datetime:
    return datetime(2026, 12, 6, h, m, tzinfo=sns_ops.KST)


class Schedule(unittest.TestCase):
    def test_slots_follow_the_timetable(self):
        self.assertIsNone(sns_ops.due(at(8, 29), {}))
        self.assertEqual(sns_ops.due(at(8, 30), {}), ("threads", "am"))
        self.assertEqual(sns_ops.due(at(13, 0), {}), ("threads", "noon"))
        self.assertEqual(sns_ops.due(at(19, 5), {}), ("instagram", "daily"))
        self.assertEqual(sns_ops.due(at(22, 40), {}), ("threads", "night"))

    def test_each_slot_once_a_day_and_catch_up_only_two_hours(self):
        self.assertIsNone(sns_ops.due(at(8, 45), {"threads-am": {"state": "done"}}))
        self.assertIsNone(sns_ops.due(at(10, 31), {}))            # 08:30 칸은 10:30까지만 따라잡는다
        # 인스타가 20:40까지 걸리면 20:30 칸은 그다음에 돈다
        self.assertEqual(sns_ops.due(at(20, 41), {"instagram-daily": {"state": "done"}}), ("threads", "pm"))


class Brief(unittest.TestCase):
    def test_threads_brief_points_at_playbook_and_limits(self):
        text = sns_ops.brief("threads", "pm", Path("/tmp/x"), at(20, 30))
        for word in ("PLAYBOOK.md", "type: main", "AI Threads", "OPS.json", "비밀번호를 넣지 말고", "삭제·광고", "threads.net 은 열지 않는다"):
            self.assertIn(word, text)

    def test_instagram_brief(self):
        text = sns_ops.brief("instagram", "daily", Path("/tmp/x"), at(19, 0))
        for word in ("ig/PLAYBOOK.md", "하루 최대 1개", "Escape 절대 금지", "git push origin HEAD:main"):
            self.assertIn(word, text)

    def test_tools_stay_narrow(self):
        self.assertNotIn("Edit", sns_ops.TOOLS.split(","))
        self.assertIn("mcp__claude-in-chrome", sns_ops.TOOLS)
        self.assertIn("Bash(rm:*)", sns_ops.BLOCKED)
        self.assertIn("Bash(git push --force:*)", sns_ops.BLOCKED)


class Finish(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.ops = sns_ops.SnsOps(self.root)
        patcher = mock.patch.object(notices, "PATH", self.root / "notices.jsonl")
        patcher.start()
        self.addCleanup(patcher.stop)
        self.addCleanup(self.tmp.cleanup)

    def _job(self) -> dict:
        folder = self.root / "runs" / "j"
        folder.mkdir(parents=True)
        return {"id": "j", "day": "2026-12-06", "channel": "threads", "slot": "pm", "folder": str(folder),
                "state": "running", "at": "x"}

    def _notices(self) -> list:
        path = self.root / "notices.jsonl"
        return [json.loads(l) for l in path.read_text().splitlines()] if path.exists() else []

    def test_posted_speaks_and_marks_day(self):
        job = self._job()
        (Path(job["folder"]) / "OPS.json").write_text(json.dumps(
            {"posted": [{"title": "통역", "url": "u"}], "replies": 2, "say": "스레드에 통역 글 올렸어요.", "problem": ""}))
        self.ops.finish(job, {"result": "ok"})
        self.assertEqual(self.ops.done("2026-12-06")["threads-pm"]["state"], "done")
        self.assertEqual(self._notices()[-1]["text"], "스레드에 통역 글 올렸어요.")

    def test_quiet_run_says_nothing(self):
        job = self._job()
        (Path(job["folder"]) / "OPS.json").write_text(json.dumps({"posted": [], "replies": 0, "say": "", "problem": ""}))
        self.ops.finish(job, None)
        self.assertEqual(self._notices(), [])

    def test_missing_ops_is_a_problem(self):
        job = self._job()
        self.ops.finish(job, None)
        self.assertEqual(self.ops.done("2026-12-06")["threads-pm"]["state"], "failed")
        self.assertIn("막혔어요", self._notices()[-1]["text"])

    def test_paused_file_stops_tick(self):
        (self.root / "paused").write_text("")
        self.assertIsNone(self.ops.tick(at(8, 30)))


class Wiring(unittest.TestCase):
    def test_server_and_app(self):
        server = (ROOT / "jarvis/server.py").read_text(encoding="utf-8")
        app = (ROOT / "app.py").read_text(encoding="utf-8")
        self.assertIn('"/api/sns-ops"', server)
        self.assertIn('"/api/sns-ops/run"', server)
        self.assertIn("server.sns_ops.start_loop()", app)


if __name__ == "__main__":
    unittest.main()


class WorkroomShowsSnsOps(unittest.TestCase):
    """2026-12-05 DECHIVE: "이디스에서 확인할 수 있게" → 작업실에 @eidis.ai 운영 칸."""

    def test_swift_reads_sns_ops_records(self):
        swift = (ROOT / "macos/Sources/EidisMac/EidisWorkroom.swift").read_text(encoding="utf-8")
        self.assertIn(".jarvis-lab/sns-ops", swift)
        self.assertIn('"sns": r.sns.map(\\.array)', swift)
        self.assertIn("@eidis.ai 스레드", swift)
        # 시간표가 서버와 같아야 한다
        for _, slot, start in sns_ops.SLOTS:
            self.assertIn(f'"{slot}", {start})', swift)

    def test_room_renders_section(self):
        html = (ROOT / "macos/Resources/Art/EIDISRoom/eidis-room.html").read_text(encoding="utf-8")
        rooms = (ROOT / "macos/Sources/EidisMac/EidisWorkroomRooms.swift").read_text(encoding="utf-8")
        self.assertIn('(r.sns, "운영")', rooms)                 # 2026-12-07 v4: 스레드·인스타 방 카드 상세로
        self.assertIn('n.contains("@eidis.ai 스레드")', rooms)
        self.assertIn("d.rooms", html)


class ChromeReady(unittest.TestCase):
    """2026-12-07: 12:51 칸이 크롬이 꺼져 있어 실패 → 운영 전에 크롬을 켠다."""

    def test_opens_chrome_when_closed(self):
        calls = []
        def fake_run(cmd, **kw):
            calls.append(cmd)
            return mock.Mock(returncode=1 if cmd[0] == "pgrep" else 0)
        with mock.patch.object(sns_ops.subprocess, "run", fake_run), mock.patch.object(sns_ops.time, "sleep"):
            self.assertTrue(sns_ops.ensure_chrome())
        self.assertIn(["open", "-g", "-a", "Google Chrome"], calls)

    def test_leaves_running_chrome_alone(self):
        with mock.patch.object(sns_ops.subprocess, "run", return_value=mock.Mock(returncode=0)) as run:
            self.assertFalse(sns_ops.ensure_chrome())
        self.assertEqual(run.call_count, 1)

    def test_brief_retries_disconnected_extension(self):
        self.assertIn("크롬 확장이 연결되지 않았어요", sns_ops.brief("threads", "am", Path("/tmp/x"), at(8, 30)))
