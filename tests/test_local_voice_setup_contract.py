from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
APP = (ROOT / "macos/Sources/EidisMac/EidisMacApp.swift").read_text()

class LocalVoiceSetupRemoved(unittest.TestCase):
    """2026-12-07: Qwen3-TTS 목소리 복제 창은 Qwen 삭제와 함께 없앴다"""
    def test_voice_clone_window_gone(self):
        self.assertFalse((ROOT / "macos/Sources/EidisMac/JarvisVoiceSetupView.swift").exists())
        self.assertNotIn('jarvis-voice-setup', APP)
        self.assertNotIn('Button("내 목소리 설정")', APP)
    def test_other_windows_stay_suppressed(self):
        self.assertEqual(APP.count('.defaultLaunchBehavior(.suppressed)'), 3)

if __name__ == '__main__': unittest.main()
