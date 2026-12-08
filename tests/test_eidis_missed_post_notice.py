import pathlib, unittest

MAC = pathlib.Path(__file__).resolve().parents[1] / "macos/Sources/EidisMac"


class MissedPostNotice(unittest.TestCase):
    def test_notice_only_never_late_publish(self):
        src = (MAC / "JarvisMissedPostNotice.swift").read_text(encoding="utf-8")
        # 놓친 시간대는 알리기만 하고, 게시 함수는 부르지 않는다
        self.assertNotIn(".publish(", src)
        self.assertIn("NSWorkspace.didWakeNotification", src)
        self.assertIn('guard !UserDefaults.standard.bool(forKey: key) else { return }', src)
        self.assertIn("startMinute: EidisNightChain.instagramWindow.lowerBound", src)   # 2026-12-04: 인스타 00:00
        self.assertIn("startMinute: EidisNightChain.threadsWindow.lowerBound", src)     # Threads 06:00
        runner = (MAC / "JarvisCarouselRunner.swift").read_text(encoding="utf-8")
        self.assertNotIn("JarvisMissedPostNotice.shared.start()", runner)   # 2026-12-08 SNS 자동화 삭제


if __name__ == "__main__":
    unittest.main()
