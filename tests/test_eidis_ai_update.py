"""2026-12-04 dechive.dev AI Update 매일 초안: 레터 레이더에서 골라 쓰고, 검토 등록만, 공개는 아이폰 승인으로만."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "macos/Sources/EidisMac"
DAILY = (SRC / "JarvisAIUpdateDaily.swift").read_text()
NEARBY = (SRC / "JarvisMacNearbyCalendar.swift").read_text()
RUNNER = (SRC / "JarvisCarouselRunner.swift").read_text()


class AIUpdateDaily(unittest.TestCase):
    def test_runs_once_in_daytime_after_letter_radar(self):
        self.assertIn("(8 * 60)..<(22 * 60)", DAILY)
        self.assertIn('editorial/daily/\\(day)/briefs.json', DAILY)
        self.assertIn("!letterRunning", DAILY)
        self.assertIn("JarvisAIUpdateDaily.shared.start()", RUNNER)
        self.assertIn("maxPerDay = 2", DAILY)

    def test_claude_is_fenced_into_the_lab(self):
        launch = DAILY.split("private func launch(day: String")[1].split("private func finished")[0]
        self.assertIn('"--permission-mode", "acceptEdits"', launch)
        self.assertIn("p.currentDirectoryURL = Self.lab", launch)
        self.assertNotIn("Bash,", launch)                 # 아무 명령이나 못 돌린다: media.sh · check.sh만
        self.assertIn("Bash(bin/media.sh:*)", launch)
        self.assertIn('"ANTHROPIC_API_KEY", "OPENAI_API_KEY", "SANITY"', launch)

    def test_media_only_saves_inside_runs(self):
        self.assertIn("fetch|shot) out=", DAILY)
        self.assertIn('runs/<날짜>-<slug>/ 안에만 저장해요', DAILY)

    def test_brief_requires_official_sources_and_real_images(self):
        brief = DAILY.split("nonisolated static func brief(")[1].split("// MARK: 실행")[0]
        for must in ("WebFetch로 직접 읽고", "그림을 만들어 내지(생성) 않는다", "'테스트 전'", "official source check: pass"):
            self.assertIn(must, brief)

    def test_eidis_stages_draft_only(self):
        stage = DAILY.split("nonisolated static func stage(")[1].split("// MARK: 아이폰")[0]
        self.assertIn('["check", "stage"]', stage)
        self.assertNotIn("publish", stage)

    def test_phone_approval_goes_to_ai_update_publisher(self):
        self.assertIn("JarvisAIUpdateDaily.phoneReviews()", NEARBY)
        self.assertIn("JarvisAIUpdateDaily.isStaged(slug: slug, rev: rev)", NEARBY)
        self.assertIn("scripts/jarvis-ai-update-publish-approved.mjs", NEARBY)
        self.assertIn('"title": "AI Update · " + title', DAILY)

    def test_tells_dechive_when_drafts_are_ready(self):
        self.assertIn("JarvisCompletionNotices.shared.announce(agent: \"AI Update\"", DAILY)


if __name__ == "__main__":
    unittest.main()


class AIUpdateCoverFallback(unittest.TestCase):
    def test_eidis_fetches_cover_when_writer_was_blocked(self):
        self.assertIn("await Self.ensureCover(folder)", DAILY)
        self.assertIn("nonisolated static func coverSource(report: String)", DAILY)
        self.assertIn("Bash(./bin/media.sh:*)", DAILY)
        self.assertIn("커버 이미지 출처:", DAILY)

    def test_workroom_shows_ai_update_row(self):
        room = (SRC / "EidisWorkroom.swift").read_text()
        self.assertIn('name: "AI Update 초안"', room)
