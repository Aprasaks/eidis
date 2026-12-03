"""EIDIS YouTube 제목 제안기 — 수집 데이터 + Claude(+ vidIQ 메모) → 제목 실험 "제안"까지만.

2026-12-03 DECHIVE: "이디스가 클로드랑 비큐(vidIQ)랑 다 해서 알아서 제안해서 올려줘."

- 이 모듈은 YouTube를 바꾸지 않는다. 결과는 youtube_editor.propose()로 "제안" 상태가 될 뿐이고,
  적용은 DECHIVE가 이디스에게 "N번째 적용해"라고 말할 때만 한다.
- 재료: 수집기 스냅샷(조회수·나이·30초 유지율·평균 시청 비율), 영상 설명(읽기 API), 최근 댓글,
  지난 실험 결과, ~/.jarvis-lab/youtube/vidiq.md (vidIQ에서 읽어 둔 키워드·점수 메모, 있으면).
- Claude Code CLI(`claude -p`)를 도구 없이 한 번 부른다. 웹·파일·명령은 막는다.
- 한 번에 최대 3개, 제안 상태가 3개 이상 쌓여 있으면 새로 찾지 않는다. 자동 실행은 3일에 한 번.
"""
from __future__ import annotations

from datetime import datetime, timedelta, timezone
import html
import json
import os
from pathlib import Path
import re
import shutil
import statistics
import subprocess
import threading
import time
from urllib.parse import urlencode

from .google_youtube import GoogleYouTubeConnection, YouTubeConnectionError, _request_json
from .youtube_collector import KST, ROOT, YouTubeCollector, _read_json, _write_json
from .youtube_editor import VIDEOS, YouTubeTitleExperiments

MAX_PROPOSALS = 3
MAX_PENDING = 3
AUTO_EVERY = timedelta(days=3)
RETRY_AFTER = timedelta(hours=6)
CLAUDE_TIMEOUT = 300
SECRET_WORDS = ("ANTHROPIC_API_KEY", "OPENAI", "SANITY", "VERCEL", "GEMINI", "ELEVENLABS", "META", "TOKEN", "SECRET", "GOOGLE")


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _parse(value) -> datetime | None:
    if not isinstance(value, str) or not value:
        return None
    try:
        return datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None


def claude_executable() -> str | None:
    home = Path.home()
    dirs = []
    nvm = home / ".nvm/versions/node"
    if nvm.is_dir():
        dirs += [str(p / "bin") for p in sorted(nvm.iterdir(), reverse=True)]
    dirs += ["/opt/homebrew/bin", "/usr/local/bin", str(home / ".local/bin")]
    for d in dirs:
        path = os.path.join(d, "claude")
        if os.path.isfile(path) and os.access(path, os.X_OK):
            return path
    return shutil.which("claude")


def pick_candidates(snapshot: dict, experiments: list[dict], now: datetime | None = None, limit: int = 12) -> list[dict]:
    """공개 7일 넘은 영상 중, 같은 종류(쇼츠/롱폼) 중간값보다 하루 조회수가 낮은 것. 30일 안에 실험한 영상은 뺀다."""
    now = now or _now()
    recent = {e.get("video") for e in experiments
              if e.get("status") in ("proposed", "applied")
              or (_parse(e.get("reverted_at") or e.get("rejected_at") or e.get("applied_at") or e.get("proposed_at"))
                  or now) > now - timedelta(days=30)}
    rows = []
    for v in snapshot.get("videos", []):
        if not isinstance(v, dict):
            continue
        pub = _parse(v.get("published_at"))
        if v.get("privacy") != "public" or not pub:
            continue
        age = (now - pub).total_seconds() / 86400
        if age < 7:
            continue
        row = {"id": v.get("id"), "title": v.get("title", ""), "short": bool(v.get("short")),
               "age_days": round(age), "views": int(v.get("views") or 0),
               "per_day": round(int(v.get("views") or 0) / age, 2),
               "avg_view_pct": (v.get("analytics") or {}).get("averageViewPercentage"),
               "at_30s": (v.get("retention") or {}).get("at_30s")}
        rows.append(row)
    out = []
    for short in (True, False):
        same = [r for r in rows if r["short"] == short]
        if len(same) < 3:
            continue
        median = statistics.median(r["per_day"] for r in same)
        for r in same:
            if r["id"] not in recent and r["per_day"] < median:
                r["median_per_day"] = round(median, 2)
                out.append(r)
    out.sort(key=lambda r: r["per_day"] / max(r["median_per_day"], 0.01))
    return out[:limit]


def best_titles(snapshot: dict, n: int = 5) -> list[dict]:
    now = _now()
    rows = []
    for v in snapshot.get("videos", []):
        pub = _parse(v.get("published_at"))
        if v.get("privacy") == "public" and pub and (now - pub).days >= 3:
            rows.append({"title": v.get("title", ""), "short": bool(v.get("short")),
                         "per_day": round(int(v.get("views") or 0) / max(1.0, (now - pub).total_seconds() / 86400), 2)})
    rows.sort(key=lambda r: -r["per_day"])
    return rows[:n]


