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

    def test_live_refresh_every_3s_only_while_open(self):
        self.assertIn("Task.sleep(for: .seconds(3))", BOARD)
        self.assertIn("p == .workroom || p == .youtube", BOARD)  # 2026-12-07 유튜브도 1분마다
        self.assertIn("live?.cancel(); live = nil", BOARD)

    def test_plain_word_opens_with_detail(self):
        self.assertIn('["작업실", "운영실", "workroom"]', INTENT)
        self.assertIn("openProjectDashboard()", INTENT)
        self.assertIn('"지금뭐해"', INTENT)
        self.assertIn('if project == .workroom, let d = snapshot?.workroom { return d }', BOARD)

    def test_opens_itself_at_midnight(self):
        chain = (SRC / "EidisNightChain.swift").read_text(encoding="utf-8")
        self.assertIn("if m < Self.chainWindow.upperBound { openWorkroomIfDue() }", chain)
        self.assertIn('"eidis.workroom.autoOpened."', chain)
        self.assertIn("board.detailOpen = true", chain)

    def test_live_log_and_error_pins(self):
        self.assertIn("static func activity(_ step: EidisNightChain.Step", ROOM)
        self.assertIn("nonisolated static func humanize(_ line: String)", ROOM)
        self.assertIn('"log": r.log', ROOM)
        self.assertIn("다음 단계로 넘어가요", HTML)   # 새 오류 알림 (2026-12-07 v4: 역 노선·말풍선 대신 방 카드 상세)
        self.assertIn('out["log"] = r.log', (ROOT / "macos/Sources/EidisMac/EidisWorkroomRooms.swift").read_text(encoding="utf-8"))

    def test_fixed_errors_show_as_fixed(self):
        tool = (ROOT / "tools/workroom_fixed.py").read_text(encoding="utf-8")
        self.assertIn(".jarvis-lab/workroom/fixes.json", tool)
        self.assertIn('.jarvis-lab/workroom/fixes.json', ROOM)
        self.assertIn("case run, done, fail, wait, skip, fixed", ROOM)
        self.assertIn("static func applyFixes(_ r: inout Report, day: String)", ROOM)
        self.assertIn("codes.allSatisfy(knowledgeStaged)", ROOM)     # 나중에 검토 등록되면 저절로 고침
        self.assertIn("고쳤어요", HTML)
        self.assertIn('lines.append("✓ 고침 · ', (ROOT / "macos/Sources/EidisMac/EidisWorkroomRooms.swift").read_text(encoding="utf-8"))

    def test_escape_returns_home_next_time(self):
        overlay = (ROOT / "macos/Sources/EidisMac/JarvisFullscreenOverlay.swift").read_text(encoding="utf-8")
        self.assertIn("dialogue.map(resetToHome)", overlay)
        self.assertIn("JarvisProjectBoard.shared.hide()", overlay)

    def test_workroom_v5_flows_cards_and_previews(self):
        # 2026-12-07 DECHIVE: 한쪽엔 돌아가는 워크플로우, 한쪽엔 카드 세로 줄, 누르거나 말하면 실시간 동작·결과물 미리보기
        self.assertIn('class="wleft"', HTML)
        self.assertIn('class="wright"', HTML)
        self.assertIn("d.flows", HTML)
        self.assertIn("만들어진 것", HTML)
        self.assertIn("scrollDash(dy, x, y)", HTML)
        self.assertIn("workroomFocus: (id) => wkFocus(id)", HTML)
        self.assertIn('return "card:" + (id || "")', HTML)
        prev = (ROOT / "macos/Sources/EidisMac/EidisWorkroomPreview.swift").read_text(encoding="utf-8")
        self.assertIn("private static func threadsPreview()", prev)
        self.assertIn("private static func instaPreview()", prev)
        self.assertIn('runs/\\(id)/stream.jsonl', prev)
        rooms = (ROOT / "macos/Sources/EidisMac/EidisWorkroomRooms.swift").read_text(encoding="utf-8")
        self.assertIn('if selected == room.id { out["preview"] = roomPreview(room.id, r: r) }', rooms)
        room = (ROOT / "macos/Sources/EidisMac/JarvisRoom.swift").read_text(encoding="utf-8")
        self.assertIn('what.hasPrefix("card:")', room)
        overlay = (ROOT / "macos/Sources/EidisMac/JarvisFullscreenOverlay.swift").read_text(encoding="utf-8")
        self.assertIn("eidis.scrollDash(%.1f, %.1f, %.1f)", overlay)
        conv = (ROOT / "macos/Sources/EidisMac/JarvisOverlayConversation.swift").read_text(encoding="utf-8")
        self.assertIn("EidisWorkroom.roomFocus(prompt)", conv)

    def test_instagram_unknown_publish_is_checked(self):
        pub = (ROOT / "macos/Sources/EidisMac/JarvisInstagramPublisher.swift").read_text(encoding="utf-8")
        self.assertIn("static func findPosted(caption: String, since: Date, token: String)", pub)
        self.assertIn("await self?.recoverUnknown()", pub)
        self.assertIn('if trigger == "recovery" { record["recoveryTried"] = true }', pub)

    def test_room_draws_workroom(self):
        self.assertIn('d.kind === "workroom"', HTML)
        self.assertIn("function renderWorkroomDash(d)", HTML)
        self.assertIn("#dash.workroom:not([hidden])", HTML)


if __name__ == "__main__":
    unittest.main()


class WorkroomLiveV3(unittest.TestCase):
    """2026-12-05 시안 v2: 머리 한 줄·만들어지는 것·작업대·안 돌 때 브리핑, claude-live 래퍼."""

    def test_payload_and_room(self):
        src = pathlib.Path(__file__).resolve().parents[1] / "macos"
        room = (src / "Sources/EidisMac/EidisWorkroom.swift").read_text()
        live = (src / "Sources/EidisMac/EidisWorkroomLive.swift").read_text()
        html = (src / "Resources/Art/EIDISRoom/eidis-room.html").read_text()
        self.assertIn('"live": livePayload(r, now: now)', room)
        self.assertIn('live["brief"] = brief(day: day)', live)
        self.assertIn('"rooms": roomsPayload(r)', room)
        self.assertIn('dashEl.classList.toggle("retrying", lv.tone === "retry")', html)

    def test_letter_and_ai_update_stream_through_wrapper(self):
        src = pathlib.Path(__file__).resolve().parents[1] / "macos/Sources/EidisMac"
        self.assertIn('env["LETTER_CLAUDE"] = EidisLive.wrapper.path', (src / "JarvisLetterDaily.swift").read_text())
        self.assertIn("p.executableURL = EidisLive.wrapper", (src / "JarvisAIUpdateDaily.swift").read_text())
        self.assertIn("--output-format stream-json --verbose", (src / "EidisLive.swift").read_text())
