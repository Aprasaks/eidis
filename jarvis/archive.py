"""EIDIS 드라이브 보관함 — 만든 것은 구글 드라이브에, 맥에는 코드·기록만.

2026-12-06 DECHIVE: "구글 드라이브 5TB거든 … 완성본이나 썼던 이미지나 영상을 하루하루 넣고 맥북은 코드 빼고 싹 지우면 되니까"
                    "파일 지우는 중, 파일 업로드 하는 걸 이디스에서도 볼 수 있게"

- 하루 한 번 (08:15 뒤 · 밤 사슬·아침 Threads가 끝난 뒤) 끝난 결과물 폴더를 rclone으로 `gdrive:EIDIS 보관함/YYYY/MM/DD/<종류>/<이름>`에 올린다.
- 올린 뒤 `rclone check --one-way`(드라이브 md5와 하나하나 대조)가 통과한 것만 맥에서 지운다.
  지우는 것은 그림·영상·소리 파일뿐 — md·json·txt 같은 글과 기록은 맥에 남긴다 (작업실·게시기·수리공이 읽는다).
- 끝난 것만: 만든 지 3일이 지났고, 승인 대기·게시 전이 아닌 것. 대기열(queue)·코드·DB·모델은 절대 대상이 아니다.
- 2026-12-07 DECHIVE: 올릴 것은 "완성본"만, 2026-12-06 이후 만든 것만 (SINCE).
  라디오 완성 영상·표지, @eidis.ai 인스타 upload/ 슬라이드·스레드 게시 그림(게시된 것만), dechive.wiki 캐러셀, Knowledge·AI Update 그림.
  작업 중간 재료(라디오 work_ 폴더, 인스타 시안·테스트 폴더, 음성 원본)·작업 일지·기억 DB 백업은 올리지 않는다.
- 어떤 파일이 드라이브 어디에 있는지는 manifest.jsonl에 남는다 (나중에 다시 받아 올 때).
- 작업실이 보는 것: status.json (지금 올리는/확인하는/지우는 파일, 몇 번째, 진행률, 오늘 올린 양·비운 양, 최근 줄).
- 드라이브 연결(rclone config `gdrive`, scope=drive.file — rclone이 만든 파일만 보인다)은 DECHIVE가 브라우저에서 허용했다.
  이 모듈은 rclone 설정 파일(토큰)을 읽지 않는다. rclone 명령만 부른다.
- 끄기: ~/.jarvis-lab/archive/paused 파일 또는 EIDIS_ARCHIVE=0.
"""
from __future__ import annotations

from datetime import datetime, timedelta, timezone
import json
import logging
import os
from pathlib import Path
import re
import shutil
import subprocess
import threading
import time

HOME = Path.home()
LAB = HOME / ".jarvis-lab"
ROOT = LAB / "archive"
KST = timezone(timedelta(hours=9))
REMOTE = "gdrive:EIDIS 보관함"
START_MINUTE = 8 * 60 + 15
END_MINUTE = 23 * 60 + 30          # 밤 사슬(23:55~) 전에는 끝낸다 — 새 항목을 시작하지 않는다
MIN_AGE_DAYS = 3
SINCE = datetime(2026, 12, 6, tzinfo=KST).timestamp()   # 이보다 먼저 만든 것은 보관 대상이 아니다
NOT_FINAL = re.compile(r"확인|미리보기|시안|테스트|_src|src\.|test|draft|preview", re.I)   # 완성본 폴더에 섞인 확인용·재료 파일
FINAL = {".mp4", ".mov", ".m4v", ".webm", ".png", ".jpg", ".jpeg", ".webp"}   # 라디오 폴더 바로 아래의 완성본 (음성 원본 mp3·wav는 빼고)
MEDIA = {".png", ".jpg", ".jpeg", ".webp", ".gif", ".heic", ".mp4", ".mov", ".m4v", ".webm", ".mkv",
         ".wav", ".mp3", ".m4a", ".aac", ".flac", ".aiff", ".zip"}
