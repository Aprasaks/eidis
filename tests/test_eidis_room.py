"""EIDIS의 방 (2026-12-02): 화면 전체가 방. v2는 실시간 장면 — 서울의 해를 따라 시간이 흐르고, 부르면 깨어난다."""
import pathlib, unittest
ROOT = pathlib.Path(__file__).resolve().parents[1]
SRC = ROOT / "macos/Sources/EidisMac"
SCENE = ROOT / "macos/Resources/Art/EIDISRoom"


class EidisRoom(unittest.TestCase):
    def setUp(self):
        self.room = (SRC / "JarvisRoom.swift").read_text()
        self.overlay = (SRC / "JarvisFullscreenOverlay.swift").read_text()
        self.package = (ROOT / "macos/scripts/package-app.sh").read_text()
        self.html = (SCENE / "eidis-room.html").read_text()

    def test_room_is_default_and_can_be_turned_off(self):
        self.assertIn('"eidis.room.enabled") as? Bool ?? true', self.room)
        self.assertIn("let roomMode = JarvisRoom.enabled", self.overlay)
        self.assertIn("let neuronMode = JarvisNeuron.enabled && !roomMode", self.overlay)

    def test_room_replaces_core_and_form_clip(self):
        self.assertIn("JarvisRoomBackdrop(wakeToken: dialogue.formReplay,", self.overlay)
        self.assertIn("} else if !roomMode {\n                JarvisLoopingCore(videoURL: videoURL, compact: false,", self.overlay)
        self.assertIn("if !roomMode && !neuronMode && formPlaying", self.overlay)
        # 2026-12-03: 예전 대시보드를 지웠다 — 전체 현황 · 작업 패널 · Chrome 사이드바가 다시 생기지 않게
        for gone in ("JarvisCommandCenterView(", "workspaceConversationPanel", "chromeWorkspaceSidebar", "liveDashboard.show(.overview)"):
            self.assertNotIn(gone, self.overlay)

    def test_time_flows_with_real_sun(self):
        self.assertIn("static func sunAltitude(at date: Date, lat: Double = 37.5665, lng: Double = 126.978)", self.room)
        self.assertIn("const LAT = 37.5665, LNG = 126.978;", self.html)
        # 네 장면을 해 높이로 끊김 없이 섞는다
        self.assertIn("return [1 - g, g * (1 - k), g * k * (1 - n), g * k * n];", self.html)
        self.assertIn("uLightsOn", self.html)

    def test_orbit_text_and_ring_order(self):
        # 뒤쪽 고리 → 글자 → 앞쪽 고리: 고리가 EIDIS를 뚫고 돈다
        back = self.html.index("col += ringCol * (1. - front)")
        text = self.html.index("col = mix(col, txc,")
        front = self.html.index("col += ringCol * front;")
        self.assertLess(back, text); self.assertLess(text, front)

    def test_wake_and_return(self):
        self.assertIn('command = .init(js: "eidis.wake()")', self.room)
        self.assertIn('command = .init(js: "eidis.release()")', self.room)
        self.assertIn("static let returnAfterSeconds: Double = 25", self.room)
        self.assertIn("guard focused, !engaged else { return }", self.room)
        self.assertIn('forURLScheme: "eidis-room"', self.room)

    def test_scene_packaged(self):
        self.assertIn('cp -R "$PACKAGE/Resources/Art/EIDISRoom" "$RESOURCES/EIDISRoom"', self.package)
        for f in ["eidis-room.html", "room_day.jpg", "room_golden.jpg", "room_dusk.jpg", "room_night.jpg",
                  "room_mask.png", "room_mask2.png", "room_orbit_text.png"]:
            self.assertTrue((SCENE / f).exists(), f)
        for f in ["room_day.jpg", "room_golden.jpg", "room_dusk.jpg", "room_night.jpg", "room_mask.png",
                  "room_mask2.png", "room_orbit_text.png"]:
            self.assertIn(f'"{f}"', self.html)


if __name__ == "__main__":
    unittest.main()


class EidisRoomGlassBoards(unittest.TestCase):
    """2026-12-02 DECHIVE: 대시보드는 방 안에서 새롭게 생겨난다 — 밝고 투명한 유리, 창유리 위."""
    def setUp(self):
        self.room = (SRC / "JarvisRoom.swift").read_text()
        self.overlay = (SRC / "JarvisFullscreenOverlay.swift").read_text()
        self.html = (SCENE / "eidis-room.html").read_text()

    def test_glass_boards_replace_workspace_in_room(self):
        self.assertNotIn("workspaceActive", self.overlay)
        self.assertIn("JarvisRoomBoards.handles(calendar: calendar, weather: weatherCenter, stock: stockBoard)", self.overlay)
        self.assertIn("board: roomGlass ? JarvisRoomBoards.payload(", self.overlay)

    def test_board_is_born_from_the_star(self):
        self.assertIn("showBoard(p)", self.html)
        self.assertIn("hideBoard()", self.html)
        self.assertIn("vec2 S = mix(C + U * A * cos(uTheta) + V * B * sin(uTheta), uStarAlt, uStarMix);", self.html)
        self.assertIn('eidis.showBoard(\\(board))', self.room)
        self.assertIn('eidis.hideBoard()', self.room)

    def test_board_is_bright_glass(self):
        self.assertIn("backdrop-filter: blur(20px) saturate(1.4) brightness(var(--bb))", self.html)
        self.assertIn("#board.open", self.html)
        # 밝은 하늘에선 진한 글자, 어두운 하늘에선 하얀 글자
        self.assertIn('stage.style.setProperty("--ink"', self.html)