def recent_comments(comments, n: int = 15) -> list[str]:
    items = list(comments.values()) if isinstance(comments, dict) else list(comments or [])
    items.sort(key=lambda c: str(c.get("published_at") or c.get("publishedAt") or ""), reverse=True)
    out = []
    for c in items:
        if not isinstance(c, dict) or c.get("own"):
            continue
        text = c.get("text") or c.get("textDisplay") or ""
        text = html.unescape(re.sub(r"<[^>]+>", " ", str(text))).strip()
        if text:
            out.append(" ".join(text.split())[:160])
        if len(out) >= n:
            break
    return out


def build_prompt(candidates: list[dict], descriptions: dict, best: list[dict], history: list[dict],
                 comments: list[str], vidiq: str) -> str:
    brief = {
        "channel": "DECHIVE (@dechive) — AI를 쉽게 풀어 주는 한국어 채널. 쇼츠가 조회수의 대부분, 롱폼은 'DECHIVE AI RADIO EP.N' 시리즈.",
        "candidates": [dict(c, description=descriptions.get(c["id"], "")[:600]) for c in candidates],
        "best_titles_now": best,
        "past_experiments": [{k: e.get(k) for k in ("before", "after", "status", "per_day_before", "per_day_after", "days_after")}
                             for e in history],
        "recent_comments": comments,
        "vidiq_notes": vidiq[:4000] if vidiq else "(아직 없음)",
    }
    return (
        "너는 DECHIVE 유튜브 채널의 제목 실험을 고르는 분석가다. 아래 JSON 자료만 근거로 쓴다.\n"
        f"candidates 중에서 제목을 바꾸면 하루 조회수가 늘 가능성이 가장 큰 영상을 최대 {MAX_PROPOSALS}개 골라 새 제목을 제안해라.\n"
        "규칙:\n"
        "- 영상 내용은 기존 제목과 description에 있는 것만 쓴다. 영상에 없는 약속·숫자·인물·결과를 지어내지 않는다.\n"
        "- 낚시성 과장 금지. 한국어 검색에서 실제로 칠 만한 말(예: ChatGPT, 제미나이, 클로드 같은 구체 이름)을 앞쪽에.\n"
        "- 롱폼 RADIO 시리즈는 끝에 ' · EP.숫자'를 남긴다. 쇼츠는 짧게(40자 안팎).\n"
        "- 100자 이하, < > 문자 금지. 기존 제목과 달라야 한다.\n"
        "- past_experiments에서 효과가 없던 방식은 되풀이하지 않는다. vidiq_notes가 있으면 그 키워드·점수를 우선 참고한다.\n"
        "- 확신이 없으면 적게 골라도 된다. 고를 게 없으면 빈 목록.\n"
        '출력은 JSON 하나만: {"proposals":[{"video":"영상ID","title":"새 제목","reason":"왜 (40자 이내 한국어)"}]}\n\n'
        "자료:\n" + json.dumps(brief, ensure_ascii=False)
    )


def parse_proposals(text: str) -> list[dict]:
    """Claude 답에서 첫 JSON 객체의 proposals만 꺼낸다."""
    if not isinstance(text, str):
        return []
    start = text.find("{")
    while start != -1:
        depth = 0
        for i in range(start, len(text)):
            if text[i] == "{":
                depth += 1
            elif text[i] == "}":
                depth -= 1
                if depth == 0:
                    try:
                        data = json.loads(text[start:i + 1])
                    except ValueError:
                        break
                    items = data.get("proposals") if isinstance(data, dict) else None
                    if isinstance(items, list):
                        return [p for p in items if isinstance(p, dict)]
                    break
        start = text.find("{", start + 1)
    return []


