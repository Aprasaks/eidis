"""2026-11-30 DECHIVE 합의: 위키 야간 제작·묶음 승인·해외 시간 발행 (KST).

00:00 Knowledge(Codex, 그대로) · 01:00 위키 초안(Codex) · 02:00 사실 확인 + 인스타·Threads(Claude 한 번)
아침 폰 묶음 승인 한 번 → 21:30 위키 · 22:00 인스타 · 다음 날 09:00 Threads. 21:00 뒤 승인은 하루씩 미룸.
"""
import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MAC = ROOT / "macos/Sources/EidisMac"
IOS = ROOT / "ios/JARVIS/Sources"


def read(p: Path) -> str:
    return p.read_text(encoding="utf-8")


NIGHT = read(MAC / "JarvisWikiNightShift.swift")
CHAIN = read(MAC / "EidisNightChain.swift")
APPROVALS = read(MAC / "JarvisWikiApprovals.swift")
RUNNER = read(MAC / "JarvisCarouselRunner.swift")
TIMELINE = read(MAC / "JarvisDailyTimeline.swift")

spec = importlib.util.spec_from_file_location("wiki_draft_check", ROOT / "tools/wiki/wiki_draft_check.py")
checker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(checker)


class Schedule(unittest.TestCase):
    def test_windows(self):
        # 2026-12-04 밤 사슬: 초안은 Knowledge 다음 차례, 발행 00:00, 승인 마감 23:59
        self.assertIn("if EidisNightChain.mayStart(.wikiDraft, minute: minutes) { startDraftIfDue() }", NIGHT)
        self.assertIn("approvalDeadline = 24 * 60", NIGHT)
        self.assertIn("publishWindow = EidisNightChain.publishWindow", NIGHT)
        self.assertIn("nonisolated static let publishWindow = 0..<30", CHAIN)
        self.assertNotIn("eveningReminder", NIGHT)
        self.assertIn("JarvisWikiNightShift.shared.start()", RUNNER)

    def test_draft_waits_for_knowledge_and_never_publishes(self):
        self.assertIn("!JarvisAgentTerminalBay.shared.nightShiftRunning", NIGHT)
        self.assertIn('"sandbox_workspace_write.network_access=false"', NIGHT)
        # 01:00 Codex는 편집실·발행에 손대지 않는다: 발행 플래그는 21:30 발행 함수(runClient)에만 있다.
        self.assertNotIn('"--publish"', NIGHT)
        self.assertIn("STOPPED_BEFORE_APPROVAL", NIGHT)

    def test_verify_run_is_one_claude_run_with_web_read_only(self):
        self.assertIn('"Read(./**),Write(./**),Edit(./**),Glob,Grep,WebFetch,WebSearch"', RUNNER)
        self.assertIn('"--disallowedTools", "Bash,NotebookEdit,Task"', RUNNER)
        self.assertIn("FACTCHECK: PASS", RUNNER)
        self.assertIn('verdict == "FACTCHECK: PASS" || verdict == "FACTCHECK: FIXED"', NIGHT)
        self.assertIn("acceptVerifiedDraft(slug: slug, runDir: dir)", RUNNER)

    def test_usage_is_capped(self):
        # 11/30 시험 실행이 주장 30개를 대조해 토큰을 많이 써서 12~15개로 줄임 (DECHIVE 요청)
        self.assertIn("12–15 claims only (never more than 15)", NIGHT)
        self.assertIn("claims는 12~15개만 대조한다", RUNNER)
        self.assertIn("출처 하나는 한 번만 연다", RUNNER)

    def test_publish_only_approved_bundles_once_a_day(self):
        self.assertIn('item.status == "approved"', NIGHT)
        self.assertIn('state["publishAttemptDay"] as? String != today', NIGHT)
        self.assertIn("JarvisWikiPublisher.shared.tick()", NIGHT)
        # 2026-12-08 DECHIVE "폰에서 승인하는 건 그 즉시 올려": 승인한 그날 바로
        self.assertIn("dayKey(approvedAt)", NIGHT)
        self.assertIn("await JarvisWikiNightShift.shared.publishApprovedIfDue()", read(MAC / "JarvisWikiApprovals.swift"))

    def test_reminders_only_when_something_waits(self):
        # 2026-12-04: 08:00·20:00 알림 → 06:00 알람 하나 (밤새 한 일 + 승인 대기)
        self.assertIn("morningWindow = (6 * 60)..<(9 * 60)", CHAIN)
        self.assertIn('"밤 근무 끝 · "', CHAIN)
        self.assertNotIn('"Wiki 마감 1시간 전"', NIGHT)

    def test_missed_publish_window_is_announced_not_posted(self):
        src = read(MAC / "JarvisMissedPostNotice.swift")
        self.assertIn('static let wiki = Window(name: "Wiki", startMinute: EidisNightChain.publishWindow.lowerBound,', src)
        self.assertIn("eidis.missedPost.Wiki.", NIGHT)

    def test_timeline_rows(self):
        for time, title in (("00:10", "Knowledge 야간 집필"), ("사슬②", "Wiki 집필"), ("사슬③", "Wiki 검증"),
                            ("00:00", "Wiki 발행")):
            self.assertIn(f'time: "{time}", title: "{title}"', TIMELINE)
        self.assertNotIn('title: "Threads 게시"', TIMELINE)
        self.assertNotIn('title: "인스타"', TIMELINE)

    def test_install_waits_for_wiki_draft(self):
        self.assertIn('n.get("draft") == "running"', read(ROOT / "macos/scripts/install-app.sh"))


