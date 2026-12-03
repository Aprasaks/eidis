"""EIDIS가 먼저 말 걸 일 — 켜 있는 동안 뭔가 바뀌면 한 줄로 쌓아 두고, 앱이 대화가 비는 틈에 말한다.

2026-12-03 DECHIVE: "이디스가 Dots·자비스처럼 일을 잘 하려면, 켜 있는 동안 뭔가 바뀌었다. 그러면 나에게 말을 건네야 하는 거지."
→ 서버 쪽 일꾼(제목 판정기 · 라디오 데스크 · 수집기)이 바뀐 것을 여기 적고,
  앱(JarvisWatchers)이 1분마다 읽어 JarvisCompletionNotices로 말한다 (대화 중엔 기다림 · 밤엔 폰 알림만).
- 같은 key는 한 번만 적는다 (같은 일을 두 번 말하지 않게).
- 파일은 ~/.jarvis-lab/notices.jsonl, 최근 200줄만 남긴다.
"""
from __future__ import annotations

from datetime import datetime, timezone
import json
import os
from pathlib import Path
import threading

PATH = Path.home() / ".jarvis-lab" / "notices.jsonl"
KEEP = 200
_lock = threading.Lock()


def _read(path: Path) -> list[dict]:
    if not path.exists():
        return []
    out = []
    for line in path.read_text(encoding="utf-8").splitlines():
        try:
            item = json.loads(line)
        except ValueError:
            continue
        if isinstance(item, dict) and isinstance(item.get("seq"), int):
            out.append(item)
    return out


def post(area: str, text: str, key: str, path: Path | None = None) -> dict | None:
    """area: youtube | radio. text: 이디스가 소리 내어 할 한두 문장. 이미 적은 key면 None."""
    path = path or PATH
    text = " ".join(str(text).split())[:300]
    if not text:
        return None
    with _lock:
        items = _read(path)
        if any(i.get("key") == key for i in items):
            return None
        item = {"seq": (items[-1]["seq"] + 1) if items else 1, "at": datetime.now(timezone.utc).isoformat(),
                "area": area, "key": key, "text": text}
        items = (items + [item])[-KEEP:]
        path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        tmp = path.with_suffix(".tmp")
        tmp.write_text("".join(json.dumps(i, ensure_ascii=False) + "\n" for i in items), encoding="utf-8")
        os.chmod(tmp, 0o600)
        tmp.replace(path)
        return item


def since(seq: int, path: Path | None = None) -> dict:
    items = _read(path or PATH)
    return {"latest": items[-1]["seq"] if items else 0, "items": [i for i in items if i["seq"] > seq]}
