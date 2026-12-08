"""이디스가 하는 일 기록 (EidisWorkroom). 2026-12-08 DECHIVE "기존 작업실 전부 폐기해":
예전 작업실 화면(대시보드·방 카드·모니터·말 "작업실")은 걷어냈고, 기록은 현 체제(수리공·폰 작업 탭)가 계속 쓴다."""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
SRC = ROOT / "macos/Sources/EidisMac"
ROOM = (SRC / "EidisWorkroom.swift").read_text(encoding="utf-8")
BOARD = (SRC / "JarvisProjectBoard.swift").read_text(encoding="utf-8")
HTML = (ROOT / "macos/Resources/Art/EIDISRoom/eidis-room.html").read_text(encoding="utf-8")


class WorkRecordStays(unittest.TestCase):
    def test_reads_every_area(self):
        for must in ("EidisNightChain.Step.allCases", "EidisNightChain.running(step)", "nightShiftStatus",
                     "threads-publish.json", "publish.json", "knowledgeWaitingCount()", "approvalQueue()",
                     "youtube/state.json", "naver-blog/state.json", "phoneWakeLog"):
            self.assertIn(must, ROOM, must)

    def test_failures_say_why(self):
        self.assertIn("수집 · AI Update · Knowledge가 끝나면 시작해요", ROOM)   # 12-08 단계 마감 없앰
        self.assertIn('reason.contains("실패")', ROOM)
        self.assertIn("var problems: [Row]", ROOM)

    def test_used_by_repair_and_phone(self):
        self.assertIn("EidisWorkroom.report(video: video)", (SRC / "EidisRepair.swift").read_text(encoding="utf-8"))
        self.assertIn("EidisWorkroom.livePayload(r, now: now)", (SRC / "EidisPhoneWork.swift").read_text(encoding="utf-8"))

    def test_fixed_errors_still_recorded(self):
        tool = (ROOT / "tools/workroom_fixed.py").read_text(encoding="utf-8")
        self.assertIn(".jarvis-lab/workroom/fixes.json", tool)
        self.assertIn('.jarvis-lab/workroom/fixes.json', ROOM)
        self.assertIn("static func applyFixes(_ r: inout Report, day: String)", ROOM)
        self.assertIn("codes.allSatisfy(knowledgeStaged)", ROOM)

    def test_escape_returns_home_next_time(self):
        overlay = (SRC / "JarvisFullscreenOverlay.swift").read_text(encoding="utf-8")
        self.assertIn("dialogue.map(resetToHome)", overlay)
        self.assertIn("JarvisProjectBoard.shared.hide()", overlay)

    def test_sns_publishers_removed(self):
        # 2026-12-08 DECHIVE "둘다 싹 지워": 인스타·Threads 게시와 드라이브 보관함은 없다
        self.assertFalse((SRC / "JarvisInstagramPublisher.swift").exists())
        room = (SRC / "EidisWorkroom.swift").read_text(encoding="utf-8")
        self.assertNotIn("archiveStatus", room)
        self.assertNotIn("snsOps", room)

    def test_letter_and_ai_update_stream_through_wrapper(self):
        self.assertIn('env["LETTER_CLAUDE"] = EidisLive.wrapper.path', (SRC / "JarvisLetterDaily.swift").read_text())
        self.assertIn("p.executableURL = EidisLive.wrapper", (SRC / "JarvisAIUpdateDaily.swift").read_text())


class OldWorkroomScreenIsGone(unittest.TestCase):
    """예전 작업실 화면이 어디에도 남지 않는다 — '작업실'은 이제 새 공간(EidisStudio)뿐."""

    def test_no_old_screen(self):
        for f in ("JarvisProjectBoardWorkroom.swift", "EidisWorkroomRooms.swift", "EidisWorkroomPreview.swift"):
            self.assertFalse((SRC / f).exists(), f)
        self.assertNotIn("workroom", BOARD)
        for gone in ("renderWorkroomDash", "#dash.workroom", "wkFocus", "scrollDash", "workroomFocus"):
            self.assertNotIn(gone, HTML)
        self.assertNotIn("detailPayload", ROOM)
        chain = (SRC / "EidisNightChain.swift").read_text(encoding="utf-8")
        self.assertNotIn("openWorkroomIfDue", chain)     # 00:00에 옛 작업실을 스스로 열지 않는다 (00:00엔 수집실)
        conv = (SRC / "JarvisOverlayConversation.swift").read_text(encoding="utf-8")
        self.assertNotIn("JarvisWorkroomIntent", conv)
        self.assertNotIn("EidisWorkroom.roomFocus", conv)


if __name__ == "__main__":
    unittest.main()
