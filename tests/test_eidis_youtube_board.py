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
        self.assertIn("case .youtube: await refreshYouTubeLive(); s = youtube()", BOARD)
        self.assertIn('"https://www.youtube.com/@dechive"', BOARD)

    def test_no_commit_row_or_github_call_for_youtube(self):
        self.assertIn("p != .tableTennis, p != .youtube", BOARD)
        self.assertIn("guard !repo.isEmpty, let url", BOARD)

    def test_reads_only_local_collector_snapshots(self):
        self.assertIn('".jarvis-lab/youtube"', YT)
        self.assertIn('appendingPathComponent("snapshots")', YT)
        for word in ("URLSession", "URLRequest", "httpMethod", "googleapis", "write(to"):
            self.assertNotIn(word, YT)

    def test_live_numbers_overlay(self):
        """2026-12-07 실시간: 서버 /api/youtube/live → live.json(15분 안) → 구독자·영상 조회수·오늘 조회수"""
        self.assertIn('appendingPathComponent("live.json")', YT)
        self.assertIn("now.timeIntervalSince(at) < 15 * 60", YT)
        self.assertIn('"오늘 조회수"', YT)
        self.assertIn('127.0.0.1:8765/api/youtube/live', BOARD)
        self.assertIn("guard tick % 20 == 0 else { continue }", BOARD)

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


class YouTubeDetailDashboard(unittest.TestCase):
    """2026-12-03 DECHIVE: 유튜브 "상세정보 보여 줘" → 투명 대시보드 (28일 흐름 · 유입 · 최근 영상 · 롱폼 이탈 · 시청자)."""
    HTML = (ROOT / "macos/Resources/Art/EIDISRoom/eidis-room.html").read_text(encoding="utf-8")

    def test_swift_payload_and_plumbing(self):
        self.assertIn("var youtube: [String: Any]?", BOARD)
        self.assertIn("snapshot?.youtube != nil", BOARD)
        self.assertIn('if project == .youtube, var d = snapshot?.youtube { d["say"] = snapshot?.say ?? ""; return d }', BOARD)
        self.assertIn("if project == .youtube { return youtubeDetailSpoken() }", BOARD)
        self.assertIn("s.youtube = youtubeDetail(y)", YT)
        for key in ('"kind": "youtube"', '"daily"', '"traffic"', '"videos"', '"retention"', '"countries"', '"audience"'):
            self.assertIn(key, YT)

    def test_html_renders_youtube_kind(self):
        self.assertIn('if (d.kind === "youtube") { dashEl.classList.remove("letter"); return renderYouTubeDash(d); }', self.HTML)
        for fn in ("function renderYouTubeDash(d)", "function ytDailySVG(daily)", "function ytRetentionSVG(r)"):
            self.assertIn(fn, self.HTML)
        self.assertIn("#dash.youtube .body", self.HTML)

    def test_spoken_never_glues_particle_to_title(self):
        spoken = YT[YT.index("func youtubeDetailSpoken()"):]
        self.assertNotIn("\\(title)은", spoken)
        self.assertNotIn("\\(best[1])이", spoken)