class MakeFailure(unittest.TestCase):
    """2026-12-01: 제작(01:00 초안 · 02:00 검증·SNS)이 실패해도 멈추지 않고 폰 승인 탭에 올려 다시 할지 묻는다."""

    def test_failures_reach_the_phone(self):
        self.assertIn('makeFailed(slug: slug, step: "draft"', NIGHT)
        self.assertIn('JarvisWikiNightShift.shared.makeFailed(slug: slug, step: "verify"', RUNNER)
        self.assertIn('if meta?.status == "running", !cancelled, let slug = meta?.wikiSlug', RUNNER)
        self.assertIn(': failure != nil ? "makeFailed"', APPROVALS)
        self.assertIn('"⚠️ 위키 제작 실패 · 다시 할까요?"', NIGHT)
        self.assertNotIn("guard hour >= 8 else { return }", NIGHT)  # 12/02: 실패는 시간과 상관없이 바로 알림
        self.assertIn("nonisolated static let autoRetryLimit = 1", NIGHT)
        self.assertIn('"autoRetries": autos + 1', NIGHT)
        self.assertIn('["--fetch-image", "--repair"]', NIGHT)

    def test_retry_reuses_claude_work_and_never_publishes(self):
        self.assertIn('} else if action == "retry" {', APPROVALS)
        self.assertIn('verdict == "FACTCHECK: PASS" || verdict == "FACTCHECK: FIXED"', RUNNER)
        self.assertIn("return .resumed", RUNNER)
        retry = APPROVALS[APPROVALS.index("private func retry("):APPROVALS.index("nonisolated static func failedCount")]
        self.assertNotIn("runClient", retry)
        self.assertIn('let decidable = approve ? ["ready", "failed"] : ["ready", "failed", "makeFailed"]', APPROVALS)

    def test_phone_reply_stays_under_limit(self):
        # 12/01 묶음 미리보기 두 개가 겹쳐 500KB를 넘겨 Wiki 탭이 비었다
        self.assertIn("static let replyBudget = 430_000", APPROVALS)
        self.assertIn('previews: ["ready", "failed", "makeFailed"].contains(item.status)', APPROVALS)

    def test_iphone_offers_retry(self):
        dash = read(IOS / "JARVISMobileDashboardView.swift")
        self.assertIn('"다시 하기"', dash)
        self.assertIn('case "makeFailed":', dash)


