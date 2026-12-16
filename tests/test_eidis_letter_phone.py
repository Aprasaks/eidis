"""아이폰 레터 탭: 초안 승인·보류·프리뷰, 전체 구독자·해지 (2026-12-03)."""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
MAC = (ROOT / "macos/Sources/EidisMac/JarvisLetterPhone.swift").read_text()
NEARBY = (ROOT / "macos/Sources/EidisMac/JarvisMacNearbyCalendar.swift").read_text()
DAILY = (ROOT / "macos/Sources/EidisMac/JarvisLetterDaily.swift").read_text()
PHONE = (ROOT / "ios/JARVIS/Sources/JARVISMobileNearbyCalendar.swift").read_text()
MAC_DIR = ROOT / "macos/Sources/EidisMac"
TAB = (ROOT / "ios/JARVIS/Sources/JARVISLetterTabView.swift").read_text()


class LetterPhone(unittest.TestCase):
    def test_shell_finds_nvm_node(self):
        # 12/04: 폰 승인이 "node: command not found"로 실패 — node는 nvm에만 있다
        self.assertIn('.nvm/versions/node', MAC)
        self.assertIn('env["PATH"] = (nodeBins() + [', MAC)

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

    def test_approvals_publish_as_one_batch_per_day(self):
        # 2026-12-16 DECHIVE: 10개 중 9개만 결정됐으면 올리지 않고, 전부 결정되면 한 커밋으로 한꺼번에 올린다
        decide = MAC[MAC.index("private func decide"):MAC.index("// MARK: 구독자")]
        before_batch = decide[:decide.index("private func publishBatch")]
        first_part = before_batch[:before_batch.index("// MARK: 한꺼번에 올리기")]
        self.assertNotIn("git push", first_part)
        self.assertIn("if left > 0 {", first_part)
        self.assertIn("return await publishBatch(day: day)", first_part)
        batch = decide[decide.index("private func publishBatch"):]
        self.assertEqual(batch.count("git commit"), 1)
        self.assertLess(batch.index("npm run build"), batch.index("git push"))
        self.assertIn('$0.status == "pending"', MAC)
        self.assertIn('row["queued"] = true', MAC)

    def test_unsubscribe_checks_current_list(self):
        unsub = MAC[MAC.index("private func unsubscribe"):]
        self.assertIn('request["ownerApproved"] as? Bool == true', unsub)
        self.assertIn("$0[0] == id && $0[1] == email", unsub)
        self.assertIn("/api/letter-owner", MAC)

    def test_daily_run_only_drafts(self):
        # 2026-12-04: 잘 끝난 날은 새벽에 따로 울리지 않고 06:00 알람에 레터 초안 수 (실패만 바로)
        self.assertNotIn('"LETTER · 오늘 초안"', DAILY)
        self.assertIn('if !ok {', DAILY)
        self.assertIn('"LETTER 초안 만들기 실패"', DAILY)
        chain = (MAC_DIR / "EidisNightChain.swift").read_text(encoding="utf-8")
        self.assertIn("let letter = Self.letterLine()", chain)
        self.assertIn('"레터 초안 ', chain)
        self.assertIn("승인 탭 Letter에서 전부 결정하면 한꺼번에 게시돼요", chain)
        self.assertIn('let page = "approval"', chain)

    def test_phone_keeps_drafts_and_previews_for_offline_mac(self):
        self.assertIn("JARVISLetterDraftStore.save(items)", PHONE)
        self.assertIn("self.prefetchLetterPreviews(items)", PHONE)
        self.assertIn("JARVISLetterDraftStore.preview(for: draft)", PHONE)
        self.assertIn("p.digest == draft.digest", TAB)

    def test_phone_confirms_before_publish_and_unsubscribe(self):
        # 12-08: 레터 승인은 승인 탭의 끝까지 읽기 창으로 옮김
        self.assertNotIn("decideLetter(", TAB)
        self.assertIn('"구독을 해지할까요?"', TAB)
        self.assertIn('"ownerApproved": true', PHONE)


if __name__ == "__main__":
    unittest.main()


class LetterEngagement(unittest.TestCase):
    """12/07: 메일 반응(클릭·도움 됐어요/별로예요)을 레터 탭에서 본다. 숫자만, 이메일 없음."""

    def test_mac_fetches_owner_only_engagement(self):
        self.assertIn('case "engagement":', MAC)
        self.assertIn("https://letter.dechive.app/api/letter-engagement", MAC)
        part = MAC[MAC.index("private func engagement()"):MAC.index("nonisolated static func articleTitle")]
        self.assertIn('"Bearer " + secret', part)
        self.assertNotIn("email", part)

    def test_phone_shows_card_and_keeps_last_numbers(self):
        self.assertIn("engagementCard", TAB)
        self.assertIn('letterSend(["action": "engagement"]', PHONE)
        self.assertIn("JARVISLetterEngagementStore.save(items)", PHONE)
        self.assertIn("nearby.refreshLetterEngagement()", TAB)