class EidisRoomFocus(unittest.TestCase):
    """2026-12-02: "두 번째 일정 확대해 줘" → 그 항목이 보드에서 떨어져 나와 시야 앞으로. "원래대로" → 돌아간다."""
    def setUp(self):
        self.room = (SRC / "JarvisRoom.swift").read_text()
        self.conv = (SRC / "JarvisOverlayConversation.swift").read_text()
        self.html = (SCENE / "eidis-room.html").read_text()

    def test_intent_words(self):
        self.assertIn('let words = ["첫", "두", "세", "네", "다섯", "여섯", "일곱", "여덟"]', self.room)
        self.assertIn('if t.contains("마지막") { return .item(-1) }', self.room)
        # "소리 작게" 같은 다른 명령을 가로채지 않게 '작게'는 쓰지 않는다
        self.assertNotIn('"작게"', self.room)

    def test_focus_flows_to_scene(self):
        self.assertIn("@Published var roomFocus: Int?", self.conv)
        self.assertIn("let focus = JarvisRoomFocusIntent.parse(prompt) {\n            return applyRoomFocus(focus)", self.conv)
        self.assertIn("focus: dialogue.roomFocus", (SRC / "JarvisFullscreenOverlay.swift").read_text())
        self.assertIn('p["focus"] = focus.flatMap', self.room)
        self.assertIn("function focusItem(i)", self.html)
        self.assertIn('boardEl.classList.add("recede")', self.html)

    def test_focus_resets_when_board_changes(self):
        self.assertIn("    private func showOnly(_ panel: SkillPanel) {\n        openedSomethingThisTurn = true\n        roomFocus = nil", self.conv)


class EidisRewakeWhileOn(unittest.TestCase):
    """2026-12-02: 켜져 있을 때 "Hey EIDIS"를 다시 하면 처음부터 다시 움직이지 않고 듣기 상태로만 간다."""
    def test_rewake_only_listens(self):
        overlay = (SRC / "JarvisFullscreenOverlay.swift").read_text()
        conv = (SRC / "JarvisOverlayConversation.swift").read_text()
        body = overlay[overlay.index("func wakeToDashboard() {"):overlay.index("/// 보드 열기 시험용")]
        self.assertIn("if let dialogue, panel?.isVisible == true {", body)
        self.assertIn("dialogue.listenAfterRewake()\n            return", body)
        # 2026-12-07 DECHIVE: "헤이 이디스로 방이 켜지는 걸 없애고 캐릭터 이디스를 깨우는 걸로" — 연출·인사 없이 E가 깨어나 듣는다
        self.assertNotIn("formReplay += 1", body)
        self.assertNotIn("homeGreeting", body)
        self.assertIn("self?.dialogue?.listenAfterRewake()", body)
        self.assertIn("func listenAfterRewake() {", conv)


class EidisRoomVoiceCaption(unittest.TestCase):
    """2026-12-02: 이디스가 듣고 · 생각하고 · 말하는 걸 화면 아래 유리 자막으로 확실히 보여 준다."""
    def test_voice_caption_wired(self):
        room = (SRC / "JarvisRoom.swift").read_text()
        overlay = (SRC / "JarvisFullscreenOverlay.swift").read_text()
        html = (ROOT / "macos/Resources/Art/EIDISRoom/eidis-room.html").read_text()
        self.assertIn("enum JarvisRoomVoice", room)
        self.assertIn('if listening { state = "listen"; text = heard }', room)
        self.assertIn("eidis.voice(", room)
        self.assertIn("eidis.level(", room)
        self.assertIn("voice: JarvisRoomVoice.payload(listening: dialogue.isListening", overlay)
        self.assertIn('const WHO = { listen: "듣고 있어요", think: "생각하는 중", speak: "EIDIS" };', html)
        self.assertIn('<div id="voice" data-s="idle">', html)
        self.assertIn("starGain *= 1 + levelShown * 1.6", html)
        # 2026-12-02: 버튼 같은 틀 없이 빛의 물결 + 떠 있는 글자
        self.assertIn('<canvas id="wave"', html)
        self.assertIn("function drawWave(t, dt)", html)
        self.assertNotIn('<div class="orb">', html)

    def test_korean_is_default(self):
        lang = (SRC / "JarvisConversationLanguage.swift").read_text()
        self.assertIn('string(forKey: "jarvis.conversation.language") == "en"', lang)


