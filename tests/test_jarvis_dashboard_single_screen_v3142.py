from pathlib import Path
import unittest

ROOT=Path(__file__).resolve().parents[1]
UI=(ROOT/'macos/Sources/EidisMac/JarvisCommandCenterView.swift').read_text()
# The SNS / YouTube channel monitor moved to its own file; check both.
UI += "\n" + (ROOT/'macos/Sources/EidisMac/JarvisChannelMonitorView.swift').read_text()
ROUTER=(ROOT/'macos/Sources/EidisMac/JarvisLiveDashboard.swift').read_text()
OVERLAY=(ROOT/'macos/Sources/EidisMac/JarvisFullscreenOverlay.swift').read_text()
INFO=(ROOT/'macos/Resources/Info.plist').read_text()

class FixedViewportContract(unittest.TestCase):
    def test_no_outer_scroll_even_for_short_displays(self):
        outer=UI.split('    private func leftColumn(',1)[0]
        self.assertIn('GeometryReader { geometry in',outer)
        self.assertNotIn('ScrollView',outer)
        self.assertIn('let usableHeight = max(0, height - topInset - bottomInset)',outer)
        self.assertIn('.frame(width: width, height: height, alignment: .top)',outer)
        self.assertIn('.clipped()',outer)
        self.assertNotIn('Color.clear.frame(height: min(365',UI)
        # 2026-11-30: 왼쪽 카드는 원형 덱(JarvisLeftDeck) — 사이트 4장은 JarvisDeckCard.project로 같은 작업실에 연결
        DECK=(Path(__file__).resolve().parents[1]/'macos/Sources/EidisMac/JarvisLeftDeck.swift').read_text()
        self.assertIn('ForEach(Array(cards.enumerated())',DECK)
        self.assertIn('case .dev: .dev',DECK)
        self.assertIn('model.workroomProject = project',UI)
        self.assertIn('showChannelOverview = true',UI)
        left = UI.split('private func leftColumn(',1)[1].split('private func centerColumn(',1)[0]
        self.assertNotIn('projectsCard(scale: scale)',left)
        self.assertNotIn('keyMetrics(scale: scale)',outer)
        self.assertNotIn('header(scale: scale)',outer)
        self.assertIn('agentTerminalCard(id, scale: scale, compact: !open)',UI)  # 2026-11-27 접이식 칸
        self.assertIn('.frame(height: open ? expandedHeight : compactHeight)',UI)  # 2026-11-27 접이식 높이
        self.assertIn('let closeReserve: CGFloat = 28',UI)
        self.assertIn('JarvisCommandCenterView(model: liveDashboard, dialogue: dialogue, agentBay: dialogue.agentBay)',OVERLAY)
        self.assertIn('JarvisOverviewGeometry.coreFrame(width: area.size.width, height: area.size.height)', OVERLAY)
    def test_every_long_list_scrolls_in_its_own_card(self):
        # Long operational logs still scroll inside their own cards; the new
        # compact social and YouTube profile summaries intentionally do not scroll.
        for name in ('projectsCard','gitCard','knowledgeCard',
                     'systemCard','activityCard','recordedCard'):
            segment=UI.split('    private func '+name+'(',1)[1].split('    private func ',1)[0]
            self.assertIn('ScrollView(.vertical)',segment,name)
            self.assertIn('.scrollIndicators(.visible)',segment,name)
        meta=UI.split('    private func metaCard(',1)[1].split('    private func panel<',1)[0]
        self.assertNotIn('ScrollView(.vertical)',meta)
        # YouTube 목록은 YouTube 작업실 안에서 각자 스크롤 (2026-11-30 분리)
        YT=(ROOT/'macos/Sources/EidisMac/JarvisYouTubeRoom.swift').read_text()
        videos=YT.split('    private func videoPanel(',1)[1].split('    private func videoRow(',1)[0]
        self.assertIn('ScrollView(.vertical)',videos)
        self.assertIn('jarvis-workroom-youtube-recent-and-analytics',videos)
        self.assertIn('jarvis-command-real-checks',UI)
        self.assertIn('RECORDED EVENTS',UI)
    def test_exact_natural_language_opening_and_unmodified_sources(self):
        self.assertIn('"전체대시보드"',ROUTER)
        self.assertIn('"전체화면대시보드"',ROUTER)
        self.assertIn('"통합대시보드"',ROUTER)
        self.assertIn('"열어"',ROUTER)
        self.assertIn('"켜줘"',ROUTER)
        self.assertIn('return .show(.overview)',ROUTER)
        self.assertRegex(INFO, r'<string>3\.\d+\.\d+</string>')   # 버전은 릴리스마다 오르므로 형식만 확인
        self.assertIn('JarvisLoopingCore(videoURL: videoURL, compact: compactCore,',OVERLAY)

if __name__=='__main__': unittest.main()
