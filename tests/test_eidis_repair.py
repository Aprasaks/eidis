"""이디스 수리공 (2026-12-05 DECHIVE: "오류 생기면 이제 혼자서 알아서 고쳐야지")."""
import json
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from jarvis import repair

ROOT = Path(__file__).resolve().parent.parent
SWIFT = (ROOT / "macos/Sources/EidisMac/EidisRepair.swift").read_text(encoding="utf-8")
ROOM = (ROOT / "macos/Sources/EidisMac/EidisWorkroom.swift").read_text(encoding="utf-8")
CHAIN = (ROOT / "macos/Sources/EidisMac/EidisNightChain.swift").read_text(encoding="utf-8")


class RepairBrief(unittest.TestCase):
    def test_brief_says_what_to_do_and_not(self):
        text = repair.brief("Knowledge", "검토 등록 실패 · Scheduled topic identity mismatch", "20261205", "00:27")
        self.assertIn("Scheduled topic identity mismatch", text)
        self.assertIn("knowledge-pilot/runs", text)
        self.assertIn("REPAIR.json", text)
        self.assertIn("설치는 하지 마세요", text)
        self.assertIn("게시·발행·업로드·삭제", text)
        self.assertIn("git add <파일>", text)

    def test_tools_stay_narrow(self):
        self.assertNotIn("Edit", repair.TOOLS)
        self.assertIn("Bash(rm:*)", repair.BLOCKED)
        self.assertIn("Bash(curl:*)", repair.BLOCKED)
        self.assertIn("WebFetch", repair.BLOCKED)


class RepairFinish(unittest.TestCase):
    def _job(self, root: Path) -> dict:
        folder = root / "repairs" / "x"
        folder.mkdir(parents=True)
        return {"id": "x", "day": "20261205", "name": "Knowledge", "detail": "d", "folder": str(folder),
                "state": "running", "at": "2026-12-05T00:00:00Z"}

    def test_fixed_marks_workroom_and_install(self):
        with tempfile.TemporaryDirectory() as tmp, mock.patch.object(repair.notices, "post") as post:
            root = Path(tmp) / "workroom"   # 오류함은 root 한 칸 위(errors.json) → 임시 폴더 안에
            r = repair.Repairer(root)
            job = self._job(root)
            r.current = job
            (Path(job["folder"]) / "REPAIR.json").write_text(json.dumps(
                {"fixed": True, "cause": "오타", "note": "카탈로그 값으로 (abc1234)", "needs_install": True}), encoding="utf-8")
            r._finish(job, {"result": "고쳤어요"})
            fixes = json.loads((root / "fixes.json").read_text(encoding="utf-8"))
            self.assertEqual(fixes[-1]["name"], "Knowledge")
            self.assertIn("이디스가 고침", fixes[-1]["note"])
            self.assertTrue((root / "install-pending.json").exists())
            self.assertEqual(r.history()[-1]["state"], "fixed")
            self.assertIsNone(r.current)
            # 2026-12-09 오류함: 고친 것은 말하지 않고 오류함에 '고침'으로 (말은 못 고쳤을 때 · 아침 요약)
            post.assert_not_called()
            item = json.loads((root.parent / "errors.json").read_text(encoding="utf-8"))[-1]
            self.assertEqual(item["history"][-1]["ev"], "고침")

    def test_unfixed_leaves_it_for_dechive(self):
        with tempfile.TemporaryDirectory() as tmp, mock.patch.object(repair.notices, "post") as post:
            root = Path(tmp) / "workroom"   # 오류함은 root 한 칸 위(errors.json) → 임시 폴더 안에
            r = repair.Repairer(root)
            job = self._job(root)
            (Path(job["folder"]) / "REPAIR.json").write_text(json.dumps({"fixed": False, "cause": "원인 불명"}), encoding="utf-8")
            r._finish(job, None)
            self.assertFalse((root / "fixes.json").exists())
            self.assertFalse((root / "install-pending.json").exists())
            self.assertEqual(r.history()[-1]["state"], "failed")
            self.assertIn("못 고쳤어요", post.call_args[0][1])
            item = json.loads((root.parent / "errors.json").read_text(encoding="utf-8"))[-1]
            self.assertEqual(item["state"], "escalated")

    def test_start_refuses_bad_input_and_second_job(self):
        r = repair.Repairer(Path(tempfile.mkdtemp()) / "workroom")
        with self.assertRaises(ValueError):
            r.start("", "x", "20261205")
        r.current = {"id": "busy"}
        with self.assertRaises(ValueError):
            r.start("Knowledge", "x", "20261205")


