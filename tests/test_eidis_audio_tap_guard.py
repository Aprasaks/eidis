"""2026-12-12: EIDIS crashed whenever AVAudioEngine threw an Objective-C exception
("Failed to create tap due to format mismatch") inside a Swift Task. Every mic tap must
go through EidisAudioTap, which rebuilds a stale engine and catches the exception."""
import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
SRC = ROOT / "macos" / "Sources" / "EidisMac"


class AudioTapGuard(unittest.TestCase):
    def test_no_raw_tap_calls_outside_guard(self):
        for path in SRC.glob("*.swift"):
            if path.name == "EidisAudioTap.swift":
                continue
            text = path.read_text(encoding="utf-8")
            self.assertIsNone(re.search(r"\.installTap\(onBus", text), path.name)
            self.assertIsNone(re.search(r"\.removeTap\(onBus", text), path.name)
            self.assertNotIn("engine.prepare()", text, path.name)

    def test_guard_catches_objc_and_rebuilds_stale_engine(self):
        tap = (SRC / "EidisAudioTap.swift").read_text(encoding="utf-8")
        self.assertIn("import EidisObjCGuard", tap)
        self.assertIn("EidisCatchObjC", tap)
        self.assertIn("inputFormat(forBus: 0)", tap)
        self.assertIn("return AVAudioEngine()", tap)
        objc = (ROOT / "macos" / "Sources" / "EidisObjCGuard" / "EidisObjCGuard.m").read_text(encoding="utf-8")
        self.assertIn("@catch (NSException", objc)
        package = (ROOT / "macos" / "Package.swift").read_text(encoding="utf-8")
        self.assertIn('dependencies: ["EidisObjCGuard"]', package)

    def test_both_microphone_paths_use_guard(self):
        for name in ("JarvisDekaWake.swift", "NativeSpeech.swift"):
            text = (SRC / name).read_text(encoding="utf-8")
            self.assertIn("EidisAudioTap.freshIfStale", text, name)
            self.assertIn("EidisAudioTap.installTap", text, name)
            self.assertIn("private var engine = AVAudioEngine()", text, name)


if __name__ == "__main__":
    unittest.main()