class YouTubeTitleExperimentScreen(unittest.TestCase):
    """2026-12-03 DECHIVE: "제목 실험 보여 줘" → 실험 화면, "두 번째 적용해"·"세 번째 되돌려"·"첫 번째 빼"."""
    EXP = (SRC / "JarvisYouTubeExperiments.swift").read_text(encoding="utf-8")
    CONV = (SRC / "JarvisOverlayConversation.swift").read_text(encoding="utf-8")
    HTML = (ROOT / "macos/Resources/Art/EIDISRoom/eidis-room.html").read_text(encoding="utf-8")

    def test_numbered_commands_only_on_open_experiment_screen(self):
        self.assertIn("guard expOpen, let n = ordinal(t) else { return nil }", self.EXP)
        # 되돌리기가 적용보다 먼저: "원래 제목으로 바꿔"는 되돌리기
        body = self.EXP[self.EXP.index("guard expOpen"):]
        self.assertLess(body.index("되돌려"), body.index('"적용"'))
        self.assertIn("projectBoard.project == .youtube,\n               let exp = JarvisYouTubeExpIntent.parse", self.CONV)

    def test_apply_sends_confirm_and_exact_title(self):
        self.assertIn('payload = ["id": id, "confirm": true, "title": list[n]["after"] as? String ?? ""]', self.CONV)
        self.assertIn('http://127.0.0.1:8765/api/youtube/experiments', self.EXP)
        for word in ("googleapis", "youtube/v3"):
            self.assertNotIn(word, self.EXP)   # YouTube는 서버(youtube_editor.py)만 부른다

    def test_board_and_html_plumbing(self):
        self.assertIn("if project == .youtube, let e = ytExp { return e }", BOARD)
        self.assertIn("didSet { if !detailOpen { ytExp = nil; snsScroll = 0 } }", BOARD)
        self.assertIn('if (d.kind === "ytexp") { dashEl.classList.remove("letter", "youtube"); return renderYouTubeExpDash(d); }', self.HTML)
        self.assertIn('"sayExp": "제목 실험 보여 줘"', self.CONV)

    def test_rejected_hidden_so_numbers_match_screen(self):
        self.assertIn('!= "rejected"', self.EXP)
        self.assertIn("let list = JarvisYouTubeExperiments.visible(status)", self.CONV)

    def test_one_row_per_experiment_and_voice_scroll(self):
        # 2026-12-03 DECHIVE: 카드 격자 말고 한 줄에 하나 — 원래 제목 → 바뀐 제목
        self.assertIn("#dash .exps { display: flex; flex-direction: column;", self.HTML)
        self.assertIn('<span class="arr">→</span>', self.HTML)
        self.assertIn("#dash.ytexp .body { display: block; overflow: hidden;", self.HTML)
        self.assertIn('body.scrollTo({ top: to, behavior: "smooth" });', self.HTML)
        self.assertIn("case scroll(Int)", self.EXP)
        self.assertIn('if case .scroll(let step) = intent, var d = projectBoard.ytExp {', self.CONV)

    def test_voice_propose_starts_server_proposer(self):
        self.assertIn("case propose", self.EXP)
        self.assertIn('request("/api/youtube/proposer/run", [:])', self.CONV)
        self.assertIn("제안은 말씀하시기 전엔 적용하지 않아요", self.CONV)


class LabAtAGlanceAndClaudeCode(unittest.TestCase):
    """2026-12-07 DECHIVE: 실험실을 확실하게 알게 + '바꿀 것 찾아서 바꾸기'는 이디스 안에서 Claude Code로."""
    EXP = (ROOT / "macos/Sources/EidisMac/JarvisYouTubeExperiments.swift").read_text(encoding="utf-8")
    LAB = (ROOT / "macos/Sources/EidisMac/EidisYouTubeLab.swift").read_text(encoding="utf-8")
    HTML = (ROOT / "macos/Resources/Art/EIDISRoom/eidis-room.html").read_text(encoding="utf-8")
    CONV = (ROOT / "macos/Sources/EidisMac/JarvisOverlayConversation.swift").read_text(encoding="utf-8")

    def test_no_lifetime_ratio_kpi(self):
        self.assertNotIn("하루 조회수 변화", self.EXP)            # -90% 착시
        for word in ("바꾼 뒤 조회", "영상당 하루", "첫 판정", "조회가 거의 없어 판정이 어려워요"):
            self.assertIn(word, self.EXP)
        for word in ('<div class="lab">', "조회가 간 곳", "Claude Code"):
            self.assertIn(word, self.HTML)

    def test_tidy_intent(self):
        from_swift = self.EXP
        self.assertIn("case tidy", from_swift)
        self.assertIn("if case .tidy = intent {", self.CONV)
        self.assertIn("await EidisYouTubeLab.shared.start()", self.CONV)

    def test_claude_code_only_writes_plan_and_eidis_runs_title_ops(self):
        self.assertIn('"--allowedTools", "Read,Write,Glob,Grep"', self.LAB)
        self.assertIn('"--disallowedTools", "Bash,WebFetch,WebSearch,NotebookEdit,Edit"', self.LAB)
        self.assertIn('case "apply", "revert", "reject":', self.LAB)
        self.assertIn('case "new":', self.LAB)
        for word in ("delete", "privacy\":", "upload", "googleapis"):
            self.assertNotIn(word, self.LAB.split("// MARK: Claude Code에게 주는 것")[0])
        self.assertIn("prefix(Self.maxActions)", self.LAB)
