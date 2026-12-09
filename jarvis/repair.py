"""EIDIS 수리공 — 작업실에 오류가 뜨면 이디스가 Claude Code(`claude -p`)를 불러 스스로 고친다.

2026-12-05 DECHIVE: "오류 생기면 이제 혼자서 알아서 고쳐야지 ㅠㅠ 왜 못 고치지 이거"
→ 지금까지는 오류를 "보여 주기"만 했고, 고치는 건 DECHIVE가 Claude Code 창을 열어 시켜야 했다.
  이제 앱(EidisRepair.swift)이 5분마다 작업실 보고서를 보고, 새 오류가 있으면 여기로 보낸다.
  수리공은 오류 하나마다 폴더(BRIEF.md)를 만들고 claude -p를 돌려
  ① 실제 로그·기록으로 원인을 찾고 ② 다시 안 나게 코드를 고치고 ③ 오늘 것을 되살릴 수 있으면 되살리고
  ④ 테스트·커밋·푸시하고 ⑤ REPAIR.json에 결과를 적는다.
  고쳤으면 ~/.jarvis-lab/workroom/fixes.json에 적어 작업실 역이 파란 "고침"이 되고, 이디스가 먼저 말한다.
  Swift를 고쳐 새 빌드가 필요하면 install-pending.json만 남기고, 앱이 도는 일이 없을 때 직접 설치한다.

지키는 것
- 한 번에 하나, 같은 날 같은 역은 한 번만 (앱이 기억한다). 45분이 넘으면 멈춘다.
- 게시·발행·업로드·삭제(인스타·Threads·Sanity 공개·YouTube)는 하지 않는다. 승인은 늘 DECHIVE 몫.
- 토큰·키체인·비밀 파일은 읽지 않는다. 다른 세션이 바꾼 파일은 커밋하지 않는다.
- 확실하지 않으면 고치지 않고 원인만 적는다 (fixed: false).
"""
from __future__ import annotations

from datetime import datetime, timezone
import json
import os
from pathlib import Path
import signal
import subprocess
import threading
import time

from . import errorbox, notices
from .youtube_proposer import SECRET_WORDS, claude_executable

HOME = Path.home()
ROOT = HOME / ".jarvis-lab" / "workroom"
# 서버는 앱 번들(JARVIS.app/Contents/Resources)에서 돈다 — 고칠 곳은 번들이 아니라 git 저장소.
REPO = Path(os.environ.get("EIDIS_REPO", HOME / "Documents" / "JARVIS-FULLSCREEN-PREVIEW"))
SITE = HOME / "Documents" / "ChatGPT" / "Dechive Site"
LAB = HOME / ".jarvis-lab"
TIMEOUT = 45 * 60
MAX_TURNS = 150
TOOLS = ",".join([
    # Edit·Write는 넣지 않는다: --permission-mode acceptEdits + --add-dir로 정한 폴더 안에서만 고칠 수 있다.
    "Read", "Glob", "Grep",
    "Bash(git status:*)", "Bash(git diff:*)", "Bash(git log:*)", "Bash(git show:*)", "Bash(git add:*)",
    "Bash(git commit:*)", "Bash(git push:*)", "Bash(git -C:*)",
    "Bash(python3:*)", "Bash(node:*)", "Bash(bash macos/scripts/package-app.sh:*)", "Bash(plutil:*)",
    "Bash(ls:*)", "Bash(cat:*)", "Bash(head:*)", "Bash(tail:*)", "Bash(grep:*)", "Bash(find:*)", "Bash(wc:*)",
    "Bash(sed -n:*)", "Bash(jq:*)", "Bash(date:*)", "Bash(cd:*)", "Bash(mkdir:*)", "Bash(cp:*)",
    f"Bash({HOME}/.nvm/versions/node/v24.7.0/bin/node:*)",
])
BLOCKED = "WebFetch,WebSearch,Task,NotebookEdit,Bash(rm:*),Bash(curl:*),Bash(security:*),Bash(git reset:*),Bash(git push --force:*)"

