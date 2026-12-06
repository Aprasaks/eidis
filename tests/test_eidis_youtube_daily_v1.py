"""2026-12-06: 아이폰 유튜브 화면 — 칠판 대신 하루 조회수 막대 (확정 + 잠정)."""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(rel: str) -> str:
    return (ROOT / rel).read_text(encoding="utf-8")


class YouTubeDailyTests(unittest.TestCase):
    def test_mac_sends_mixed_series(self):
        src = read("macos/Sources/EidisMac/EidisYouTubeDaily.swift")
        self.assertIn('".jarvis-lab/youtube/snapshots"', src)
        self.assertIn('rows[day] = (views, "final")', src)
        self.assertIn('back == 0 ? "today" : "provisional"', src)
        self.assertIn('summary["youtubeDaily"] = EidisYouTubeDaily.series()', read("macos/Sources/EidisMac/JarvisSocialRemote.swift"))

    def test_phone_chart_replaces_chalkboard(self):
        view = read("ios/JARVIS/Sources/JARVISYouTubeView.swift")
        self.assertIn("JARVISYouTubeDailyChart(days: daily)", view)
        self.assertIn(".chartXSelection(value: $picked)", view)
        self.assertNotIn("JARVISChalkboard", view)
        self.assertNotIn("syncRadioBoard", read("ios/JARVIS/Sources/JARVISMobileNearbyCalendar.swift"))
        self.assertIn("let youtubeDaily: [JARVISYouTubeDay]?", read("ios/JARVIS/Sources/JARVISMobileSocialView.swift"))


if __name__ == "__main__":
    unittest.main()
