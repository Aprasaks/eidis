"""Threads 글자 수 검수 (2026-11-30: 573자 글로 09시 게시 실패 → 제작·게시 전·게시 세 겹 검수)."""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
SRC = ROOT / "macos/Sources/EidisMac"


class ThreadsLengthGuard(unittest.TestCase):
    def setUp(self):
        self.fix = (SRC / "JarvisThreadsFix.swift").read_text()
        self.runner = (SRC / "JarvisCarouselRunner.swift").read_text()
        self.publisher = (SRC / "JarvisThreadsPublisher.swift").read_text()
        self.remote = (SRC / "JarvisSocialRemote.swift").read_text()

    def test_limit_and_count(self):
        self.assertIn("static let limit = 500", self.fix)
        self.assertIn("unicodeScalars.count", self.fix)

    def test_draft_is_measured_and_shortened_before_review(self):
        self.assertIn("guard await checkTextLimits(dir) else { return }", self.runner)
        self.assertIn("JarvisThreadsShortener.shorten", self.runner)
        self.assertIn("caption.count > 2200 || tags > 30", self.runner)

    def test_shortener_uses_subscription_cli_without_api_key(self):
        self.assertIn('"ANTHROPIC_API_KEY"', self.fix)
        self.assertIn("Use only facts already in the post", self.fix)
        self.assertIn("for attempt in 1...3", self.fix)
        self.assertIn("Keep every caveat attached to a number or claim", self.fix)

    def test_publisher_never_sends_too_long_text(self):
        self.assertIn("guard let text = JarvisThreadsFix.postableText(dir) else", self.publisher)
        self.assertIn("&& JarvisThreadsFix.postableText(dir) != nil", self.publisher)
        self.assertIn("await JarvisThreadsFix.sweep()", self.publisher)

    def test_shortened_text_needs_its_own_owner_approval(self):
        self.assertIn('object["target"] as? String == "threadsFix"', self.remote)
        self.assertIn('reply["threadFixes"] = JarvisThreadsFix.pendingList()', self.remote)
        self.assertIn('fix["status"] as? String == "approved"', self.fix)
        self.assertIn('fix["sourceDigest"] as? String == sha(source)', self.fix)


if __name__ == "__main__":
    unittest.main()
