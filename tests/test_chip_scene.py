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

    def test_living_core(self):
        # 2026-12-18 "제대로 돌아가는 자비스 코어": 바탕은 실시간 WebGL 코어, 없을 때만 그림으로
        core = (ROOM / "chip/core.js").read_text(encoding="utf-8")
        self.assertIn("window.EidisCore", core)
        self.assertIn("getContext('webgl2'", core)
        self.assertNotIn("demo(", core)   # 앱 코어는 스스로 빛을 쏘지 않는다 — fire는 실제 일에서만
        self.assertIn('<script src="core.js"></script>', CHIP)
        self.assertIn("CORE.fire(", CHIP)
        self.assertIn("$('plate').style.display = ''", CHIP)   # WebGL 없으면 예전 그림
        self.assertIn('case "js": mime = "text/javascript"', SWIFT)
        # 거울 바닥 · 켜짐 · JARVIS 글자 고리 (실제 숫자만)
        self.assertIn("MIRROR", core)
        self.assertIn("uBoot", core)
        self.assertIn("hud(text)", core)
        self.assertIn("CORE.hud(parts.join", CHIP)

    def test_fit_contains_not_crops(self):
        self.assertIn("Math.min(innerWidth / W, innerHeight / H)", CHIP)
        self.assertIn('id="ui"', CHIP)


if __name__ == "__main__":
    unittest.main()
