"""2026-12-05 방의 책 "이디스의 하루" 계약 · 2026-12-06 잠금화면 Live Activity 걷어냄."""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
MAC = (ROOT / "macos/Sources/EidisMac/EidisPhoneWork.swift").read_text()
NEARBY_MAC = (ROOT / "macos/Sources/EidisMac/JarvisMacNearbyCalendar.swift").read_text()
PUSH = (ROOT / "macos/Sources/EidisMac/JarvisPushNotifier.swift").read_text()
DAY = (ROOT / "ios/JARVIS/Sources/JARVISEidisDayView.swift").read_text()
SHARED = (ROOT / "ios/JARVIS/Sources/JARVISWidgetShared.swift").read_text()
ROOM = (ROOT / "ios/JARVIS/Sources/JARVISRoomBackdrop.swift").read_text()


class EidisPhoneWork(unittest.TestCase):
    def test_kinds_routed_on_both_paths(self):
        self.assertIn("|| kind == EidisPhoneWork.requestKind),", NEARBY_MAC)
        self.assertIn("if kind == EidisPhoneWork.requestKind {", NEARBY_MAC)
        self.assertIn('static let requestKind = "workSnapshotRequest"', MAC)
        self.assertIn('"kind": "workSnapshotRequest"', (ROOT / "ios/JARVIS/Sources/JARVISMobileNearbyCalendar.swift").read_text())

    def test_snapshot_sends_text_only(self):
        self.assertNotIn('"made": made', MAC)
        self.assertIn('if !made.isEmpty { out["made"] = made.count }', MAC)

    def test_live_activity_removed(self):
        # 2026-12-06 DECHIVE "잠금화면 이거 싹 없애 데이터 캐시도 싹 지우고"
        self.assertNotIn("liveactivity", PUSH)
        self.assertNotIn("tokenKind", MAC + NEARBY_MAC)
        self.assertIn(".jarvis-lab/push/live-activity.json", MAC)
        self.assertIn("removeItem(at: file)", MAC)
        self.assertIn("EidisLiveActivityCleanup.run()", (ROOT / "macos/Sources/EidisMac/JarvisCarouselRunner.swift").read_text())
        self.assertIn("dismissalPolicy: .immediate", DAY)
        self.assertIn('key.hasPrefix("eidis.live.")', DAY)
        self.assertNotIn("Activity.request(", DAY)
        self.assertNotIn("pushToStartTokenUpdates", DAY)
        self.assertIn("JARVISLiveWorkCleanup.run()", (ROOT / "ios/JARVIS/Sources/JARVISPush.swift").read_text())
        widget = (ROOT / "ios/JARVISWidget/JARVISWidget.swift").read_text()
        self.assertNotIn("ActivityConfiguration", widget)

    def test_chain_rows_match_mac_order(self):
        # EidisWorkroom.report: 위키 발행, 인스타, 8단계, Threads, 폰 알람 = 12줄
        self.assertIn("rows.count == Self.chain.count", DAY)
        self.assertEqual(DAY.count('        ("0') + DAY.count('        ("~0'), 12)

    def test_book_spot(self):
        self.assertIn('case .book: CGRect(x: 318, y: 1362, width: 300, height: 104)', ROOM)


if __name__ == "__main__":
    unittest.main()
