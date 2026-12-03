"""2026-12-03 DECHIVE: 맥이 꺼져 있어도 폰에서 승인 → 폰에 담아 뒀다가 맥이 켜지면 보낸다."""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
IOS = ROOT / "ios/JARVIS"
MAC = ROOT / "macos/Sources/EidisMac"
CAL = (IOS / "Sources/JARVISMobileNearbyCalendar.swift").read_text(encoding="utf-8")
PUSH_IOS = (IOS / "Sources/JARVISPush.swift").read_text(encoding="utf-8")
PLIST = (IOS / "Info.plist").read_text(encoding="utf-8")
DASH = (IOS / "Sources/JARVISMobileDashboardView.swift").read_text(encoding="utf-8")
NOTIFIER = (MAC / "JarvisPushNotifier.swift").read_text(encoding="utf-8")
APPROVALS = (MAC / "JarvisWikiApprovals.swift").read_text(encoding="utf-8")
CHAIN = (MAC / "EidisNightChain.swift").read_text(encoding="utf-8")


class PhoneOutbox(unittest.TestCase):
    def test_phone_queues_decisions_when_mac_is_off(self):
        self.assertIn("enum JARVISOutbox", CAL)
        self.assertIn("eidis-outbox.json", CAL)
        self.assertIn("func queueDecision(", CAL)
        self.assertIn("맥이 꺼져 있어요 · 폰에 담아 뒀다가 맥이 켜지면 자동으로 보내요", CAL)
        for kind in ("decideSocial", "decideThreadFix", "decideLetter"):
            self.assertIn(kind, CAL)

    def test_queue_flushes_on_foreground_and_silent_push(self):
        self.assertIn("flushOutbox(", CAL)
        self.assertIn("didReceiveRemoteNotification", PUSH_IOS)
        self.assertIn("flushOutbox", PUSH_IOS)
        self.assertIn("<string>remote-notification</string>", PLIST)
        self.assertIn("맥으로 보낼 결정", DASH)

    def test_lists_are_cached_for_offline_viewing(self):
        self.assertIn("enum JARVISReplyCache", CAL)

    def test_mac_keeps_decision_time(self):
        self.assertIn("static func decidedAt(", APPROVALS)
        self.assertIn("Self.decidedAt(request) ?? Date()", APPROVALS)

    def test_mac_wakes_phone_silently(self):
        self.assertIn("func sendWake()", NOTIFIER)
        self.assertIn('"content-available"', NOTIFIER)
        self.assertIn('"flushOutbox"', NOTIFIER)
        self.assertIn("phoneWakeMinutes = [23 * 60 + 56, 1]", CHAIN)
        self.assertIn("NSWorkspace.didWakeNotification", CHAIN)


if __name__ == "__main__":
    unittest.main()
