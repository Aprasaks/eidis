"""2026-12-09 DECHIVE: 수집실 쟁반(칸) — 카드가 칸 밖으로 나오지 않고, 넘치면 칸 안에서 스크롤."""
import unittest
from pathlib import Path

HTML = (Path(__file__).resolve().parents[1] / "macos/Resources/Art/EIDISRoom/eidis-room.html").read_text()


class CollectTrayScrollTests(unittest.TestCase):
    def test_tray_has_clipped_list(self):
        self.assertIn('<span>0</span><div class="tl"></div>', HTML)
        self.assertIn(".tray .tl { position: absolute; left: 8px; right: 8px; top: 40px; bottom: 8px; overflow: hidden; }", HTML)

    def test_cards_land_inside_list_and_scroll(self):
        self.assertIn("L.appendChild(c);", HTML)
        self.assertIn("function listTick(L, dt, now)", HTML)
        self.assertIn("for (const L of document.querySelectorAll(\"#ctrays .tl\")) listTick(L, dt, now);", HTML)
        self.assertIn("c.classList.add(\"lift\"); reveal(c);", HTML)

    def test_old_overflowing_slot_gone(self):
        self.assertNotIn("Math.max(0, k - 3) * 3", HTML)


if __name__ == "__main__":
    unittest.main()
