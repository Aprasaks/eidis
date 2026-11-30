"""2026-11-30 SNS·YouTube 작업실 분리 + 공식 API 상세 지표 (DECHIVE 요청)."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "macos/Sources/EidisMac"
YT = (SRC / "JarvisYouTubeRoom.swift").read_text()
INSIGHTS = (SRC / "JarvisSocialInsights.swift").read_text()
CENTER = (SRC / "JarvisCommandCenterView.swift").read_text()
MONITOR = (SRC / "JarvisChannelMonitorView.swift").read_text()
LIVE = (SRC / "JarvisLiveDashboard.swift").read_text()
BACKEND = (ROOT / "jarvis/google_youtube.py").read_text()
SERVER = (ROOT / "jarvis/server.py").read_text()


class ChannelRooms(unittest.TestCase):
    def test_rooms_are_separate_but_share_open_close_state(self):
        self.assertIn("enum JarvisChannelRoom: String { case social, youtube }", LIVE)
        self.assertIn("showChannelOverview && model.channelRoom == .youtube", CENTER)
        # 닫히면 기본 SNS 방으로 (다른 경로가 snsRoomOpen만 켜도 SNS가 열리게)
        self.assertIn("if !snsRoomOpen && channelRoom != .social { channelRoom = .social }", LIVE)
        self.assertNotIn("youtubeCard(", MONITOR)
        self.assertNotIn("model.youtubeSummary?.connected == true ? model.youtubeSummary?.data : nil\n        return HStack", MONITOR)

    def test_youtube_backend_uses_existing_read_only_scopes(self):
        self.assertIn('"https://www.googleapis.com/auth/youtube.readonly"', BACKEND)
        self.assertIn('"https://www.googleapis.com/auth/yt-analytics.readonly"', BACKEND)
        for dimension in ("insightTrafficSourceType", "country", "deviceType", "ageGroup,gender",
                          "creatorContentType", 'dimensions="video"', 'dimensions="day"'):
            self.assertIn(dimension, BACKEND)
        self.assertIn('if path == "/api/youtube/detail":', SERVER)
        # 항목마다 따로: 하나가 실패해도 나머지는 보인다
        self.assertIn('out["errors"][name] = str(exc)', BACKEND)

    def test_meta_insights_are_read_only_and_explain_missing_permissions(self):
        for host in ('"graph.instagram.com"', '"graph.facebook.com"', '"graph.threads.net"'):
            self.assertIn(host, INSIGHTS)
        self.assertNotIn('httpMethod = "POST"', INSIGHTS)
        self.assertIn('"Bearer " + token', INSIGHTS)
        for permission in ("instagram_business_manage_insights", "threads_manage_insights", "read_insights"):
            self.assertIn(permission, INSIGHTS)
        self.assertIn('metric.value.map { $0.formatted() } ?? "—"', INSIGHTS)
        self.assertIn("JarvisSocialInsightsPanel(scale: scale)", MONITOR)

    def test_youtube_room_shows_every_section(self):
        for title in ("일별 조회수 · 구독 증가", "형식별 · 쇼츠 / 일반", "유입 경로", "인기 영상 · 28일 조회수 순",
                      "최근 업로드 · 누적 성과", "시청자"):
            self.assertIn(title, YT)


if __name__ == "__main__":
    unittest.main()