EXCLUDE = ["node_modules/**", ".git/**", ".venv/**", "venv/**", "__pycache__/**", ".DS_Store"]
ITEM_TIMEOUT = 3 * 3600
STALL_SECONDS = 10 * 60            # 올린 양이 10분 동안 그대로면 멈춘 것으로 본다
# 2026-12-06: rclone 공용 키는 구글 한도(rateLimitExceeded)에 걸려 0.7KB/s로 멈췄다 → 개인 키(eidis-drive)로 바꾸고, 동시 전송·조각 크기를 키운다.
SPEED = ["--transfers", "6", "--checkers", "8", "--drive-chunk-size", "64M",
         "--retries", "3", "--low-level-retries", "5", "--timeout", "2m"]
RATE_LIMIT = ("rateLimitExceeded", "userRateLimitExceeded", "quotaExceeded")


def _now() -> datetime:
    return datetime.now(KST)


def _iso() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")


def _read(path: Path, default=None):
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return default


def _write(path: Path, data) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(data, ensure_ascii=False, indent=1), encoding="utf-8")
    tmp.replace(path)


def human(n: float) -> str:
    for unit in ("B", "KB", "MB", "GB"):
        if n < 1024 or unit == "GB":
            return f"{n:.0f}{unit}" if unit in ("B", "KB") else f"{n:.1f}{unit}"
        n /= 1024
    return f"{n:.1f}GB"


def newest_mtime(path: Path) -> float:
    if path.is_file():
        return path.stat().st_mtime
    # 폴더 자체의 시각은 보지 않는다 (지우기·옮기기만 해도 바뀐다) — 안의 파일 중 가장 최근 것
    latest = 0.0
    for dirpath, dirnames, filenames in os.walk(path):
        dirnames[:] = [d for d in dirnames if d not in ("node_modules", ".git", ".venv", "venv", "__pycache__")]
        for name in filenames:
            try:
                latest = max(latest, os.lstat(os.path.join(dirpath, name)).st_mtime)
            except OSError:
                pass
    return latest or (path.stat().st_mtime if path.exists() else 0.0)


def media_files(path: Path) -> list[Path]:
    """지울 수 있는 파일 (그림·영상·소리·압축). 링크는 따라가지 않는다."""
    if path.is_file():
        return [path] if path.suffix.lower() in MEDIA and not path.is_symlink() else []
    out = []
    for dirpath, dirnames, filenames in os.walk(path):
        dirnames[:] = [d for d in dirnames if d not in ("node_modules", ".git", ".venv", "venv", "__pycache__")]
        for name in filenames:
            p = Path(dirpath) / name
            if p.suffix.lower() in MEDIA and not p.is_symlink():
                out.append(p)
    return out


# ---- 무엇을 보관하나 (종류, 맥 폴더, 항목 고르기, 끝났는지)

def _json_status(folder: Path) -> str:
    meta = _read(folder / "meta.json", {}) or {}
    return str(meta.get("status") or "")


def carousel_done(folder: Path, age_days: float) -> bool:
    """@dechive.wiki 캐러셀: Threads까지 나갔거나, 거절·실패로 끝났거나, 2주가 지났을 때."""
    status = _json_status(folder)
    if status in ("rejected", "failed", "dryrun"):
        return True
    if status == "posted" and (folder / "threads-publish.json").exists():
        return True
    return age_days >= 14 and status not in ("review", "approved", "running", "interrupted", "staged")


def knowledge_done(folder: Path, age_days: float) -> bool:
    """Knowledge: 공개됐거나 2주가 지났을 때 (등록만 된 글의 그림은 복구에 다시 쓰일 수 있다)."""
    return (folder / "sanity-publish.json").exists() or age_days >= 14


def always_done(folder: Path, age_days: float) -> bool:
    return True


def ai_update_done(folder: Path, age_days: float) -> bool:
    return age_days >= 7


def ig_post_done(folder: Path, age_days: float) -> bool:
    """@eidis.ai 인스타 글 폴더의 upload/: ig/posted에 같은 이름(번호 뺀 부분)이 있고, 대기열에 없을 때."""
    post = folder.parent
    base = post.parent / "ig"
    slug = re.sub(r"^\d+-", "", post.name)
    if (base / "queue" / f"{post.name}.md").exists():
        return False
    return any(p.stem.endswith(slug) for p in (base / "posted").glob("*.md"))


def threads_posted(folder: Path, age_days: float) -> bool:
    """@eidis.ai 스레드 그림: threads/posted/<같은 이름>.md가 있을 때만."""
    return (folder.parent.parent / "posted" / f"{folder.stem}.md").exists()