class RepairApp(unittest.TestCase):
    def test_app_sends_new_errors_once_and_waits_for_quiet(self):
        self.assertIn('"/api/workroom/repair"', SWIFT)
        self.assertIn("guard r.now.isEmpty else { seenBefore = []; return }", SWIFT)
        self.assertIn('"eidis.repair.tried.\\(day).\\(p.key)"', SWIFT)
        self.assertIn("await EidisRepair.shared.tick()", CHAIN)
        self.assertIn("for p in r.problems where previous.contains(p.key)", SWIFT)   # 5분 뒤에도 남은 오류만
        self.assertIn("private var lastCheck = Date()", SWIFT)                       # 켜자마자는 안 본다

    def test_install_quits_app_first(self):
        self.assertIn("NSApp.terminate(nil)", SWIFT)          # 앱이 스스로 꺼지고
        self.assertIn("/bin/kill -0", SWIFT)                    # 꺼진 걸 확인한 뒤 설치
        self.assertNotIn("pkill -x EidisMac", SWIFT)

    def test_workroom_shows_repair_state(self):
        self.assertIn("🔧 이디스가 고치는 중", ROOM)
        self.assertIn("이디스가 못 고침 · ", ROOM)
        self.assertIn("applyRepairs(&r, day: day, repairs: repairs)", ROOM)


if __name__ == "__main__":
    unittest.main()


class EidisRetryOrder(unittest.TestCase):
    """2026-12-05: 오류 → 그냥 한 번 더 → 그래도 실패면 수리공 → 고치면 한 번 더 (사슬 이어 가기)."""

    def setUp(self):
        src = Path(__file__).resolve().parents[1] / "macos/Sources/EidisMac"
        self.retry = (src / "EidisRetry.swift").read_text()
        self.repair = (src / "EidisRepair.swift").read_text()
        self.chain = (src / "EidisNightChain.swift").read_text()
        self.room = (src / "EidisWorkroom.swift").read_text()

    def test_retry_before_repair_and_after_fix(self):
        auto = self.repair.index('by: "auto"')
        server = self.repair.index('"/api/workroom/repair"')
        self.assertLess(auto, server)
        self.assertIn('EidisRetry.run(key, day: day, by: "repair"', self.repair)
        self.assertIn("EidisRetry.stillFailed(key, day: day)", self.repair)

    def test_chain_waits_while_repairing(self):
        self.assertIn("if EidisRepair.repairRunning() { return false }", self.chain)

    def test_never_retries_publishing(self):
        for key in ("위키 발행", "인스타", "Threads"):
            self.assertNotIn(f'"{key}"', self.retry.split("nonisolated static let keys")[1].split("\n")[0])

    def test_workroom_shows_retry(self):
        self.assertIn("applyRetries(&r, day: day, ledger: EidisRetry.ledger())", self.room)
        self.assertIn("🔁 다시 하는 중", self.room)


class CodexLimitNight(unittest.TestCase):
    """2026-12-05: Codex 한도면 ①·②는 풀린 뒤로 미루고(오늘 못 풀리면 건너뜀) 나머지는 먼저, 다시 하기·수리공은 안 부른다."""

    def test_wiring(self):
        src = Path(__file__).resolve().parents[1] / "macos/Sources/EidisMac"
        chain = (src / "EidisNightChain.swift").read_text()
        policy = (src / "JarvisKnowledgeNightPolicy.swift").read_text()
        repair = (src / "EidisRepair.swift").read_text()
        room = (src / "EidisWorkroom.swift").read_text()
        self.assertIn("if step.usesCodex, EidisCodexLimit.active() || EidisCodexLimit.skipTonight() { return false }", chain)
        self.assertIn("!codexWaiting(other)", chain)
        self.assertIn("await probeCodexIfDue(m)", chain)
        self.assertIn("if EidisCodexLimit.active(now: date) { return nil }", policy)
        self.assertIn("EidisCodexLimit.codexKeys.contains(p.key), EidisCodexLimit.active()", repair)
        self.assertIn("Codex 한도 · ", room)


