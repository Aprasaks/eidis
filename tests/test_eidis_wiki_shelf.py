"""2026-12-08: 위키 글의 사이트 안 자리 (이야기 묶음 Topics · 종류 People/Books/Papers).

검증 단계(Claude)가 draft/shelf.json을 쓰고, 00:00 발행 직후 이디스가 사이트 저장소의
scripts/shelve.py로 content/collections.json에 넣는다. 발행기가 content/를 함께 커밋한다.
"""
import importlib.util
import json
import pathlib
import unittest
import uuid

ROOT = pathlib.Path(__file__).resolve().parents[1]
MAC = ROOT / "macos/Sources/EidisMac"
SITE = pathlib.Path.home() / "Desktop/dechive-wiki-site"
SCRIPT = SITE / "scripts/shelve.py"


def collections(*topics):
    return {"topics": [{"slug": s, "name": s.title(), "description": "d" * 30, "entries": list(e)} for s, e in topics],
            "kinds": {"person": [], "book": [], "paper": []}}


class ShelfWiringTests(unittest.TestCase):
    def test_verify_step_asks_for_shelf(self):
        src = (MAC / "JarvisCarouselRunner.swift").read_text(encoding="utf-8")
        self.assertIn("## 4단계 · 사이트 안 자리 (draft/shelf.json)", src)
        self.assertIn('"collections.txt"', src)
        self.assertIn("4) collections.txt를 보고 이 글의 종류와 이야기 묶음 자리를 draft/shelf.json에 쓰세요.", src)

    def test_shelf_travels_with_draft_and_applies_after_publish(self):
        src = (MAC / "JarvisWikiNightShift.swift").read_text(encoding="utf-8")
        self.assertIn('"image-candidate.json", "shelf.json"] + mediaFiles', src)
        self.assertIn("Self.removeTopic(slug: slug)\n                await Self.shelve(slug: slug)", src)
        self.assertIn('appendingPathComponent("scripts/shelve.py")', src)

    def test_shelf_is_not_part_of_the_approved_digest(self):
        # 자리는 글 내용이 아니므로 shelf.json을 바꿔도 폰 승인이 풀리지 않는다.
        src = (MAC / "JarvisWikiApprovals.swift").read_text(encoding="utf-8")
        self.assertNotIn("shelf", src)


@unittest.skipUnless(SCRIPT.exists(), "dechive-wiki-site not checked out")
class ShelveScriptTests(unittest.TestCase):
    def setUp(self):
        spec = importlib.util.spec_from_file_location("shelve", SCRIPT)
        self.m = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.m)
        self.a, self.b, self.new = (str(uuid.uuid4()) for _ in range(3))

    def test_inserts_after_the_given_article(self):
        col = collections(("early-computing", [self.a, self.b]))
        out = self.m.shelve(col, {"kind": "general", "topic": "early-computing", "after": self.a}, self.new)
        self.assertEqual(col["topics"][0]["entries"], [self.a, self.new, self.b])
        self.assertIn("early-computing #2", out)

    def test_unknown_after_goes_to_the_end_and_person_is_listed(self):
        col = collections(("epicureans", [self.a]))
        self.m.shelve(col, {"kind": "person", "topic": "epicureans", "after": None}, self.new)
        self.assertEqual(col["topics"][0]["entries"], [self.a, self.new])
        self.assertEqual(col["kinds"]["person"], [self.new])

    def test_new_topic_and_running_twice_places_once(self):
        col = collections(("epicureans", [self.a]))
        shelf = {"kind": "general", "topic": "new",
                 "newTopic": {"slug": "roman-roads", "name": "Roman Roads", "description": "How Rome tied an empire together."}}
        self.m.shelve(col, shelf, self.new)
        self.m.shelve(col, shelf, self.new)
        self.assertEqual([t["slug"] for t in col["topics"]], ["epicureans", "roman-roads"])
        self.assertEqual(col["topics"][1]["entries"], [self.new])

    def test_moving_to_another_topic_leaves_the_old_one(self):
        col = collections(("a-topic", [self.new]), ("b-topic", [self.a]))
        self.m.shelve(col, {"kind": "general", "topic": "b-topic", "after": self.a}, self.new)
        self.assertEqual(col["topics"][0]["entries"], [])
        self.assertEqual(col["topics"][1]["entries"], [self.a, self.new])

    def test_rejects_bad_input(self):
        col = collections(("epicureans", [self.a]))
        for shelf in ({"kind": "poem", "topic": None}, {"kind": "general", "topic": "missing"},
                      {"kind": "general", "topic": "new", "newTopic": {"slug": "Bad Slug", "name": "X", "description": "short"}}):
            with self.assertRaises(ValueError):
                self.m.shelve(col, shelf, self.new)
        with self.assertRaises(ValueError):
            self.m.shelve(col, {"kind": "general"}, "not-a-uuid")

    def test_live_collections_cover_every_public_article_once(self):
        col = json.loads((SITE / "content/collections.json").read_text())
        ids = [e for t in col["topics"] for e in t["entries"]]
        self.assertEqual(len(ids), len(set(ids)))


if __name__ == "__main__":
    unittest.main()
