"""EIDIS SNS 운영실 — @eidis.ai 스레드·인스타를 이디스가 시간 맞춰 알아서 운영한다.

2026-12-05 DECHIVE: "이거 이디스에 하나 추가하자 … 둘 다 해서 이디스는 항상 열어놓을 거니까 알아서 동작하는 그런 거 만들자"
→ 그동안은 Claude 앱의 예약 작업(eidis-threads-ops, eidis-instagram-daily)이 돌렸다. 이제 이디스 서버가 시간표대로
  `claude -p --chrome` 을 불러 같은 운영 규칙(PLAYBOOK)을 따르게 하고, 한 일이 있으면 이디스가 먼저 말한다.

- 규칙과 대기열은 ~/Desktop/eidis-instagram/ 에 있다: threads/PLAYBOOK.md · ig/PLAYBOOK.md (Claude 대화 세션이 고친다).
- 시간표 (KST): 스레드 08:30 짧은 글 · 12:30 짧은 글 · 20:30 메인 글 · 22:30 답글·기록·대기열, 인스타 19:00 하루 1개.
  늦게 켜졌으면 시작 시각부터 2시간 안에서만 따라잡는다. 한 번에 하나만 (크롬을 같이 쓰니까). 칸마다 하루 한 번.
- 기록: ~/.jarvis-lab/sns-ops/days/<날짜>.json · runs/<id>/ (BRIEF.md · stream.jsonl · OPS.json · job.json) · history.json
- 끄기: ~/.jarvis-lab/sns-ops/paused 파일, EIDIS_SNS_OPS=0, 또는 SNS 자동 게시 멈춤 토글(eidis.sns.autopost.paused).
- @dechive.wiki 자동 게시(JarvisThreadsPublisher·인스타 게시기)와는 다른 계정·다른 길이다. 그쪽은 건드리지 않는다.
"""
from __future__ import annotations

from datetime import datetime, timedelta, timezone
import json
import logging
import os
from pathlib import Path
import signal
import subprocess
import threading
import time

from . import notices
from .youtube_proposer import SECRET_WORDS, claude_executable

HOME = Path.home()
ROOT = HOME / ".jarvis-lab" / "sns-ops"
WORK = HOME / "Desktop" / "eidis-instagram"
LIBRARY = HOME / "Desktop" / "dechive-app-blog"
KST = timezone(timedelta(hours=9))
TIMEOUT = 50 * 60
CATCH_UP = 120          # 시작 시각부터 몇 분 안에서만 따라잡을지
MAX_TURNS = 200

# (채널, 칸, 시작 시각 분) — 시간 순서
SLOTS = [
    ("threads", "am", 8 * 60 + 30),
    ("threads", "noon", 12 * 60 + 30),
    ("instagram", "daily", 19 * 60),
    ("threads", "pm", 20 * 60 + 30),
    ("threads", "night", 22 * 60 + 30),
]
LABEL = {"threads": "스레드", "instagram": "인스타"}

TOOLS = ",".join([
    # Edit·Write는 넣지 않는다: --permission-mode acceptEdits + --add-dir 로 정한 폴더 안에서만 쓴다.
    "mcp__claude-in-chrome", "Read", "Glob", "Grep", "WebFetch", "WebSearch",
    "Bash(date:*)", "Bash(ls:*)", "Bash(cat:*)", "Bash(head:*)", "Bash(tail:*)", "Bash(grep:*)", "Bash(wc:*)",
    "Bash(sed:*)", "Bash(mv:*)", "Bash(cp:*)", "Bash(mkdir:*)", "Bash(cd:*)", "Bash(echo:*)", "Bash(printf:*)",
    "Bash(python3:*)", "Bash(node:*)", "Bash(bash:*)", "Bash(./render.sh:*)", "Bash(ffmpeg:*)", "Bash(sips:*)",
    "Bash(git status:*)", "Bash(git add:*)", "Bash(git commit:*)", "Bash(git push origin HEAD:main:*)",
    "Bash(git log:*)", "Bash(git diff:*)", "Bash(git -C:*)", "Bash(gh api:*)", "Bash(curl -s:*)", "Bash(curl -sI:*)",
])
BLOCKED = ",".join([
    "Task", "NotebookEdit", "Bash(rm:*)", "Bash(security:*)", "Bash(git reset:*)", "Bash(git push --force:*)",
    "Bash(git push -f:*)", "Bash(curl -X:*)", "Bash(curl -d:*)", "Bash(pip:*)", "Bash(npm:*)", "Bash(brew:*)",
])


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
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(data, ensure_ascii=False, indent=1), encoding="utf-8")
    tmp.replace(path)


