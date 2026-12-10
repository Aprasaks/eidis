"""EIDIS 비용 기록 — 모든 claude -p · Codex 실행을 한 줄씩 ~/.jarvis-lab/costs.jsonl 에 남긴다.

- claude -p: 결과 JSON의 total_cost_usd(API로 냈다면 얼마였을지), 시간, 턴 수, 토큰.
  실제 결제는 구독(Claude Max)이라 이 금액은 '환산 금액'이다.
- Codex: --json 이벤트의 turn.completed usage(토큰). 금액은 주지 않으므로 토큰만 남긴다.
- 기록 실패는 절대 작업을 멈추지 않는다.

요약: python3 tools/costlog.py [일수]
"""
from __future__ import annotations

import datetime as dt
import json
import os
import sys
from collections import defaultdict
from pathlib import Path

KST = dt.timezone(dt.timedelta(hours=9))


def path() -> Path:
    return Path(os.environ.get("EIDIS_COST_LOG", str(Path.home() / ".jarvis-lab" / "costs.jsonl")))


def _write(row: dict) -> None:
    try:
        p = path()
        p.parent.mkdir(parents=True, exist_ok=True)
        with p.open("a", encoding="utf-8") as f:
            f.write(json.dumps(row, ensure_ascii=False) + "\n")
    except Exception:
        pass


def claude(area: str, step: str, result: dict | None, key: str = "", ok: bool | None = None) -> None:
    """claude -p --output-format json 결과(또는 stream-json의 마지막 result 이벤트)를 남긴다."""
    r = result if isinstance(result, dict) else {}
    u = r.get("usage") or {}
    _write({
        "at": dt.datetime.now(KST).isoformat(timespec="seconds"),
        "engine": "claude", "area": area, "step": step, "key": key,
        "ok": (not r.get("is_error")) if ok is None else ok,
        "cost_usd": r.get("total_cost_usd"),
        "seconds": round((r.get("duration_ms") or 0) / 1000, 1),
        "turns": r.get("num_turns"),
        "in": u.get("input_tokens"), "out": u.get("output_tokens"),
        "cache_read": u.get("cache_read_input_tokens"), "cache_write": u.get("cache_creation_input_tokens"),
        "models": sorted((r.get("modelUsage") or {}).keys()),
    })


def codex(area: str, step: str, usage: dict, seconds: float, key: str = "", ok: bool = True) -> None:
    """Codex turn.completed usage 합계를 남긴다 (금액 없음, 구독 ChatGPT Plus)."""
    _write({
        "at": dt.datetime.now(KST).isoformat(timespec="seconds"),
        "engine": "codex", "area": area, "step": step, "key": key, "ok": ok,
        "cost_usd": None, "seconds": round(seconds, 1),
        "in": usage.get("input_tokens"), "out": usage.get("output_tokens"),
        "cache_read": usage.get("cached_input_tokens"),
    })


def add_codex_usage(total: dict, event: dict) -> None:
    """Codex --json 한 줄(dict)에 usage가 있으면 total에 더한다."""
    if event.get("type") != "turn.completed":
        return
    for k, v in (event.get("usage") or {}).items():
        if isinstance(v, (int, float)):
            total[k] = total.get(k, 0) + v


def summary(days: int = 7) -> str:
    since = (dt.datetime.now(KST) - dt.timedelta(days=days)).date().isoformat()
    by = defaultdict(lambda: {"runs": 0, "usd": 0.0, "fail": 0, "tok": 0})
    try:
        lines = path().read_text(encoding="utf-8").splitlines()
    except FileNotFoundError:
        return "기록 없음"
    for line in lines:
        try:
            r = json.loads(line)
        except json.JSONDecodeError:
            continue
        day = r.get("at", "")[:10]
        if day < since:
            continue
        b = by[(day, r.get("engine", "?"), r.get("area", "?"))]
        b["runs"] += 1
        b["usd"] += r.get("cost_usd") or 0
        b["fail"] += 0 if r.get("ok", True) else 1
        b["tok"] += (r.get("in") or 0) + (r.get("out") or 0)
    out = [f"{'날짜':<10} {'엔진':<6} {'칸':<12} {'실행':>4} {'실패':>4} {'환산$':>8} {'토큰':>10}"]
    total = 0.0
    for (day, eng, area), b in sorted(by.items()):
        total += b["usd"]
        out.append(f"{day:<10} {eng:<6} {area:<12} {b['runs']:>4} {b['fail']:>4} {b['usd']:>8.2f} {b['tok']:>10,}")
    out.append(f"합계 환산 금액 ${total:.2f} (claude -p만, 실제 결제는 구독료)")
    return "\n".join(out)


if __name__ == "__main__":
    print(summary(int(sys.argv[1]) if len(sys.argv) > 1 else 7))
