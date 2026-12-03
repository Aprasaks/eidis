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
        # 2026-12-03: 아이폰도 맥과 같은 EIDIS의 방 그림 위에 있다 (금빛 코어 영상 대신 궤도와 별).
        source = (ROOT / "ios/JARVIS/Sources/JARVISHomeView.swift").read_text()
        room = (ROOT / "ios/JARVIS/Sources/JARVISRoomBackdrop.swift").read_text()
        project = (ROOT / "ios/JARVIS.xcodeproj/project.pbxproj").read_text()
        self.assertIn('JARVISRoomBackdrop(page: selectedPage, drag: 0, active: active)', source)
        # 2026-12-03 DECHIVE: 오른쪽 위 궤도는 없앴다
        self.assertNotIn('JARVISRoomOrbit(', source)
        for name in ("room_day", "room_golden", "room_dusk", "room_night"):
            image = ROOT / f"ios/JARVIS/Resources/{name}.jpg"
            mac = ROOT / f"macos/Resources/Art/EIDISRoom/{name}.jpg"
            self.assertEqual(image.read_bytes(), mac.read_bytes())
            self.assertIn(f'{name}.jpg in Resources', project)
        self.assertIn('JARVISRoomBackdrop.swift in Sources', project)
        self.assertIn('NanumPenScript.ttf in Resources', project)
        self.assertIn('static func sunAltitude', room)
        self.assertNotIn('JarvisHologramMobileView', source)

    def test_mobile_crop_is_documented_and_not_fabricated(self):
        readme = (ROOT / "ios/README.md").read_text()
        self.assertIn("'crop=920:920:500:0'", readme)
        self.assertIn('macos/Resources/Art/DECHIVE_FullHD_Loop.mp4', readme)
        self.assertIn('not native iPhone SceneKit geometry', readme)


if __name__ == '__main__':
    unittest.main()
