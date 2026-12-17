import pathlib
import unittest

OFFICE = (pathlib.Path(__file__).resolve().parents[1] / "macos/Resources/Art/EIDISRoom/office/index.html").read_text(encoding="utf-8")


class OfficeUiLayerTest(unittest.TestCase):
    """2026-12-17: usage/status text was cut off, no way to see what runs or where to click."""

    def test_text_lives_outside_the_cropped_stage(self):
        stage_end = OFFICE.index('<div id="ui">')
        self.assertLess(OFFICE.index('<div id="stage">'), stage_end)
        for el in ('id="hud"', 'id="now"', 'id="hold"', 'id="room"'):
            self.assertGreater(OFFICE.index(el), stage_end, el)
        self.assertIn("#ui { position: fixed; inset: 0;", OFFICE)
        self.assertIn("height: min(660px, calc(100vh - 48px))", OFFICE)

    def test_room_labels_always_visible_and_live_room_marked(self):
        self.assertNotIn(".hot:hover span", OFFICE)
        self.assertIn(".hot.live span::before", OFFICE)
        self.assertIn("h.classList.toggle('live', h.dataset.room === r)", OFFICE)

    def test_status_card_has_a_button_into_the_working_room(self):
        self.assertIn('<div class="go" data-room="${r}">', OFFICE)
        self.assertIn("el.closest('.hot, .go')", OFFICE)
        self.assertIn("쉬는 중", OFFICE)

    def test_scroll_hint(self):
        self.assertIn("function moreHint()", OFFICE)
        self.assertIn("$('pbody').scrollTop -= dy; moreHint();", OFFICE)


if __name__ == "__main__":
    unittest.main()
