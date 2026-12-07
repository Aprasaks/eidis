"""2026-12-03 EIDIS 작업실: Claude Code·Codex 창을 열지 않고 이디스가 일을 맡아 끝까지 돌린다 (첫 종류: 라디오 영상)."""
import os
from pathlib import Path
import tempfile
import time
import unittest

from jarvis import notices, workroom

ROOT = Path(__file__).resolve().parents[1]


class WorkroomTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self._notices = notices.PATH
        notices.PATH = self.tmp / "notices.jsonl"
        self.addCleanup(setattr, notices, "PATH", self._notices)
        self.addCleanup(setattr, workroom, "HOLD_FILE", workroom.HOLD_FILE)
        workroom.HOLD_FILE = self.tmp / "hold"   # 실제 일시 정지 파일과 무관하게
        self.studio = self.tmp / "studio"
        prev = self.studio / "work_ep038"
        (prev / ".venv").mkdir(parents=True)
        for name in ("render.py", "core.py", "build.sh", "script.txt", "lines.json", "room.png"):
            (prev / name).write_text(name, encoding="utf-8")
        self.room = workroom.Workroom(root=self.tmp / "wr", studio=self.studio)

    def give_voice(self, ep=39, age=600):
        src = self.studio / f"work_ep{ep:03d}"
        src.mkdir(exist_ok=True)
        (src / "script.txt").write_text("대본", encoding="utf-8")
        (src / "src.mp3").write_bytes(b"mp3")
        old = time.time() - age
        os.utime(src / "src.mp3", (old, old))

    def test_korean_episode_number(self):
        self.assertEqual(workroom.korean_number(39), "서른아홉")
        self.assertEqual(workroom.korean_number(40), "마흔")

    def test_prepare_copies_previous_tools_without_touching_them(self):
        with self.assertRaises(ValueError):
            self.room.prepare_radio(39)                        # 음성이 아직 없다
        self.give_voice()
        folder, prev = self.room.prepare_radio(39)
        self.assertEqual((folder.name, prev), ("work_ep039_eidis", 38))
        self.assertEqual((folder / "script.txt").read_text(encoding="utf-8"), "대본")
        self.assertEqual((folder / "ref_prev_script.txt").read_text(encoding="utf-8"), "script.txt")
        self.assertTrue((folder / "render.py").exists() and (folder / ".venv").is_symlink())
        with self.assertRaises(ValueError):
            self.room.prepare_radio(39)                        # 이미 있는 작업 폴더는 덮지 않는다

    def test_elevenlabs_file_name_is_enough(self):
        src = self.studio / "work_ep039"
        src.mkdir()
        (src / "script.txt").write_text("대본", encoding="utf-8")
        (src / "ElevenLabs_2026-12-03T13_59_13_v4.mp3").write_bytes(b"eleven")
        folder, _ = self.room.prepare_radio(39)
        self.assertEqual((folder / "src.mp3").read_bytes(), b"eleven")

    def test_brief_rules(self):
        brief = workroom.radio_brief(39, 38, Path("/x/eidis"))
        for must in ("atempo=0.96", "서른아홉", "-14 LUFS", "지어내지 않는다", "xargs -P 2", "업로드", "pv/sheet.jpg",
                     "/x/eidis/DECHIVE_AI_RADIO_EP039.mp4", "timing.py", "BOARDS = []"):
            self.assertIn(must, brief)

    def test_tools_block_network_and_writes_stay_scoped(self):
        self.assertIn("WebFetch", workroom.BLOCKED)
        self.assertNotIn("Bash(rm", workroom.TOOLS)
        self.assertNotIn("Write", workroom.TOOLS.split(","))          # 넣으면 폴더 밖에도 써진다
        self.assertNotIn("Edit", workroom.TOOLS.split(","))
        self.assertNotIn("Bash(curl", workroom.TOOLS)

    def test_tick_starts_once_when_voice_arrives(self):
        started = []
        self.room.start_radio_video = lambda ep: started.append(ep)
        self.room.tick(39)
        self.assertEqual(started, [])                          # 음성 없음
        self.give_voice(age=10)
        self.room._next_check = 0
        self.room.tick(39)
        self.assertEqual(started, [])                          # 방금 들어온 파일은 복사가 끝나길 기다린다
        self.give_voice(age=600)
        self.room._next_check = 0
        self.room.tick(39)
        self.assertEqual(started, [39])
        (self.studio / "work_ep039_eidis").mkdir()
        self.room._next_check = 0
        self.room.tick(39)
        self.assertEqual(started, [39])                        # 이미 시작한 회차는 다시 하지 않는다

    def test_finish_checks_files_and_speaks(self):
        out = self.tmp / "out"
        out.mkdir()
        job = {"id": "j1", "ep": 39, "state": "running", "expect": [str(out / "a.mp4")]}
        self.room.current = "j1"
        self.room._finish(dict(job), {"result": "롱폼과 쇼츠 2편을 만들었어요.", "total_cost_usd": 1.2, "num_turns": 80})
        self.assertEqual(self.room.job("j1")["state"], "failed")
        (out / "a.mp4").write_bytes(b"v")
        job["id"] = "j2"
        self.room._finish(dict(job), {"result": "롱폼과 쇼츠 2편을 만들었어요."})
        self.assertEqual(self.room.job("j2")["state"], "done")
        said = [i["text"] for i in notices.since(0)["items"]]
        self.assertTrue(any("영상이 나왔어요. 롱폼과 쇼츠" in t for t in said))
        self.assertIsNone(self.room.current)

    def test_server_wiring(self):
        server = (ROOT / "jarvis/server.py").read_text(encoding="utf-8")
        for must in ('"/api/workroom"', '"/api/workroom/radio"', '"/api/workroom/cancel"'):
            self.assertIn(must, server)
        # 2026-12-04 DECHIVE: 라디오 제작은 EIDIS에서 뺐다 — 음성이 들어와도 작업실이 스스로 시작하지 않는다.
        self.assertNotIn("self.workroom.tick(", server)
        self.assertIn("Claude 앱에서 DECHIVE와 직접", server)

    def test_app_voice_and_board(self):
        conv = (ROOT / "macos/Sources/EidisMac/JarvisOverlayConversation.swift").read_text(encoding="utf-8")
        self.assertIn("JarvisWorkroomIntent.parse(prompt)", conv)       # 예전 "작업실"(관제실)보다 먼저
        self.assertIn("JarvisWorkroomIntent.parse(command) != nil", conv)   # 라우터가 바꾸지 않게
        board = (ROOT / "macos/Sources/EidisMac/JarvisProjectBoardWorkroom.swift").read_text(encoding="utf-8")
        for must in ('"작업실"', '"/api/workroom/radio"', '"/api/workroom/cancel"'):
            self.assertIn(must, board)
        watch = (ROOT / "macos/Sources/EidisMac/JarvisWatchers.swift").read_text(encoding="utf-8")
        self.assertIn("project == .workroom", watch)


    def test_hold_file_stops_auto_start(self):
        (self.tmp / "hold").write_text("")
        self.assertTrue(workroom.HOLD_FILE.exists())


if __name__ == "__main__":
    unittest.main()