class YouTubeTitleProposer:
    def __init__(self, connection: GoogleYouTubeConnection, collector: YouTubeCollector,
                 experiments: YouTubeTitleExperiments, root: Path | None = None):
        self.yt, self.collector, self.experiments = connection, collector, experiments
        self.root = root or ROOT
        self.lock = threading.Lock()
        self.running = False
        self._next_check = time.monotonic() + 90

    @property
    def state_path(self) -> Path:
        return self.root / "proposer.json"

    def state(self) -> dict:
        return _read_json(self.state_path, {}) or {}

    def _save_state(self, **changes) -> None:
        s = self.state()
        s.update(changes)
        _write_json(self.state_path, s)

    def status(self) -> dict:
        s = self.state()
        s["running"] = self.running
        s["vidiq_notes"] = (self.root / "vidiq.md").exists()
        return s

    # ── 자동: 서버 service_actions에서 몇 초마다 불린다 ────────────────────
    def due(self, now: datetime | None = None) -> bool:
        now = now or _now()
        if os.environ.get("EIDIS_YOUTUBE_PROPOSER", "1") == "0":
            return False
        if now.astimezone(KST).hour < 7:
            return False
        s = self.state()
        failed = _parse(s.get("last_failure_at"))
        if failed and now - failed < RETRY_AFTER:
            return False
        last = _parse(s.get("last_run_at"))
        if last and now - last < AUTO_EVERY:
            return False
        pending = sum(1 for e in self.experiments.list() if e.get("status") == "proposed")
        return pending < MAX_PENDING

    def tick(self) -> None:
        if self.running or time.monotonic() < self._next_check:
            return
        self._next_check = time.monotonic() + 600
        try:
            if not self.yt.status().get("connected") or not self.collector.latest():
                return
        except Exception:
            return
        if self.due():
            self.start()

    def start(self) -> bool:
        with self.lock:
            if self.running:
                return False
            self.running = True
        threading.Thread(target=self._run_safely, daemon=True, name="eidis-youtube-proposer").start()
        return True

    def _run_safely(self) -> None:
        try:
            result = self.run()
            self._save_state(last_run_at=_now().isoformat(), last_result=result, last_error=None, last_failure_at=None)
        except Exception as exc:  # 실패해도 서버는 계속 돈다. 이유만 남긴다.
            message = str(exc) if isinstance(exc, (YouTubeConnectionError, ValueError, RuntimeError)) else "제안 중 오류가 났습니다."
            self._save_state(last_error=message, last_failure_at=_now().isoformat())
        finally:
            self.running = False

    # ── 한 번 돌리기 ───────────────────────────────────────────────────
    def _descriptions(self, ids: list[str]) -> dict:
        if not ids:
            return {}
        access = self.yt._access()
        reply = _request_json(VIDEOS + "?" + urlencode({"part": "snippet", "id": ",".join(ids[:50])}), token=access)
        return {i.get("id"): i.get("snippet", {}).get("description", "") for i in reply.get("items", [])}

    def _ask_claude(self, prompt: str) -> str:
        claude = claude_executable()
        if not claude:
            raise RuntimeError("Claude Code CLI를 찾지 못했습니다.")
        work = self.root / "proposer"
        work.mkdir(mode=0o700, parents=True, exist_ok=True)
        env = {k: v for k, v in os.environ.items() if not any(w in k.upper() for w in SECRET_WORDS)}
        env["PATH"] = ":".join([os.path.dirname(claude), "/opt/homebrew/bin", "/usr/bin", "/bin", env.get("PATH", "")])
        env["NO_COLOR"] = "1"
        cmd = [claude, "-p", prompt, "--output-format", "json", "--max-turns", "1",
               "--disallowedTools", "Bash,Edit,Write,Read,Glob,Grep,WebFetch,WebSearch,Task,NotebookEdit",
               "--no-session-persistence"]
        try:
            done = subprocess.run(cmd, cwd=work, env=env, stdin=subprocess.DEVNULL, capture_output=True,
                                  text=True, timeout=CLAUDE_TIMEOUT)
        except subprocess.TimeoutExpired:
            raise RuntimeError("Claude가 제한 시간 안에 답하지 않았습니다.") from None
        if done.returncode != 0:
            raise RuntimeError("Claude 실행 실패 (" + str(done.returncode) + ").")
        try:
            text = json.loads(done.stdout).get("result", "")
        except ValueError:
            text = done.stdout
        (work / "last-answer.txt").write_text(text[:20000], encoding="utf-8")
        os.chmod(work / "last-answer.txt", 0o600)
        return text

    def run(self) -> dict:
        snapshot = self.collector.latest() or {}
        if not snapshot.get("videos"):
            raise RuntimeError("수집된 영상 기록이 없습니다.")
        status = self.experiments.status()
        history = status.get("experiments", [])
        candidates = pick_candidates(snapshot, history)
        if not candidates:
            return {"proposed": [], "note": "바꿔 볼 만한 후보가 없었어요.", "candidates": 0}
        descriptions = self._descriptions([c["id"] for c in candidates])
        comments = recent_comments(_read_json(self.collector.comments_path, {}) if hasattr(self.collector, "comments_path") else {})
        vidiq_path = self.root / "vidiq.md"
        vidiq = vidiq_path.read_text(encoding="utf-8") if vidiq_path.exists() else ""
        prompt = build_prompt(candidates, descriptions, best_titles(snapshot), history, comments, vidiq)
        answer = self._ask_claude(prompt)
        allowed = {c["id"] for c in candidates}
        proposed, skipped = [], []
        for p in parse_proposals(answer)[:MAX_PROPOSALS]:
            vid = p.get("video")
            if vid not in allowed:
                skipped.append("후보가 아닌 영상")
                continue
            try:
                item = self.experiments.propose(vid, p.get("title"), "Claude · " + str(p.get("reason") or "")[:60])
                proposed.append(item["id"])
            except (ValueError, YouTubeConnectionError) as exc:
                skipped.append(str(exc))
        return {"proposed": proposed, "skipped": skipped, "candidates": len(candidates),
                "used_vidiq": bool(vidiq)}
