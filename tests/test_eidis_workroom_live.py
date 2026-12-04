"""EIDIS 작업실 (2026-12-04): 이디스가 하는 일 전부를 실시간으로 — 밤 사슬·게시·승인 대기·늘 도는 일·문제."""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
SRC = ROOT / "macos/Sources/EidisMac"
ROOM = (SRC / "EidisWorkroom.swift").read_text(encoding="utf-8")
BOARD = (SRC / "JarvisProjectBoard.swift").read_text(encoding="utf-8")
INTENT = (SRC / "JarvisProjectBoardWorkroom.swift").read_text(encoding="utf-8")
HTML = (ROOT / "macos/Resources/Art/EIDISRoom/eidis-room.html").read_text(encoding="utf-8")


class WorkroomLive(unittest.TestCase):
    def test_reads_every_area(self):
        for must in ("EidisNightChain.Step.allCases", "EidisNightChain.running(step)", "nightShiftStatus",
                     "threads-publish.json", "publish.json", "knowledgeWaitingCount()", "approvalQueue()",
                     "youtube/state.json", "naver-blog/state.json", "phoneWakeLog", "/api/workroom"):
            self.assertIn(must, ROOM + INTENT, must)

    def test_failures_say_why(self):
        self.assertIn("시작하지 못하고 마감이 지났어요", ROOM)
        self.assertIn('reason.contains("실패")', ROOM)
        self.assertIn("var problems: [Row]", ROOM)

    def test_live_refresh_every_5s_only_while_open(self):
        self.assertIn("Task.sleep(for: .seconds(5))", BOARD)
        self.assertIn("self.project == .workroom", BOARD)
        self.assertIn("live?.cancel(); live = nil", BOARD)

    def test_plain_word_opens_with_detail(self):
        self.assertIn('["작업실", "운영실", "workroom"]', INTENT)
        self.assertIn("openProjectDashboard()", INTENT)
        self.assertIn('"지금뭐해"', INTENT)
        self.assertIn('if project == .workroom, let d = snapshot?.workroom { return d }', BOARD)

    def test_room_draws_workroom(self):
        self.assertIn('d.kind === "workroom"', HTML)
        self.assertIn("function renderWorkroomDash(d)", HTML)
        self.assertIn("#dash.workroom .body", HTML)


if __name__ == "__main__":
    unittest.main()
