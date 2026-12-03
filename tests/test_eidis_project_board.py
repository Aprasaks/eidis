"""2026-12-02 DECHIVE: 5개 프로젝트 보드 — 이디스가 숫자를 읽고 진단과 다음 할 일을 먼저 말한다."""
import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
SRC = ROOT / "macos/Sources/EidisMac"
BOARD = (SRC / "JarvisProjectBoard.swift").read_text(encoding="utf-8") \
    + (SRC / "JarvisProjectBoardWiki.swift").read_text(encoding="utf-8")   # 2026-12-03 위키 보드는 따로 뺐다
CONV = (SRC / "JarvisOverlayConversation.swift").read_text(encoding="utf-8")
ROOM = (SRC / "JarvisRoom.swift").read_text(encoding="utf-8")
HTML = (ROOT / "macos/Resources/Art/EIDISRoom/eidis-room.html").read_text(encoding="utf-8")


class ProjectBoard(unittest.TestCase):
    def test_five_projects(self):
        self.assertIn("case dev, letter, gunsan, tableTennis, wiki", BOARD)
        for url in ["https://dechive.dev", "https://letter.dechive.app", "https://xn--6e0b287a.com",
                    "https://gunsan-table-tennis-association.vercel.app", "https://dechive.wiki"]:
            self.assertIn(f'"{url}"', BOARD)

    def test_every_board_has_diagnosis_and_next_step(self):
        for fn in ["dev", "letter", "gunsan", "tableTennis", "wiki"]:
            body = BOARD[BOARD.index(f"nonisolated static func {fn}("):]
            body = body[:body.index("return s\n    }")]
            self.assertIn("s.insight =", body, fn)
            self.assertIn("s.next =", body, fn)
            self.assertIn("s.spoken =", body, fn)

    def test_read_only_sources(self):
        # 읽기만: 공개 Sanity 읽기 API, GitHub 공개 API, 레터 숫자 전용 통계 API, 맥의 로컬 파일
        stats = (SRC / "JarvisKnowledgeStats.swift").read_text(encoding="utf-8")   # 2026-12-03 dev 숫자는 지식 통계로 옮김
        self.assertIn("apicdn.sanity.io/v2024-01-01/data/query/production", stats)
        # 통계에서 POST는 맥 안의 Qwen(새 주제 찾기) 하나뿐
        self.assertEqual(stats.count('httpMethod = "POST"'), 1)
        self.assertIn('URL(string: "http://127.0.0.1:11434/api/chat")', stats)
        self.assertIn("letter.dechive.app/api/letter-stats", BOARD)
        self.assertNotRegex(BOARD, r'httpMethod\s*=\s*"(POST|PUT|PATCH|DELETE)"')

    def test_table_tennis_is_visitors_only(self):
        self.assertIn("p != .tableTennis", BOARD)
        tt = BOARD[BOARD.index("nonisolated static func tableTennis()"):]
        self.assertIn("오늘 방문자", tt[:tt.index("return s")])

    def test_wired_into_room_and_skills(self):
        self.assertIn("enum SkillPanel { case calendar, weather, stock, briefing, project }", CONV)
        self.assertIn("JarvisProjectIntent.parse(p)", CONV)
        self.assertIn("if panel != .project { projectBoard.hide() }", CONV)
        self.assertIn("JarvisProjectBoard.shared.visible", ROOM)
        self.assertIn('<div class="who">EIDIS 진단</div>', HTML)
        self.assertIn('boardEl.dataset.kind = p.kind || "";', HTML)

    def test_intent_words(self):
        # 기존 작업실·편집실 명령은 건드리지 않는다
        self.assertIn('["작업실", "편집실", "운영실", "관제실", "스튜디오"]', BOARD)
        self.assertIn('["탁구협회", "탁구"]', BOARD)
        self.assertIn('["레터", "뉴스레터", "letter"]', BOARD)


if __name__ == "__main__":
    unittest.main()


class ProjectDetailWindow(unittest.TestCase):
    """2026-12-02: 보드에서 "상세 보여 줘" → 방 안 밝은 유리 창에 실제 페이지, "원래대로" → 보드로."""
    def test_detail_opens_in_room_glass(self):
        overlay = (SRC / "JarvisFullscreenOverlay.swift").read_text(encoding="utf-8")
        browser = (SRC / "JarvisOverlayBrowser.swift").read_text(encoding="utf-8")
        self.assertIn("(!browser.isVisible || browser.roomDetail)", overlay)
        self.assertIn("if roomGlass && browser.roomDetail, let url = browser.currentURL {", overlay)
        self.assertIn("func openDetail(_ url: URL, title: String) -> Bool {", browser)
        self.assertIn("guard JarvisBrowserControlPolicy.safePublicURL(url) else { return false }", browser)
        self.assertIn("roomDetail = false", browser)

    def test_voice_routing(self):
        self.assertIn("enum JarvisProjectDetailIntent", BOARD)
        self.assertIn('["상세", "자세히", "대시보드", "페이지", "사이트", "원문", "링크", "실제화면", "들어가"]', BOARD)
        self.assertIn("if let detail = JarvisProjectDetailIntent.parse(prompt) { return openProjectDetail(detail) }", CONV)
        self.assertIn("return closeProjectDetail()", CONV)
        self.assertIn('boardEl.classList.toggle("recede", !!p.recede || focusIdx !== null);', HTML)
