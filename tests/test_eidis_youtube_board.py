"""2026-12-03 DECHIVE: "유튜브 보여 줘" → 방 창유리에 YouTube 보드. 수집기 로컬 스냅샷만 읽는다."""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
SRC = ROOT / "macos/Sources/EidisMac"
BOARD = (SRC / "JarvisProjectBoard.swift").read_text(encoding="utf-8")
YT = (SRC / "JarvisProjectBoardYouTube.swift").read_text(encoding="utf-8")


class YouTubeBoard(unittest.TestCase):
    def test_project_case_and_voice_words(self):
        self.assertIn("case dev, letter, gunsan, tableTennis, wiki, youtube", BOARD)
        self.assertIn('["유튜브", "유투브", "youtube"].contains(where: t.contains) { return .youtube }', BOARD)
        self.assertIn("case .youtube: s = youtube()", BOARD)
        self.assertIn('"https://www.youtube.com/@dechive"', BOARD)

    def test_no_commit_row_or_github_call_for_youtube(self):
        self.assertIn("p != .tableTennis, p != .youtube", BOARD)
        self.assertIn("guard !repo.isEmpty, let url", BOARD)

    def test_reads_only_local_collector_snapshots(self):
        self.assertIn('".jarvis-lab/youtube"', YT)
        self.assertIn('appendingPathComponent("snapshots")', YT)
        for word in ("URLSession", "URLRequest", "httpMethod", "googleapis", "write(to"):
            self.assertNotIn(word, YT)

    def test_board_has_diagnosis_next_and_speech(self):
        body = YT[YT.index("nonisolated static func youtube()"):]
        for key in ("s.say =", "s.insight =", "s.next =", "s.spoken =", "s.facts =", "s.chips ="):
            self.assertIn(key, body)
        # 데이터가 없거나 오래되면 숫자를 꾸미지 않고 그렇다고 말한다
        self.assertIn("아직 수집 기록이 없어요", body)
        self.assertIn("수집기 상태 확인하기", body)

    def test_matches_collector_snapshot_fields(self):
        collector = (ROOT / "jarvis/youtube_collector.py").read_text(encoding="utf-8")
        for field in ("subscribers", "at_30s", "averageViewPercentage", '"short"', '"privacy"'):
            self.assertIn(field, collector)
        for field in ('"subscribers"', '"at_30s"', '"averageViewPercentage"', '"short"', '"privacy"',
                      '"content_types"', '"creatorContentType"', '"subscribersGained"', '"subscribersLost"'):
            self.assertIn(field, YT)


if __name__ == "__main__":
    unittest.main()
