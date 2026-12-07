"""EIDIS YouTube 제목 판정기 — 제안을 적용할지, 적용한 실험을 유지할지 되돌릴지 이디스가 정한다.

2026-12-03 DECHIVE: "나에게 물어보는 거 없이. 난 너를 믿고 너에게 운영을 맡기는 거잖아."
→ 제안 → 적용 → 7일 판정 → 유지/되돌리기를 사람 없이 돌린다. 기록은 남기고, 말로 언제든 되돌릴 수 있다.

1) 적용 판정 (제안기가 끝난 뒤, 그리고 하루 한 번):
   - 코드 규칙 먼저: 영어 음성 영상에 한글 제목 → 뺀다. 한 번에 최대 3개, 판정 중인 적용 실험은 최대 12개.
   - 그다음 Claude(도구 없음)가 오늘 Claude Code가 쓴 기준으로 apply / reject / hold.
2) 결과 판정 (하루 한 번, 적용 7일 뒤부터):
   - 하루 조회수가 적용 전보다 20% 넘게 떨어지고 차이가 실제 5회 이상 → 되돌린다.
   - 20% 넘게 오르면 → 유지(효과 있음). 그 사이거나 너무 작으면 14일까지 보고 → 유지(차이 없음).
이 모듈이 YouTube를 바꾸는 길은 youtube_editor의 apply/revert뿐이다 (안전장치는 거기 그대로).
"""
from __future__ import annotations

from datetime import datetime, timedelta, timezone
import json
import os
from pathlib import Path
import re
import threading

from .google_youtube import YouTubeConnectionError
from . import notices
from .youtube_collector import KST, ROOT, _read_json, _write_json
from .youtube_proposer import _first_json, _info, _now, _parse, best_titles

JUDGE = "EIDIS 판정기"
MAX_APPLY_PER_RUN = 3
MAX_OPEN = 12                 # 아직 결과 판정이 안 난 적용 실험
JUDGE_AFTER = timedelta(days=7)
GIVE_UP_AFTER = timedelta(days=14)
DROP, RISE = 0.8, 1.2
MIN_LOST_VIEWS = 5
HANGUL = re.compile(r"[가-힣]")


def result_verdict(e: dict) -> tuple[str, str] | None:
    """적용 실험 하나의 결과 판정: (revert|win|flat, 이유) 또는 아직이면 None."""
    if e.get("status") != "applied" or e.get("verdict"):
        return None
    applied = _parse(e.get("applied_at"))
    # 2026-12-07: 비교 기준은 '평생 하루 평균'이 아니라 '제목을 안 바꿨다면 기대되는 하루 조회'(안 바꾼 옛 영상들의 감소율 반영).
    # 평생 평균에는 업로드 직후 몰린 조회가 들어 있어, 그것과 비교하면 거의 모든 옛 영상이 '떨어졌다'로 되돌려졌다.
    before, after, days = e.get("per_day_expected"), e.get("per_day_after"), e.get("days_after")
    if not applied or before is None or after is None or days is None or days < JUDGE_AFTER.days:
        return None
    ratio = after / before if before > 0 else (RISE + 1 if after > 0 else 1.0)
    pct = f"{(ratio - 1) * 100:+.0f}%"
    if ratio < DROP and (before - after) * days >= MIN_LOST_VIEWS:
        return "revert", f"안 바꿨으면 하루 {before:g}회 → 실제 {after:g}회 ({pct}), {days:g}일 동안 약 {round((before - after) * days)}회 덜 봄"
    if ratio > RISE and (after - before) * days >= MIN_LOST_VIEWS:
        return "win", f"안 바꿨으면 하루 {before:g}회 → 실제 {after:g}회 ({pct})"
    if days >= GIVE_UP_AFTER.days:
        return "flat", f"14일 동안 뚜렷한 차이 없음 (안 바꿨으면 하루 {before:g}회 → 실제 {after:g}회)"
    return None


def language_clash(item: dict, audio: str) -> bool:
    """영어 음성 영상에 한글 제목 (오늘 Claude Code가 뺀 6·7번 같은 경우)."""
    return str(audio or "").lower().startswith("en") and bool(HANGUL.search(str(item.get("after") or "")))


