"""2026-12-01: 설치하면 로컬 서버(8765)도 새 앱 것으로 (옛 Python 서버가 백업 폴더에서 계속 돌던 문제)."""
from pathlib import Path
import unittest

SCRIPT = (Path(__file__).resolve().parents[1] / "macos/scripts/install-app.sh").read_text()


class InstallRestartsServer(unittest.TestCase):
    def test_only_bundle_servers_are_stopped_before_launch(self):
        stop = SCRIPT.index("stop_bundled_server\n", SCRIPT.index("stop_bundled_server() {") + 30)
        launch = SCRIPT.index('/usr/bin/open -a "$APP"')
        self.assertLess(stop, launch)   # 새 앱을 켜기 전에 끈다
        self.assertIn('"$APP/Contents/Resources"|"$BACKUPS"/JARVIS-*.app/Contents/Resources) ;;', SCRIPT)
        self.assertIn('[[ "$command" == *"app.py"* ]]', SCRIPT)
        self.assertIn("is not a JARVIS bundle server; left running.", SCRIPT)
        self.assertNotIn("kill -9", SCRIPT)


if __name__ == "__main__":
    unittest.main()
