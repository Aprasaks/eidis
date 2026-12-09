"""이디스 오류함 (2026-12-09 DECHIVE "이걸 어떻게 관리하는 게 나아" → "응 진행해 · 확실히 알 수 있게").

모든 자동 작업이 실패를 같은 모양으로 한곳(~/.jarvis-lab/errors.json)에 적는다.
같은 사다리를 모든 오류에 쓴다:
  1. 일시적인 것(연결·서버·시간 초과)      → 간격을 늘려 가며 그대로 다시 (사용자 몫 아님)
  2. 글 내용 문제(검사·형식·길이·분류 …)   → claude -p가 그 글만 고치고, 검사 통과하면 다시 (하루 한 번)
  3. 위가 다 안 되면                        → 멈추고 escalated: 폰 승인 탭 '오류'에 남고 이디스가 말한다
이디스가 혼자 푼 것도 지우지 않고 resolved로 남긴다 → 폰에서 "혼자 해결"로 보이고, 하루 요약에 들어간다.
공개·발행·삭제는 이 사다리 어디에서도 하지 않는다.

항목: {id, area, key, title, dir, kind, state, reason, attempts, fixes, next, opened, updated, history:[{at, ev, text}]}
state: retrying(다시 하는 중) · fixing(고치는 중) · escalated(DECHIVE 몫) · resolved(해결)
"""
from __future__ import annotations

import datetime as dt
import json
import os
import re
import tempfile
from pathlib import Path

PATH = Path.home() / ".jarvis-lab" / "errors.json"
KST = dt.timezone(dt.timedelta(hours=9))
KEEP_RESOLVED_DAYS = 14

TRANSIENT = re.compile(
    r"ECONNRESET|ECONNREFUSED|ETIMEDOUT|ENOTFOUND|EAI_AGAIN|EPIPE|socket hang up|fetch failed|network|"
    r"timed? ?out|timeout|시간 초과|안에 끝나지 않았|\b5\d\d\b|\b429\b|rate limit|Service Unavailable|Bad Gateway|"
    r"Gateway Timeout|Internal Server Error|temporar|연결", re.I)


def now() -> dt.datetime:
    return dt.datetime.now(KST)


def classify(reason: str) -> str:
    """오류 한 줄 → "transient"(그대로 다시) 또는 "content"(고쳐서 다시)."""
    return "transient" if TRANSIENT.search(reason or "") else "content"


def _read(path: Path) -> list[dict]:
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        return data if isinstance(data, list) else []
    except (OSError, ValueError):
        return []


def _write(items: list[dict], path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    cutoff = now() - dt.timedelta(days=KEEP_RESOLVED_DAYS)
    items = [i for i in items if i.get("state") != "resolved" or dt.datetime.fromisoformat(i["updated"]) >= cutoff]
    fd, tmp = tempfile.mkstemp(dir=str(path.parent), prefix=".errors-")
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(items, f, ensure_ascii=False, indent=1)
    os.replace(tmp, path)


def ident(area: str, key: str) -> str:
    return f"{area}:{key}"


def get(area: str, key: str, path: Path | None = None) -> dict | None:
    return next((i for i in _read(path or PATH) if i["id"] == ident(area, key)), None)


def _stamp(item: dict, ev: str, text: str) -> None:
    t = now().isoformat(timespec="seconds")
    item.setdefault("history", []).append({"at": t, "ev": ev, "text": text[:400]})
    item["history"] = item["history"][-30:]
    item["updated"] = t


def update(area: str, key: str, ev: str, text: str, path: Path | None = None, **fields) -> dict:
    """항목을 만들거나 고친다. ev = 실패 · 다시 · 고침 · 해결 · 넘김 … (사람이 읽는 말)."""
    path = path or PATH
    items = _read(path)
    item = next((i for i in items if i["id"] == ident(area, key)), None)
    if item is None or (item.get("state") == "resolved" and fields.get("state") not in (None, "resolved")):
        if item is not None:
            items.remove(item)
        item = {"id": ident(area, key), "area": area, "key": key, "title": "", "dir": "", "kind": "", "state": "retrying",
                "reason": "", "attempts": 0, "fixes": 0, "next": "", "opened": now().isoformat(timespec="seconds"), "history": []}
        items.append(item)
    for k, v in fields.items():
        if v is not None:
            item[k] = v
    _stamp(item, ev, text)
    _write(items, path)
    return item


def fail(area: str, key: str, reason: str, title: str = "", folder: str = "", next_at: str = "", path: Path | None = None) -> dict:
    """실패 한 번: 종류를 나누고 시도 횟수를 올린다."""
    old = get(area, key, path) or {}
    if old.get("state") == "resolved":
        old = {}
    kind = classify(reason)
    return update(area, key, "실패", reason, path, title=title or old.get("title") or key, dir=folder or old.get("dir", ""),
                  kind=kind, reason=reason, attempts=int(old.get("attempts") or 0) + 1,
                  state="retrying" if kind == "transient" else "fixing", next=next_at)


def resolve(area: str, key: str, how: str, path: Path | None = None) -> dict | None:
    if not get(area, key, path):
        return None
    return update(area, key, "해결", how, path, state="resolved", next="")


def escalate(area: str, key: str, why: str, path: Path | None = None) -> dict:
    return update(area, key, "넘김", why, path, state="escalated", next="")


def items(path: Path | None = None, resolved_hours: int = 36) -> list[dict]:
    """폰 오류 칸: 아직 안 풀린 것 전부 + 최근 혼자 푼 것 (최근 것부터)."""
    cutoff = now() - dt.timedelta(hours=resolved_hours)
    out = [i for i in _read(path or PATH)
           if i.get("state") != "resolved" or dt.datetime.fromisoformat(i["updated"]) >= cutoff]
    order = {"escalated": 0, "fixing": 1, "retrying": 2, "resolved": 3}
    out.sort(key=lambda i: i.get("updated", ""), reverse=True)            # 최근 것부터
    return sorted(out, key=lambda i: order.get(i.get("state"), 9))         # 안정 정렬: DECHIVE 몫이 맨 위


def summary(day: dt.date, path: Path | None = None) -> dict:
    """그날 생긴 오류 수 · 혼자 푼 수 · DECHIVE 몫 수."""
    opened = [i for i in _read(path or PATH) if i.get("opened", "")[:10] == day.isoformat()]
    return {"total": len(opened), "solved": sum(i.get("state") == "resolved" for i in opened),
            "escalated": sum(i.get("state") == "escalated" for i in opened),
            "pending": sum(i.get("state") in ("retrying", "fixing") for i in opened)}
