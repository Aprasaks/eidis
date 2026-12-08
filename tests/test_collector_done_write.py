import unittest
from pathlib import Path

SRC = Path(__file__).resolve().parents[1] / "macos/Sources/EidisMac/JarvisCollector.swift"


class CollectorDoneWrite(unittest.TestCase):
    """2026-12-09: ArraySlice를 JSONSerialization에 넘겨 00:00 수집 때 앱이 꺼졌다."""

    def test_done_list_is_plain_array(self):
        text = SRC.read_text(encoding="utf-8")
        self.assertIn("withJSONObject: Array(Array(done).sorted().suffix(60))", text)


if __name__ == "__main__":
    unittest.main()
