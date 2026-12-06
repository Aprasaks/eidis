"""2026-12-07 주인님: 알람 소리 = "현재 시간 6시 30분 / 일어났어? 빨리 일어나" (앱 안 파일, 30초 안쪽)."""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
STORE = (ROOT / "ios/JARVIS/Sources/JARVISAlarmStore.swift").read_text()
PBX = (ROOT / "ios/JARVIS.xcodeproj/project.pbxproj").read_text()
CAF = ROOT / "ios/JARVIS/Resources/eidis_wake.caf"


class AlarmSound(unittest.TestCase):
    def test_named_sound_bundled(self):
        self.assertIn('sound: .named("eidis_wake.caf")', STORE)
        self.assertEqual(PBX.count("eidis_wake.caf in Resources"), 2)

    def test_sound_file_never_committed(self):
        # 개인용 소리 (공개 저장소) — 맥에만 둔다
        self.assertIn("ios/JARVIS/Resources/eidis_wake.caf", (ROOT / ".gitignore").read_text())

    def test_old_alarms_reinstalled_once(self):
        self.assertIn('"jarvis.alarm.soundVersion"', STORE)
        self.assertIn("reinstallForSound()", STORE)


if __name__ == "__main__":
    unittest.main()
