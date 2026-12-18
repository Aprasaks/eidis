"""2026-12-18 DECHIVE 칩 메인 화면 (EIDISRoom/chip) — 앱 통로·진짜 사건만 빛남·쉬는 장면."""
import json, re, unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ROOM = ROOT / "macos/Resources/Art/EIDISRoom"
CHIP = (ROOM / "chip/index.html").read_text(encoding="utf-8")
SWIFT = (ROOT / "macos/Sources/EidisMac/JarvisRoom.swift").read_text(encoding="utf-8")
HOST = (ROOM / "eidis-room.html").read_text(encoding="utf-8")


class ChipScene(unittest.TestCase):
    def test_assets_present(self):
        self.assertTrue((ROOM / "chip/plate.jpg").stat().st_size > 50_000)
        paths = json.loads((ROOM / "chip/paths.json").read_text())
        self.assertEqual(len(paths["traces"]), 36)
        self.assertEqual(len(paths["center"]), 2)

    def test_same_bridge_as_office(self):
        for fn in ("hit(", "scroll(", "close:", "isOpen:", "collect,", "collectLeave,", "write,"):
            self.assertIn(fn, CHIP)
        self.assertIn('["office", "chip"].includes(Q.get("scene"))', HOST)
        self.assertIn('"chip/index.html"', HOST)

    def test_swift_default_and_routes(self):
        self.assertIn('?? "chip"', SWIFT)
        self.assertIn('url.path.hasPrefix("/chip/data/")', SWIFT)
        self.assertIn('url.path.hasPrefix("/chip/")', SWIFT)
        self.assertIn('"hq"].contains(name)', SWIFT)

    def test_no_fake_pulses(self):
        # 빛은 fire()로만 나가고, fire는 수집 줄·작업대 진행·새 오류에서만 부른다 (setInterval로 쏘지 않음)
        for m in re.finditer(r"setInterval\(([^,]+)", CHIP):
            self.assertNotIn("fire", m.group(1))
        self.assertIn("running() ? 0 : 1", CHIP)   # 쉬는 장면은 일이 없을 때만

    def test_fit_contains_not_crops(self):
        self.assertIn("Math.min(innerWidth / W, innerHeight / H)", CHIP)
        self.assertIn('id="ui"', CHIP)


if __name__ == "__main__":
    unittest.main()