class EidisSkyBoardHandwriting(unittest.TestCase):
    """2026-12-02: 프로젝트 보드는 카드 없이 궤도·EIDIS가 사라진 자리에 손글씨로 쓰인다."""
    def test_sky_board_and_handwriting_font(self):
        html = (ROOT / "macos/Resources/Art/EIDISRoom/eidis-room.html").read_text()
        self.assertIn('font-family: "OnglippDaelong"', html)
        self.assertIn('url("OwnglyphDaelong-Rg.ttf")', html)
        self.assertIn("function renderSky(p)", html)
        self.assertIn("ringCol *= 1. - uOrbitDim;", html)
        self.assertTrue((ROOT / "macos/Resources/Art/EIDISRoom/OwnglyphDaelong-Rg.ttf").exists())
        swift = (ROOT / "macos/Sources/EidisMac/JarvisRoom.swift").read_text()
        self.assertIn('case "ttf": mime = "font/ttf"', swift)


class EidisQuietOpenAndReveal(unittest.TestCase):
    """2026-12-03 DECHIVE: 부를 때 EIDIS 글자는 한 글자씩, 뭔가를 켰을 때 이디스는 말하지 않는다."""
    root = ROOT
    chat = (root / "macos/Sources/EidisMac/JarvisOverlayConversation.swift").read_text()
    html = (root / "macos/Resources/Art/EIDISRoom/eidis-room.html").read_text()

    def test_letters_reveal_one_by_one_on_wake(self):
        self.assertIn("uniform float uTime, uZoom, uWake, uPulse, uRipple, uReveal,", self.html)
        self.assertIn("float la = clamp(uReveal - li, 0., 1.);", self.html)
        self.assertIn("revealAt = wakeAt;", self.html)
        self.assertNotIn("uSweep", self.html)

    def test_opening_something_is_silent(self):
        for opener in ("openedSomethingThisTurn = true\n        roomFocus = nil",
                       "projectBoard.detailOpen = true\n        openedSomethingThisTurn = true",
                       "projectBoard.hierarchyOpen = true\n        openedSomethingThisTurn = true"):
            self.assertIn(opener, self.chat)
        self.assertIn("let silentOpen = openedSomethingThisTurn", self.chat)
        self.assertIn("isSpeaking = !silentOpen", self.chat)


class EidisDaelongFont(unittest.TestCase):
    """2026-12-03: EIDIS 글꼴은 전부 온글잎 대롱체."""
    def test_swift_uses_daelong_everywhere(self):
        font = (SRC / "EidisFont.swift").read_text()
        self.assertIn('"Ownglyph_daelong-Rg"', font)
        self.assertIn("CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)", font)
        import re
        for p in SRC.glob("*.swift"):
            if p.name == "EidisFont.swift":
                continue
            s = p.read_text()
            self.assertNotRegex(s, r"\.system\(size:", p.name)
            self.assertNotRegex(s, r"\.font\(\.(caption|body|headline|callout|subheadline|title)", p.name)
            self.assertNotIn("NSFont.systemFont", s, p.name)

    def test_room_html_uses_daelong_everywhere(self):
        html = (ROOT / "macos/Resources/Art/EIDISRoom/eidis-room.html").read_text()
        self.assertNotIn("Avenir Next", html)
        self.assertNotIn("EIDIS Hand", html)


class EidisBoardsCentered(unittest.TestCase):
    """2026-12-03: 확대창·상세 대시보드는 화면 가로·세로 한가운데, 창문 보드는 창문 자리 그대로."""
    def test_all_panels_centered(self):
        html = (ROOT / "macos/Resources/Art/EIDISRoom/eidis-room.html").read_text()
        self.assertNotIn("centerOnScreen(boardEl", html)  # 창문 보드는 창문 자리에 그대로
        self.assertIn("#board { position: absolute; left: 772px; top: 146px;", html)
        self.assertIn("if (!focusEl.hidden) centerOnScreen(focusEl,", html)
        self.assertIn("#dash { position: fixed; left: 50%; top: 50%;", html)
        self.assertIn("translate(-50%, -50%) scale(", html)


class EidisCloseByVoice(unittest.TestCase):
    """2026-12-03: "대시보드 전부 닫아" → 다 닫기, "상세정보 닫아" → 상세만 닫기."""
    def test_close_all_and_detail_close(self):
        src = (SRC / "JarvisOverlayConversation.swift").read_text()
        self.assertIn("if Self.isCloseAll(prompt), anythingOpen(rules) { return closeEverything() }", src)
        self.assertIn("static func isCloseAll(_ phrase: String) -> Bool", src)
        self.assertIn("static func isDetailClose(_ phrase: String) -> Bool", src)
        self.assertEqual(src.count("|| Self.isDetailClose(prompt)"), 2)
        self.assertIn('"sayCloseAll": "대시보드 전부 닫아", "sayDetailClose": "상세정보 닫아"', src)
