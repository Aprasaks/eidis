"""2026-12-08 AI Update 작업대: 소식 하나 = 확인 한 번 = 사실 카드 하나 → 글 두 벌(dechive.dev · 레터). 승인 직전에서 멈춤."""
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
    os.environ["EIDIS_AIUPDATE_LAB"] = str(Path(tmp) / "lab")
    os.environ["EIDIS_COLLECTOR_HOME"] = str(Path(tmp) / "collector")
    os.environ["EIDIS_LETTER_WORK"] = str(Path(tmp) / "letter")
    spec = importlib.util.spec_from_file_location("aidesk", ROOT / "tools/aiupdate/desk.py")
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    m.OUT = io.StringIO()
    return m


def events(m):
    return [json.loads(l) for l in m.OUT.getvalue().splitlines()]


U = "https://help.openai.com/en/articles/6825453-chatgpt-release-notes"
CARD = {"reason": "날짜 없음", "checked": [U], "verdict": "confirmed", "note": "확인", "headline_fact": "GPT-6.2가 채팅 탭에",
        "announced": "2026-11-23", "scope": {"plans": ["Plus", "Pro"]},
        "facts": [{"text": "Plus 이상에 제공, 컨텍스트 256,000 토큰", "source": U}], "changes": {}, "unknowns": [],
        "sources": [{"url": U, "label": "OpenAI — 릴리스 노트", "official": True}]}