# 작업실 역 이름 → 먼저 볼 곳 (모르는 이름이면 EidisWorkroom.swift에서 그 줄을 만드는 곳부터 찾는다)
WHERE = {
    "Knowledge": "기록 ~/.jarvis-lab/knowledge-pilot/runs/<코드>-*/ (run-state.json · result.md · sanity-stage.json), "
                 "등록기 ~/Documents/ChatGPT/Dechive Site/scripts/jarvis-knowledge-import.mjs, "
                 "앱 macos/Sources/EidisMac/JarvisAgentTerminalBay.swift · JarvisWikiNightShift.swift",
    "인스타": "기록 ~/.jarvis-lab/sns-carousel/runs/*/ (run.log · publish.json · meta.json), 앱 JarvisInstagramPublisher.swift",
    "Threads": "기록 ~/.jarvis-lab/sns-carousel/runs/*/ (threads-publish.json 등), 앱 JarvisThreadsPublisher.swift",
    "SNS": "기록 ~/.jarvis-lab/sns-carousel/runs/*/run.log, 앱 JarvisCarouselRunner.swift",
    "위키 초안": "기록 ~/.jarvis-lab/wiki/drafts/*/state.json, 앱 JarvisWikiNightShift.swift · JarvisWikiApprovals.swift",
    "위키 검증": "기록 ~/.jarvis-lab/wiki/drafts/*/, 앱 JarvisWikiNightShift.swift",
    "위키 발행": "기록 ~/.jarvis-lab/wiki/drafts/*/state.json, 앱 JarvisWikiApprovals.swift",
    "레터": "기록 ~/.jarvis-lab/editorial/ · ~/.jarvis-lab/letter*, 앱 JarvisLetterDaily.swift · JarvisLetterPhone.swift",
    "유튜브": "서버 jarvis/youtube_*.py, 기록 ~/.jarvis-lab/youtube/",
    "유튜브 숫자 모으기": "서버 jarvis/youtube_collector.py · youtube_*.py, 기록 ~/.jarvis-lab/youtube/",
    "새 주제": "앱 EidisNightChain.swift (topicScout) · 관련 서버 코드",
    "기억 후보": "앱 JarvisPhoneLearning.swift",
    "폰 깨우기": "앱 EidisNightChain.swift (wakePhone)",
}


def _humanize(name: str, inp: dict) -> str:
    """작업대 한 줄 (EidisLive.tool과 같은 말)."""
    f = Path(str(inp.get("file_path") or "")).name
    cmd = str(inp.get("command") or "").replace("\n", " ").replace(str(Path.home()), "~")
    return {"Read": "📖 읽기 · " + f, "Write": "✍️ 쓰기 · " + f, "Edit": "✏️ 고치기 · " + f,
            "Bash": "▶ 실행 · " + cmd[:70], "Glob": "🔍 찾기 · " + str(inp.get("pattern") or "")[:40],
            "Grep": "🔍 찾기 · " + str(inp.get("pattern") or "")[:40]}.get(name, "🔧 " + name)


def _now() -> str:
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


def brief(name: str, detail: str, day: str, when: str) -> str:
    where = WHERE.get(name, "모르는 역이에요. macos/Sources/EidisMac/EidisWorkroom.swift에서 이 이름의 줄을 만드는 곳을 찾아 "
                            "어떤 파일·기록을 읽는지부터 따라가세요.")
    return f"""# 이디스 수리 작업 — {name}

작업실(EidisWorkroom)에 오류가 떴어요. DECHIVE는 자는 중이라, 이디스가 혼자 고쳐야 해요.

- 역: **{name}** ({day} · {when or '시각 모름'})
- 작업실에 뜬 문구: `{detail}`
- 먼저 볼 곳: {where}
- 저장소: 앱·서버 `{REPO}` (이 폴더가 작업 폴더) · 사이트 `{SITE}` · 기록 `{LAB}`
- 작업실 줄이 어떻게 만들어지는지: `macos/Sources/EidisMac/EidisWorkroom.swift`

## 할 일 (순서대로)
1. **원인 찾기** — 짐작하지 말고 실제 로그·기록 파일을 읽어서. 원문 오류 줄을 찾으면 그대로 적어 두세요.
2. **다시 안 나게 고치기** — 그 원인을 막는 가장 작은 코드 수정. 같은 종류의 실수(오타·형식 차이·일시적 한도 등)를
   스스로 견디게 만드는 쪽이 좋아요. 코드 주석에 날짜(2026-…)와 무엇 때문인지 한 줄.
3. **오늘 것 되살리기** — Knowledge 등록·위키 초안·위키 검증·레터·SNS·AI Update는 **앱이 다시 돌려요**:
   REPAIR.json에 fixed:true를 남기면 이디스가 그 단계를 한 번 더 해서 사슬을 이어 가요. 그러니 이 단계들은 직접 다시 돌리지 말고 고치기만 해요.
   그 밖의 역은 안전하게 다시 돌릴 수 있으면 다시 돌려요 (예: Knowledge 검토 등록은
   `cd "{SITE}" && {HOME}/.nvm/versions/node/v24.7.0/bin/node node_modules/.bin/sanity exec scripts/jarvis-knowledge-import.mjs --with-user-token -- --run-dir <실행 폴더> --mode stage`).
4. **확인** — `python3 -m unittest discover -s tests -p 'test_*.py'` 가 통과해야 해요. 테스트가 코드의 문자열을 고정하고
   있으면 바꾼 코드에 맞춰 같이 고쳐요. Swift를 바꿨으면 `macos/Resources/Info.plist`의 CFBundleVersion을 1 올리고
   `bash macos/scripts/package-app.sh` 로 빌드가 되는지만 확인 (**설치는 하지 마세요** — 앱이 직접 해요).
5. **커밋·푸시** — 내가 바꾼 파일만 `git add <파일>` (다른 세션이 바꾸던 파일은 건드리지 않기). 메시지는 한국어 한 줄 +
   빈 줄 + `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. 그다음 `git push origin HEAD:main`.
6. **REPAIR.json** — 이 폴더에 꼭 남겨요:
   `{{"fixed": true/false, "cause": "원인 한 줄", "note": "무엇을 고쳤는지 짧게 (커밋 해시)", "needs_install": true/false}}`
   needs_install은 Swift(앱)를 고쳐 새로 빌드했을 때만 true.

## 하지 말 것
- 게시·발행·업로드·삭제: 인스타·Threads 게시, Sanity 공개(publish), YouTube 변경, 메일 보내기. 승인은 DECHIVE 몫이에요.
  (이미 승인된 게시의 재시도도 하지 말아요 — 앱의 게시기가 스스로 다시 확인해요.)
- 기록·데이터 파일 지우기, 토큰·키체인·.env 읽기, 앱 끄기·설치, git reset/force push.
- 확실하지 않은 수정. 원인을 못 찾았거나 고치는 게 위험하면 고치지 말고 fixed:false와 원인·다음에 볼 곳만 적어요.

마지막 답은 한국어 한두 문장: 원인과 고친 것.
"""



