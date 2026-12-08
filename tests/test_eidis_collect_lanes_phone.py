"""2026-12-08 DECHIVE: 라디오 후보·블로그 재료를 이디스 앱에 — 승인 아니고 제목만."""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class CollectLanesOnPhone(unittest.TestCase):
    def test_mac_sends_radio_and_blog_titles(self):
        src = (ROOT / "macos/Sources/EidisMac/JarvisMacNearbyCalendar.swift").read_text()
        self.assertIn('snapshot["collectLanes"] = ["radio": Self.laneTitles("radio"), "blog": Self.laneTitles("blog")]', src)
        self.assertIn('row["verdict"] as? String != "reject"', src)

    def test_phone_shows_titles_only(self):
        src = (ROOT / "ios/JARVIS/Sources/JARVISMobileDashboardView.swift").read_text()
        self.assertIn("let collectLanes: [String: [JARVISLaneItem]]?", src)
        self.assertIn('laneSection("radio", "라디오 후보")', src)
        self.assertIn('laneSection("blog", "블로그 재료")', src)
        lane = src.split("private func laneSection", 1)[1].split("private func emptyText", 1)[0]
        for bad in ["reading =", "approve", "hold", "publish"]:
            self.assertNotIn(bad, lane)
        # 승인 탭 네 개는 그대로
        self.assertIn('case knowledge = "Knowledge", aiUpdate = "AI Update", wiki = "Wiki", letter = "Letter"', src)


if __name__ == "__main__":
    unittest.main()
