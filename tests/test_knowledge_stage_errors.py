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


if __name__ == "__main__":
    unittest.main()
