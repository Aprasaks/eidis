import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
SRC = (ROOT / "macos/Sources/EidisMac/JarvisLetterDaily.swift").read_text(encoding="utf-8")
RUNNER = (ROOT / "macos/Sources/EidisMac/JarvisCarouselRunner.swift").read_text(encoding="utf-8")


class LetterDailyContract(unittest.TestCase):
    def test_started_with_daily_schedule(self):
        self.assertIn("JarvisLetterDaily.shared.start()", RUNNER)

    def test_window_is_morning_to_evening_kst(self):
        self.assertIn("(8 * 60 + 30)..<(20 * 60)", SRC)

    def test_runs_dedicated_clone_script(self):
        self.assertIn(".jarvis-lab/letter", SRC)
        self.assertIn("git reset -q --hard origin/main", SRC)
        self.assertIn("automation/local/run-daily.sh", SRC)

    def test_result_path_is_set_by_eidis(self):
        self.assertIn('env["LETTER_RESULT"]', SRC)

    def test_never_sends_email_or_makes_issue(self):
        for forbidden in ("letter-send-issue", "letter-issues.json", "CRON_SECRET"):
            self.assertNotIn(forbidden, SRC)

    def test_once_a_day_with_single_retry_after_interrupt(self):
        self.assertIn('state == "interrupted" && attempts < 2', SRC)

    def test_quick_failure_retries_every_15_minutes(self):
        self.assertIn('"state": "retry"', SRC)
        self.assertIn("retryDelay: TimeInterval = 15 * 60", SRC)
        self.assertIn('state == "retry" && attempts < Self.quickRetries + 1', SRC)


if __name__ == "__main__":
    unittest.main()
