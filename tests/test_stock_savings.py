import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
BOARD = (ROOT / "macos/Sources/EidisMac/JarvisStockBoard.swift").read_text()
SAVINGS = (ROOT / "macos/Sources/EidisMac/JarvisStockSavings.swift").read_text()
ROOM = (ROOT / "macos/Resources/Art/EIDISRoom/eidis-room.html").read_text()


class StockSavingsTests(unittest.TestCase):
    def test_toss_allowlist_is_read_only(self):
        # EIDIS only reads. DECHIVE buys with the Toss app's own recurring-buy feature.
        allowed = re.search(r"let allowed=\[(.*?)\]\n", BOARD, re.S).group(1)
        self.assertIn('"/api/v1/holdings"', allowed)
        self.assertIn('"/api/v1/transactions"', allowed)
        for path in ("orders", "conditional-orders", "buying-power", "sellable-quantity"):
            self.assertNotIn(path, allowed)
        # The only POST is the token request.
        self.assertIn('(path == "/oauth2/token") == (body != nil)', BOARD)

    def test_commentary_never_recommends(self):
        self.assertIn("매수·매도 추천", SAVINGS)
        self.assertIn("nonisolated static func clean", SAVINGS)
        for word in ("매수", "매도", "추천", "목표가"):
            self.assertIn(f'"{word}"', SAVINGS.split("func clean", 1)[1].split("}", 1)[0])

    def test_room_renders_stock_dashboard(self):
        self.assertIn("function renderStockDash(d)", ROOM)
        self.assertIn('if (d.kind === "stocks")', ROOM)


if __name__ == "__main__":
    unittest.main()
