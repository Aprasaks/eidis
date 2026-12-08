"""2026-12-08 Knowledge 작업대: 569 목록 폐기 · 공개된 글과 겹침만 판단 · 확인 필요는 이유와 확인 결과 · 승인 직전에서 멈춤."""
import importlib.util
import io
import json
import os
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MAC = ROOT / "macos/Sources/EidisMac"


def load(tmp):
    os.environ["EIDIS_KNOWLEDGE_DESK"] = str(Path(tmp) / "desk")
    os.environ["EIDIS_COLLECTOR_HOME"] = str(Path(tmp) / "collector")
    spec = importlib.util.spec_from_file_location("desk", ROOT / "tools/knowledge/desk.py")
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    m.OUT = io.StringIO()
    return m


def events(m):
    return [json.loads(l) for l in m.OUT.getvalue().splitlines()]


PUB = [{"title": "AI 에이전트란?", "slug": "what-is-ai-agent", "category": "01 AI의 큰 그림", "summary": ""}]


class KnowledgeDesk(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.m = load(self.tmp)
        inbox = Path(self.tmp) / "collector/inbox"
        inbox.mkdir(parents=True)
        (inbox / "ai_update.jsonl").write_text("\n".join(json.dumps(r, ensure_ascii=False) for r in [
            {"id": "c1", "note": "하루치 모음 기사라 원래 출처를 모른다.", "verdict": "hold"},
            {"id": "c2", "note": "공식 블로그", "verdict": "pass"}]) + "\n")
        (inbox / "knowledge.jsonl").write_text("\n".join(json.dumps(r, ensure_ascii=False) for r in [
            {"from": "c1", "title": "모음 기사", "url": "https://x", "knowledge": "AI 에이전트", "verdict": "hold"},
            {"from": "c2", "title": "공식 글", "url": "https://y", "knowledge": "오디오 인코더", "verdict": "pass"},
            {"from": "c3", "title": "반려", "url": "https://z", "knowledge": "무언가", "verdict": "reject"}]) + "\n")

    def test_pending_skips_reject_and_carries_hold_reason(self):
        todo, skipped = self.m.pending(10)
        self.assertEqual([t["knowledge"] for t in todo], ["AI 에이전트", "오디오 인코더"])
        self.assertEqual(todo[0]["parent_note"], "하루치 모음 기사라 원래 출처를 모른다.")
        self.m.remember(todo[0]["key"], state="겹침")
        self.assertEqual([t["knowledge"] for t in self.m.pending(10)[0]], ["오디오 인코더"])
        self.assertEqual(self.m.pending(1)[1], 0)

    def test_overlap_is_recorded_not_written(self):
        self.m.ask = lambda p, tools=False, timeout=0: {"overlap": True, "with_slug": "what-is-ai-agent", "worth": True, "why": "같은 질문", "title": "", "slug": "", "category": ""}
        item = self.m.pending(10)[0][0]
        self.assertEqual(self.m.handle(item, PUB, ["01 AI의 큰 그림"], dry=False), "overlap")
        ov = [e for e in events(self.m) if e["event"] == "overlap"][0]
        self.assertFalse(ov["new"])
        self.assertEqual(ov["with"]["slug"], "what-is-ai-agent")
        self.assertFalse((Path(self.tmp) / "desk/packages").exists())

    def test_hold_unconfirmed_goes_to_approval_with_reason_only(self):
        def ask(p, tools=False, timeout=0):
            if tools:
                return {"reason": "모음 기사라 원래 출처를 모름", "checked": [{"url": "https://official", "what": "찾지 못함"}], "result": "unconfirmed", "note": "공식 자료 없음"}
            return {"overlap": False, "worth": True, "why": "새 개념", "title": "AI 에이전트 작동 원리", "slug": "how-ai-agents-work", "category": "01 AI의 큰 그림"}
        self.m.ask = ask
        self.m.run_codex = lambda *a: self.fail("확인 못 한 건 글을 쓰지 않는다")
        item = self.m.pending(10)[0][0]
        self.assertEqual(self.m.handle(item, PUB, ["01 AI의 큰 그림"], dry=False), "unconfirmed")
        pkg = next((Path(self.tmp) / "desk/packages").iterdir())
        meta = json.loads((pkg / "meta.json").read_text())
        self.assertEqual(meta["state"], "승인 대기 · 확인 못 함")
        self.assertEqual(meta["verify"]["reason"], "모음 기사라 원래 출처를 모름")
        self.assertEqual(meta["source"]["note"], "하루치 모음 기사라 원래 출처를 모른다.")
        self.assertFalse((pkg / "article.md").exists())

    def test_verify_without_opened_links_is_unconfirmed(self):
        self.m.ask = lambda p, tools=False, timeout=0: {"reason": "r", "checked": [], "result": "confirmed", "note": ""}
        self.assertEqual(self.m.verify({"knowledge": "x"})["result"], "unconfirmed")

    def test_codex_lines_are_real_events_only(self):
        self.assertEqual(self.m.codex_line('{"type":"item.started","item":{"type":"command_execution","command":"swift draw.swift"}}'), ("cmd", "$ swift draw.swift"))
        self.assertEqual(self.m.codex_line('{"type":"item.completed","item":{"type":"web_search","query":"audio encoder"}}'), ("info", "검색 · audio encoder"))
        self.assertIsNone(self.m.codex_line('{"type":"turn.started"}'))
        self.assertEqual(self.m.codex_line('{"type":"error","message":"403 Forbidden"}')[0], "fail")

    def test_no_sanity_or_site_writes(self):
        src = (ROOT / "tools/knowledge/desk.py").read_text()
        # 2026-12-08: 승인 탭에 비공개 검토 초안으로 올리기(stage)까지만. 공개(publish)는 아이폰 승인만.
        for bad in ["publish-approved", "--mode\", \"publish", "git push", "humanVerified=true"]:
            self.assertNotIn(bad, src)
        self.assertIn('"--mode", "stage"', src)
        self.assertIn("MAX_PER_RUN = 10", src)


class NoRepeat(unittest.TestCase):
    """2026-12-08 첫 실행 실패가 다시 나오지 않게"""
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        spec = importlib.util.spec_from_file_location("lc", ROOT / "tools/knowledge/layout_check.py")
        self.lc = importlib.util.module_from_spec(spec); spec.loader.exec_module(self.lc)
        import struct, zlib
        png = b"\x89PNG\r\n\x1a\n" + struct.pack(">I", 13) + b"IHDR" + struct.pack(">II", 1672, 941) + b"\x08\x02\x00\x00\x00" + b"\x00" * 4
        (self.tmp / "body-01.png").write_bytes(png)

    def layout(self, **m):
        (self.tmp / "body-01.layout.json").write_text(json.dumps({"canvas": {"w": 1672, "h": 941}, **m}))
        return self.lc.check(self.tmp)

    def test_arrow_into_container_is_fine(self):
        boxes = [{"id": "outer", "x": 400, "y": 100, "w": 1100, "h": 700}, {"id": "inner", "x": 450, "y": 200, "w": 300, "h": 200},
                 {"id": "left", "x": 60, "y": 250, "w": 250, "h": 150}, {"id": "right", "x": 1100, "y": 200, "w": 300, "h": 200}]
        texts = [{"id": "t", "text": "AI 안전", "x": 430, "y": 120, "w": 120, "h": 40}]
        lines = [{"id": "a", "points": [[310, 320], [450, 320]], "from": "left", "to": "inner"},
                 {"id": "b", "points": [[750, 300], [1100, 300]], "from": "inner", "to": "right"}]
        self.assertEqual(self.layout(boxes=boxes, texts=texts, lines=lines), [])

    def test_mark_over_text_fails(self):
        boxes = [{"id": "b", "x": 100, "y": 100, "w": 600, "h": 400}]
        texts = [{"id": "t", "text": "재생 가능한 소리", "x": 200, "y": 300, "w": 300, "h": 40, "box": "b"}]
        found = self.layout(boxes=boxes, texts=texts, lines=[], marks=[{"id": "wave", "x": 180, "y": 310, "w": 340, "h": 30}])
        self.assertTrue(any("장식 'wave'" in f for f in found))

    def test_clipping_code_is_caught(self):
        m = load(tempfile.mkdtemp())
        (self.tmp / "draw.swift").write_text("style.lineBreakMode = .byClipping")
        self.assertEqual(m.clipped_sources(self.tmp), ["draw.swift"])
        self.assertTrue("글자를 잘라 그리는 코드".startswith(m.BODY_ONLY))

    def test_producer_gets_checker_and_rules(self):
        src = (ROOT / "tools/knowledge/desk.py").read_text()
        self.assertIn("python3 reference/layout_check.py .", src)
        self.assertIn("def repair_body", src)
        self.assertIn("article.md, cover.png, cover-text.json, job.json은 절대 바꾸지 않는다", src)
        rules = (ROOT / "docs/knowledge/KNOWLEDGE_BODY_IMAGE_RULES_GENERAL.md").read_text()
        self.assertIn("## 6. 재발 방지 규칙", rules)


class Wiring(unittest.TestCase):
    def test_569_list_retired(self):
        self.assertFalse((ROOT / "docs/knowledge/knowledge-catalog.json").exists())
        chain = (MAC / "EidisNightChain.swift").read_text()
        self.assertEqual(chain.count("if EidisKnowledgeDesk.retiredNightWriting { return true }"), 2)
        self.assertIn("guard !EidisKnowledgeDesk.retiredNightWriting else { return }", (MAC / "JarvisAgentTerminalBay.swift").read_text())
        self.assertIn("guard !EidisKnowledgeDesk.retiredNightWriting else { return }", (MAC / "JarvisKnowledgeStats.swift").read_text())

    def test_desk_runs_after_collect_and_shows_in_studio(self):
        self.assertIn('EidisKnowledgeDesk.shared.start(reason: "after collect")', (MAC / "JarvisCollector.swift").read_text())
        live = (MAC / "EidisStudioLive.swift").read_text()
        self.assertIn("EidisKnowledgeDesk.live(k.events, running: true", live)
        desk = (MAC / "EidisKnowledgeDesk.swift").read_text()
        self.assertIn('"Dechive.dev - Knowledge"', desk)
        self.assertIn('["받기", "겹침 판단", "직접 확인", "원고 · 그림", "마무리 검사", "승인 대기"]', desk)
        self.assertIn('knowledge_desk.py', (ROOT / "macos/scripts/package-app.sh").read_text())


if __name__ == "__main__":
    unittest.main()
