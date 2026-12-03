"""Regression: mobile home uses the REAL Mac fullscreen core, not a substitute."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


class OriginalCoreContractTests(unittest.TestCase):
    def test_mac_overlay_original_source_and_video_are_present(self):
        original = ROOT / "macos/Resources/Art/DECHIVE_FullHD_Loop.mp4"
        self.assertGreater(original.stat().st_size, 1_000_000)
        overlay = (ROOT / "macos/Sources/EidisMac/JarvisFullscreenOverlay.swift").read_text()
        self.assertIn('forResource: "DECHIVE_FullHD_Loop"', overlay)
        self.assertIn('AVPlayerLooper', overlay)

    def test_ios_home_is_the_same_eidis_room_as_mac(self):
        # 2026-12-03 DECHIVE: 아이폰 첫 화면은 세로 방 그림 한 장(고정). 그림 속 물건을 누르면 그 화면이 열린다.
        source = (ROOT / "ios/JARVIS/Sources/JARVISHomeView.swift").read_text()
        room = (ROOT / "ios/JARVIS/Sources/JARVISRoomBackdrop.swift").read_text()
        project = (ROOT / "ios/JARVIS.xcodeproj/project.pbxproj").read_text()
        self.assertIn('JARVISRoomBackdrop(page: selectedPage, dimmed: chatOpen, active: active)', source)
        self.assertIn('JARVISRoomScene(open: openSpot)', source)
        self.assertNotIn('JARVISRoomOrbit(', source)
        self.assertTrue((ROOT / "ios/JARVIS/Resources/room_portrait.jpg").exists())
        self.assertIn('room_portrait.jpg in Resources', project)
        self.assertNotIn('room_day.jpg', project)
        self.assertIn('JARVISRoomBackdrop.swift in Sources', project)
        self.assertIn('NanumPenScript.ttf in Resources', project)
        # 그림 위에는 글씨·덧그림을 얹지 않고 보이지 않는 누르는 자리만 둔다
        self.assertNotIn('struct JARVISWallCalendar', room)
        self.assertNotIn('struct JARVISRoomTag', room)
        for spot in ('case .calendar: page = .calendar', 'case .clock: page = .alarm', 'case .stocks: page = .stocks',
                     'case .approval: page = .approval', 'case .letter: page = .letter', 'case .tableTennis:'):
            self.assertIn(spot, source)
        self.assertNotIn('JarvisHologramMobileView', source)

    def test_mobile_crop_is_documented_and_not_fabricated(self):
        readme = (ROOT / "ios/README.md").read_text()
        self.assertIn("'crop=920:920:500:0'", readme)
        self.assertIn('macos/Resources/Art/DECHIVE_FullHD_Loop.mp4', readme)
        self.assertIn('not native iPhone SceneKit geometry', readme)


if __name__ == '__main__':
    unittest.main()
