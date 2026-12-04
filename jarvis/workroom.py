"""EIDIS 작업실 — DECHIVE가 Claude Code·Codex 창을 열지 않아도, 이디스가 맡은 일을 Claude Code로 끝까지 돌린다.

2026-12-03 DECHIVE: "내 진짜 목표는 codex랑 claudecode를 아예 안 여는 거. 앱이랑 CLI랑 별 차이가 없잖아."
               "이디스 안에 작업실을 만들어서 그 안에서 초안 다 작성하고, 파일 올리고, 캐러셀 만들고, 유튜브 작업하고."
→ 작업 하나 = 정해진 폴더 + 지시서(BRIEF.md) + 쓸 수 있는 도구 목록. 이디스가 `claude -p`를 그 폴더에서 돌리고,
  진행은 작업실 보드에, 끝나면 notices로 먼저 말한다.

첫 작업 종류: radio-video — 라디오 음성(src.mp3) + 대본으로 롱폼 · 쇼츠 2편 · 쇼츠 커버.
- 시험 기간(2026-12-03~): Claude Code(대화창)가 만드는 work_ep0NN 과 나란히 work_ep0NN_eidis 에서 따로 만든다.
  결과는 ~/Desktop/dechive-radio/eidis/ 에만. 지난 회차 폴더는 건드리지 않는다 (필요한 건 복사해 온다).
- 한 번에 작업 하나. 업로드·공개 설정·네트워크는 하지 않는다 (WebFetch·WebSearch 막음).
- 쓰기는 작업 폴더 안 (Claude Code acceptEdits는 작업 폴더 밖 편집을 막는다). 명령은 ffmpeg·python(.venv)·build.sh 등만.
"""
from __future__ import annotations

from datetime import datetime, timezone
import json
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import threading
import time

from . import notices
from .youtube_proposer import SECRET_WORDS, claude_executable

ROOT = Path.home() / ".jarvis-lab" / "workroom"
STUDIO = Path.home() / "Desktop" / "dechive-radio"
JOB_TIMEOUT = 4 * 3600           # 렌더까지 넉넉히 (3개씩 천천히 렌더 — 맥을 조용히)
MAX_TURNS = 400
TOOLS = ",".join([
    # Edit·Write는 여기 넣지 않는다: 넣으면 작업 폴더 밖에도 쓸 수 있다 (2026-12-03 시험에서 ../outside.txt가 써졌다).
    # 대신 --permission-mode acceptEdits가 작업 폴더(+ --add-dir 결과 폴더) 안의 편집만 받아 주고, 밖은 거절된다.
    "Read", "Glob", "Grep",
    "Bash(ffmpeg:*)", "Bash(ffprobe:*)", "Bash(.venv/bin/python:*)", "Bash(./build.sh:*)", "Bash(zsh build.sh:*)",
    "Bash(nice:*)", "Bash(ls:*)", "Bash(mkdir:*)", "Bash(cp:*)", "Bash(mv:*)", "Bash(wc:*)", "Bash(head:*)",
    "Bash(tail:*)", "Bash(cat:*)", "Bash(du:*)",
])
BLOCKED = "WebFetch,WebSearch,Task,NotebookEdit"
TOOL_FILES = ("align.py", "bgm.py", "build.sh", "core.py", "render.py", "shorts.py", "whisper_run.py", "pvsheet.py",
              "cover.py", "mid.py", "room.png")


def _now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _write_json(path: Path, data) -> None:
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(data, ensure_ascii=False, indent=1), encoding="utf-8")
    tmp.replace(path)


def _read_json(path: Path, default=None):
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return default


