import json
import os
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "tools"))
import costlog  # noqa: E402


class CostLogTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        os.environ["EIDIS_COST_LOG"] = str(Path(self.tmp.name) / "costs.jsonl")

    def tearDown(self):
        os.environ.pop("EIDIS_COST_LOG", None)
        self.tmp.cleanup()

    def rows(self):
        return [json.loads(l) for l in costlog.path().read_text().splitlines()]

    def test_claude_result_is_recorded(self):
        costlog.claude("knowledge", "판단", {
            "total_cost_usd": 0.12, "duration_ms": 4300, "num_turns": 1, "is_error": False,
            "usage": {"input_tokens": 10, "output_tokens": 20, "cache_read_input_tokens": 5},
            "modelUsage": {"claude-opus-5-5": {}}}, key="k1")
        r = self.rows()[0]
        self.assertEqual((r["engine"], r["area"], r["step"], r["key"]), ("claude", "knowledge", "판단", "k1"))
        self.assertEqual(r["cost_usd"], 0.12)
        self.assertEqual(r["seconds"], 4.3)
        self.assertTrue(r["ok"])
        self.assertEqual(r["models"], ["claude-opus-5-5"])

    def test_unreadable_result_is_a_failure_row(self):
        costlog.claude("collector", "분배·검수", None, ok=False)
        r = self.rows()[0]
        self.assertFalse(r["ok"])
        self.assertIsNone(r["cost_usd"])

    def test_codex_usage_adds_up(self):
        total = {}
        costlog.add_codex_usage(total, {"type": "turn.completed", "usage": {"input_tokens": 100, "output_tokens": 7}})
        costlog.add_codex_usage(total, {"type": "turn.completed", "usage": {"input_tokens": 50, "output_tokens": 3}})
        costlog.add_codex_usage(total, {"type": "item.started"})
        self.assertEqual(total, {"input_tokens": 150, "output_tokens": 10})
        costlog.codex("knowledge", "원고·그림", total, 61.2, key="k2")
        r = self.rows()[0]
        self.assertEqual((r["engine"], r["in"], r["out"]), ("codex", 150, 10))

    def test_write_failure_never_raises(self):
        os.environ["EIDIS_COST_LOG"] = "/dev/null/nope/costs.jsonl"
        costlog.claude("x", "y", {"total_cost_usd": 1})  # 예외가 나면 실패

    def test_summary_totals(self):
        costlog.claude("knowledge", "판단", {"total_cost_usd": 0.5})
        costlog.claude("knowledge", "판단", {"total_cost_usd": 0.25, "is_error": True})
        out = costlog.summary(1)
        self.assertIn("knowledge", out)
        self.assertIn("$0.75", out)


if __name__ == "__main__":
    unittest.main()
