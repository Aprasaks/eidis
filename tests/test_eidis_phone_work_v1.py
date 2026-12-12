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

    def test_no_sns_rows_left(self):
        # 2026-12-12 DECHIVE "싹 지우고": 12-08에 없앤 SNS가 화면에 남아 있던 줄까지 삭제
        for gone in ("인스타 @dechive.wiki", "Threads @dechive.wiki", "@eidis.ai 스레드", "SNS 팔로워 기록", "static let chain:", "slotRow"):
            self.assertNotIn(gone, DAY)
        room = (ROOT / "macos/Sources/EidisMac/EidisWorkroom.swift").read_text(encoding="utf-8")
        for gone in ('name: "인스타"', 'name: "Threads"', '["SNS", ', "SNS 팔로워 기록", "@eidis.ai", "nextThread()"):
            self.assertNotIn(gone, room)
        self.assertIn("static let retiredSteps: Set<EidisNightChain.Step> = [.sns, .topicScout]", room)
        self.assertIn("where !Self.retiredSteps.contains(step)", room)

    def test_book_spot(self):
        self.assertIn('case .book: CGRect(x: 318, y: 1362, width: 300, height: 104)', ROOM)


if __name__ == "__main__":
    unittest.main()
