"""2026-12-09: Knowledge 승인 탭 올리기 실패를 실패로 세고, 오류 한 줄·전문을 남기고 오류함·알림에 적는다."""
import importlib.util
import json
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("kdesk", ROOT / "tools/knowledge/desk.py")
desk = importlib.util.module_from_spec(spec)
spec.loader.exec_module(desk)

NODE_FAIL = """file:///x/jarvis-knowledge-import.mjs:14
  throw new Error(message);
        ^

Error: Category not unique or not found
    at fail (file:///x/jarvis-knowledge-import.mjs:14:9)
    at async asyncRunEntryPointWithESMLoader (node:internal/modules/run_main:101:5)

Node.js v24.7.0
    Error: Script exited with code: 1
"""


class StageErrorTests(unittest.TestCase):
    def test_error_line_is_the_reason_not_the_stack(self):
        self.assertEqual(desk.stage_error(NODE_FAIL), "Error: Category not unique or not found")

    def test_failed_stage_retries_once_and_keeps_log(self):
        with tempfile.TemporaryDirectory() as t:
            folder, site = Path(t) / "pkg", Path(t) / "site"
            folder.mkdir(); (site / "node_modules/.bin").mkdir(parents=True); (site / "scripts").mkdir()
            (site / "node_modules/.bin/sanity").write_text(""); (site / "scripts/jarvis-knowledge-import.mjs").write_text("")
            calls = []

            def run(*a, **k):
                calls.append(a)
                return subprocess.CompletedProcess(a, 1, "", NODE_FAIL)

            with mock.patch.object(desk, "SITE", site), mock.patch.object(desk, "NODE", Path("/bin/sh")), \
                 mock.patch.object(desk, "STAGE_RETRY_WAIT", 0), mock.patch.object(desk.subprocess, "run", run), \
                 mock.patch.object(desk, "say"):
                ok, why = desk.stage("k", folder)
            self.assertFalse(ok)
            self.assertEqual(len(calls), 2)
            self.assertIn("Category not unique", why)
            self.assertIn("2번째", (folder / "stage-error.log").read_text())



def make_pkg(root: Path, slug: str, **meta):
    d = root / ("2026-12-09-" + slug); d.mkdir(parents=True)
    (d / "job.json").write_text(json.dumps({"slug": slug, "title": slug + " 글"}))
    (d / "article.md").write_text('---\ntitle: "x"\nofficial_link_label: "아주 긴 이름"\n---\n본문\n')
    m = {"key": "c|" + slug, "state": "승인 대기", "phone": "승인 탭에 못 올림", "stage_attempts": 1}
    m.update(meta)
    (d / "meta.json").write_text(json.dumps(m, ensure_ascii=False))
    return d


class Lab:
    """오류함·알림을 임시 폴더로 돌리고 올리기·고치기를 흉내 낸다."""

    def __init__(self, root: Path, stage_results, fix_result=(False, "글로 고칠 문제가 아님"), now="2026-12-09T10:00:00+09:00"):
        self.root, self.stage_results, self.fix_result = root, list(stage_results), fix_result
        self.t = desk.dt.datetime.fromisoformat(now)
        self.calls, self.said = [], []

    def __enter__(self):
        eb = desk.box()

        def fake_stage(key, folder, tries=2):
            self.calls.append(("stage", folder.name))
            ok, why = self.stage_results.pop(0)
            if ok:
                (folder / "sanity-stage.json").write_text("{}")
            return ok, why

        def fake_fix(folder, why):
            self.calls.append(("fix", folder.name))
            return self.fix_result

        self.ps = [mock.patch.object(desk, "stage", fake_stage), mock.patch.object(desk, "fix", fake_fix),
                   mock.patch.object(desk, "now", lambda: self.t), mock.patch.object(eb, "now", lambda: self.t),
                   mock.patch.object(eb, "PATH", self.root / "errors.json"), mock.patch.object(desk, "DESK", self.root / "desk"),
                   mock.patch.object(desk, "notice", lambda text, key: self.said.append(text)),
                   mock.patch.object(desk, "say", lambda **k: None)]
        for p in self.ps:
            p.start()
        self.box = eb
        return self

    def __exit__(self, *a):
        for p in self.ps:
            p.stop()

    def item(self, slug):
        return self.box.get("Knowledge", slug)


