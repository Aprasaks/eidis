"""2026-12-08 DECHIVE: 폰 승인은 즉시 · 00:00·12:00 수집 · 수집이 끝나면 AI Update → Knowledge → 레터 → 위키."""
import unittest
from pathlib import Path

MAC = Path(__file__).resolve().parents[1] / "macos/Sources/EidisMac"
read = lambda n: (MAC / n).read_text()


class LineAfterCollect(unittest.TestCase):
    def test_collect_twice_a_day(self):
        self.assertIn('defaultTimes = ["00:00", "12:00"]', read("JarvisCollector.swift"))

    def test_collect_opens_line_then_desks(self):
        src = read("JarvisCollector.swift")
        self.assertLess(src.index("EidisNightChain.openLine(startedAt: started)"), src.index('EidisAIUpdateDesk.shared.start(reason: "after collect"'))

    def test_letter_and_wiki_run_per_line_not_per_night(self):
        chain = read("EidisNightChain.swift")
        self.assertIn("self == .letter || self == .wikiDraft || self == .wikiVerify", chain)
        self.assertIn('day + "-1200"', chain)
        self.assertIn("JarvisLetterDaily.record(lineDay())", chain)
        self.assertIn("let day = EidisNightChain.lineDay()", read("JarvisLetterDaily.swift"))
        self.assertIn("let day = EidisNightChain.lineDay()", read("JarvisWikiNightShift.swift"))
        self.assertIn("scheduledRunOnLine()", read("JarvisCarouselRunner.swift"))
        # 순서: knowledge < letter < wikiDraft < wikiVerify
        self.assertIn("case knowledge, letter, wikiDraft, wikiVerify", chain)

    def test_wiki_approval_publishes_now(self):
        self.assertIn("지금 dechive.wiki에 발행할게요", read("JarvisWikiApprovals.swift"))
        self.assertNotIn("if Self.publishWindow.contains(minutes) { await publishApprovedIfDue() }", read("JarvisWikiNightShift.swift"))


if __name__ == "__main__":
    unittest.main()