class PublishedTopics(unittest.TestCase):
    def test_published_topic_leaves_candidates(self):
        # 12/01 Lucretius가 발행 뒤에도 지식 지도 '다음 주제'에 남았다
        self.assertIn("Self.removeTopic(slug: slug)", NIGHT)
        room = read(MAC / "JarvisWikiRoom.swift")
        self.assertIn("!written.contains(JarvisWikiNightShift.slug(for: t.title))", room)


class BundleApproval(unittest.TestCase):
    def test_digest_covers_wiki_and_carousel(self):
        self.assertIn('hasher.update(data: Data(("carousel:" + bundle.digest).utf8))', APPROVALS)
        self.assertIn("guard item.digest == digest", APPROVALS)
        self.assertIn("guard decidable.contains(item.status)", APPROVALS)
        self.assertIn("approve: true, viaWikiBundle: true", APPROVALS)
        # 승인은 예약일 뿐 즉시 발행하지 않는다
        decide = APPROVALS[APPROVALS.index("private func decide("):APPROVALS.index("// MARK: Draft folders")]
        self.assertNotIn("runClient", decide)

    def test_test_drafts_are_never_approvable(self):
        self.assertIn('isDryRun(slug) ? "test"', APPROVALS)
        self.assertIn('slug.hasPrefix("test-")', APPROVALS)

    def test_social_waits_for_wiki(self):
        # 2026-12-08: 인스타·Threads 게시 코드를 지웠다 (DECHIVE가 직접 올린다)
        self.assertFalse((MAC / "JarvisInstagramPublisher.swift").exists())
        self.assertFalse((MAC / "JarvisThreadsPublisher.swift").exists())
        self.assertIn('return load(slug)?.status == "published"', APPROVALS)

    def test_iphone_shows_bundle(self):
        dash = read(IOS / "JARVISMobileDashboardView.swift")
        self.assertIn("struct JARVISWikiBundle: Decodable", dash)
        self.assertIn("let bundle: JARVISWikiBundle?", dash)
        self.assertIn('"묶음 승인"', dash)
        self.assertIn('case "bundled":', read(IOS / "JARVISMobileNearbyCalendar.swift"))


def make_draft(folder: Path, body_extra: str = "", claim: str | None = None, media=None):
    words = " ".join(["word"] * 900)
    body = ("# Test: subtitle\n\nThe sky is blue on clear days. [1]\n\n## At a glance\n\n- x\n\n## Section\n\n"
            + words + "\n" + body_extra + "\n## Continue exploring\n\n- [A](https://dechive.wiki/knowledge/x)\n\n## Sources\n\n1. S\n")
    (folder / "article.md").write_text(body)
    claims = [{"id": f"c{i}", "statement": claim or "The sky is blue on clear days.", "anchor": "Introduction",
               "sourceIds": ["s1"], "pinpoints": {"s1": "para 1"}} for i in range(5)]
    pkg = {"title": "Test", "summary": "A test summary that is long enough.", "domain": "earth",
           "sources": [{"id": "s1", "url": "https://example.org", "description": "Example"}],
           "claims": claims, "media": media or [], "reviewNote": "note"}
    (folder / "package.json").write_text(json.dumps(pkg))


