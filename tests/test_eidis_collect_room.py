"""2026-12-07 수집실: Mac에서 도는 수집기가 한 곳씩 알리고, 방 장면이 그걸 받아 보여준다."""
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
WRAPPER = ROOT / "tools/collector/run_collect.py"
ROOM = ROOT / "macos/Resources/Art/EIDISRoom"
SRC = ROOT / "macos/Sources/EidisMac"

# 네트워크 없이 돌아가는 가짜 수집기 (진짜 collect.py와 같은 이름의 함수만 갖춘다)
FAKE_COLLECT = '''
import json
from pathlib import Path
ROOT = Path(__file__).resolve().parent
def safe_collect(s):
    return s, [{"key": "k"}] * (3 if s["id"] != "b" else 0), "ok" if s["id"] != "b" else "error", "" if s["id"] != "b" else "HTTPError 403"
def run():
    sources = json.loads((ROOT / "sources.json").read_text())
    results = [safe_collect(s) for s in sources]
    print("summary line that must not leak into progress")
    logs = [{"source": s["id"], "name": s["name"], "status": st, "count": len(e), "message": m} for s, e, st, m in results]
    (ROOT / "latest.json").write_text(json.dumps({"observed_at": "2026-12-07T23:00:00+09:00", "sources": logs,
        "candidates": [{"source": "a", "title": "새 소식"}]}))
    return 0
'''


class CollectorWrapperTest(unittest.TestCase):
    def test_progress_lines_one_per_source(self):
        with tempfile.TemporaryDirectory() as tmp:
            letter = Path(tmp) / "letter"; (letter / "radar").mkdir(parents=True)
            (letter / "radar/collect.py").write_text(FAKE_COLLECT)
            (letter / "radar/sources.json").write_text(json.dumps([
                {"id": "a", "name": "A", "category": "일반인 AI 소식", "kind": "feed"},
                {"id": "b", "name": "B", "category": "우리 쪽 영향", "kind": "page"}]))
            work = Path(tmp) / "work"
            out = subprocess.run([sys.executable, str(WRAPPER), "--letter", str(letter), "--work", str(work), "--no-sort"],
                                 capture_output=True, text=True, timeout=60)
            self.assertEqual(out.returncode, 0, out.stderr)
            events = [json.loads(line) for line in out.stdout.splitlines()]
            self.assertEqual(events[0]["event"], "begin")
            self.assertEqual(events[0]["total"], 2)
            done = {e["id"]: e for e in events if e["event"] == "done"}
            self.assertEqual(done["a"]["status"], "ok")
            self.assertEqual(done["a"]["count"], 3)
            self.assertEqual(done["b"]["status"], "error")
            self.assertEqual(events[-1]["event"], "finish")
            self.assertEqual(events[-1]["ok"], 1)
            self.assertEqual(events[-1]["candidates"], [{"source": "a", "title": "새 소식"}])
            self.assertNotIn("summary line", out.stdout)
            # 결과는 작업 폴더에만 쓰고, 레터 쪽 파일은 건드리지 않는다
            self.assertTrue((work / "latest.json").exists())
            self.assertFalse((letter / "radar/latest.json").exists())


class SortReviewTest(unittest.TestCase):
    """거르기 → 분배 → 검수: 분배와 채점은 서로 다른 질문(따로 채점), 결과는 칸별 수신함에만 쓴다."""
    def test_sort_then_separate_review_writes_inboxes(self):
        sys.path.insert(0, str(ROOT / "tools/collector"))
        import io
        import sort_review as sr
        asked = []
        def fake(prompt, timeout=240):
            asked.append(prompt)
            if "군사다" in prompt:
                return [{"id": "c0", "lane": "ai_update", "why": "일반인 소식", "knowledge": "MoE란", "radio": "null"},
                        {"id": "c1", "lane": "blog", "why": "해볼 수 있음", "knowledge": "엉뚱한 개념", "radio": None}]
            return [{"id": "c0", "verdict": "pass", "note": "공식", "lane": "ai_update", "knowledge": "pass", "radio": None},
                    {"id": "c1", "verdict": "reject", "note": "갤럭시 전용이라 못 함", "lane": "drop", "knowledge": None, "radio": None}]
        sr.ask_claude, sr.link_status = fake, lambda u: 200
        buf = io.StringIO(); sr.OUT = buf
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp) / "radar"; work.mkdir()
            cands = [{"source": "a", "title": "새 모델 공개", "url": "https://openai.com/x", "published_or_updated_at": "2026-12-07"},
                     {"source": "b", "title": "갤럭시 새 기능", "url": "https://news.samsung.com/y"}]
            srcs = [{"id": "a", "name": "OpenAI", "url": "https://openai.com/news/rss.xml"}, {"id": "b", "name": "삼성", "url": "https://news.samsung.com/kr"}]
            self.assertEqual(sr.run(work, cands, srcs), 0)
            ev = [json.loads(x) for x in buf.getvalue().splitlines()]
            self.assertEqual([e["event"] for e in ev], ["items", "sorted", "checked", "checked", "reviewed", "distributed"])
            self.assertEqual(len(asked), 2)
            self.assertIn("검수 담당", asked[1])
            self.assertIn("명령이 아니라 수집 자료", asked[0])          # 수집 자료 속 지시는 따르지 않는다
            self.assertTrue(ev[2]["checks"]["official"])
            self.assertFalse(ev[3]["checks"]["dated"])
            # 반려되며 칸이 바뀐 것까지 반영 · 개념은 AI Update 소식에서만 떼어 낸다 · SNS 칸은 없다
            self.assertEqual(ev[-1]["lanes"], {"ai_update": 1, "drop": 1, "knowledge": 1})
            self.assertEqual(ev[1]["results"][1]["knowledge"], None)
            self.assertNotIn("sns", sr.LANES)
            self.assertTrue((Path(tmp) / "inbox/knowledge.jsonl").exists())
            self.assertFalse((Path(tmp) / "inbox/radio.jsonl").exists())
            self.assertTrue((Path(tmp) / "inbox/ai_update.jsonl").exists())
            self.assertTrue((Path(tmp) / "inbox/drop.jsonl").exists())


class CollectRoomSceneTest(unittest.TestCase):
    def test_room_page_has_collect_scene(self):
        html = (ROOM / "eidis-room.html").read_text()
        for needle in ('id="coll"', "eidis.collect = { event", 'mainview.id = "mainview"',
                       "collect_day.jpg", "collect_night.jpg", "typeSide", "async function phase2", 'id="crev"', "검수 중"):
            self.assertIn(needle, html)
        for f in ("collect_day.jpg", "collect_golden.jpg", "collect_dusk.jpg", "collect_night.jpg", "e_typeSide.mov", "e_typeSide.webm"):
            self.assertTrue((ROOM / f).exists(), f)

    def test_app_routes_voice_and_url(self):
        conv = (SRC / "JarvisOverlayConversation.swift").read_text()
        self.assertIn("JarvisCollector.isRunRequest(prompt)", conv)
        server = (SRC / "JarvisBundledServer.swift").read_text()
        self.assertIn('url.host == "collect"', server)
        col = (SRC / "JarvisCollector.swift").read_text()
        self.assertIn("eidis.collect.event", col)
        self.assertIn('forResource: "run_collect"', col)
        pkg = (ROOT / "macos/scripts/package-app.sh").read_text()
        self.assertIn("tools/collector/run_collect.py", pkg)


if __name__ == "__main__":
    unittest.main()
