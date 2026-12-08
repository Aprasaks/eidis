"""2026-12-04 DECHIVE: 자동화는 자정부터 아침 6시까지. 맥은 09시 뒤에 꺼져 있을 수 있다."""
import json
import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
MAC = ROOT / "macos/Sources/EidisMac"
CHAIN = (MAC / "EidisNightChain.swift").read_text(encoding="utf-8")


class NightChainSchedule(unittest.TestCase):
    def test_windows(self):
        self.assertIn("publishWindow = 0..<30", CHAIN)
        self.assertIn("instagramWindow = 0..<60", CHAIN)
        self.assertIn("chainWindow = 10..<(9 * 60)", CHAIN)
        self.assertIn("threadsWindow = (6 * 60)..<(8 * 60)", CHAIN)

    def test_order_one_at_a_time_with_give_up(self):
        self.assertIn("case knowledge, letter, wikiDraft, wikiVerify, sns, youtube, topicScout, phoneMemory", CHAIN)
        self.assertIn("if running(other) { return false }", CHAIN)
        self.assertIn("if other.rawValue < step.rawValue, !done(other), !codexWaiting(other) { return false }", CHAIN)
        self.assertIn("if Self.deskLineBusy() { return false }", CHAIN)
        self.assertNotIn("minute < other.giveUpMinute", CHAIN)

    def test_every_step_waits_for_its_turn(self):
        for name, needle in (("JarvisWikiNightShift.swift", "EidisNightChain.mayStart(.wikiDraft"),
                             ("JarvisCarouselRunner.swift", "EidisNightChain.mayStart(.wikiVerify)"),
                             ("JarvisLetterDaily.swift", "EidisNightChain.mayStart(.letter)"),
                             ("JarvisKnowledgeStats.swift", "EidisNightChain.mayStart(.topicScout"),
                             ("JarvisPhoneLearning.swift", "EidisNightChain.mayStart(.phoneMemory)"),
                             ("JarvisCarouselRunner.swift", "EidisNightChain.shared.start()")):
            self.assertIn(needle, (MAC / name).read_text(encoding="utf-8"), name)
        policy = (MAC / "JarvisKnowledgeNightPolicy.swift").read_text(encoding="utf-8")
        self.assertIn("static let startMinute = 10", policy)
        self.assertIn("static let deadlineMinute = 70", policy)

    def test_youtube_turn_goes_to_server_and_stays_awake(self):
        self.assertIn('"http://127.0.0.1:8765/api/youtube/night/run"', CHAIN)
        self.assertIn("beginActivity(options: [.idleSystemSleepDisabled]", CHAIN)
        self.assertIn("awakeFrom = 23 * 60 + 55", CHAIN)

    def test_one_morning_alarm(self):
        self.assertIn("morningWindow = (6 * 60)..<(9 * 60)", CHAIN)
        phone = (MAC / "JarvisPhoneLearning.swift").read_text(encoding="utf-8")
        self.assertNotIn("JarvisPushNotifier.shared.send(title: \"🧠 기억할까요?", phone)


class YouTubeNightRun(unittest.TestCase):
    def _night(self, root, connected=True, proposer_due=False):
        from jarvis.youtube_night import YouTubeNight
        import threading
        calls = []

        class Worker:
            def __init__(self, name):
                self.name, self.lock, self.running = name, threading.Lock(), False
                self.recommending = False

        collector = Worker("collect")
        collector.enabled = True
        collector.yt = type("Y", (), {"status": lambda self: {"connected": connected}})()
        collector._state = {}
        collector.state = lambda: collector._state
        collector.latest = lambda: {"videos": []}

        def collect(kind):
            calls.append("collect"); collector._state["last_daily"] = __import__("jarvis.youtube_night", fromlist=["_today"])._today()
            collector.running = False
        collector._run_safely = collect
        judge = Worker("judge"); judge._state = {}; judge.state = lambda: judge._state

        def judging():
            calls.append("judge"); judge._state["last_day"] = __import__("jarvis.youtube_night", fromlist=["_today"])._today()
            judge.running = False
        judge._run_safely = judging
        proposer = Worker("propose"); proposer.due = lambda: proposer_due

        def proposing():
            calls.append("propose"); proposer.running = False
        proposer._run_safely = proposing
        radio = Worker("radio"); radio.due = lambda: True
        radio.start_recommend = lambda: calls.append("radio") or True
        return YouTubeNight(collector, judge, proposer, radio, root=Path(root)), calls

    def test_runs_in_order_once_a_day(self):
        with tempfile.TemporaryDirectory() as d:
            night, calls = self._night(d, proposer_due=True)
            night.running = True
            night._run_safely()
            self.assertEqual(calls, ["collect", "judge", "propose"])   # 라디오 추천은 2026-12-04에 뺐다
            state = json.loads((Path(d) / "night.json").read_text())
            self.assertEqual(state["state"], "done")
            self.assertFalse(night.start())          # 오늘은 이미 돌았다

    def test_skips_when_not_connected(self):
        with tempfile.TemporaryDirectory() as d:
            night, calls = self._night(d, connected=False)
            night.running = True
            night._run_safely()
            self.assertEqual(calls, [])
            self.assertEqual(json.loads((Path(d) / "night.json").read_text())["state"], "skipped")

    def test_auto_ticks_removed_from_server(self):
        server = (ROOT / "jarvis/server.py").read_text(encoding="utf-8")
        self.assertNotIn("self.youtube_proposer.tick()", server)
        self.assertNotIn("self.youtube_judge.tick()", server)
        self.assertIn('if path == "/api/youtube/night/run":', server)




class YouTubeNightReachable(unittest.TestCase):
    """2026-12-04 첫 밤: POST 허용 목록에 없어 404 → 유튜브 차례가 통째로 빠졌다."""
    def test_server_allows_the_night_run(self):
        server = (ROOT / "jarvis/server.py").read_text(encoding="utf-8")
        allow = server.split("def do_POST", 1)[1].split("알 수 없는 경로", 1)[0]
        self.assertIn('"/api/youtube/night/run"', allow)

    def test_app_retries_unless_started(self):
        self.assertIn("statusCode == 200", CHAIN)
        self.assertIn('["started"] as? Bool', CHAIN)


if __name__ == "__main__":
    unittest.main()