class DraftChecker(unittest.TestCase):
    def test_valid_draft_passes(self):
        with tempfile.TemporaryDirectory() as d:
            make_draft(Path(d))
            errors, _ = checker.check(Path(d))
            self.assertEqual(errors, [])

    def test_claim_must_be_exact_substring(self):
        with tempfile.TemporaryDirectory() as d:
            make_draft(Path(d), claim="The sky is always blue.")
            errors, _ = checker.check(Path(d))
            self.assertTrue(any("exact substring" in e for e in errors))

    def test_missing_image_is_dropped_with_its_lines(self):
        with tempfile.TemporaryDirectory() as d:
            media = [{"id": "m1", "file": "image.jpg", "placeholder": "IMAGE_URL", "alt": "a",
                      "credit": "c", "rightsNote": "r"}]
            make_draft(Path(d), body_extra="\n![a](IMAGE_URL)\n\n*Caption, CC0.*\n", media=media)
            self.assertTrue(checker.check(Path(d))[0])
            self.assertEqual(checker.drop_missing_media(Path(d)), 1)
            body = (Path(d) / "article.md").read_text()
            self.assertNotIn("IMAGE_URL", body)
            self.assertNotIn("Caption, CC0.", body)
            self.assertEqual(checker.check(Path(d))[0], [])

    def test_image_path_in_body_is_turned_back_into_placeholder(self):
        # 12/01 Lucretius: 02:00 Claude가 ](IMAGE_URL)을 ](draft/image.jpg)로 바꿔 검증 실패
        with tempfile.TemporaryDirectory() as d:
            media = [{"id": "m1", "file": "image.jpg", "placeholder": "IMAGE_URL", "alt": "a",
                      "credit": "c", "rightsNote": "r"}]
            make_draft(Path(d), body_extra="\n![a](draft/image.jpg)\n", media=media)
            (Path(d) / "image.jpg").write_bytes(b"\xff\xd8\xff")
            self.assertEqual(checker.restore_placeholders(Path(d)), 1)
            self.assertIn("](IMAGE_URL)", (Path(d) / "article.md").read_text())
            self.assertEqual(checker.check(Path(d))[0], [])
        self.assertIn('work.path, "--repair"]', NIGHT)

    def test_repair_turns_credit_object_into_text(self):
        # 12/02 Library of Alexandria: Codex가 credit을 객체로 써서 초안이 버려졌다
        with tempfile.TemporaryDirectory() as d:
            media = [{"id": "m1", "file": "image.jpg", "placeholder": "IMAGE_URL", "alt": "a",
                      "credit": {"creator": "O. Von Corven", "license": "Public domain"}, "rightsNote": "r"}]
            make_draft(Path(d), body_extra="\n![a](IMAGE_URL)\n", media=media)
            (Path(d) / "image.jpg").write_bytes(b"\xff\xd8\xff")
            self.assertTrue(checker.check(Path(d))[0])
            self.assertIn("media m1 credit → text", checker.repair(Path(d)))
            self.assertEqual(checker.check(Path(d))[0], [])

    def test_repair_drops_unusable_image_but_keeps_article(self):
        with tempfile.TemporaryDirectory() as d:
            media = [{"id": "m1", "file": "image.jpg", "placeholder": "IMAGE_URL", "alt": "a",
                      "credit": "c", "rightsNote": "r"}]
            make_draft(Path(d), body_extra="\n![a](IMAGE_URL)\n", media=media)  # 그림 파일 없음
            checker.repair(Path(d))
            self.assertEqual(checker.check(Path(d))[0], [])

    def test_knowledge_night_retries_and_alerts(self):
        bay = read(MAC / "JarvisAgentTerminalBay.swift")
        self.assertIn("for attempt in 0..<2 where !registered", bay)
        self.assertIn('"⚠️ Knowledge 야간 작업 실패"', bay)

    def test_image_hosts_are_restricted(self):
        self.assertTrue(checker.image_url_allowed("https://upload.wikimedia.org/wikipedia/commons/a/ab/X.jpg"))
        self.assertFalse(checker.image_url_allowed("http://upload.wikimedia.org/x.jpg"))
        self.assertFalse(checker.image_url_allowed("https://example.com/x.jpg"))
        self.assertFalse(checker.image_url_allowed("https://upload.wikimedia.org/x.svg"))


if __name__ == "__main__":
    unittest.main()