def due(now: datetime, done: dict) -> tuple[str, str] | None:
    """지금 돌릴 칸. 시작 시각이 지났고 2시간 안이며 오늘 아직 안 돌린 칸 중 가장 이른 것."""
    minutes = now.hour * 60 + now.minute
    for channel, slot, start in SLOTS:
        key = f"{channel}-{slot}"
        if start <= minutes < start + CATCH_UP and key not in done:
            return channel, slot
    return None


def brief(channel: str, slot: str, folder: Path, now: datetime) -> str:
    when = now.strftime("%Y-%m-%d %H:%M")
    common = f"""## 공통
- 사용자(DECHIVE)에게 하는 말·기록은 전부 한국어. 이 작업은 이디스(EIDIS)가 시간표에 맞춰 혼자 돌리는 것이라 묻지 않고 규칙대로 한다.
- 브라우저: Claude in Chrome (mcp__claude-in-chrome__*). 크롬은 로그인돼 있다. `tabs_context_mcp(createIfEmpty)`로 내 탭을 열고 끝나면 닫는다.
  로그아웃돼 있으면 비밀번호를 넣지 말고 멈춘 뒤 OPS.json problem 칸에 적는다. 사진은 숨은 file-input 에 file_upload (파일창 클릭 금지).
- 크롬 확장이 "not connected" 라고 하면 python3 -c "import time;time.sleep(20)" 로 20초 쉬고 tabs_context_mcp 를 다시 부른다 (최대 3번). 그래도 안 되면 멈추고 problem 칸에 "크롬 확장이 연결되지 않았어요"라고 적는다.
- Claude in Chrome 허용 창이 시간 초과로 막히면 다시 시도하지 말고 멈춘 뒤 problem 칸에 "크롬에서 <사이트> 허용이 필요해요"라고 적는다
  (DECHIVE가 크롬 창에서 허용해야 한다. 허용 버튼은 절대 직접 누르지 않는다).
- 중간에 멈추더라도 OPS.json 은 꼭 쓴다.
- 규칙의 '하면 안 되는 것'(삭제·광고·설정·DM·맞팔·비밀번호·설치)은 절대 하지 않는다.
- 끝나면 반드시 `{folder}/OPS.json` 을 쓴다:
  {{"posted": [{{"title": "제목", "url": "글 주소"}}], "replies": 답한 수, "say": "이디스가 DECHIVE에게 먼저 말할 한국어 한 문장 (새 글을 올렸거나 의미 있는 답글·문제가 있을 때만, 아무 일 없으면 빈 문자열)", "problem": "막힌 것 (없으면 빈 문자열)"}}
- 마지막 답은 한국어 2~3줄 요약.
"""
    if channel == "threads":
        task = {
            "am": "[08:30 칸] queue/ 에서 type: short, slot: am (없으면 다른 slot 의 short) 중 status: ready, post_after ≤ 오늘 ≤ expires 인 가장 이른 글 1개 게시. short 가 없으면 게시는 건너뜀. 그다음 다른 사람의 AI·맥·오픈소스 글 2~3개에 진짜 도움 되는 답글.",
            "noon": "[12:30 칸] queue/ 에서 type: short, slot: noon (없으면 다른 slot 의 short) 중 조건 맞는 가장 이른 글 1개 게시. 없으면 건너뜀. 내 글에 새 답글이 있으면 답하기.",
            "pm": "[20:30 칸] type: main 글 1개 게시 (사진 + 본글 + 답글 체인, PLAYBOOK §5). log.md 에 오늘 main 이 이미 있으면 안 올림. 게시 후 남의 글 답글 3~5개.",
            "night": "[22:30 칸] 오늘 글과 최근 글에 달린 답글 전부 확인하고 반말로 답하기. 인사이트(팔로워, 30일 조회수)를 stats.csv 에 한 줄. 대기열 점검: expires 지난 글은 status: expired. ready short 가 4개 미만이면 short 초안 추가(질문형·한 줄 의견, 사실은 검증된 것만, 내 경험은 posted/ 와 LOG 의 실제 경험만). ready main 이 2개 미만이면 00-format/BACKLOG-from-letter.md 의 B 항목 하나를 공식 출처로 다시 확인해서 main 초안 + 이미지(./render.sh) 작성. 확인 못 한 사실은 안 씀. 설치·실행이 필요한 소재(A)는 안 씀.",
        }[slot]
        return f"""# 이디스 SNS 운영 — @eidis.ai 스레드 ({when} KST)

작업 폴더: `{WORK}/threads` — 먼저 `PLAYBOOK.md` 전체(특히 §0 시간표, §3 글 원칙, §5 올리는 방법, §7 입력 함정)를 읽고 그대로 따른다.
같은 폴더에 log.md · stats.csv · queue/ · posted/ 가 있다.

## 이번 칸
{task}

- 주소는 무조건 https://www.threads.com/ — threads.net 은 열지 않는다 (크롬 허용이 threads.com 에만 있음).
- 모든 게시: 주제 칸("커뮤니티 또는 주제")에 AI Threads. 게시 전 답글마다 zoom 으로 확대해 오타(한글 받침 꼬임) 확인, 링크 미리보기 카드 제거.
  게시 후 글 페이지에서 전부 올라갔는지 확인 → 파일을 posted/ 로 옮기고 맨 위에 url:, posted: 추가, log.md 한 줄.
- 어느 칸이든 내 글에 새 답글이 있으면 같이 답한다 (PLAYBOOK §4, 남의 글 답글은 하루 합계 10개 이하).

{common}"""
    return f"""# 이디스 SNS 운영 — @eidis.ai 인스타그램 ({when} KST)

작업 폴더: `{WORK}` — 먼저 `ig/PLAYBOOK.md` 전체를 읽고 그대로 따른다 (매일 할 일 순서, 하면 안 되는 것, 캐러셀 만들기,
dechive.app 자료실 페이지 올리기, Claude in Chrome 으로 게시하는 방법).

## 지킬 것 (PLAYBOOK 에도 있음)
- 인스타 게시는 하루 최대 1개. ig/log.md 에 오늘 날짜가 이미 있으면 게시하지 않고 댓글·숫자만.
- 검증된 것만: 숫자·날짜·조건은 오늘 공식 출처에서 다시 확인. 확인 못 한 문장은 지운다.
- 인스타 캡션 칸에서 Escape 절대 금지.
- 자료실 저장소({LIBRARY})에서는 내가 만든 파일만 커밋, `git push origin HEAD:main` 만.

{common}"""


