"""2026-12-07 주인님: 알람 소리 = "현재 시간 6시 30분 / 일어났어? 빨리 일어나" (앱 안 파일, 30초 안쪽)."""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
STORE = (ROOT / "ios/JARVIS/Sources/JARVISAlarmStore.swift").read_text()
PBX = (ROOT / "ios/JARVIS.xcodeproj/project.pbxproj").read_text()
DOMAIN = (ROOT / "ios/JARVIS/Sources/JARVISAlarmDomain.swift").read_text()
CAF = ROOT / "ios/JARVIS/Resources/eidis_wake.caf"


class AlarmSound(unittest.TestCase):
    def test_named_sound_bundled(self):
        self.assertIn(".named(JARVISAlarmSound.resolved(spec.sound))", STORE)
        for name in ["eidis_wake.caf", "luna_0600.caf", "luna_0630.caf"]:
            self.assertEqual(PBX.count(f"{name} in Resources"), 2)
            self.assertIn(f'"{name}"', DOMAIN)

    def test_sound_file_never_committed(self):
        # 개인용 소리 (공개 저장소) — 맥에만 둔다
        ignore = (ROOT / ".gitignore").read_text()
        for name in ["eidis_wake.caf", "luna_0600.caf", "luna_0630.caf"]:
            self.assertIn(f"ios/JARVIS/Resources/{name}", ignore)

    def test_picker_and_six_oclock_defaults(self):
        view = (ROOT / "ios/JARVIS/Sources/JARVISAlarmView.swift").read_text()
        self.assertIn('Section("소리")', view)
        self.assertIn("record.sound = sound", view)
        self.assertIn('if hour == 6 && minute == 0 { return "luna_0600.caf" }', DOMAIN)
        self.assertIn('if hour == 6 && minute == 30 { return "luna_0630.caf" }', DOMAIN)
        self.assertIn("var sound: String?", DOMAIN)

    def test_old_alarms_reinstalled_once(self):
        self.assertIn('"jarvis.alarm.soundVersion"', STORE)
        self.assertIn("reinstallForSound()", STORE)


if __name__ == "__main__":
    unittest.main()