class LadderTests(unittest.TestCase):
    """2026-12-09 DECHIVE "어떻게 관리하는 게 나아" → 오류함 하나 + 같은 사다리"""

    def test_transient_error_is_scheduled_not_fixed(self):
        with tempfile.TemporaryDirectory() as t:
            root = Path(t); d = make_pkg(root, "net")
            with Lab(root, []) as lab:
                self.assertFalse(desk.ladder(d, json.loads((d / "meta.json").read_text()), "Error: fetch failed ECONNRESET"))
                it = lab.item("net")
            self.assertEqual(it["kind"], "transient"); self.assertEqual(it["state"], "retrying")
            self.assertEqual(it["next"], "2026-12-09T10:10:00+09:00")
            self.assertNotIn(("fix", d.name), lab.calls); self.assertEqual(lab.said, [])

    def test_content_error_is_fixed_and_uploaded_then_resolved(self):
        with tempfile.TemporaryDirectory() as t:
            root = Path(t); d = make_pkg(root, "label")
            with Lab(root, [(True, "")], fix_result=(True, "공식 링크 이름을 60자 안으로 줄임")) as lab:
                self.assertTrue(desk.ladder(d, json.loads((d / "meta.json").read_text()), "Error: Invalid official_link_label"))
                it = lab.item("label")
            self.assertEqual(it["state"], "resolved")
            self.assertIn("고쳐서 올림 · 공식 링크 이름을 60자 안으로 줄임", it["history"][-1]["text"])
            self.assertEqual([h["ev"] for h in it["history"]], ["실패", "고치기", "고침", "해결"])
            self.assertEqual(json.loads((d / "meta.json").read_text())["phone"], "승인 탭에 올림")
            self.assertEqual(lab.said, [])

    def test_unfixable_content_error_goes_straight_to_dechive(self):
        with tempfile.TemporaryDirectory() as t:
            root = Path(t); d = make_pkg(root, "dup")
            with Lab(root, []) as lab:
                desk.ladder(d, json.loads((d / "meta.json").read_text()), "Error: Existing Knowledge slug/ID; no overwrite performed")
                it = lab.item("dup")
            self.assertEqual(it["state"], "escalated")
            self.assertEqual(len(lab.said), 1); self.assertIn("폰 승인 탭 오류 칸", lab.said[0])

    def test_transient_gives_up_after_backoff(self):
        with tempfile.TemporaryDirectory() as t:
            root = Path(t); d = make_pkg(root, "net")
            with Lab(root, []) as lab:
                for _ in range(len(desk.RESTAGE_BACKOFF) + 1):
                    desk.ladder(d, json.loads((d / "meta.json").read_text()), "Error: 503 Service Unavailable")
                it = lab.item("net")
            self.assertEqual(it["state"], "escalated"); self.assertEqual(len(lab.said), 1)

    def test_failed_fix_tries_are_capped_at_three_a_day(self):
        # 2026-12-09: 못 고친 시도는 하루 기회를 다 쓰지 않는다 → 하루 3번까지
        with tempfile.TemporaryDirectory() as t:
            root = Path(t); d = make_pkg(root, "c")
            with Lab(root, []) as lab:
                for _ in range(5):
                    desk.ladder(d, json.loads((d / "meta.json").read_text()), "Error: Invalid thing")
                    desk.box().update("Knowledge", "c", "다시", "x", state="fixing")
            self.assertEqual(sum(c[0] == "fix" for c in lab.calls), 3)

    def test_successful_fix_counts_once_a_day(self):
        with tempfile.TemporaryDirectory() as t:
            root = Path(t); d = make_pkg(root, "c")
            with Lab(root, [(False, "Error: Invalid thing")], fix_result=(True, "고침")) as lab:   # 고쳐도 올리기는 실패
                for _ in range(3):
                    desk.ladder(d, json.loads((d / "meta.json").read_text()), "Error: Invalid thing")
                    desk.box().update("Knowledge", "c", "다시", "x", state="fixing")
            self.assertEqual(sum(c[0] == "fix" for c in lab.calls), 1)

    def test_bug_error_does_not_use_up_the_day(self):
        # 오늘 실제로 있었던 일: 작업대 버그(글로 못 고침) 뒤에 진짜 키워드 오류 → 그래도 고쳐 본다
        with tempfile.TemporaryDirectory() as t:
            root = Path(t); d = make_pkg(root, "c")
            with Lab(root, []) as lab:
                desk.ladder(d, json.loads((d / "meta.json").read_text()), "Error: Desk package is not waiting for approval")
                lab.fix_result, lab.stage_results = (True, "키워드 줄임"), [(True, "")]
                desk.ladder(d, json.loads((d / "meta.json").read_text()), "Error: Invalid keyword")
            self.assertEqual(sum(c[0] == "fix" for c in lab.calls), 2)


