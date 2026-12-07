"""2026-12-06 드라이브 보관함: 끝난 결과물만 올리고, 드라이브와 대조가 통과한 그림·영상만 맥에서 지운다."""
import json
import os
from pathlib import Path
import stat
import tempfile
import time
import unittest
from unittest import mock

from jarvis import archive

ROOT = Path(__file__).resolve().parents[1]


def touch(path: Path, data: bytes = b"x" * 100, age_days: float = 5) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
    t = time.time() - age_days * 86400
    os.utime(path, (t, t))
    return path


class Candidates(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.radio = self.tmp / "radio"
        self.carousel = self.tmp / "carousel"
        self.ig = self.tmp / "eidis-instagram"
        self.sources = [
            ("라디오 작업", self.radio, "dirs:work_", archive.always_done, ()),
            ("라디오 완성본", self.radio, "files", archive.always_done, ()),
            ("캐러셀", self.carousel, "dirs", archive.carousel_done, ()),
        ]
        self.since = 0

    def pick(self):
        with mock.patch.object(archive, "SOURCES", self.sources), mock.patch.object(archive, "SINCE", self.since):
            return {c["name"]: c for c in archive.candidates()}

    def test_old_finished_media_only(self):
        touch(self.radio / "work_ep1/mix.wav")
        touch(self.radio / "work_ep1/lines.json")
        touch(self.radio / "work_new/mix.wav", age_days=1)          # 3일 안 됨
        touch(self.radio / "brand/eidis.png")                      # work_ 아님
        touch(self.radio / "EP1.mp4")
        touch(self.radio / "EP1_script.txt")                       # 글은 대상 아님
        got = self.pick()
        self.assertEqual(set(got), {"work_ep1", "EP1.mp4"})
        self.assertEqual(got["work_ep1"]["files"], 1)
        self.assertIn("EIDIS 보관함/", got["EP1.mp4"]["remote"])

    def test_carousel_waits_for_threads(self):
        for name, status, threads in [("a", "posted", True), ("b", "posted", False), ("c", "review", False), ("d", "rejected", False)]:
            touch(self.carousel / name / "slide-01.png")
            touch(self.carousel / name / "meta.json", json.dumps({"status": status}).encode())
            if threads:
                touch(self.carousel / name / "threads-publish.json", b"{}")
        self.assertEqual(set(self.pick()), {"a", "d"})


    def test_only_since_cutoff(self):
        # 2026-12-07: 정한 날짜보다 먼저 만든 것은 올리지 않는다
        touch(self.radio / "EP_old.mp4", age_days=10)
        touch(self.radio / "EP_new.mp4", age_days=4)
        self.since = time.time() - 6 * 86400
        self.assertEqual(set(self.pick()), {"EP_new.mp4"})
        touch(self.carousel / "20261101-000000-aaaa/slide-01.png", age_days=4)   # 이름 날짜가 기준보다 앞
        touch(self.carousel / "20261101-000000-aaaa/meta.json", b'{"status": "rejected"}', age_days=4)
        self.assertNotIn("20261101-000000-aaaa", self.pick())

    def test_finals_only(self):
        self.sources = [
            ("라디오 완성본", self.radio, "files:final", archive.always_done, ()),
            ("eidis.ai 인스타", self.ig, "upload-dirs", archive.ig_post_done, ("ig", "threads")),
            ("eidis.ai 스레드", self.ig / "threads/img", "files", archive.threads_posted, ()),
        ]
        touch(self.radio / "EP1.mp4")
        touch(self.radio / "EP1_thumb.jpg")
        touch(self.radio / "EP1_음성_원본.mp3")                        # 음성 원본은 완성본이 아님
        touch(self.radio / "EP1_밝기_확인.jpg")                         # 확인용 그림
        touch(self.radio / "ident_미리보기.mp4")
        touch(self.ig / "03-free-ai-certs/upload/slide-01.jpg")
        touch(self.ig / "03-free-ai-certs/slide-01.png")              # upload/ 밖 시안은 안 올림
        touch(self.ig / "ig/posted/2026-12-04-brief01-free-ai-certs.md", b"x")
        touch(self.ig / "05-deadlines/upload/slide-01.jpg")
        touch(self.ig / "ig/queue/05-deadlines.md", b"x")              # 아직 대기열
        touch(self.ig / "T01-test/motion.mp4")                         # 테스트 폴더
        touch(self.ig / "threads/img/001-kokoro.png")
        touch(self.ig / "threads/posted/001-kokoro.md", b"x")
        touch(self.ig / "threads/img/004-wait.png")                    # 게시 전
        got = self.pick()
        self.assertEqual(set(got), {"EP1.mp4", "EP1_thumb.jpg", "03-free-ai-certs", "001-kokoro.png"})
        self.assertTrue(got["03-free-ai-certs"]["path"].endswith("03-free-ai-certs/upload"))


class ArchiveOne(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.fake = self.tmp / "rclone"
        # copy은 늘 성공, check는 CHECK_CODE로 결과를 정한다
        self.fake.write_text('#!/bin/bash\nif [ "$1" = "check" ]; then exit ${CHECK_CODE:-0}; fi\necho "Transferred: 1 MiB / 2 MiB, 50%, 3 MiB/s, ETA 1s"\nexit 0\n')
        self.fake.chmod(self.fake.stat().st_mode | stat.S_IEXEC)
        self.item_dir = self.tmp / "work_ep1"
        touch(self.item_dir / "mix.wav")
        touch(self.item_dir / "part0.mp4")
        touch(self.item_dir / "lines.json")
        self.arc = archive.DriveArchive(root=self.tmp / "state", rclone=str(self.fake))
        self.item = {"kind": "라디오 작업", "path": str(self.item_dir), "name": "work_ep1", "remote": "gdrive:x/work_ep1",
                     "files": 2, "bytes": 200, "is_file": False}

    def test_deletes_media_after_check(self):
        today = {"uploaded": 0, "freed": 0, "items": 0, "failed": 0}
        with mock.patch.dict(os.environ, {"CHECK_CODE": "0"}):
            self.assertTrue(self.arc.archive_one(self.item, today))
        self.assertFalse((self.item_dir / "mix.wav").exists())
        self.assertTrue((self.item_dir / "lines.json").exists())        # 기록은 남긴다
        self.assertEqual(today["freed"], 200)
        rows = (self.tmp / "state/manifest.jsonl").read_text().splitlines()
        self.assertEqual(len(rows), 2)
        self.assertIn("gdrive:x/work_ep1/", rows[0])

    def test_keeps_everything_when_check_fails(self):
        today = {"uploaded": 0, "freed": 0, "items": 0, "failed": 0}
        with mock.patch.dict(os.environ, {"CHECK_CODE": "1"}):
            self.assertFalse(self.arc.archive_one(self.item, today))
        self.assertTrue((self.item_dir / "mix.wav").exists())
        self.assertEqual(today["freed"], 0)

    def test_progress_is_visible(self):
        with mock.patch.dict(os.environ, {"CHECK_CODE": "0"}):
            self.arc.archive_one(self.item, {"uploaded": 0, "freed": 0, "items": 0, "failed": 0})
        status = self.arc.status()
        self.assertTrue(any("☁️ 올리는 중" in l for l in status["log"]))
        self.assertTrue(any("🧹 맥에서 지움" in l for l in status["log"]))


class RateLimit(unittest.TestCase):
    """2026-12-06: 공용 키가 구글 한도에 걸려 멈췄다 → 한도면 그날은 멈추고, 맥 파일은 그대로."""

    def test_rate_limit_stops_and_keeps_files(self):
        tmp = Path(tempfile.mkdtemp())
        fake = tmp / "rclone"
        fake.write_text('#!/bin/bash\necho "googleapi: Error 403: rateLimitExceeded"\nexit 1\n')
        fake.chmod(fake.stat().st_mode | stat.S_IEXEC)
        d = tmp / "work_ep1"
        touch(d / "mix.wav")
        arc = archive.DriveArchive(root=tmp / "state", rclone=str(fake))
        item = {"kind": "라디오 작업", "path": str(d), "name": "work_ep1", "remote": "gdrive:x/work_ep1",
                "files": 1, "bytes": 100, "is_file": False}
        self.assertFalse(arc.archive_one(item, {"uploaded": 0, "freed": 0, "items": 0, "failed": 0}))
        self.assertTrue(arc.rate_limited)
        self.assertTrue((d / "mix.wav").exists())

    def test_speed_and_stall_settings(self):
        src = (ROOT / "jarvis/archive.py").read_text(encoding="utf-8")
        self.assertIn('"--transfers", "6"', src)
        self.assertIn("STALL_SECONDS = 10 * 60", src)


class Wiring(unittest.TestCase):
    def test_server_app_and_workroom(self):
        server = (ROOT / "jarvis/server.py").read_text(encoding="utf-8")
        app = (ROOT / "app.py").read_text(encoding="utf-8")
        room = (ROOT / "macos/Sources/EidisMac/EidisWorkroom.swift").read_text(encoding="utf-8")
        live = (ROOT / "macos/Sources/EidisMac/EidisWorkroomLive.swift").read_text(encoding="utf-8")
        html = (ROOT / "macos/Resources/Art/EIDISRoom/eidis-room.html").read_text(encoding="utf-8")
        self.assertIn('"/api/archive"', server)
        self.assertIn('"/api/archive/run"', server)
        self.assertIn("server.archive.start_loop()", app)
        self.assertIn('name: "☁️ 드라이브 보관"', room)
        self.assertIn('name: "드라이브 보관"', room)
        self.assertIn('live["tone"] = "archive"', live)
        self.assertIn('case "drive":', (ROOT / "macos/Sources/EidisMac/EidisWorkroomRooms.swift").read_text(encoding="utf-8"))   # 2026-12-07 v4: 드라이브 방 상세
        self.assertIn("function renderWorkroomDash(d)", html)

    def test_never_reads_tokens_and_keeps_queue(self):
        src = (ROOT / "jarvis/archive.py").read_text(encoding="utf-8")
        self.assertNotIn("rclone.conf", src)
        self.assertIn('"threads", "ig"', src)
        self.assertIn('"check"', src)


if __name__ == "__main__":
    unittest.main()


class MonitorOpensWorkroom(unittest.TestCase):
    """2026-12-06 DECHIVE: "화면에 모니터 있잖아, 모니터를 누르면 작업실 화면으로 넘어가게"."""

    def test_wiring(self):
        html = (ROOT / "macos/Resources/Art/EIDISRoom/eidis-room.html").read_text(encoding="utf-8")
        room = (ROOT / "macos/Sources/EidisMac/JarvisRoom.swift").read_text(encoding="utf-8")
        overlay = (ROOT / "macos/Sources/EidisMac/JarvisFullscreenOverlay.swift").read_text(encoding="utf-8")
        self.assertIn("const MONITOR = { x: 115, y: 475, w: 265, h: 270 };", html)
        self.assertIn('return "monitor";', html)
        self.assertIn("eidis.hit(%.1f, %.1f)", room)
        self.assertIn('if what == "monitor" { onMonitor() }', room)
        self.assertIn("_ = await board.open(.workroom)", overlay.split("onMonitor:")[1][:600])


class CodexProbeNeedsExactOk(unittest.TestCase):
    """2026-12-06 DECHIVE: "코덱스 결제를 못해서" — 오류 출력의 "tokens used"를 ok로 읽어 한도를 지우면 안 된다."""

    def test_exact_ok_line(self):
        src = (ROOT / "macos/Sources/EidisMac/EidisCodexLimit.swift").read_text(encoding="utf-8")
        self.assertIn('$0.trimmingCharacters(in: .whitespaces).lowercased() == "ok"', src)
        self.assertNotIn('!out.lowercased().contains("ok")', src)