def chrome_running() -> bool:
    return subprocess.run(["pgrep", "-x", "Google Chrome"], capture_output=True).returncode == 0


def ensure_chrome(wait: float = 20) -> bool:
    """크롬이 꺼져 있으면 뒤에서 켜고 확장이 붙을 때까지 기다린다 (2026-12-07 12:51 칸: 크롬이 꺼져 있어 실패)."""
    if chrome_running():
        return False
    try:
        subprocess.run(["open", "-g", "-a", "Google Chrome"], capture_output=True, timeout=30)
    except (OSError, subprocess.SubprocessError):
        logging.warning("크롬을 켜지 못했어요", exc_info=True)
        return False
    time.sleep(wait)
    return True


class SnsOps:
    def __init__(self, root: Path | None = None):
        self.root = root or ROOT
        self.lock = threading.Lock()
        self.proc: subprocess.Popen | None = None
        self.current: dict | None = None
        self.loop: threading.Thread | None = None

    # ---- 기록
    def day_path(self, day: str) -> Path:
        return self.root / "days" / f"{day}.json"

    def done(self, day: str) -> dict:
        data = _read(self.day_path(day), {})
        return data if isinstance(data, dict) else {}

    def _mark(self, day: str, key: str, state: str) -> None:
        data = self.done(day)
        data[key] = {"state": state, "at": _iso()}
        _write(self.day_path(day), data)

    def history(self) -> list[dict]:
        data = _read(self.root / "history.json", [])
        return data if isinstance(data, list) else []

    def _record(self, job: dict) -> None:
        keep = ("id", "channel", "slot", "state", "doing", "at", "finished_at", "say", "problem", "posted", "replies")
        items = [j for j in self.history() if j.get("id") != job["id"]] + [{k: job.get(k) for k in keep}]
        _write(self.root / "history.json", items[-200:])

    def status(self) -> dict:
        day = _now().strftime("%Y-%m-%d")
        return {"running": self.current, "today": self.done(day), "paused": self.paused(),
                "slots": [{"channel": c, "slot": s, "time": f"{m // 60:02d}:{m % 60:02d}"} for c, s, m in SLOTS],
                "recent": self.history()[-10:][::-1]}

    # ---- 멈춤
    def paused(self) -> bool:
        if os.environ.get("EIDIS_SNS_OPS", "1") == "0" or (self.root / "paused").exists():
            return True
        try:
            out = subprocess.run(["defaults", "read", "dev.dechive.eidis", "eidis.sns.autopost.paused"],
                                 capture_output=True, text=True, timeout=3).stdout.strip()
            return out in ("1", "true", "YES")
        except (OSError, subprocess.SubprocessError):
            return False

    # ---- 시간표
    def start_loop(self) -> None:
        if self.loop:
            return
        self.loop = threading.Thread(target=self._loop, daemon=True, name="eidis-sns-ops")
        self.loop.start()
        logging.info("EIDIS SNS 운영실: 스레드 08:30·12:30·20:30·22:30, 인스타 19:00 (KST)")

    def _loop(self) -> None:
        time.sleep(30)
        while True:
            try:
                self.tick()
            except Exception:  # noqa: BLE001 — 운영실이 서버를 넘어뜨리지 않게
                logging.exception("EIDIS SNS ops tick failed")
            time.sleep(60)

    def tick(self, now: datetime | None = None) -> dict | None:
        now = now or _now()
        if self.current or self.paused():
            return None
        nxt = due(now, self.done(now.strftime("%Y-%m-%d")))
        if not nxt:
            return None
        return self.start(*nxt, now=now)

    # ---- 실행
    def start(self, channel: str, slot: str, now: datetime | None = None) -> dict:
        if not any(channel == c and slot == s for c, s, _ in SLOTS):
            raise ValueError("모르는 칸이에요.")
        now = now or _now()
        day = now.strftime("%Y-%m-%d")
        with self.lock:
            if self.current:
                raise ValueError("다른 SNS 일을 하는 중이에요.")
            claude = claude_executable()
            if not claude:
                raise ValueError("Claude Code CLI를 찾지 못했어요.")
            job_id = now.strftime("%Y%m%d-%H%M%S") + f"-{channel}-{slot}"
            folder = self.root / "runs" / job_id
            folder.mkdir(parents=True, exist_ok=True)
            (folder / "BRIEF.md").write_text(brief(channel, slot, folder, now), encoding="utf-8")
            job = {"id": job_id, "day": day, "channel": channel, "slot": slot, "folder": str(folder),
                   "state": "running", "at": _iso(), "doing": "규칙 읽는 중"}
            self.current = job
            self._mark(day, f"{channel}-{slot}", "running")
            self._record(job)
        threading.Thread(target=self._run, args=(job, claude), daemon=True, name="eidis-sns-run").start()
        return job

    def _run(self, job: dict, claude: str) -> None:
        folder = Path(job["folder"])
        ensure_chrome()
        env = {k: v for k, v in os.environ.items() if not any(w in k.upper() for w in SECRET_WORDS)}
        env["PATH"] = ":".join([os.path.dirname(claude), "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin",
                                env.get("PATH", "")])
        cwd = WORK / "threads" if job["channel"] == "threads" else WORK
        cmd = [claude, "-p", f"{folder / 'BRIEF.md'} 를 읽고 그대로 끝까지 해. OPS.json 은 {folder} 에 써.",
               "--chrome", "--output-format", "stream-json", "--verbose", "--max-turns", str(MAX_TURNS),
               "--permission-mode", "acceptEdits", "--add-dir", str(folder), "--add-dir", str(WORK),
               "--allowedTools", TOOLS, "--disallowedTools", BLOCKED, "--no-session-persistence"]
        if job["channel"] == "instagram" and LIBRARY.is_dir():
            cmd[cmd.index("--allowedTools"):cmd.index("--allowedTools")] = ["--add-dir", str(LIBRARY)]
        result, started = None, time.time()
        try:
            with open(folder / "stream.jsonl", "w", encoding="utf-8") as log:
                self.proc = subprocess.Popen(cmd, cwd=cwd, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                             stderr=subprocess.STDOUT, text=True, start_new_session=True)
                for line in self.proc.stdout:
                    log.write(line)
                    log.flush()
                    try:
                        event = json.loads(line)
                    except ValueError:
                        continue
                    if not isinstance(event, dict):
                        continue
                    if event.get("type") == "result":
                        result = event
                    elif event.get("type") == "assistant":
                        for part in (event.get("message") or {}).get("content") or []:
                            if isinstance(part, dict) and part.get("type") == "tool_use":
                                job["doing"] = str(part.get("name", "")).replace("mcp__claude-in-chrome__", "크롬 ")[:80]
                                self._record(job)
                    if time.time() - started > TIMEOUT:
                        self._kill()
                        job["error"] = "50분을 넘겨 멈췄어요."
                        break
                self.proc.wait()
        except Exception as exc:  # noqa: BLE001
            job["error"] = str(exc)[:200]
        finally:
            self.proc = None
            self.finish(job, result)

    def finish(self, job: dict, result: dict | None) -> None:
        out = _read(Path(job["folder"]) / "OPS.json", {}) or {}
        out = out if isinstance(out, dict) else {}
        problem = str(out.get("problem") or job.get("error") or "")[:200]
        if not out and not problem:
            problem = "OPS.json 을 남기지 않고 끝났어요."
        posted = out.get("posted") if isinstance(out.get("posted"), list) else []
        job.update(state="failed" if problem and not posted else "done", finished_at=_iso(), problem=problem,
                   say=str(out.get("say") or "")[:300], posted=posted[:5],
                   replies=out.get("replies") if isinstance(out.get("replies"), int) else 0,
                   summary=str((result or {}).get("result") or "")[:600],
                   cost_usd=(result or {}).get("total_cost_usd"))
        _write(Path(job["folder"]) / "job.json", job)
        self.current = None
        self._mark(job["day"], f"{job['channel']}-{job['slot']}", job["state"])
        self._record(job)
        name = LABEL.get(job["channel"], job["channel"])
        if job["say"]:
            notices.post("sns", job["say"], "sns-" + job["id"])
        elif problem:
            notices.post("sns", f"{name} 운영 중에 막혔어요. {problem}"[:300], "sns-" + job["id"])

    def _kill(self) -> None:
        proc = self.proc
        if proc and proc.poll() is None:
            try:
                os.killpg(proc.pid, signal.SIGTERM)
            except (ProcessLookupError, PermissionError):
                pass
