"""DECHIVE.WIKI room (2026-11-29): wiki moved off AWS onto this Mac."""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MAC = ROOT / "macos" / "Sources" / "EidisMac"
WIKI = (MAC / "JarvisWikiRoom.swift").read_text()
CENTER = (MAC / "JarvisCommandCenterView.swift").read_text()
OVERLAY = (MAC / "JarvisFullscreenOverlay.swift").read_text()
LIVE = (MAC / "JarvisLiveDashboard.swift").read_text()
PUBLISHER = (MAC / "JarvisWikiPublisher.swift").read_text()
RUNNER = (MAC / "JarvisCarouselRunner.swift").read_text()
TOOLS = ROOT / "tools" / "wiki"


class WikiRoomContract(unittest.TestCase):
    def test_room_state_lives_in_model_and_closes_with_esc(self):
        self.assertIn("@Published var wikiRoomOpen = false", LIVE)
        self.assertIn("wikiRoomOpen = false\n        revision = UUID()", LIVE)
        self.assertIn("live.wikiRoomOpen = false", OVERLAY)
        self.assertIn("!liveDashboard.wikiRoomOpen", OVERLAY)

    def test_dashboard_button_opens_room_and_hides_background(self):
        self.assertIn("model.wikiRoomOpen = true", CENTER)
        self.assertIn("jarvis-wiki-room-open", CENTER)
        self.assertIn("JarvisWikiRoomView {", CENTER)
        self.assertIn("|| model.wikiRoomOpen)", CENTER)

    def test_graph_uses_real_body_links_and_local_services(self):
        self.assertIn("/knowledge/([0-9a-f]{8}-", WIKI)
        self.assertIn("127.0.0.1:43123/studio/login", WIKI)
        self.assertIn('"-p", "54329"', WIKI)
        self.assertIn("next-topics.json", WIKI)
        self.assertIn("PUBLIC_DATABASE_URL", WIKI)   # export only with the read-only role
        self.assertNotIn("kg_studio_publish", WIKI)

    def test_graph_redraws_every_frame_and_stays_live(self):
        # Build 191 froze: the Canvas ignored the timeline date, so SwiftUI skipped redraws.
        self.assertIn("let tick = context.date.timeIntervalSinceReferenceDate", WIKI)
        self.assertIn("_ = tick", WIKI)
        self.assertIn("let heat = max(alpha, 0.35)", WIKI)   # dragged nodes spring back
        self.assertIn("MagnifyGesture()", WIKI)

    def test_publisher_commits_only_public_content_and_never_forces(self):
        self.assertIn("JarvisWikiPublisher.shared.start()", RUNNER)
        self.assertIn('["-C", repo, "add", "--", "content"]', PUBLISHER)
        self.assertIn('"commit", "-q", "-m", message, "--", "content"]', PUBLISHER)
        self.assertIn('["-C", repo, "push", "-q", "origin", "main"]', PUBLISHER)
        self.assertNotIn("--force", PUBLISHER)
        self.assertIn('publicBase = "https://dechive.wiki"', PUBLISHER)   # after the DNS cutover
        self.assertNotIn("reset --hard", PUBLISHER)
        self.assertIn('"GIT_TERMINAL_PROMPT": "0"', PUBLISHER)
        # one exporter only: the room asks the publisher instead of exporting itself
        self.assertIn("await JarvisWikiPublisher.shared.tick()", WIKI)
        self.assertIn("Published revision \\(e.version)", PUBLISHER)

    def test_graph_draws_cells_and_nerves_quietly(self):
        r = (MAC / "JarvisWikiNeuralRenderer.swift").read_text()
        self.assertIn("JarvisWikiNeuralRenderer.draw(&ctx", WIKI)
        self.assertIn("static func make(_ id: String) -> Organic", WIKI)   # stable shape per article
        self.assertIn("if pulses.count < 3", WIKI)                        # at most 3 signals at once
        self.assertIn("private static func membrane(", r)
        self.assertIn("addQuadCurve", r)

    def test_services_bind_loopback_and_keep_secrets_out_of_scripts(self):
        for name in ("run-postgres.sh", "run-studio.sh", "run-https-proxy.sh", "install-services.sh"):
            text = (TOOLS / name).read_text()
            self.assertNotRegex(text, r"(?i)password=|secret=")
        self.assertIn('. "$W/studio.env"', (TOOLS / "run-studio.sh").read_text())


if __name__ == "__main__":
    unittest.main()
