"""백그라운드 'Hey JARVIS' 호출 계약."""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
MAC = ROOT / "macos/Sources/EidisMac"


class WakeDaemon(unittest.TestCase):
    def test_daemon_local_only(self):
        src = (ROOT / "tools/wakeword/jarvis_wake_daemon.py").read_text(encoding="utf-8")
        self.assertIn("hey_jarvis_v0.1.onnx", src)
        self.assertIn('"jarvis-mac://wake-dashboard"', src)
        self.assertIn("COOLDOWN = 10.0", src)
        self.assertNotIn("requests.", src)
        self.assertNotIn("wave.open", src)   # 소리를 파일로 저장하지 않음

    def test_app_handles_wake(self):
        plist = (ROOT / "macos/Resources/Info.plist").read_text(encoding="utf-8")
        self.assertIn("<string>jarvis-mac</string>", plist)
        server = (MAC / "JarvisBundledServer.swift").read_text(encoding="utf-8")
        self.assertIn('url.scheme == "jarvis-mac" && url.host == "wake-dashboard"', server)
        overlay = (MAC / "JarvisFullscreenOverlay.swift").read_text(encoding="utf-8")
        # 2026-12-07 DECHIVE: 호출하면 코어 소환·Welcome home 대신 방의 캐릭터 E가 깨어나고 바로 듣는다
        self.assertIn("func wakeToDashboard() {", overlay)
        self.assertIn('NSLog("EIDIS: wake word → room E wakes → listen")', overlay)
        self.assertIn("where voice?.isSpeaking == true", overlay)   # "이디스" 이름 호출(wakeToListen)은 그대로
        app = (MAC / "EidisMacApp.swift").read_text(encoding="utf-8")
        self.assertEqual(app.count(".handlesExternalEvents(matching: [])"), 3)  # 2026-12-07 목소리 복제 창 삭제


class WakeDaemonCpuAndCrashGuard(unittest.TestCase):
    """상시 듣기 CPU 절약(소리 있을 때만 모델) + 크래시 때만 자동 재실행 (2026-11-27)."""
    def test_gate_and_guard(self):
        src = (pathlib.Path(__file__).resolve().parents[1] / "tools/wakeword/jarvis_wake_daemon.py").read_text(encoding="utf-8")
        self.assertIn("PREROLL", src)               # 'Hey' 앞부분을 잃지 않게 직전 소리를 보관
        self.assertIn("model.reset()", src)
        self.assertIn('"EidisMac-*.ips"', src)      # 크래시 보고서가 새로 생겼을 때만
        self.assertIn('"-g", "-b", "dev.dechive.eidis"', src)
        self.assertIn("closed normally", src)       # 정상 종료는 존중


if __name__ == "__main__":
    unittest.main()


class WakeDaemonDarkScreen(unittest.TestCase):
    """화면이 꺼져 있어도 'Hey EIDIS'가 화면부터 켠다 (2026-12-01)."""
    def test_wakes_display_before_url(self):
        src = (ROOT / "tools/wakeword/jarvis_wake_daemon.py").read_text(encoding="utf-8")
        self.assertIn('["/usr/bin/caffeinate", "-u", "-t", "3"]', src)
        self.assertEqual(src.count('wake_display()\n                    subprocess.run(["/usr/bin/open", "jarvis-mac://wake-'), 3)

    def test_listens_with_builtin_mic(self):
        src = (ROOT / "tools/wakeword/jarvis_wake_daemon.py").read_text(encoding="utf-8")
        self.assertIn("def builtin_mic():", src)
        self.assertIn("sd.InputStream(device=mic,", src)


class WakeOnlyForOwnerVoice(unittest.TestCase):
    """2026-12-11 DECHIVE: 혼자 켜짐(14:08 'hey eidis 1.00') → 호출어도 형 목소리일 때만."""
    def test_every_wake_word_checks_owner_voice(self):
        src = (ROOT / "tools/wakeword/jarvis_wake_daemon.py").read_text(encoding="utf-8")
        self.assertIn("class OwnerVoice:", src)
        self.assertIn("OWNER_THRESHOLD = 0.20", src)
        self.assertIn("accepted, score = owner.check(recent)", src)
        self.assertIn("not owner voice", src)
        # 세 호출어 모두 확인을 거친 word로만 켠다
        for word in ('if word == "jarvis":', 'elif word == "hey eidis":', 'elif word == "eidis":'):
            self.assertIn(word, src)
        self.assertNotIn("np.save", src)        # 목소리를 파일로 남기지 않음