SOURCES = [
    # (종류 이름, 맥 폴더, 고를 것, 끝났는지, 제외할 이름)
    # 고를 것: dirs | dirs:<접두사> | files | files:final (FINAL 확장자만) | upload-dirs (글 폴더 안 upload/만)
    ("라디오 완성본", HOME / "Desktop/dechive-radio", "files:final", always_done, ()),
    ("eidis.ai 인스타", HOME / "Desktop/eidis-instagram", "upload-dirs", ig_post_done, ("00-format", "threads", "ig", "brand")),
    ("eidis.ai 스레드", HOME / "Desktop/eidis-instagram/threads/img", "files", threads_posted, ()),
    ("dechive.wiki 캐러셀", LAB / "sns-carousel/runs", "dirs", carousel_done, ()),
    ("Knowledge", LAB / "knowledge-pilot/runs", "dirs", knowledge_done, ()),
    ("AI Update", LAB / "ai-update/runs", "dirs", ai_update_done, ()),
]


def candidates(now: float | None = None, done: dict | None = None) -> list[dict]:
    """보관할 항목: 만든 지 3일 지났고, 끝났고, 맥에 지울 파일이 남아 있는 것."""
    now = now or time.time()
    done = done or {}
    out = []
    for kind, root, pick, finished, skip in SOURCES:
        if not root.is_dir():
            continue
        for entry in sorted(root.iterdir()):
            name = entry.name
            if name.startswith(".") or name in skip or entry.is_symlink():
                continue
            if pick.startswith("files"):
                allowed = FINAL if pick == "files:final" else MEDIA
                if not entry.is_file() or entry.suffix.lower() not in allowed:
                    continue
                if pick == "files:final" and NOT_FINAL.search(entry.stem):
                    continue
            elif pick == "upload-dirs":
                if not entry.is_dir() or not (entry / "upload").is_dir():
                    continue
                entry = entry / "upload"
            elif pick.startswith("dirs"):
                prefix = pick.partition(":")[2]
                if not entry.is_dir() or not name.startswith(prefix):
                    continue
            mtime = newest_mtime(entry)
            age = (now - mtime) / 86400
            # 이름이 날짜로 시작하면(캐러셀 20261204-…) 그 날짜로 만든 날을 본다 — 나중에 기록 파일만 바뀐 옛 작업은 빼려고
            stamp = re.match(r"(20\d{6})", name)
            made = datetime.strptime(stamp.group(1), "%Y%m%d").replace(tzinfo=KST).timestamp() if stamp else mtime
            if made < SINCE or mtime < SINCE or age < MIN_AGE_DAYS or not finished(entry, age):
                continue
            files = media_files(entry)
            if not files:
                continue
            day = datetime.fromtimestamp(mtime, KST)
            remote = f"{REMOTE}/{day:%Y/%m/%d}/{kind}/{name}"
            out.append({"kind": kind, "path": str(entry), "name": name, "remote": remote,
                        "files": len(files), "bytes": sum(f.stat().st_size for f in files), "is_file": entry.is_file()})
    return out


