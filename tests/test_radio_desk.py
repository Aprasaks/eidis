import json
from pathlib import Path
import tempfile
import time
import unittest

from jarvis import notices, radio


SNAP = {"videos": [
    {"id": "a", "title": "ChatGPT 내 정보 | DECHIVE AI RADIO EP.020", "privacy": "public", "short": False,
     "published_at": "2026-11-01T00:00:00Z", "views": 1000},
    {"id": "b", "title": "토큰이란 | AI 라디오 EP.038", "privacy": "public", "short": False,
     "published_at": "2026-12-01T00:00:00Z", "views": 20},
    {"id": "c", "title": "쇼츠 EP.038 | AI 라디오", "privacy": "public", "short": True, "published_at": "2026-12-01T00:00:00Z"},
    {"id": "d", "title": "버핏 추모", "privacy": "public", "short": False, "published_at": "2026-12-01T00:00:00Z"},
]}


class FakeCollector:
    def latest(self):
        return SNAP


class FakeClaude:
    def __init__(self, answers):
        self.answers, self.prompts = list(answers), []

    def _ask_claude(self, prompt, chrome=False, timeout=None):
        self.prompts.append(prompt)
        return self.answers.pop(0)


def wait(desk, flag):
    for _ in range(200):
        if not getattr(desk, flag):
            return
        time.sleep(0.01)


class RadioDeskTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        # 말 걸기 소식은 진짜 ~/.jarvis-lab/notices.jsonl이 아니라 임시 폴더에 (진짜 파일에 쓰면 이디스가 소리 내어 말한다)
        self._notices = notices.PATH
        notices.PATH = self.tmp / "notices.jsonl"
        self.addCleanup(setattr, notices, "PATH", self._notices)
        self.studio = self.tmp / "studio"
        (self.studio / "work_ep038").mkdir(parents=True)
        (self.studio / "DECHIVE_AI_RADIO_EP038.mp4").write_bytes(b"")
        (self.studio / "work_ep039").mkdir()          # 만드는 중인 폴더는 회차로 세지 않는다
        (self.studio / "work_ep038" / "script.txt").write_text("지난 대본\n" * 300, encoding="utf-8")

    def desk(self, answers):
        return radio.RadioDesk(FakeClaude(answers), FakeCollector(), root=self.tmp / "radio", studio=self.studio)

    def test_episodes_only_public_longform_radio(self):
        eps = radio.radio_episodes(SNAP)
        self.assertEqual([e["ep"] for e in eps], [20, 38])
        self.assertEqual(radio.next_episode(eps, self.studio), 39)

    def test_idea_bank(self):
        d = self.desk([])
        item = d.add_idea("  편의점에서   키오스크가  말을 걸었다 ", "phone")
        self.assertEqual(item["text"], "편의점에서 키오스크가 말을 걸었다")
        self.assertEqual(item["source"], "phone")
        self.assertEqual(d.status()["idea_count"], 1)
        with self.assertRaises(ValueError):
            d.add_idea(" ")

    def test_board_lines_sync_in_order(self):
        desk = self.desk([])
        voice = desk.add_idea("편의점 키오스크가 먼저 말을 걸었다")
        desk.sync_board(["다음 영상: 로컬 AI 비서", "", "  제목 후보 3개  ", "x", "다음 영상: 로컬 AI 비서"])
        board = [i for i in desk.ideas() if i["source"] == "board"]
        self.assertEqual([i["text"] for i in board], ["다음 영상: 로컬 AI 비서", "제목 후보 3개"])
        first_id = board[0]["id"]
        # 칠판에서 줄 순서를 바꾸고 하나 지우면 창고도 그대로 따라간다 (음성 메모는 남는다)
        desk.sync_board(["썸네일 다시", "다음 영상: 로컬 AI 비서"])
        items = desk.ideas()
        self.assertEqual(items[0]["id"], voice["id"])
        self.assertEqual([i["text"] for i in items if i["source"] == "board"], ["썸네일 다시", "다음 영상: 로컬 AI 비서"])
        self.assertEqual(next(i for i in items if i["text"] == "다음 영상: 로컬 AI 비서")["id"], first_id)
        # 이미 쓰인 칠판 메모는 칠판에서 지워도 남는다
        desk._mark_idea(first_id, "used")
        desk.sync_board([])
        self.assertEqual([i["id"] for i in desk.ideas() if i["source"] == "board"], [first_id])
        with self.assertRaises(ValueError):
            desk.sync_board("한 줄")

    def test_recommend_memo_first_and_drops_unknown_memo_ids(self):
        d = self.desk([])
        memo = d.add_idea("키오스크가 말을 걸었다")
        answer = json.dumps({"picks": [
            {"title": "키오스크 AI", "hook": "키오스크가 먼저 말을 걸면?", "source": "memo", "memo_id": memo["id"]},
            {"title": "ChatGPT 기록", "hook": "?", "source": "letter", "memo_id": "zzz"},
            {"title": "", "hook": "빈 제목은 버림"},
        ]})
        d.proposer.answers = [answer]
        day = d.recommend()
        self.assertEqual([p["title"] for p in day["picks"]], ["키오스크 AI", "ChatGPT 기록"])
        self.assertIsNone(day["picks"][1]["memo_id"])
        self.assertEqual(day["ep"], 39)
        self.assertIn("키오스크가 말을 걸었다", d.proposer.prompts[0])
        self.assertEqual(d.status()["picks"]["picks"][0]["title"], "키오스크 AI")

    def test_choose_writes_draft_and_marks_memo_used(self):
        d = self.desk([])
        memo = d.add_idea("키오스크가 말을 걸었다")
        d.proposer.answers = [json.dumps({"picks": [{"title": "키오스크 AI", "memo_id": memo["id"]}]}),
                              "첫 문장\n" * 400]
        d.recommend()
        with self.assertRaises(ValueError):
            d.choose(5)
        self.assertTrue(d.choose(0))
        wait(d, "drafting")
        day = d.status()["picks"]
        path = Path(day["draft"]["path"])
        self.assertTrue(path.exists())
        self.assertTrue(path.name.startswith("EP039-"))
        self.assertEqual(day["chosen"], 0)
        self.assertEqual(d.status()["idea_count"], 0)
        self.assertIn("실제로 겪은 일", d.proposer.prompts[1])

    def test_draft_without_memo_forbids_invented_anecdote(self):
        prompt = radio.build_draft_prompt({"title": "토큰"}, None, ["가" * 2900], 39)
        self.assertIn("지어내지 않는다", prompt)
        self.assertIn("15초 안", prompt)
        self.assertIn("[확인 필요]", prompt)
        self.assertIn("2,175~3,045자", prompt)

    def test_draft_gets_source_article_body(self):
        art = self.tmp / "a.ko.md"
        art.write_text('---\ntitle: "Dots 확대"\n---\n본문 사실\n![사진](x.webp)\n*캡션*\n', encoding="utf-8")
        letters = [{"date": "2026-12-03", "title": "Dots 확대", "description": "", "path": str(art)}]
        text = radio.source_text({"from": "Dots 확대"}, letters)
        self.assertIn("본문 사실", text)
        self.assertNotIn("사진", text)
        self.assertIn("근거 기사", radio.build_draft_prompt({"title": "x"}, None, [], 39, text))
        self.assertIsNone(radio.source_text({"from": "다른 글"}, letters))

    def test_short_draft_is_an_error_not_a_file(self):
        d = self.desk([json.dumps({"picks": [{"title": "x"}]}), "짧음"])
        d.recommend()
        d.choose(0)
        wait(d, "drafting")
        self.assertIsNone(d.status()["picks"]["draft"])
        self.assertIn("짧게", d.status()["state"]["drafting_error"])