class Desk(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.m = load(self.tmp)
        inbox = Path(self.tmp) / "collector/inbox"
        inbox.mkdir(parents=True)
        (inbox / "ai_update.jsonl").write_text("\n".join(json.dumps(r, ensure_ascii=False) for r in [
            {"id": "c0", "title": "GPT-6.2, now in the chat tab", "url": U, "verdict": "pass", "note": "다시 찾아 확인"},
            {"id": "c1", "title": "반려", "url": "https://x", "verdict": "reject"},
            {"id": "c0", "title": "다른 날 같은 id", "url": "https://y", "verdict": "hold", "note": "날짜 없음"}]) + "\n")

    def test_pending_keys_by_url_and_title_not_id(self):
        todo, _ = self.m.pending(10)
        self.assertEqual([t["title"] for t in todo], ["GPT-6.2, now in the chat tab", "다른 날 같은 id"])

    def test_dup_is_recorded_not_written(self):
        self.m.ask = lambda p, tools=False, timeout=0: {"decision": "dup", "why": "이미 씀", "with": "GPT-6.2 출시", "title": "", "slug": ""}
        item = self.m.pending(10)[0][0]
        self.assertEqual(self.m.handle(item, [], dry=False, letter=True), "dup")
        self.assertFalse((Path(self.tmp) / "lab/runs").exists())
        self.assertEqual(self.m.pending(10)[0][0]["title"], "다른 날 같은 id")

    def test_unconfirmed_writes_nothing(self):
        def ask(p, tools=False, timeout=0):
            if tools:
                return {**CARD, "checked": [], "sources": []}
            return {"decision": "new", "why": "큰 소식", "title": "GPT-6.2", "slug": "gpt-6-2-chat-tab"}
        self.m.ask = ask
        self.m.run_writer = lambda *a: self.fail("확인 못 한 소식은 글을 쓰지 않는다")
        item = self.m.pending(10)[0][0]
        self.assertEqual(self.m.handle(item, [], dry=False, letter=True), "unconfirmed")
        self.assertFalse((Path(self.tmp) / "lab/runs").exists())
        rec = next((Path(self.tmp) / "lab/desk/unconfirmed").iterdir())
        self.assertEqual(json.loads((rec / "desk-meta.json").read_text())["state"], "확인 못 함")

    def test_card_keeps_only_opened_sources(self):
        c = self.m.normalize_card({**CARD, "facts": [{"text": "a", "source": "https://not-opened"}]})
        self.assertEqual(c["verdict"], "unconfirmed")
        self.assertEqual(self.m.normalize_card(dict(CARD))["verdict"], "confirmed")

    def test_dry_makes_fact_card(self):
        self.m.ask = lambda p, tools=False, timeout=0: dict(CARD) if tools else {"decision": "new", "why": "", "title": "GPT-6.2", "slug": "gpt-6-2-chat-tab"}
        item = self.m.pending(10)[0][0]
        self.assertEqual(self.m.handle(item, [], dry=True, letter=True), "dry")
        card = json.loads(next((Path(self.tmp) / "lab/runs").glob("*-gpt-6-2-chat-tab/facts.json")).read_text())
        self.assertEqual(card["announced"], "2026-11-23")
        self.assertIn("facts", [e["event"] for e in events(self.m)])

    def test_claims_must_come_from_card(self):
        card = self.m.normalize_card(dict(CARD))
        ok = '---\ntitle: "GPT-6.2"\n---\n2026년 11월 23일, 256,000 토큰. [원문](%s)' % U
        self.assertEqual(self.m.claims_problems("dechive", ok, card), [])
        bad = '---\ntitle: "GPT-6.2"\n---\n가격은 $40. [블로그](https://news.example/x)'
        probs = self.m.claims_problems("dechive", bad, card)
        self.assertTrue(any("'40'" in p for p in probs))
        self.assertTrue(any("출처가 아닌 링크" in p for p in probs))
        rec = '---\ntitle: "x"\n---\nDECHIVE 기록일: 2026년 12월 8일 낮 12:00 KST'
        self.assertEqual(self.m.claims_problems("dechive", rec, card, "2026-12-08"), [])
        img = "---\ntitle: \"x\"\n---\n![차트](assets/s/03-expert-tasks.webp)"
        self.assertEqual(self.m.claims_problems("레터", img, card, "2026-12-08"), [])

    def test_letter_format(self):
        d = Path(self.tmp) / "pkg/letter"
        (d / "assets/s").mkdir(parents=True)
        (d / "s.ko.md").write_text('---\ntitle: "제목"\nslug: s\ncategory: AI UPDATE\ncreated_at: 2026-12-08\ndescription: "요약"\n---\n# 제목\n써보니 좋다\n')
        probs = self.m.letter_problems(Path(self.tmp) / "pkg", "s")
        self.assertIn("레터: '## 출처' 없음", probs)
        self.assertIn("레터: 쓰지 않는 말 '써보니'", probs)
        self.assertIn("레터: images.json 없음", probs)

    def test_stops_before_publish(self):
        src = (ROOT / "tools/aiupdate/desk.py").read_text()
        self.assertIn('"--mode", mode]', src)
        self.assertIn('for mode in ("check", "stage")', src)
        for bad in ["publish-approved", "letter-drafts.mjs", "approved-editorial-articles", "letter-issues", "humanVerified"]:
            self.assertNotIn(bad, src)
        self.assertIn('"status": "pending"', src)
        self.assertIn("MAX_PER_RUN = 10", src)


class Wiring(unittest.TestCase):
    def test_collect_then_aiupdate_then_knowledge(self):
        col = (MAC / "JarvisCollector.swift").read_text()
        self.assertIn('EidisAIUpdateDesk.shared.start(reason: "after collect", then: knowledge)', col)
        self.assertIn("guard !running, !JarvisCollector.shared.running, !EidisAIUpdateDesk.shared.running", (MAC / "EidisKnowledgeDesk.swift").read_text())
        live = (MAC / "EidisStudioLive.swift").read_text()
        self.assertIn("EidisAIUpdateDesk.live(a.events, running: true", live)
        desk = (MAC / "EidisAIUpdateDesk.swift").read_text()
        self.assertIn('"Dechive.dev - AI Update"', desk)
        self.assertIn('["받기", "고르기", "직접 확인", "사실 카드", "그림 · 글 두 벌", "검사", "승인 대기"]', desk)
        self.assertIn("guard !EidisAIUpdateDesk.retiredBriefsWriter else { return }", (MAC / "JarvisAIUpdateDaily.swift").read_text())
        self.assertIn("aiupdate_desk.py", (ROOT / "macos/scripts/package-app.sh").read_text())


if __name__ == "__main__":
    unittest.main()