def korean_number(n: int) -> str:
    """39 → 서른아홉 (대본의 '서른아홉 번째 시간입니다' 읽는 법)."""
    tens = ["", "열", "스물", "서른", "마흔", "쉰", "예순", "일흔", "여든", "아흔"]
    ones = ["", "한", "두", "세", "네", "다섯", "여섯", "일곱", "여덟", "아홉"]
    if not 0 < n < 100:
        return str(n)
    word = tens[n // 10] + (ones[n % 10] if n % 10 else "")
    return {"한": "첫"}.get(word, word)


def previous_episode(studio: Path, ep: int) -> Path | None:
    """ep보다 앞선 회차 중 가장 최근의 완성 도구 폴더 (work_ep0NN, _eidis 아닌 것)."""
    found = []
    for p in studio.glob("work_ep0*"):
        m = re.fullmatch(r"work_ep0*(\d+)", p.name)
        if m and int(m.group(1)) < ep and (p / "render.py").exists():
            found.append((int(m.group(1)), p))
    return max(found)[1] if found else None


def voice_mp3(folder: Path) -> Path | None:
    """회차 음성: src.mp3가 있으면 그것, 없으면 폴더에서 가장 최근 mp3 (ElevenLabs 원래 이름 그대로 둬도 된다)."""
    if (folder / "src.mp3").exists():
        return folder / "src.mp3"
    mp3s = sorted(folder.glob("*.mp3"), key=lambda p: p.stat().st_mtime)
    return mp3s[-1] if mp3s else None


def radio_brief(ep: int, prev: int, out: Path) -> str:
    e, p = f"{ep:03d}", f"{prev:03d}"
    return f"""# EIDIS 작업실 · DECHIVE AI RADIO EP.{e} 영상

너는 DECHIVE AI RADIO 영상 제작자다. 이 폴더 안에서 EP.{e}을 끝까지 만든다. 사람에게 묻지 않는다 (아무도 답하지 않는다).
막히면 가장 안전한 쪽으로 정하고 REPORT.md의 "확인할 점"에 적는다.

## 입력 (이 폴더)
- script.txt — 이번 대본 (한 줄 = 한 문장). 바꾸지 않는다.
- src.mp3 — ElevenLabs 음성.
- room.png, core.py — 방 그림과 방 좌표. 그대로 쓴다.
- render.py · mid.py · shorts.py · cover.py · align.py · bgm.py · whisper_run.py · pvsheet.py · build.sh — 지난 회차(EP.{p})를 그대로 복사해 온 것. 이걸 고쳐서 EP.{e}을 만든다.
- ref_prev_script.txt, ref_prev_lines.json — EP.{p}의 대본과 줄 타이밍. render.py의 패널이 대본 어느 줄에 붙어 있었는지 보는 참고용.

## 순서
1. 음성: `ffmpeg -y -i src.mp3 -af atempo=0.96 -ar 48000 -ac 1 voice.wav` (DECHIVE가 정한 0.96배 — 더 느리면 늘어진다).
2. 타이밍: `.venv/bin/python whisper_run.py` → words.json. align.py의 SUB(영어·숫자를 소리 나는 대로 바꾸는 표)를 이번 대본에 맞게 고친다
   (회차는 ('{korean_number(ep)}','{ep}')). `.venv/bin/python align.py` → lines.json. cov < 0.8 줄이 있으면 SUB를 고쳐 다시.
3. 소리: 길이는 `.venv/bin/python render.py info`. `.venv/bin/python bgm.py bgm.wav <길이>`.
   mix.wav = voice.wav를 1.0초 늦춘 것 + bgm (bgm은 목소리보다 약 20dB 작게), 최종 loudnorm I=-14 LUFS, 48kHz 스테레오, 길이는 bgm과 같게.
4. 패널: render.py의 "EP.{p} panels" 구역(p_* 함수들, PANELS 목록, BOARDS 화이트보드 손글씨)과 mid.py를 이번 대본 내용으로 새로 쓴다.
   - 대본의 단락마다 패널 하나 (12~16개). 시각은 T(i)/E(i) (lines.json 줄 번호).
   - 화면에 넣는 말과 숫자는 대본에 있는 것만. 대본에 없는 사실·숫자·UI를 지어내지 않는다.
   - 스타일 (DECHIVE 규칙):
     · 화이트보드는 쓰지 않는다 (DECHIVE가 빼라고 함): BOARDS = []. 질문 대목은 화면 가운데 큰 글자 패널로.
     · 깨끗한 디지털 글자는 모니터에서 날아 나오는 패널 안에만.
     · 패널은 차분하게: 네온·글로우 없음, 영어 라벨·고정폭 글꼴 없음. 지난 회차 팔레트 그대로.
   - 첫 패널은 대본 첫 줄(훅)과 함께 바로 뜬다 — 첫 8초에 빈 화면이 없게.
5. 확인: `mkdir -p pv && .venv/bin/python pvsheet.py` → pv/sheet.jpg 를 Read로 직접 본다.
   글자 잘림·겹침·화면 밖으로 나감·빈 패널·대본과 다른 말을 고친다. 고칠 게 없을 때까지 (최대 4번).
6. 렌더: build.sh 마지막 ffmpeg 출력을 `{out}/DECHIVE_AI_RADIO_EP{e}.mp4` 로 고친다.
   조각 렌더는 한꺼번에 띄우지 말고 `xargs -P 2 -L 1 nice -n 20 .venv/bin/python render.py` 처럼 동시에 2개까지만 (CPU가 터진다고 DECHIVE가 말함). 느려도 괜찮다. 그다음 `./build.sh`.
7. 쇼츠 2편: shorts.py의 CLIPS를 이번 회차에서 가장 센 두 대목(질문이 나오고 30~50초 안에 답이 닫히는 곳)으로 고친다.
   번호는 지난 회차 번호 다음 (cover.py·shorts.py의 "DECHIVE 몰라도 되는 지식 #N" 참고).
   하나씩 차례로 렌더 → `{out}/EP{e}_clip1.mp4`, `{out}/EP{e}_clip2.mp4`. cover.py로 `{out}/EP{e}_clip1_thumb.jpg`, `_clip2_thumb.jpg`.
8. REPORT.md: 결과 파일과 길이(ffprobe), 패널 목록(시각 · 내용 한 줄), 쇼츠 두 대목, 확인할 점.
   마지막 답은 한국어 한두 문장 요약 (DECHIVE에게 이디스가 그대로 말한다).

## 하지 않는 것
- 업로드, 공개 설정, 인터넷. 이 폴더와 {out} 밖에 쓰기. 다른 회차 폴더 고치기.
"""


class Workroom:
    def __init__(self, root: Path | None = None, studio: Path | None = None):
        self.root, self.studio = root or ROOT, studio or STUDIO
        self.lock = threading.Lock()
        self.proc: subprocess.Popen | None = None
        self.current: str | None = None
        self.cancelled: str | None = None
        self._next_check = 0.0

    # ── 기록 ──────────────────────────────────────────────────────────
    def job_dir(self, job_id: str) -> Path:
        return self.root / "jobs" / job_id

    def job(self, job_id: str) -> dict | None:
        return _read_json(self.job_dir(job_id) / "job.json")

    def _save(self, job: dict) -> None:
        _write_json(self.job_dir(job["id"]) / "job.json", job)

    def jobs(self, n: int = 8) -> list[dict]:
        folder = self.root / "jobs"
        items = [_read_json(p / "job.json") for p in sorted(folder.iterdir())] if folder.is_dir() else []
        return [j for j in items if j][-n:]

    def status(self) -> dict:
        items = self.jobs()
        return {"running": self.current, "jobs": items[::-1]}

    # ── 라디오 영상 ───────────────────────────────────────────────────
    def prepare_radio(self, ep: int) -> tuple[Path, int]:
        source = self.studio / f"work_ep{ep:03d}"
        prev_dir = previous_episode(self.studio, ep)
        voice = voice_mp3(source)
        if voice is None:
            raise ValueError(f"EP.{ep:03d} 음성이 아직 없어요 (work_ep{ep:03d}/ 안에 mp3).")
        if not (source / "script.txt").exists():
            raise ValueError(f"EP.{ep:03d} 대본이 없어요 (work_ep{ep:03d}/script.txt).")
        if not prev_dir:
            raise ValueError("본으로 삼을 지난 회차 폴더가 없어요.")
        folder = self.studio / f"work_ep{ep:03d}_eidis"
        if folder.exists() and any(folder.iterdir()):
            raise ValueError(f"{folder.name} 폴더가 이미 있어요. 지우거나 옮긴 뒤에 다시 시켜 주세요.")
        folder.mkdir(parents=True, exist_ok=True)
        for name in TOOL_FILES:
            if (prev_dir / name).exists():
                shutil.copy2(prev_dir / name, folder / name)
        shutil.copy2(voice, folder / "src.mp3")
        shutil.copy2(source / "script.txt", folder / "script.txt")
        if (source / "room.png").exists():                     # 이번 회차 방 그림이 따로 있으면 그것
            shutil.copy2(source / "room.png", folder / "room.png")
        shutil.copy2(prev_dir / "script.txt", folder / "ref_prev_script.txt")
        if (prev_dir / "lines.json").exists():
            shutil.copy2(prev_dir / "lines.json", folder / "ref_prev_lines.json")
        venv = (prev_dir / ".venv").resolve()
        if venv.is_dir():
            (folder / ".venv").symlink_to(venv)
        prev = int(re.search(r"(\d+)$", prev_dir.name).group(1))
        return folder, prev

    def start_radio_video(self, ep: int) -> dict:
        with self.lock:
            if self.current:
                raise ValueError("작업실에서 다른 일을 하고 있어요.")
            if not claude_executable():
                raise ValueError("Claude Code CLI를 찾지 못했어요.")
            folder, prev = self.prepare_radio(ep)
            out = self.studio / "eidis"
            out.mkdir(exist_ok=True)
            brief = radio_brief(ep, prev, out)
            (folder / "BRIEF.md").write_text(brief, encoding="utf-8")
            job = {"id": time.strftime("%Y%m%d-%H%M%S") + f"-radio-ep{ep:03d}", "kind": "radio-video", "ep": ep,
                   "title": f"라디오 EP.{ep:03d} 영상", "folder": str(folder), "out": str(out),
                   "state": "running", "started_at": _now(), "turns": 0, "last": "지시서를 읽는 중", "tools": 0,
                   "expect": [str(out / f"DECHIVE_AI_RADIO_EP{ep:03d}.mp4"), str(out / f"EP{ep:03d}_clip1.mp4"),
                              str(out / f"EP{ep:03d}_clip2.mp4")]}
            self.current = job["id"]
            self._save(job)
        threading.Thread(target=self._run, args=(job,), daemon=True, name="eidis-workroom").start()
        notices.post("workroom", f"라디오 {ep}회차 영상 만들기를 시작했어요. 렌더까지 한두 시간 걸려요. 끝나면 말씀드릴게요.",
                     "start-" + job["id"])
        return job

    # ── 돌리기 ─────────────────────────────────────────────────────────
    def _run(self, job: dict) -> None:
        folder = Path(job["folder"])
        log_path = self.job_dir(job["id"]) / "stream.jsonl"
        claude = claude_executable()
        env = {k: v for k, v in os.environ.items() if not any(w in k.upper() for w in SECRET_WORDS)}
        env["PATH"] = ":".join([os.path.dirname(claude), "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin",
                                env.get("PATH", "")])
        cmd = [claude, "-p", "BRIEF.md를 읽고 그대로 끝까지 해. 결과 요약은 한국어 한두 문장.",
               "--output-format", "stream-json", "--verbose", "--max-turns", str(MAX_TURNS),
               "--permission-mode", "acceptEdits", "--add-dir", job["out"],
               "--allowedTools", TOOLS, "--disallowedTools", BLOCKED,
               "--no-session-persistence"]
        result, started = None, time.time()
        try:
            with open(log_path, "w", encoding="utf-8") as log:
                self.proc = subprocess.Popen(cmd, cwd=folder, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                             stderr=subprocess.STDOUT, text=True, start_new_session=True)
                for line in self.proc.stdout:
                    log.write(line)
                    log.flush()
                    event = self._event(line)
                    if event:
                        result = self._progress(job, event) or result
                    if time.time() - started > JOB_TIMEOUT:
                        self._kill()
                        job["error"] = "제한 시간(4시간)을 넘겼어요."
                        break
                code = self.proc.wait()
            job["exit"] = code
        except Exception as exc:
            job["error"] = str(exc)[:200]
        finally:
            self.proc = None
            self._finish(job, result)

    @staticmethod
    def _event(line: str) -> dict | None:
        try:
            event = json.loads(line)
        except ValueError:
            return None
        return event if isinstance(event, dict) else None

    def _progress(self, job: dict, event: dict) -> dict | None:
        if event.get("type") == "assistant":
            job["turns"] = job.get("turns", 0) + 1
            for part in (event.get("message") or {}).get("content") or []:
                if part.get("type") == "text" and part.get("text", "").strip():
                    job["last"] = " ".join(part["text"].split())[:160]
                elif part.get("type") == "tool_use":
                    job["tools"] = job.get("tools", 0) + 1
                    inp = part.get("input") or {}
                    what = inp.get("command") or inp.get("file_path") or ""
                    job["doing"] = (part.get("name", "") + " " + str(what))[:120]
            self._save(job)
        elif event.get("type") == "result":
            return event
        return None

    def _finish(self, job: dict, result: dict | None) -> None:
        missing = [p for p in job.get("expect", []) if not Path(p).exists()]
        if self.cancelled == job["id"]:
            job["state"] = "cancelled"
        elif not missing and not job.get("error"):
            job["state"] = "done"
        else:
            job["state"] = "failed"
            job.setdefault("error", "만들지 못한 파일: " + ", ".join(Path(p).name for p in missing))
        if result:
            job["summary"] = str(result.get("result") or "")[:600]
            job["cost_usd"] = result.get("total_cost_usd")
            job["turns_used"] = result.get("num_turns")
        job["finished_at"] = _now()
        self._save(job)
        self.current = None
        if job["state"] == "done":
            talk = f"라디오 {job['ep']}회차 영상이 나왔어요. " + (job.get("summary") or "")
        elif job["state"] == "cancelled":
            talk = f"라디오 {job['ep']}회차 영상 작업을 멈췄어요."
        else:
            talk = f"라디오 {job['ep']}회차 영상을 끝내지 못했어요. {job.get('error', '')}"
        notices.post("workroom", talk[:300], "finish-" + job["id"])

    def _kill(self) -> None:
        proc = self.proc
        if proc and proc.poll() is None:
            try:
                os.killpg(proc.pid, signal.SIGTERM)
            except (ProcessLookupError, PermissionError):
                pass

    def cancel(self) -> bool:
        if not self.current:
            return False
        self.cancelled = self.current
        self._kill()
        return True

    # ── 먼저 알아채기: 다음 회차 음성(work_ep0NN/src.mp3)이 들어오면 묻지 않고 시작한다 ──────────
    def tick(self, next_ep: int | None) -> None:
        if self.current or not next_ep or time.monotonic() < self._next_check:
            return
        self._next_check = time.monotonic() + 60
        if os.environ.get("EIDIS_WORKROOM_AUTO", "1") == "0":
            return
        mp3 = voice_mp3(self.studio / f"work_ep{next_ep:03d}")
        mine = self.studio / f"work_ep{next_ep:03d}_eidis"
        if mp3 is None or mine.exists() or time.time() - mp3.stat().st_mtime < 120:   # 다 복사될 때까지 2분 기다림
            return
        if any(j.get("ep") == next_ep and j.get("kind") == "radio-video" for j in self.jobs(50)):
            return
        try:
            self.start_radio_video(next_ep)
        except ValueError as exc:
            notices.post("workroom", f"라디오 {next_ep}회차 음성이 들어왔는데 영상 작업을 시작하지 못했어요. {exc}",
                         f"auto-fail-{next_ep}")
