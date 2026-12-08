"""2026-12-09: Knowledge 승인 탭 올리기 실패를 실패로 세고, 오류 한 줄·전문을 남기고 오류함·알림에 적는다."""
import importlib.util
import json
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("kdesk", ROOT / "tools/knowledge/desk.py")
desk = importlib.util.module_from_spec(spec)
spec.loader.exec_module(desk)

NODE_FAIL = """file:///x/jarvis-knowledge-import.mjs:14
  throw new Error(message);
        ^

Error: Category not unique or not found
    at fail (file:///x/jarvis-knowledge-import.mjs:14:9)
    at async asyncRunEntryPointWithESMLoader (node:internal/modules/run_main:101:5)

Node.js v24.7.0
    Error: Script exited with code: 1
"""


class StageErrorTests(unittest.TestCase):
    def test_error_line_is_the_reason_not_the_stack(self):
        self.assertEqual(desk.stage_error(NODE_FAIL), "Error: Category not unique or not found")

    def test_failed_stage_retries_once_and_keeps_log(self):
        with tempfile.TemporaryDirectory() as t:
            folder, site = Path(t) / "pkg", Path(t) / "site"
            folder.mkdir(); (site / "node_modules/.bin").mkdir(parents=True); (site / "scripts").mkdir()
            (site / "node_modules/.bin/sanity").write_text(""); (site / "scripts/jarvis-knowledge-import.mjs").write_text("")
            calls = []

            def run(*a, **k):
                calls.append(a)
                return subprocess.CompletedProcess(a, 1, "", NODE_FAIL)

            with mock.patch.object(desk, "SITE", site), mock.patch.object(desk, "NODE", Path("/bin/sh")), \
                 mock.patch.object(desk, "STAGE_RETRY_WAIT", 0), mock.patch.object(desk.subprocess, "run", run), \
                 mock.patch.object(desk, "say"):
                ok, why = desk.stage("k", folder)
            self.assertFalse(ok)
            self.assertEqual(len(calls), 2)
            self.assertIn("Category not unique", why)
            self.assertIn("2번째", (folder / "stage-error.log").read_text())

    def test_report_error_writes_error_box(self):
        with tempfile.TemporaryDirectory() as t:
            box = Path(t) / "errors.jsonl"
            with mock.patch.object(desk, "ERRORS", box), mock.patch("jarvis.notices.PATH", Path(t) / "notices.jsonl"):
                desk.report_error("Knowledge", "못 올림", "c1", Path(t))
            row = json.loads(box.read_text().splitlines()[0])
            self.assertEqual(row["area"], "Knowledge")
            self.assertTrue((Path(t) / "notices.jsonl").exists())


def make_pkg(root: Path, slug: str, **meta):
    d = root / ("2026-12-09-" + slug); d.mkdir(parents=True)
    (d / "job.json").write_text(json.dumps({"slug": slug, "title": slug + " 글"}))
    m = {"key": "c|" + slug, "state": "승인 대기", "phone": "승인 탭에 못 올림", "stage_attempts": 1}
    m.update(meta)
    (d / "meta.json").write_text(json.dumps(m, ensure_ascii=False))
    return d


class RestageLoopTests(unittest.TestCase):
    """2026-12-09 DECHIVE "다시 올려도 올라간다는 거잖아 · 그럼 루프를 설계하는 게 맞지" """

    def run_restage(self, root, results, force=None, now="2026-12-09T10:00:00+09:00"):
        calls = []

        def fake_stage(key, folder, tries=2):
            calls.append((folder.name, tries))
            ok = results.pop(0)
            if ok:
                (folder / "sanity-stage.json").write_text("{}")
            return ok, "" if ok else "Error: boom"

        t = desk.dt.datetime.fromisoformat(now)
        with mock.patch.object(desk, "stage", fake_stage), mock.patch.object(desk, "now", lambda: t), \
             mock.patch.object(desk, "ERRORS", root / "errors.jsonl"), mock.patch.object(desk, "notice") as said:
            res = desk.restage(force, root)
        return res, calls, said

    def test_only_due_packages_are_retried(self):
        with tempfile.TemporaryDirectory() as t:
            root = Path(t)
            make_pkg(root, "due", stage_next="2026-12-09T09:50:00+09:00")
            make_pkg(root, "later", stage_next="2026-12-09T10:30:00+09:00")
            res, calls, _ = self.run_restage(root, [True])
            self.assertEqual(res["ok"], ["due"]); self.assertEqual(res["wait"], 1)
            self.assertEqual(calls, [("2026-12-09-due", 1)])
            meta = json.loads((root / "2026-12-09-due/meta.json").read_text())
            self.assertEqual(meta["phone"], "승인 탭에 올림")

    def test_failure_backs_off_then_gives_up_and_speaks(self):
        with tempfile.TemporaryDirectory() as t:
            root = Path(t)
            d = make_pkg(root, "x", stage_next="2026-12-09T09:00:00+09:00")
            res, _, said = self.run_restage(root, [False])
            meta = json.loads((d / "meta.json").read_text())
            self.assertEqual(meta["stage_attempts"], 2)
            self.assertEqual(meta["stage_next"], "2026-12-09T10:30:00+09:00")   # 두 번째 간격 30분
            said.assert_not_called()
            meta.update(stage_attempts=len(desk.RESTAGE_BACKOFF), stage_next="2026-12-09T09:00:00+09:00")
            (d / "meta.json").write_text(json.dumps(meta, ensure_ascii=False))
            self.run_restage(root, [False])
            meta = json.loads((d / "meta.json").read_text())
            self.assertEqual(meta["stage_next"], "")
            self.assertTrue((root / "errors.jsonl").read_text().count("아이폰 승인 탭 오류에서 다시 올릴 수 있어요"))

    def test_phone_button_forces_one_slug_now(self):
        with tempfile.TemporaryDirectory() as t:
            root = Path(t)
            make_pkg(root, "a", stage_next="2026-12-09T11:00:00+09:00")
            make_pkg(root, "b", stage_next="2026-12-09T11:00:00+09:00")
            res, calls, _ = self.run_restage(root, [True], force="b")
            self.assertEqual(res["ok"], ["b"]); self.assertEqual([c[0] for c in calls], ["2026-12-09-b"])

    def test_staged_or_unfinished_packages_are_ignored(self):
        with tempfile.TemporaryDirectory() as t:
            root = Path(t)
            make_pkg(root, "staged", stage_next="2026-12-09T09:00:00+09:00")
            (root / "2026-12-09-staged/sanity-stage.json").write_text("{}")
            make_pkg(root, "broken", state="실패", stage_next="2026-12-09T09:00:00+09:00")
            res, calls, _ = self.run_restage(root, [])
            self.assertEqual(calls, [])


if __name__ == "__main__":
    unittest.main()