def build_judge_prompt(pending: list[dict], info: dict, history: list[dict], best: list[dict], vidiq: str) -> str:
    brief = {
        "pending": [{"id": e["id"], "video": e["video"], "before": e["before"], "after": e["after"], "reason": e.get("reason"),
                     "audio_language": _info(info, e["video"])["audio_language"],
                     "description": _info(info, e["video"])["description"][:500]} for e in pending],
        "experiments": [{k: e.get(k) for k in ("before", "after", "status", "verdict", "per_day_before", "per_day_after",
                                               "days_after", "rejected_why", "hold_why")} for e in history],
        "best_titles_now": best,
        "vidiq_notes": vidiq[:4000] if vidiq else "(없음)",
    }
    return (
        "너는 DECHIVE 유튜브 채널 운영자다. DECHIVE가 제목 실험 운영을 통째로 맡겼다. 아래 pending 제안마다 결정한다.\n"
        "apply = 지금 YouTube 제목을 바꾼다 / reject = 버린다 / hold = 다른 실험 결과를 보고 나중에 다시 본다.\n"
        "기준 (2026-12-03 Claude Code가 실제로 판단한 방식):\n"
        "- 제목 언어가 audio_language와 다르면 reject.\n"
        "- vidiq_notes에 검색량이 있는 키워드(월 수천 이상)를 제목 앞쪽에 쓰고, 영상 내용(description)과 맞으면 apply 쪽.\n"
        "- 구체적인 이름(ChatGPT, Gemini 등)을 빼고 모호하게 만든 제목은 reject.\n"
        "- 원래 제목의 핵심 키워드를 잃거나, 내용에 없는 약속·과장은 reject.\n"
        "- experiments에서 아직 결과(verdict)가 없는 실험과 같은 방식만 되풀이하면 hold (결과 보고 정한다).\n"
        "- verdict가 revert인 방식과 같으면 reject, win인 방식이면 apply 쪽.\n"
        f"- apply는 최대 {MAX_APPLY_PER_RUN}개. 확신이 없으면 hold.\n"
        '출력은 JSON 하나만: {"decisions":[{"id":"실험ID","decision":"apply|reject|hold","why":"한국어 40자 이내"}]}\n\n'
        "자료:\n" + json.dumps(brief, ensure_ascii=False)
    )


def judge_notice(actions: list[dict]) -> str:
    """판정 한 번에서 DECHIVE에게 먼저 말할 것: 실제로 YouTube가 바뀌었거나 결과가 난 것만 (빼기·보류는 조용히)."""
    count = lambda a: sum(1 for x in actions if x.get("action") == a)
    applied, reverted, win, flat = count("applied"), count("reverted"), count("kept-win"), count("kept-flat")
    failed = sum(1 for x in actions if str(x.get("action", "")).endswith("-failed"))
    parts = []
    if applied:
        parts.append(f"새 제목 {applied}개를 적용했어요")
    if reverted:
        parts.append(f"{reverted}개는 조회수가 떨어져서 원래 제목으로 되돌렸어요")
    if win:
        parts.append(f"{win}개는 바꾼 제목이 더 잘 나가서 그대로 둬요")
    if flat:
        parts.append(f"{flat}개는 2주 동안 차이가 없어서 그대로 둬요")
    if failed:
        parts.append(f"{failed}개는 YouTube에 반영하지 못했어요")
    return ("유튜브 제목 실험 소식이에요. " + ", ".join(parts) + ".") if parts else ""