ROOT = Path(__file__).resolve().parents[1]


class RadioBoardWiringTest(unittest.TestCase):
    def test_server_routes_and_voice_paths(self):
        server = (ROOT / "jarvis/server.py").read_text(encoding="utf-8")
        for route in ("/api/radio/idea", "/api/radio/recommend", "/api/radio/choose", '"/api/radio"'):
            self.assertIn(route, server)
        self.assertIn("self.server.youtube_night.start()", server)   # 2026-12-04: 추천은 밤 사슬 ⑤에서 (radio.tick 자동 실행 없음)
        self.assertNotIn("self.radio.tick()", server)
        conv = (ROOT / "macos/Sources/EidisMac/JarvisOverlayConversation.swift").read_text(encoding="utf-8")
        self.assertIn("JarvisRadioIntent.memo(in: prompt)", conv)        # 어디서든 라디오 메모
        self.assertIn("projectBoard.project == .radio && JarvisRadioIntent.parse", conv)   # 라우터가 바꾸지 않게
        phone = (ROOT / "macos/Sources/EidisMac/JarvisPhoneChat.swift").read_text(encoding="utf-8")
        self.assertIn('addIdea(memo, source: "phone")', phone)
        html = (ROOT / "macos/Resources/Art/EIDISRoom/eidis-room.html").read_text(encoding="utf-8")
        self.assertIn('d.kind === "radio"', html)
        self.assertIn("function renderRadioDash", html)


if __name__ == "__main__":
    unittest.main()