class DriveArchive:
    def __init__(self, root: Path | None = None, rclone: str | None = None):
        self.root = root or ROOT
        self.rclone = rclone or shutil.which("rclone") or "/opt/homebrew/bin/rclone"
        self.lock = threading.Lock()
        self.running = False
        self.loop: threading.Thread | None = None
        self.proc: subprocess.Popen | None = None
        self.rate_limited = False

    # ---- 기록
    @property
    def status_path(self) -> Path:
        return self.root / "status.json"

    def status(self) -> dict:
        data = _read(self.status_path, {}) or {}
        data["paused"] = self.paused()
        data["connected"] = Path(self.rclone).exists()
        return data

    def _save(self, **changes) -> dict:
        data = _read(self.status_path, {}) or {}
        data.update(changes)
        data["updated_at"] = _iso()
        _write(self.status_path, data)
        return data

    def _say(self, line: str) -> None:
        data = _read(self.status_path, {}) or {}
        log = (data.get("log") or [])[-11:] + [f"{_now():%H:%M} {line}"]
        self._save(log=log)

    def _manifest(self, rows: list[dict]) -> None:
        self.root.mkdir(parents=True, exist_ok=True)
        with open(self.root / "manifest.jsonl", "a", encoding="utf-8") as f:
            for row in rows:
                f.write(json.dumps(row, ensure_ascii=False) + "\n")

    def paused(self) -> bool:
        return os.environ.get("EIDIS_ARCHIVE", "1") == "0" or (self.root / "paused").exists()

    # ---- 시간표
    def start_loop(self) -> None:
        if self.loop:
            return
        self.loop = threading.Thread(target=self._loop, daemon=True, name="eidis-archive")
        self.loop.start()
        logging.info("EIDIS 드라이브 보관함: 매일 08:15 뒤 한 번")

    def _loop(self) -> None:
        time.sleep(90)
        while True:
            try:
                self.tick()
            except Exception:  # noqa: BLE001 — 보관함이 서버를 넘어뜨리지 않게
                logging.exception("EIDIS archive tick failed")
            time.sleep(300)

    def due(self, now: datetime | None = None) -> bool:
        now = now or _now()
        minute = now.hour * 60 + now.minute
        if not (START_MINUTE <= minute < END_MINUTE) or self.paused() or self.running:
            return False
        return (_read(self.status_path, {}) or {}).get("last_day") != now.strftime("%Y-%m-%d")

    def tick(self, now: datetime | None = None) -> bool:
        if not self.due(now):
            return False
        return self.start()

    def start(self) -> bool:
        with self.lock:
            if self.running:
                return False
            self.running = True
        threading.Thread(target=self._run_safely, daemon=True, name="eidis-archive-run").start()
        return True

    def _run_safely(self) -> None:
        try:
            self.run()
        except Exception as exc:  # noqa: BLE001
            logging.exception("EIDIS archive run failed")
            self._save(state="failed", error=str(exc)[:200], phase="", current=None)
        finally:
            self.running = False

    # ---- 실행
    def run(self) -> dict:
        day = _now().strftime("%Y-%m-%d")
        prev = _read(self.status_path, {}) or {}
        today = prev.get("today") if prev.get("today_day") == day else None
        today = today or {"uploaded": 0, "freed": 0, "items": 0, "failed": 0}
        items = candidates()
        self._save(state="running", phase="준비", started_at=_iso(), total=len(items), index=0, error="",
                   today=today, today_day=day, current=None, progress="")
        self._say(f"보관 시작 · {len(items)}개 · {human(sum(i['bytes'] for i in items))}" if items else "보관할 것 없음")
        for n, item in enumerate(items, 1):
            minute = _now().hour * 60 + _now().minute
            if self.paused() or minute >= END_MINUTE:
                self._say("멈춤 (시간 끝 또는 멈춤 스위치) · 남은 건 내일")
                break
            self._save(index=n, current={k: item[k] for k in ("kind", "name", "files", "bytes", "remote")})
            ok = self.archive_one(item, today)
            today["items" if ok else "failed"] += 1
            self._save(today=today)
            if self.rate_limited:
                self._say("구글 한도에 걸림 · 남은 건 내일 다시 (맥 파일은 그대로)")
                break
        state = "done" if today["failed"] == 0 else "partial"
        self._save(state=state, phase="", current=None, progress="", finished_at=_iso(), last_day=day)
        self._say(f"끝 · 올림 {human(today['uploaded'])} · 맥에서 비움 {human(today['freed'])}"
                  + (f" · 실패 {today['failed']}개" if today["failed"] else ""))
        return today

    def archive_one(self, item: dict, today: dict) -> bool:
        src = Path(item["path"])
        label = f"{item['kind']} · {item['name']}"
        # 1. 올리기
        self._save(phase="올리는 중", progress="")
        self._say(f"☁️ 올리는 중 · {label} ({item['files']}개 · {human(item['bytes'])})")
        if item["is_file"]:
            args = ["copyto", str(src), item["remote"]]
        else:
            args = ["copy", str(src), item["remote"]] + [x for pat in EXCLUDE for x in ("--exclude", pat)]
        code, out = self._rclone(args + SPEED + ["--stats", "2s", "--stats-one-line", "--stats-log-level", "NOTICE"], live=True)
        if code != 0 and any(word in out for word in RATE_LIMIT):
            self.rate_limited = True
        if code != 0:
            self._say(f"✗ 올리기 실패 · {label} · {self._last_error(out)}")
            return False
        # 2. 확인 (드라이브 md5와 하나하나 대조)
        self._save(phase="확인하는 중", progress="")
        self._say(f"🔎 드라이브와 대조 · {label}")
        if item["is_file"]:
            check = ["check", str(src.parent), item["remote"].rsplit("/", 1)[0], "--one-way", "--include", "/" + _glob_escape(src.name)]
        else:
            check = ["check", str(src), item["remote"], "--one-way"] + [x for pat in EXCLUDE for x in ("--exclude", pat)]
        code, out = self._rclone(check)
        if code != 0:
            self._say(f"✗ 대조 불일치 · {label} · 맥 파일은 그대로 둠")
            return False
        today["uploaded"] += item["bytes"]
        # 3. 맥에서 지우기 (그림·영상·소리만, 대조가 끝난 것만)
        self._save(phase="맥에서 지우는 중", progress="")
        files = media_files(src)
        freed, rows = 0, []
        for k, f in enumerate(files, 1):
            try:
                size = f.stat().st_size
                rel = f.name if item["is_file"] else str(f.relative_to(src))
                f.unlink()
                freed += size
                rows.append({"at": _iso(), "kind": item["kind"], "local": str(f), "remote": item["remote"] if item["is_file"]
                             else f"{item['remote']}/{rel}", "bytes": size})
            except OSError as exc:
                logging.warning("archive delete failed %s: %s", f, exc)
            if k % 20 == 0 or k == len(files):
                self._save(progress=f"{k}/{len(files)} · {human(freed)}")
        self._manifest(rows)
        today["freed"] += freed
        self._say(f"🧹 맥에서 지움 · {label} · {len(rows)}개 · {human(freed)}")
        return True

    def _rclone(self, args: list[str], live: bool = False) -> tuple[int, str]:
        cmd = [self.rclone] + args
        tail: list[str] = []
        errs: list[str] = []  # 2026-12-06: ERROR/Failed 줄 따로 보관 — stats NOTICE에 밀려 사라지지 않게
        started = time.time()
        moved, moved_at = "", time.time()
        try:
            self.proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                                         stdin=subprocess.DEVNULL)
            for line in self.proc.stdout:
                line = line.strip()
                if not line or "shared Google Drive client_id" in line:
                    continue
                tail = (tail + [line])[-20:]
                if "ERROR" in line or "Failed" in line:
                    errs = (errs + [line])[-5:]
                if live:
                    m = re.search(r"([\d.]+ ?\w?i?B) / ([\d.]+ ?\w?i?B), (\d+)%(?:, ([\d.]+ ?\w?i?B/s))?(?:, ETA (\S+))?", line)
                    if m and m.group(1) != moved:
                        moved, moved_at = m.group(1), time.time()
                    elif m and m.group(3) == "100":
                        moved_at = time.time()  # 2026-12-06: 100% 후 rclone이 Google Drive 확인 대기 중이면 stall로 오인하지 않게
                    if m:
                        speed = f" · {m.group(4)}" if m.group(4) else ""
                        eta = f" · {m.group(5)} 남음" if m.group(5) and m.group(5) != "-" else ""
                        self._save(progress=f"{m.group(3)}% · {m.group(1)} / {m.group(2)}{speed}{eta}")
                if live and time.time() - moved_at > STALL_SECONDS:
                    self.proc.kill()
                    tail.append("10분 동안 그대로라 멈췄어요 (rateLimitExceeded 또는 연결 끊김).")
                    break
                if time.time() - started > ITEM_TIMEOUT:
                    self.proc.kill()
                    tail.append("3시간을 넘겨 멈췄어요.")
                    break
            code = self.proc.wait()
        except OSError as exc:
            return 1, str(exc)
        finally:
            self.proc = None
        return code, "\n".join(errs or tail)  # 오류 줄이 있으면 stats에 우선해서 반환

    @staticmethod
    def _last_error(out: str) -> str:
        lines = [l for l in out.splitlines() if "ERROR" in l or "Failed" in l] or out.splitlines() or [""]
        return lines[-1][-120:]


def _glob_escape(name: str) -> str:
    return re.sub(r"([\\*?\[\]{}])", r"\\\1", name)
