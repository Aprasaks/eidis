"""Phone approval tab redesign + Wiki approvals (2026-11-29)."""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MAC = ROOT / "macos" / "Sources" / "EidisMac"
IOS = ROOT / "ios" / "JARVIS" / "Sources"
APPROVALS = (MAC / "JarvisWikiApprovals.swift").read_text()
NEARBY_MAC = (MAC / "JarvisMacNearbyCalendar.swift").read_text()
SOCIAL = (MAC / "JarvisSocialRemote.swift").read_text()
DASH = (IOS / "JARVISMobileDashboardView.swift").read_text()
MEMORY = (IOS / "JARVISMemoryTabView.swift").read_text()
NEARBY_IOS = (IOS / "JARVISMobileNearbyCalendar.swift").read_text()


class WikiApprovals(unittest.TestCase):
    def test_wiki_request_is_routed_on_both_paths(self):
        self.assertIn("JarvisWikiApprovals.requestKind, JarvisLetterRemote.requestKind, JarvisLetterPhone.requestKind, JarvisRadioBoardRemote.requestKind, EidisKnowledgeRestage.requestKind]", SOCIAL)
        self.assertIn("kind == JarvisWikiApprovals.requestKind {", NEARBY_MAC)
        self.assertIn("|| kind == JarvisWikiApprovals.requestKind {", NEARBY_MAC)
        self.assertIn('kind == "wikiReply"', NEARBY_IOS)

    def test_approval_is_owner_and_digest_bound(self):
        self.assertIn('request["ownerApproved"] as? Bool == true', APPROVALS)
        self.assertIn("guard item.digest == digest", APPROVALS)
        self.assertIn('let decidable = approve ? ["ready", "failed"]', APPROVALS)
        self.assertIn('"--publish"]', APPROVALS)
        self.assertNotIn("password", APPROVALS.lower().replace("비밀번호는 스크립트가", ""))

    def test_approval_tab_five_dropdowns_titles_then_read_to_end(self):
        # 2026-12-08 DECHIVE: 날짜 칸·기타 없앰 → 펼치는 탭 다섯 개, 제목만, 끝까지 읽어야 승인·보류
        # 12-08 SNS 탭 뺌 (DECHIVE가 직접) → 네 개. 위키 보류도 버리지 않고 '보류'로 남김
        self.assertIn('case knowledge = "Knowledge", aiUpdate = "AI Update", wiki = "Wiki", letter = "Letter"\n', DASH)
        self.assertNotIn('refreshWiki(action: "reject"', DASH[DASH.index("struct JARVISApprovalReader"):DASH.index("private struct JARVISReadEndKey")])
        # 12-08 "전부 똑같이": 보류는 네 탭 모두 맥 한 곳에 기록 (폰 안 AppStorage 없음)
        self.assertIn('case .review(let r, _, _): nearby.holdReview(r)', DASH)
        self.assertIn('case .wiki(let w): nearby.refreshWiki(action: "hold", item: w)', DASH)
        self.assertNotIn("jarvis.approval.knowledgeHeld", DASH)
        mac = (ROOT / "macos/Sources/EidisMac/JarvisWikiApprovals.swift").read_text()
        self.assertIn('action == "hold" || action == "holdReview"', mac)
        self.assertIn('EidisApprovalHolds.set("wiki:" + slug, held: false)', mac)
        self.assertIn('prefix: "review:"', (ROOT / "macos/Sources/EidisMac/JarvisMacNearbyCalendar.swift").read_text())
        self.assertIn("@State private var open: Tab?", DASH)
        self.assertIn("open = open == tab ? nil : tab", DASH)
        self.assertNotIn("dayStrip", DASH)
        self.assertNotIn("종류별 전체 보기", DASH)
        self.assertIn("struct JARVISReadToEndScroll", DASH)
        # 12-08: 레터도 같은 미리보기 창에서 승인·보류, 봉투(레터) 탭에는 승인 버튼 없음
        self.assertIn("case letter(JARVISLetterDraft)", DASH)
        self.assertIn("case .letter(let d): nearby.decideLetter(d, approve: true)", DASH)
        self.assertIn("if readAll && contentReady {", DASH)
        self.assertNotIn("fullScreenCover", DASH[DASH.index("struct JARVISApprovalInboxView"):DASH.index("struct JARVISApprovalReader")])
        letter = (ROOT / "ios/JARVIS/Sources/JARVISLetterTabView.swift").read_text()
        self.assertNotIn("decideLetter(", letter)
        self.assertIn("struct JARVISLetterArticle", letter)
        self.assertNotIn("memoryCandidates", DASH)

    def test_memory_candidates_moved_to_memory_tab(self):
        self.assertIn('candidates = "기억 후보"', MEMORY)
        self.assertIn("case .candidates: memoryCandidates", MEMORY)
        self.assertIn("nearby.refreshLearning()", MEMORY)


if __name__ == "__main__":
    unittest.main()
