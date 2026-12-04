#!/usr/bin/env python3
"""작업실 오류를 고쳤다고 적는다 (2026-12-04 DECHIVE: "오류 생긴 건 내가 항상 고칠 거니까 고쳐졌다고도 보여줘야지").

작업실(EidisWorkroom)은 ~/.jarvis-lab/workroom/fixes.json을 읽어, 같은 이름의 오류 역을 "고침"으로 바꿔 보여 준다.

  python3 tools/workroom_fixed.py Knowledge "각주 형식 고침 · K01-10 검토 등록 (fcae79a)"
  python3 tools/workroom_fixed.py 레터 "PATH 고침 (9ff394a)" --day 20261204
  python3 tools/workroom_fixed.py --list

이름은 작업실 화면의 역·줄 이름 그대로 (번호 빼고): 위키 발행 · 인스타 · Knowledge · 위키 초안 · 위키 검증 · 레터 ·
SNS · 유튜브 · 새 주제 · 기억 후보 · Threads · 폰 알람 · 유튜브 숫자 모으기 · 폰 깨우기 · 로컬 서버 …
--day를 빼면 오늘(KST) 밤 사슬. 늘 도는 일은 적은 시각 이전의 오류를 고친 것으로 본다.
"""
from __future__ import annotations

import argparse
import json
from datetime import datetime, timedelta, timezone
from pathlib import Path

PATH = Path.home() / ".jarvis-lab/workroom/fixes.json"
KST = timezone(timedelta(hours=9))


def load() -> list[dict]:
    try:
        data = json.loads(PATH.read_text(encoding="utf-8"))
        return data if isinstance(data, list) else []
    except (OSError, ValueError):
        return []


def main() -> None:
    ap = argparse.ArgumentParser(description="작업실 오류를 고쳤다고 적기")
    ap.add_argument("name", nargs="?")
    ap.add_argument("note", nargs="?", default="고침")
    ap.add_argument("--day", default=datetime.now(KST).strftime("%Y%m%d"))
    ap.add_argument("--list", action="store_true")
    a = ap.parse_args()
    fixes = load()
    if a.list or not a.name:
        for f in fixes[-20:]:
            print(f'{f.get("day")}  {f.get("name")}  {f.get("note")}  ({f.get("at")})')
        return
    fixes.append({"day": a.day, "name": a.name.strip(), "note": a.note.strip(),
                  "at": datetime.now(timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")})
    PATH.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    tmp = PATH.with_suffix(".tmp")
    tmp.write_text(json.dumps(fixes[-200:], ensure_ascii=False, indent=1), encoding="utf-8")
    tmp.replace(PATH)
    print(f"고침 기록: {a.day} {a.name} · {a.note}")


if __name__ == "__main__":
    main()
