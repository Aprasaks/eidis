"""2026-12-03: 위키 글 하나마다 다음 주제 후보 3개 (02:00 Claude → 이디스가 목록 맨 앞에 → 폰에서 고르기)."""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
MAC = ROOT / "macos/Sources/EidisMac"
IOS = ROOT / "ios/JARVIS/Sources"


class WikiNextTopicsTests(unittest.TestCase):
    def test_bundle_asks_claude_for_three_candidates(self):
        src = (MAC / "JarvisCarouselRunner.swift").read_text(encoding="utf-8")
        self.assertIn("## 3단계 · 다음 주제 후보 (next-topics.json)", src)
        self.assertIn("existing-topics.txt", src)
        self.assertIn("3) 같은 글에서 이어질 다음 위키 주제 3개를 next-topics.json에 쓰세요(웹을 더 열지 말 것).", src)

    def test_candidates_merge_only_after_staging_and_never_for_dry_runs(self):
        src = (MAC / "JarvisWikiNightShift.swift").read_text(encoding="utf-8")
        self.assertIn("nonisolated static let maxTopics = 15", src)
        self.assertIn("if !dryRun {\n            let added = Self.mergeCandidates(", src)
        # 지도(JarvisWikiRoom.NextTopic)는 from을 반드시 디코딩하므로 항상 배열로 쓴다
        self.assertIn('"from": entityId.map { [$0] } ?? [String]()', src)
        self.assertIn('list.insert(contentsOf: added, at: pinned)', src)

    def test_reject_drops_candidates_and_phone_can_pick(self):
        src = (MAC / "JarvisWikiApprovals.swift").read_text(encoding="utf-8")
        self.assertIn("JarvisWikiNightShift.dropCandidates(fromSlug: slug)", src)
        self.assertIn('action == "pickTopic"', src)
        self.assertIn('request["ownerApproved"] as? Bool == true,\n              let title = request["topic"]', src)
        self.assertIn('"nextTopics": Self.nextTopicsPayload()', src)
        ios = (IOS / "JARVISMobileNearbyCalendar.swift").read_text(encoding="utf-8")
        self.assertIn('func pickWikiTopic(_ title: String)', ios)
        self.assertIn('if let topics = reply.nextTopics { self.wikiNextTopics = topics }', ios)

    def test_wiki_board_is_simple_and_detail_has_flow_without_sns(self):
        board = (MAC / "JarvisProjectBoardWiki.swift").read_text(encoding="utf-8")
        self.assertIn('s.say = "지식 \\(w.total)편이 쌓였어요"', board)
        self.assertIn('s.chips = wikiDomains.map', board)
        self.assertIn('"kind": "wiki"', board)
        self.assertNotIn("인스타", board)
        self.assertNotIn("Threads", board)
        html = (ROOT / "macos/Resources/Art/EIDISRoom/eidis-room.html").read_text(encoding="utf-8")
        self.assertIn('if (d.kind === "wiki") { dashEl.classList.remove("letter"); return renderWikiDash(d); }', html)
        self.assertIn("flowSVG(d.flow || [], false)", html)

    def test_wiki_state_opens_hierarchy_in_any_order(self):
        conv = (MAC / "JarvisOverlayConversation.swift").read_text(encoding="utf-8")
        self.assertIn("if JarvisWikiHierarchyIntent.wants(prompt) { return openWikiHierarchy() }", conv)
        # 상세 대시보드·상세페이지를 열면 지식 계층은 접힌다 (순서 무관)
        self.assertIn("projectBoard.hierarchyOpen = false\n        if browser.roomDetail { _ = browser.hide() }", conv)
        self.assertIn("roomFocus = nil\n        projectBoard.hierarchyOpen = false\n", conv)
        layer = (MAC / "JarvisWikiHierarchyLayer.swift").read_text(encoding="utf-8")
        self.assertIn("JarvisWikiGraphView(store: store, selected: $selected)", layer)
        self.assertIn('return subject && ask && !t.contains("상세")', layer)


    def test_wiki_bundle_is_wiki_only_and_finds_images(self):
        """2026-12-03 DECHIVE: 위키는 위키만. 밤 검증은 사실 확인 + 그림 + 다음 주제, 캐러셀·Threads 없음."""
        src = (MAC / "JarvisCarouselRunner.swift").read_text(encoding="utf-8")
        self.assertIn("try Self.bundleRules.write(to: dir.appendingPathComponent(\"CLAUDE.md\")", src)
        self.assertIn("인스타 캐러셀·Threads 글은 만들지 않는다.", src)
        self.assertIn("## 2단계 · 그림 (위키 글에는 가능하면 그림 한 장)", src)
        self.assertIn("finishWikiOnly()\n            return\n        }\n        guard await renderAll(dir)", src)
        self.assertIn('meta?.status = "staged"', src)
        night = (MAC / "JarvisWikiNightShift.swift").read_text(encoding="utf-8")
        self.assertIn('let (_, note) = await Self.runChecker(work, extra: ["--fetch-image"])', night)
        self.assertIn('["article.md", "package.json", "factcheck.md", "image-candidate.json", "shelf.json"] + mediaFiles', night)
        # 12/04: 그림을 받기 전에 --repair가 돌면 그림 줄이 지워진다 → 받고 나서 고친다
        accept = night[night.index("func acceptVerifiedDraft"):]
        self.assertLess(accept.index('extra: ["--fetch-image"]'), accept.index('work.path, "--repair"'))
        approvals = (MAC / "JarvisWikiApprovals.swift").read_text(encoding="utf-8")
        self.assertIn("지금 dechive.wiki에 발행할게요.", approvals)   # 2026-12-08 승인 즉시
        board = (MAC / "JarvisProjectBoardWiki.swift").read_text(encoding="utf-8")
        self.assertNotIn("21시 반", board)


if __name__ == "__main__":
    unittest.main()
