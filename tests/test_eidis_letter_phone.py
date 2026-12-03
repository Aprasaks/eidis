"""아이폰 레터 탭: 초안 승인·보류·프리뷰, 전체 구독자·해지 (2026-12-03)."""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
MAC = (ROOT / "macos/Sources/EidisMac/JarvisLetterPhone.swift").read_text()
NEARBY = (ROOT / "macos/Sources/EidisMac/JarvisMacNearbyCalendar.swift").read_text()
DAILY = (ROOT / "macos/Sources/EidisMac/JarvisLetterDaily.swift").read_text()
PHONE = (ROOT / "ios/JARVIS/Sources/JARVISMobileNearbyCalendar.swift").read_text()
TAB = (ROOT / "ios/JARVIS/Sources/JARVISLetterTabView.swift").read_text()


class LetterPhone(unittest.TestCase):
    def test_routed_on_both_paths(self):
        self.assertIn('static let requestKind = "letterRequest"', MAC)
        self.assertEqual(NEARBY.count("JarvisLetterPhone.shared.handle("), 2)
        self.assertIn('kind == "letterReply"', PHONE)

    def test_decisions_need_owner_and_digest(self):
        decide = MAC[MAC.index("private func decide"):MAC.index("// MARK: 구독자")]
        self.assertIn('request["ownerApproved"] as? Bool == true', decide)
        self.assertIn("item.digest == digest", decide)
        self.assertIn("JarvisLetterDaily.shared.running", decide)
        # 공개 빌드를 통과해야만 푸시한다
        self.assertLess(decide.index("npm run build"), decide.index("git push"))

    def test_unsubscribe_checks_current_list(self):
        unsub = MAC[MAC.index("private func unsubscribe"):]
        self.assertIn('request["ownerApproved"] as? Bool == true', unsub)
        self.assertIn("$0[0] == id && $0[1] == email", unsub)
        self.assertIn("/api/letter-owner", MAC)

    def test_daily_run_only_drafts(self):
        self.assertIn('title: "LETTER · 오늘 초안"', DAILY)
        self.assertIn('page: "letter"', DAILY)

    def test_phone_confirms_before_publish_and_unsubscribe(self):
        self.assertIn('"이 초안을 사이트에 게시할까요?"', TAB)
        self.assertIn('"구독을 해지할까요?"', TAB)
        self.assertIn('"ownerApproved": true', PHONE)


if __name__ == "__main__":
    unittest.main()
