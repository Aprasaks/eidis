"""2026-11-30 왼쪽 열 카드 덱: 7장 원형 캐러셀 + "○○ 열어줘" 음성으로 돌려서 열기 (DECHIVE 요청)."""
from pathlib import Path
import unittest

SRC = Path(__file__).resolve().parents[1] / "macos/Sources/EidisMac"
DECK = (SRC / "JarvisLeftDeck.swift").read_text()
UI = (SRC / "JarvisCommandCenterView.swift").read_text()
TALK = (SRC / "JarvisOverlayConversation.swift").read_text()


class LeftDeck(unittest.TestCase):
    def test_seven_full_cards_four_visible(self):
        self.assertIn("case dev, app, gunsan, tableTennis, wiki, sns, youtube", DECK)
        self.assertIn("private let visible = 4", DECK)
        # 예전 한 줄짜리 WIKI·SNS 버튼은 없어지고 큰 카드가 같은 식별자를 쓴다
        self.assertNotIn('Text("SNS / YOUTUBE")', UI)
        self.assertIn('"jarvis-channel-overview"', DECK)
        self.assertIn('"jarvis-wiki-room-open"', DECK)

    def test_manual_motion_wheel_and_drag_snap(self):
        self.assertIn("addLocalMonitorForEvents(matching: .scrollWheel)", DECK)
        self.assertIn("guard hovering", DECK)            # 덱 위에서만 휠을 가져간다
        self.assertIn("DragGesture(minimumDistance: 8)", DECK)
        self.assertIn("move(to: position.rounded()", DECK)  # 멈추면 가까운 칸으로
        self.assertIn("NSEvent.removeMonitor", DECK)

    def test_voice_spins_to_top_then_opens(self):
        self.assertIn("JarvisDeckBus.shared.spin(to: card)", TALK)
        self.assertIn("guard liveDashboard.isVisible, liveDashboard.mode == .overview", TALK)
        self.assertIn("highlighted = request.card", DECK)
        self.assertIn("open(request.card)", DECK)
        self.assertIn('case .sns, .youtube: showChannelOverview = true', UI)
        self.assertIn('case .wiki: model.wikiRoomOpen = true', UI)

    def test_real_values_only(self):
        self.assertIn('growth.series(key, days: 1)', DECK)
        self.assertIn('model.youtubeSummary', DECK)
        self.assertIn('?? "—"', DECK)
        self.assertNotIn("random", DECK.lower())
        # 게시 기록 파일은 프레임마다가 아니라 1분마다 읽는다
        self.assertIn("igToday = Self.instagramToday()", DECK)


if __name__ == "__main__":
    unittest.main()