def _box(write) -> None:
    """오류함 기록이 수리공을 넘어뜨리지 않게."""
    try:
        write()
    except Exception:  # noqa: BLE001
        pass

class Repairer:
    def __init__(self, root: Path | None = None):
        self.root = root or ROOT
        self.lock = threading.Lock()
        self.proc: subprocess.Popen | None = None
        self.current: dict | None = None

    @property
    def box_path(self) -> Path:
        """오류함 (~/.jarvis-lab/errors.json — 작업실 root의 한 칸 위 · 시험에선 임시 폴더)"""
        return self.root.parent / "errors.json"

    @property
    def list_path(self) -> Path:
        return self.root / "repairs.json"

    def history(self) -> list[dict]:
        data = _read(self.list_path, [])
        return data if isinstance(data, list) else []

    def _record(self, job: dict) -> None:
        items = [j for j in self.history() if j.get("id") != job["id"]] + [
            {k: job.get(k) for k in ("id", "day", "name", "state", "note", "cause", "at", "doing", "log", "finished_at")}]
        _write(self.list_path, items[-100:])

    def status(self) -> dict:
        return {"running": self.current, "repairs": self.history()[-10:][::-1]}

    def start(self, name: str, detail: str, day: str, when: str = "") -> dict:
        name, detail = str(name or "").strip()[:40], str(detail or "").strip()[:600]
        if not name or not detail or not (day.isdigit() and len(day) == 8):
            raise ValueError("name, detail, day(yyyyMMdd)가 필요해요.")
        with self.lock:
            if self.current:
                raise ValueError("다른 오류를 고치는 중이에요.")
            if os.environ.get("EIDIS_REPAIR", "1") == "0":
                raise ValueError("자동 수리가 꺼져 있어요 (EIDIS_REPAIR=0).")
            if not claude_executable():
                raise ValueError("Claude Code CLI를 찾지 못했어요.")
            job_id = time.strftime("%Y%m%d-%H%M%S") + "-repair"
            folder = self.root / "repairs" / job_id
            folder.mkdir(parents=True, exist_ok=True)
            (folder / "BRIEF.md").write_text(brief(name, detail, day, when), encoding="utf-8")
            job = {"id": job_id, "day": day, "name": name, "detail": detail, "folder": str(folder),
                   "state": "running", "at": _now(), "doing": "원인 찾는 중"}
            self.current = job
            self._record(job)
        threading.Thread(target=self._run, args=(job,), daemon=True, name="eidis-repair").start()
        # 2026-12-09 오류함: 시작은 말하지 않고 오류함에 '고치는 중'으로만 (말은 못 고쳤을 때 · 아침 요약에서)
        box = self.box_path
        _box(lambda: errorbox.update(errorbox.area_of(name), name + ":" + day, "고치기",
                                     "이디스 수리공(claude -p)이 원인을 찾아 고치는 중", path=box,
                                     title=f"{name} · {day[4:6]}/{day[6:]}", state="fixing"))
        return job

    def _run(self, job: dict) -> None:
        folder = Path(job["folder"])
        claude = claude_executable()
        env = {k: v for k, v in os.environ.items() if not any(w in k.upper() for w in SECRET_WORDS)}
        env["PATH"] = ":".join([os.path.dirname(claude), "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin",
                                env.get("PATH", "")])
        brief_path = folder / "BRIEF.md"
        cmd = [claude, "-p", f"{brief_path} 를 읽고 그대로 끝까지 해. REPAIR.json은 {folder} 에 써.",
               "--output-format", "stream-json", "--verbose", "--max-turns", str(MAX_TURNS),
               "--permission-mode", "acceptEdits", "--add-dir", str(folder), "--add-dir", str(SITE), "--add-dir", str(LAB),
               "--allowedTools", TOOLS, "--disallowedTools", BLOCKED, "--no-session-persistence"]
        result, started = None, time.time()
        try:
            with open(folder / "stream.jsonl", "w", encoding="utf-8") as log:
                self.proc = subprocess.Popen(cmd, cwd=REPO, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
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
                            if part.get("type") == "tool_use":
                                inp = part.get("input") or {}
                                job["doing"] = (part.get("name", "") + " " + str(inp.get("command") or inp.get("file_path")
                                                                                  or inp.get("pattern") or ""))[:120]
                                # 2026-12-05 작업실 라이브: 최근 동작 8줄 (작업대에 흘러간다)
                                job["log"] = (job.get("log") or [])[-7:] + [_humanize(part.get("name", ""), inp)]
                                self._record(job)
                    if time.time() - started > TIMEOUT:
                        self._kill()
                        job["error"] = "45분을 넘겨 멈췄어요."
                        break
                self.proc.wait()
        except Exception as exc:  # noqa: BLE001 — 수리공이 앱 서버를 넘어뜨리지 않게
            job["error"] = str(exc)[:200]
        finally:
            self.proc = None
            self._finish(job, result)

    def _finish(self, job: dict, result: dict | None) -> None:
        out = _read(Path(job["folder"]) / "REPAIR.json", {}) or {}
        fixed = out.get("fixed") is True and not job.get("error")
        job.update(state="fixed" if fixed else "failed", finished_at=_now(),
                   cause=str(out.get("cause") or job.get("error") or "")[:200],
                   note=str(out.get("note") or "")[:200],
                   summary=str((result or {}).get("result") or "")[:600],
                   cost_usd=(result or {}).get("total_cost_usd"))
        _write(Path(job["folder"]) / "job.json", job)
        self.current = None
        self._record(job)
        if fixed:
            fixes = _read(self.root / "fixes.json", [])
            fixes = fixes if isinstance(fixes, list) else []
            fixes.append({"day": job["day"], "name": job["name"], "note": "이디스가 고침 · " + job["note"], "at": _now()})
            _write(self.root / "fixes.json", fixes[-200:])
            if out.get("needs_install") is True:
                _write(self.root / "install-pending.json", {"at": _now(), "repair": job["id"], "note": job["note"]})
            # 고친 뒤 맥이 그 단계를 한 번 더 돌린다 → 작업실에서 실패가 사라지면 맥이 '해결'로 닫는다
            area, key, box = errorbox.area_of(job["name"]), job["name"] + ":" + job["day"], self.box_path
            _box(lambda: errorbox.update(area, key, "고침", job["note"] or "코드를 고침", path=box, state="retrying",
                                         fixes=int((errorbox.get(area, key, box) or {}).get("fixes") or 0) + 1))
        else:
            _box(lambda: errorbox.escalate(errorbox.area_of(job["name"]), job["name"] + ":" + job["day"],
                                           "이디스가 못 고침 · " + (job["cause"] or "원인 못 찾음"), self.box_path))
            notices.post("repair", f"{job['name']} 오류는 제가 못 고쳤어요. {job['cause']} 폰 승인 탭 오류함에 남겨 뒀어요."[:300],
                         "repair-fail-" + job["id"])

    def _kill(self) -> None:
        proc = self.proc
        if proc and proc.poll() is None:
            try:
                os.killpg(proc.pid, signal.SIGTERM)
            except (ProcessLookupError, PermissionError):
                pass