class NoFakeFixes(unittest.TestCase):
    """2026-12-06: Knowledge가 이미지 403으로 0편인데 작업실엔 '고침', 다시 하기는 실패 메모(result.md)를 '등록만 실패'로 보고 헛돌았다."""

    def setUp(self):
        src = Path(__file__).resolve().parents[1] / "macos/Sources/EidisMac"
        self.retry = (src / "EidisRetry.swift").read_text()
        self.room = (src / "EidisWorkroom.swift").read_text()
        self.bay = (src / "JarvisAgentTerminalBay.swift").read_text()
        self.wiki = (src / "JarvisWikiNightShift.swift").read_text()

    def test_stage_retry_needs_real_article(self):
        body = self.retry.split("func unstagedKnowledge")[1].split("func stageKnowledge")[0]
        self.assertIn('appendingPathComponent("cover.png")', body)
        self.assertNotIn('"result.md"', body)

    def test_chain_fix_is_not_shown_as_fixed_when_still_failed(self):
        self.assertIn("if chain, row.tone == .fail {", self.room)
        self.assertIn("오늘은 못 살림 · 코드는 고침(다음 밤부터)", self.room)

    def test_knowledge_retries_when_only_report(self):
        self.assertIn('!["article.md", "cover.png", "body-01.png"].contains(where: { run.hasArtifact($0) })', self.bay)
        self.assertIn("try? await Task.sleep(for: .seconds(180))", self.bay)

    def test_wiki_codex_can_find_node(self):
        self.assertIn("let nodeDir = (JarvisAIUpdateDaily.node as NSString).deletingLastPathComponent", self.wiki)


class RepairPerError(unittest.TestCase):
    """2026-12-11: 같은 날 다른 오류가 나면 다시 수리 사다리를 탄다 (12/10 20:41 유튜브 400이 바로 넘김이 된 일)."""

    def test_mark_is_per_error_with_daily_cap(self):
        self.assertIn('stringArray(forKey: key + ".errors")', SWIFT)
        self.assertIn('set(triedList + [Self.errorMark(p.detail)], forKey: key + ".errors")', SWIFT)
        self.assertIn("maxRepairsPerDay = 3", SWIFT)
        self.assertIn("tried.contains(errorMark(detail)) || tried.count >= maxRepairsPerDay", SWIFT)
        self.assertIn("if tried.isEmpty { return legacy }", SWIFT)
        self.assertNotIn("UserDefaults.standard.set(true, forKey: key)", SWIFT)


class NoBytecodeInBundle(unittest.TestCase):
    """2026-12-11: 앱 안 Python이 __pycache__를 번들에 써서 서명이 깨지고 새 빌드 설치가 거부됐다."""

    def test_app_python_never_writes_pyc(self):
        src = ROOT / "macos/Sources/EidisMac"
        self.assertIn('setenv("PYTHONDONTWRITEBYTECODE", "1", 1)', (src / "EidisMacApp.swift").read_text(encoding="utf-8"))
        self.assertIn('["-B", "-u", script.path, "--next"', (src / "JarvisCollector.swift").read_text(encoding="utf-8"))
        for f in ("EidisKnowledgeDesk.swift", "EidisAIUpdateDesk.swift"):
            self.assertIn('["-B", "-u", script.path]', (src / f).read_text(encoding="utf-8"))


class InstallWaitsForDesks(unittest.TestCase):
    """2026-12-11 12:42: 자동 설치가 막 시작한 AI Update 작업대를 죽였다 — 수집기·작업대도 '도는 일'로 본다."""

    def test_desks_count_as_running(self):
        for k in ("if JarvisCollector.shared.running {", "if EidisAIUpdateDesk.shared.running {", "if EidisKnowledgeDesk.shared.running {"):
            self.assertIn(k, ROOM)
        self.assertIn("guard r.now.isEmpty else", SWIFT)
        self.assertLess(SWIFT.index("guard r.now.isEmpty else"), SWIFT.index("if installIfPending()"))
