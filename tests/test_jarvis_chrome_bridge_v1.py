from pathlib import Path
import unittest
ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / 'macos' / 'Sources' / 'EidisMac'
CHROME = (SRC / 'JarvisChromeSession.swift').read_text()
DIALOGUE = (SRC / 'JarvisOverlayConversation.swift').read_text()
UI = ""  # 지운 예전 대시보드 (2026-12-03)
# The SNS / YouTube channel monitor moved to its own file; check both.
UI += "\n" + ""  # 지운 예전 대시보드 (2026-12-03)
OVERLAY = (SRC / 'JarvisFullscreenOverlay.swift').read_text()
BRIDGE = (ROOT / 'tools/chrome-bridge/check.mjs').read_text()
POLICY = (ROOT / 'tools/chrome-bridge/policy.mjs').read_text()
PACKAGE = (ROOT / 'macos/scripts/package-app.sh').read_text()

class ChromeBridgeSafetyTests(unittest.TestCase):
    def test_only_approved_dechive_channel_metadata_is_reported(self):
        self.assertIn('summarizePages(result)', BRIDGE)
        self.assertIn('allowed.find', POLICY)
        for platform in ('instagram','facebook','threads','youtube'):
            self.assertIn("['"+platform+"'", POLICY)
        self.assertIn('tools/chrome-bridge', PACKAGE)
        self.assertNotIn('User Data', PACKAGE)