class YouTubeTitleJudge:
    def __init__(self, experiments, proposer, collector, root: Path | None = None):
        self.experiments, self.proposer, self.collector = experiments, proposer, collector
        self.root = root or ROOT
        self.lock = threading.Lock()
        self.running = False

    @property
    def log_path(self) -> Path:
        return self.root / "judge.jsonl"

    def state(self) -> dict:
        return _read_json(self.root / "judge.json", {}) or {}

    def status(self) -> dict:
        s = self.state()
        s["running"] = self.running
        return s

    def _log(self, action: str, item: dict, why: str) -> dict:
        entry = {"at": _now().isoformat(), "action": action, "id": item.get("id"), "video": item.get("video"),
                 "title": item.get("after"), "why": why}
        self.log_path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        with open(self.log_path, "a", encoding="utf-8") as fh:
            fh.write(json.dumps(entry, ensure_ascii=False) + "\n")
        os.chmod(self.log_path, 0o600)
        return entry

    # ── 주기: 서버 service_actions → 하루 한 번 (KST 8시 이후), 제안기가 끝나면 바로 ─────────
    def due(self, now: datetime | None = None) -> bool:
        now = now or _now()
        if os.environ.get("EIDIS_YOUTUBE_JUDGE", "1") == "0" or now.astimezone(KST).hour < 8:
            return False
        return self.state().get("last_day") != now.astimezone(KST).date().isoformat()

    def tick(self) -> None:
        if self.running or self.proposer.running or not self.due():
            return
        try:
            if not self.proposer.yt.status().get("connected") or not self.collector.latest():
                return
        except Exception:
            return
        self.start()

    def start(self) -> bool:
        with self.lock:
            if self.running:
                return False
            self.running = True
        threading.Thread(target=self._run_safely, daemon=True, name="eidis-youtube-judge").start()
        return True

    def _run_safely(self) -> None:
        state = {"last_day": _now().astimezone(KST).date().isoformat(), "last_run_at": _now().isoformat()}
        try:
            state["last_actions"] = self.run()
            state["last_error"] = None
            talk = judge_notice(state["last_actions"])
            if talk:
                notices.post("youtube", talk, "judge-" + state["last_run_at"])
        except Exception as exc:
            state["last_error"] = str(exc) if isinstance(exc, (YouTubeConnectionError, ValueError, RuntimeError)) else "판정 중 오류"
            notices.post("youtube", "유튜브 제목 판정을 못 했어요. " + state["last_error"], "judge-error-" + state["last_day"])
        finally:
            _write_json(self.root / "judge.json", state)
            self.running = False

    # ── 한 번 돌리기 ───────────────────────────────────────────────────
    def _status(self) -> dict:
        at, views = self.collector.latest_views()
        snap = self.collector.latest() or {}
        published = {v.get("id"): v.get("published_at") for v in snap.get("videos", []) if isinstance(v, dict)}
        return self.experiments.status(views, published, at, self.collector.views_log())

    def judge_results(self, history: list[dict]) -> list[dict]:
        actions = []
        for e in history:
            verdict = result_verdict(e)
            if not verdict:
                continue
            kind, why = verdict
            ratio = (e["per_day_after"] / e["per_day_expected"]) if e.get("per_day_expected") else None
            if kind == "revert":
                try:
                    self.experiments.revert(e["id"], by=JUDGE)
                except (ValueError, YouTubeConnectionError) as exc:
                    actions.append(self._log("revert-failed", e, str(exc)))
                    continue
            self.experiments.note(e["id"], verdict=kind, verdict_ratio=round(ratio, 2) if ratio is not None else None,
                                  judged_at=_now().isoformat(), judge_why=why)
            actions.append(self._log({"revert": "reverted", "win": "kept-win", "flat": "kept-flat"}[kind], e, why))
        return actions

    def judge_pending(self, history: list[dict]) -> list[dict]:
        pending = [e for e in history if e.get("status") == "proposed"
                   and (not _parse(e.get("held_at")) or _now() - _parse(e.get("held_at")) >= timedelta(days=3))]
        if not pending:
            return []
        info = self.proposer._descriptions([e["video"] for e in pending])
        actions = []
        for e in list(pending):
            if language_clash(e, _info(info, e["video"])["audio_language"]):
                self.experiments.reject(e["id"], by=JUDGE, why="영상 음성 언어와 제목 언어가 다름")
                actions.append(self._log("rejected", e, "영상 음성 언어와 제목 언어가 다름"))
                pending.remove(e)
        if not pending:
            return actions
        vidiq_path = self.root / "vidiq.md"
        vidiq = vidiq_path.read_text(encoding="utf-8") if vidiq_path.exists() else ""
        answer = self.proposer._ask_claude(build_judge_prompt(
            pending, info, history, best_titles(self.collector.latest() or {}), vidiq))
        decisions = {d.get("id"): d for d in (_first_json(answer) or {}).get("decisions", []) if isinstance(d, dict)}
        open_now = sum(1 for e in history if e.get("status") == "applied" and not e.get("verdict"))
        applied = 0
        for e in pending:
            d = decisions.get(e["id"]) or {"decision": "hold", "why": "판정 답이 없음"}
            why = str(d.get("why") or "")[:120]
            choice = d.get("decision")
            if choice == "apply" and (applied >= MAX_APPLY_PER_RUN or open_now >= MAX_OPEN):
                choice, why = "hold", "한 번에 바꾸는 수 제한으로 다음에"
            try:
                if choice == "apply":
                    self.experiments.apply(e["id"], confirm=True, title=e["after"], by=JUDGE)
                    applied += 1
                    open_now += 1
                    actions.append(self._log("applied", e, why))
                elif choice == "reject":
                    self.experiments.reject(e["id"], by=JUDGE, why=why)
                    actions.append(self._log("rejected", e, why))
                else:
                    self.experiments.note(e["id"], hold_why=why, held_at=_now().isoformat())
                    actions.append(self._log("held", e, why))
            except (ValueError, YouTubeConnectionError) as exc:
                actions.append(self._log(choice + "-failed", e, str(exc)))
        return actions

    def run(self) -> list[dict]:
        actions = self.judge_results(self._status()["experiments"])
        actions += self.judge_pending(self._status()["experiments"])
        return actions
