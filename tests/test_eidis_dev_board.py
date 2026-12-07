"""2026-12-03 dechive.dev 보드: 홈페이지 열어 줘 · 569 트리 기준 진행 · 꾸준함 · 밤마다 새 주제 후보 · 투명 상세 대시보드."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "macos/Sources/EidisMac"
BOARD = (SRC / "JarvisProjectBoard.swift").read_text()
STATS = (SRC / "JarvisKnowledgeStats.swift").read_text()
CHAT = (SRC / "JarvisOverlayConversation.swift").read_text()
ROOM = (SRC / "JarvisRoom.swift").read_text()
RUNNER = (SRC / "JarvisCarouselRunner.swift").read_text()
HTML = (ROOT / "macos/Resources/Art/EIDISRoom/eidis-room.html").read_text()


class HomepageOpensDev(unittest.TestCase):
    def test_homepage_means_dechive_dev(self):
        project = BOARD.split("static func project(in text: String)")[1].split("static func parse")[0]
        self.assertIn('["홈페이지", "홈피"].contains(where: t.contains) { return .dev }', project)
        # 다른 프로젝트 이름이 먼저 걸리도록 맨 뒤에 둔다 ("탁구협회 홈페이지" → 탁구협회)
        self.assertLess(project.index("return .tableTennis"), project.index('"홈페이지"'))

    def test_homepage_is_not_a_detail_request(self):
        detail = BOARD.split("enum JarvisProjectDetailIntent")[1].split("extension JarvisProjectDetailIntent")[0]
        self.assertIn('guard !t.contains("홈페이지")', detail)


class KnowledgeProgress(unittest.TestCase):
    def test_counts_against_the_569_tree_and_additions(self):
        self.assertIn("JarvisKnowledgeCatalog.load()", STATS)
        self.assertIn("s.total = catalog.topics.count + additions", STATS)
        self.assertIn("resolvedSlug", STATS)

    def test_skipped_uses_frontier_not_the_farthest_article(self):
        self.assertIn("static func frontier", STATS)
        self.assertIn(">= 0.8", STATS)
        self.assertIn("$0.number < front && !done.contains($0.number)", STATS)

    def test_steadiness_signals(self):
        for must in ("daysSinceLast", "week", "aiGap", "aiMonthly", "daily"):
            self.assertIn(must, STATS)
        self.assertIn('"AI Update 멈춘 지"', BOARD)


class TopicScout(unittest.TestCase):
    def test_runs_once_at_night_and_only_writes_candidates(self):
        self.assertIn("EidisNightChain.mayStart(.topicScout", STATS)   # 2026-12-04 밤 사슬 ⑥
        self.assertIn("JarvisTopicScout.shared.start()", RUNNER)
        self.assertIn("await EidisClaudeCode.ask(", STATS)   # 2026-12-07: Qwen·API 대신 Claude Code
        run = STATS.split("func run(force: Bool = false)")[1].split("enum JarvisTopicApprovalIntent")[0]
        self.assertNotIn("additionsFile", run)          # 후보만 쓴다. 트리에는 "추가해"로만
        self.assertNotIn("topics.json", run)

    def test_approval_goes_to_additions_not_topics_json(self):
        approve = STATS.split("nonisolated static func approve")[1].split("nonisolated static func decline")[0]
        self.assertIn("additionsFile", approve)
        self.assertNotIn("topics", approve.replace("additions", ""))

    def test_approval_intent_only_on_dev_with_pending(self):
        self.assertIn("guard pending > 0 else { return nil }", STATS)
        self.assertIn("projectBoard.project == .dev", CHAT)
        # 후보가 여럿인데 번호가 없으면 되묻는다
        self.assertIn('if which == [] {', CHAT)


class DetailDashboard(unittest.TestCase):
    def test_detail_opens_transparent_dashboard_not_browser(self):
        self.assertIn("JarvisProjectDetailIntent.wantsDashboard(prompt)", CHAT)
        dash = CHAT.split("func openProjectDashboard()")[1].split("func closeProjectDashboard()")[0]
        self.assertNotIn("openDetail", dash)
        self.assertIn("projectBoard.detailOpen = true", dash)
        self.assertIn('if detailOpen, !hierarchyOpen, let d = detailPayload() { p["detail"] = d }', BOARD)   # 위키 지식 계층이 떠 있으면 상세는 접는다

    def test_page_draws_dashboard_from_detail(self):
        self.assertIn('<div id="dash" hidden></div>', HTML)
        self.assertIn("if (detail) showDash(detail); else hideDash();", HTML)
        for part in ("분야별 진행", "발행 흐름", "새 주제 후보", "다음 차례", "건너뛴 글", "최근 글"):
            self.assertIn(part, HTML)

    def test_room_frame_is_not_wider_than_screen(self):
        body = ROOM.split("var body: some View {")[1].split(".clipped()")[0]
        self.assertIn(".background {", body)


if __name__ == "__main__":
    unittest.main()


class VoiceRoutingOnBoard(unittest.TestCase):
    """2026-12-03 실제 질문 경로 시험에서 찾은 것."""
    def test_router_does_not_rewrite_board_commands(self):
        routed = CHAT.split("private func routedCommand(_ command: String)")[1].split("if let learned")[0]
        for must in ("projectBoard.visible", "JarvisProjectDetailIntent.parse(command)", "JarvisTopicApprovalIntent.parse(command"):
            self.assertIn(must, routed)

    def test_misheard_dechive_dev_goes_to_dev(self):
        for heard in ('"데카이브대"', '"dechivede"', "de[bpv3]"):
            self.assertIn(heard, BOARD)

    def test_codes_are_not_read_aloud(self):
        spoken = BOARD.split("func detailSpoken()")[1].split("\n    }\n")[0]
        self.assertNotIn("\\(up.code)", spoken)

    def test_totals_refresh_after_approval(self):
        self.assertIn("Task { await projectBoard.reload() }", CHAT)

    def test_fixed_test_phrases_only(self):
        self.assertIn('static let testPhrases: [String: String]', CHAT)
        self.assertIn("JarvisOverlayConversation.testPhrases[name] != nil", (SRC / "JarvisFullscreenOverlay.swift").read_text())


class NightOrderFillsHolesAndAdditions(unittest.TestCase):
    """2026-12-03 밤 집필: 앞 빈 글 → 승인된 새 주제 → 원래 순서. 손볼 건 승인뿐."""
    CATALOG = (SRC / "JarvisKnowledgeCatalog.swift").read_text()
    POLICY = (SRC / "JarvisKnowledgeNightPolicy.swift").read_text()

    def test_night_picks_holes_then_additions_then_forward(self):
        nxt = self.POLICY.split("func next(in catalog")[1].split("enum JarvisKnowledgeNightPolicy")[0]
        self.assertIn("catalog.nightOrder(root: root)", nxt)
        self.assertLess(nxt.index("order.holes.first"), nxt.index("order.additions.first"))
        self.assertLess(nxt.index("order.additions.first"), nxt.index("order.forward.first"))
        # 새 주제 slug도 아는 글로 친다 (안 그러면 CMS 미매핑으로 밤 근무가 멈춘다)
        self.assertIn("(catalog.topics + order.additions).map(\\.resolvedSlug)", nxt)

    def test_additions_get_a_code_on_approval_and_topics_json_untouched(self):
        self.assertIn("catalog/additions.json", self.CATALOG)
        self.assertIn("(81...99)", self.CATALOG)
        approve = STATS.split("nonisolated static func approve(_")[1].split("nonisolated static func decline")[0]
        self.assertIn('entry["code"] = code', approve)
        self.assertNotIn("topics.json", self.CATALOG.split("extension JarvisKnowledgeCatalog")[1])

    def test_dashboard_next_matches_night_order(self):
        self.assertIn("night.holes + night.additions + night.forward", STATS)
