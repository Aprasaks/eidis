"""EIDIS의 방 (2026-12-02): 화면 전체가 블렌더로 만든 방. 부르면 창으로 다가가는 영상."""
import pathlib, unittest
ROOT = pathlib.Path(__file__).resolve().parents[1]
SRC = ROOT / "macos/Sources/EidisMac"


class EidisRoomV1(unittest.TestCase):
    def setUp(self):
        self.room = (SRC / "JarvisRoom.swift").read_text()
        self.overlay = (SRC / "JarvisFullscreenOverlay.swift").read_text()
        self.package = (ROOT / "macos/scripts/package-app.sh").read_text()

    def test_room_is_default_and_can_be_turned_off(self):
        self.assertIn('"eidis.room.enabled") as? Bool ?? true', self.room)
        self.assertIn("let roomMode = JarvisRoom.enabled", self.overlay)
        self.assertIn("let neuronMode = JarvisNeuron.enabled && !roomMode", self.overlay)

    def test_room_replaces_core_and_form_clip(self):
        self.assertIn("JarvisRoomBackdrop(wakeToken: dialogue.formReplay,", self.overlay)
        self.assertIn("} else if !roomMode {\n                JarvisLoopingCore(videoURL: videoURL, compact: compactCore,", self.overlay)
        self.assertIn("if !roomMode && !neuronMode && formPlaying", self.overlay)
        self.assertIn("if !roomMode && !workspaceActive && liveDashboard.workroomProject == nil", self.overlay)

    def test_slot_follows_real_sun(self):
        self.assertIn("if alt > 10 { return .day }", self.room)
        self.assertIn("if alt > -6 { return .sunset }", self.room)
        self.assertIn("static func sunAltitude(at date: Date, lat: Double = 37.5665, lng: Double = 126.978)", self.room)

    def test_wake_clip_then_hold_then_return(self):
        self.assertIn('"EIDIS_Room_\\(slot.rawValue)_Wake"', self.room)
        self.assertIn("static let returnAfterSeconds: Double = 25", self.room)
        self.assertIn("guard focused, !engaged else { return }", self.room)
        self.assertIn("JarvisCinematicClip(url: url, holdLastFrame: true)", self.room)

    def test_assets_packaged(self):
        self.assertIn('for f in "$PACKAGE"/Resources/Art/EIDIS_Room_*; do', self.package)
        for slot in ("Day", "Sunset", "Night"):
            self.assertTrue((ROOT / f"macos/Resources/Art/EIDIS_Room_{slot}_Wake.mp4").exists(), slot)
            self.assertTrue((ROOT / f"macos/Resources/Art/EIDIS_Room_{slot}_Idle.jpg").exists(), slot)


if __name__ == "__main__":
    unittest.main()