class RestageLoopTests(unittest.TestCase):
    def test_only_due_packages_are_retried_and_success_resolves(self):
        with tempfile.TemporaryDirectory() as t:
            root = Path(t)
            make_pkg(root, "due", stage_next="2026-12-09T09:50:00+09:00")
            make_pkg(root, "later", stage_next="2026-12-09T10:30:00+09:00")
            with Lab(root, [(True, "")]) as lab:
                lab.box.fail("Knowledge", "due", "Error: fetch failed")
                res = desk.restage(None, root)
                it = lab.item("due")
            self.assertEqual(res["ok"], ["due"]); self.assertEqual(res["wait"], 1)
            self.assertEqual(it["state"], "resolved"); self.assertIn("자동", it["history"][-1]["text"])

    def test_phone_button_forces_one_slug_now(self):
        with tempfile.TemporaryDirectory() as t:
            root = Path(t)
            make_pkg(root, "a", stage_next="2026-12-09T11:00:00+09:00")
            make_pkg(root, "b", stage_next="2026-12-09T11:00:00+09:00")
            with Lab(root, [(True, "")]) as lab:
                res = desk.restage("b", root)
            self.assertEqual(res["ok"], ["b"]); self.assertEqual(lab.calls, [("stage", "2026-12-09-b")])

    def test_daily_summary_once_after_8(self):
        with tempfile.TemporaryDirectory() as t:
            root = Path(t)
            with Lab(root, [], now="2026-12-09T08:05:00+09:00") as lab:
                with mock.patch.object(lab.box, "now", lambda: desk.dt.datetime.fromisoformat("2026-12-08T01:00:00+09:00")):
                    lab.box.fail("Knowledge", "y", "Error: fetch failed"); lab.box.resolve("Knowledge", "y", "됨")
                desk.daily_summary(); desk.daily_summary()
            self.assertEqual(len(lab.said), 1); self.assertIn("혼자 해결 1건", lab.said[0])


if __name__ == "__main__":
    unittest.main()


class StageOrderTests(unittest.TestCase):
    """2026-12-09: 가져오기 스크립트는 디스크의 meta.json이 '승인 대기'여야 받는다.
    올리기(stage) 전에 write_meta가 먼저 와야 한다 — 거꾸로면 매번 "Desk package is not waiting for approval"."""

    def test_meta_is_written_before_stage(self):
        src = (Path(__file__).resolve().parents[1] / "tools/knowledge/desk.py").read_text(encoding="utf-8")
        body = src[src.index("def handle("):]
        body = body[:body.index("\ndef ", 10)]
        i_stage = body.index("staged, why = stage(key, folder)")
        i_write = body.rindex("write_meta(folder, meta)", 0, i_stage)
        i_state = body.rindex('meta.update(state="승인 대기"', 0, i_stage)
        self.assertLess(i_state, i_write)
        self.assertLess(i_write, i_stage)


class SwiftCacheTests(unittest.TestCase):
    """2026-12-09: Codex 안전 구역은 ~/.cache/clang/ModuleCache 쓰기를 막는다 → swift 그림이 매번 처음엔 실패.
    캐시를 묶음 안(.eidis/swift-cache)으로 알려 주고, 끝나면 지운다."""

    def test_cache_is_inside_package_and_cleared(self):
        with tempfile.TemporaryDirectory() as t:
            folder = Path(t) / "pkg"
            folder.mkdir()
            env = desk.codex_swift_env(folder)
            cache = Path(env["CLANG_MODULE_CACHE_PATH"])
            self.assertTrue(cache.is_dir())
            self.assertEqual(cache.relative_to(folder).parts[0], ".eidis")
            desk.clear_swift_cache(folder)
            self.assertFalse(cache.exists())

    def test_run_codex_passes_the_cache(self):
        src = (Path(__file__).resolve().parents[1] / "tools/knowledge/desk.py").read_text(encoding="utf-8")
        body = src[src.index("def run_codex("):]
        body = body[:body.index("\ndef ", 10)]
        self.assertIn("env.update(codex_swift_env(folder))", body)
        self.assertIn("clear_swift_cache(folder)", body)
