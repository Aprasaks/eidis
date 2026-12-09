"""AI Update 작업대 오류함 사다리 (2026-12-09 DECHIVE "전부 싹 고쳐").

올리기 실패: 일시적 → 나중에 그대로 다시 · 내용 → 고쳐서 바로 다시 · 그래도 안 되면 DECHIVE 몫.
진짜 Sanity·레터·claude -p는 부르지 않는다 (전부 가짜로 바꿔 끼운다)."""
from __future__ import annotations

import datetime as dt
import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def load():
    spec = importlib.util.spec_from_file_location("aiupdate_desk_test", ROOT / "tools/aiupdate/desk.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


class Lab:
    def __init__(self, stage_results, fix_ok=True):
        self.tmp = tempfile.TemporaryDirectory()
        base = Path(self.tmp.name)
        self.d = load()
        self.box = self.d.box()
        self.old_path = self.box.PATH
        self.box.PATH = base / "errors.json"
        self.d.RUNS = base / "runs"
        self.folder = self.d.RUNS / "2026-12-09-demo"
        self.folder.mkdir(parents=True)
        self.meta = {"key": "k", "title": "데모 글", "slug": "demo", "site": "올리기 실패"}
        self.d.write_meta(self.folder, self.meta)
        self.stage_results = list(stage_results)
        self.staged, self.fixed, self.spoken = [], [], []
        self.d.stage_again = self.fake_stage
        self.d.fix_part = lambda folder, meta, part, why: (self.fixed.append(part) or (fix_ok, "고침 메모" if fix_ok else "못 고침"))
        self.d.notice = lambda text, key: self.spoken.append(text)

    def fake_stage(self, folder, meta, part):
        self.staged.append(part)
        return self.stage_results.pop(0) if self.stage_results else (False, "Error: 또 실패")

    def item(self, part="site"):
        return self.box.get("AI Update", "demo:" + part)

    def close(self):
        self.box.PATH = self.old_path
        self.tmp.cleanup()


class AIUpdateLadderTests(unittest.TestCase):
    def setUp(self):
        self.lab = None

    def tearDown(self):
        if self.lab:
            self.lab.close()

    def test_content_error_is_fixed_and_restaged(self):
        self.lab = lab = Lab([(True, "")])
        ok = lab.d.ladder(lab.folder, lab.meta, "site", "Error: Invalid slug")
        self.assertTrue(ok)
        self.assertEqual(lab.fixed, ["site"])
        self.assertEqual(lab.item()["state"], "resolved")
        self.assertEqual(json.loads((lab.folder / "desk-meta.json").read_text())["site"], "승인 탭에 올림")
        self.assertEqual(lab.spoken, [])

    def test_transient_error_waits_without_fixing(self):
        self.lab = lab = Lab([])
        ok = lab.d.ladder(lab.folder, lab.meta, "letter", "Error: fetch failed ECONNRESET")
        self.assertFalse(ok)
        self.assertEqual(lab.fixed, [])
        it = lab.item("letter")
        self.assertEqual(it["state"], "retrying")
        meta = json.loads((lab.folder / "desk-meta.json").read_text())
        self.assertTrue(meta["letter_next"])
        self.assertEqual(lab.spoken, [])

    def test_unfixable_content_error_escalates_and_speaks(self):
        self.lab = lab = Lab([], fix_ok=False)
        ok = lab.d.ladder(lab.folder, lab.meta, "site", "Error: Unexpected cover")
        self.assertFalse(ok)
        self.assertEqual(lab.item()["state"], "escalated")
        self.assertEqual(len(lab.spoken), 1)
        self.assertIn("오류함", lab.spoken[0])

    def test_restage_due_item_resolves(self):
        self.lab = lab = Lab([(True, "")])
        past = (lab.box.now() - dt.timedelta(minutes=1)).isoformat(timespec="seconds")
        lab.meta.update(site_next=past)
        lab.d.write_meta(lab.folder, lab.meta)
        lab.box.fail("AI Update", "demo:site", "Error: socket hang up", title="데모 글 · dechive.dev")
        res = lab.d.restage()
        self.assertEqual(res["ok"], ["demo:site"])
        self.assertEqual(lab.item()["state"], "resolved")

    def test_restage_skips_not_yet_due(self):
        self.lab = lab = Lab([(True, "")])
        later = (lab.box.now() + dt.timedelta(hours=1)).isoformat(timespec="seconds")
        lab.meta.update(site_next=later)
        lab.d.write_meta(lab.folder, lab.meta)
        res = lab.d.restage()
        self.assertEqual(res, {"ok": [], "fail": [], "wait": 1})
        self.assertEqual(lab.staged, [])

    def test_phone_button_forces_now(self):
        self.lab = lab = Lab([(True, "")])
        res = lab.d.restage(force="demo")
        self.assertEqual(res["ok"], ["demo:site"])

    def test_give_up_goes_straight_to_dechive(self):
        self.lab = lab = Lab([])
        lab.d.give_up("demo:write", "데모 글", lab.folder, "글쓰기가 끝나지 못함 · update.md 없음")
        self.assertEqual(lab.item("write")["state"], "escalated")
        self.assertEqual(len(lab.spoken), 1)


class AreaTests(unittest.TestCase):
    def test_area_names_match_mac(self):
        box = load().box()
        self.assertEqual(box.area_of("위키 초안"), "위키")
        self.assertEqual(box.area_of("레터"), "레터")
        self.assertEqual(box.area_of("AI Update 초안"), "AI Update")
        self.assertEqual(box.area_of("로컬 서버"), "작업실")
        swift = (ROOT / "macos/Sources/EidisMac/EidisErrorBox.swift").read_text()
        for word in ('"위키"', '"레터"', '"AI Update"', '"Knowledge"', '"작업실"'):
            self.assertIn(word, swift)


if __name__ == "__main__":
    unittest.main()
