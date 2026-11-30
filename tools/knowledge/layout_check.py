#!/usr/bin/env python3
"""DECHIVE Knowledge body diagram layout gate (2026-11-30).

Codex's own visual self-review kept passing diagrams where arrows ran through text,
lines crossed unrelated boxes and labels were cut off. The drawing code now has to
write the real geometry it drew to body-01.layout.json, and EIDIS checks it here.

    python3 -I layout_check.py <run-dir>        → prints LAYOUT_CHECK pass|fail + reasons, exit 0/1

Manifest (top-left origin, 1672×941 pixels, rectangles are the measured drawn bounds):
{
  "canvas": {"w": 1672, "h": 941},
  "boxes": [{"id": "b1", "x": 0, "y": 0, "w": 0, "h": 0}],
  "texts": [{"id": "t1", "text": "…", "x": 0, "y": 0, "w": 0, "h": 0, "box": "b1"}],      # "box" optional
  "lines": [{"id": "l1", "points": [[x, y], [x, y]], "from": "b1", "to": "b2"}]             # from/to optional
}
"""
from __future__ import annotations

import json
import struct
import sys
from pathlib import Path

SAFE = 44          # outer margin (rules: 48)
PAD = 20           # text inside its box (rules: 24)
LINE_GAP = 6       # minimum distance between any line and any text


def png_size(path: Path) -> tuple[int, int]:
    data = path.read_bytes()[:24]
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("body-01.png is not a PNG")
    return struct.unpack(">II", data[16:24])


def rect(o, grow=0.0):
    return (o["x"] - grow, o["y"] - grow, o["x"] + o["w"] + grow, o["y"] + o["h"] + grow)


def overlap(a, b) -> bool:
    return a[0] < b[2] and b[0] < a[2] and a[1] < b[3] and b[1] < a[3]


def seg_hits_rect(p, q, r) -> bool:
    """Liang–Barsky: does segment p→q pass through rectangle r (x0,y0,x1,y1)?"""
    x0, y0, x1, y1 = r
    dx, dy = q[0] - p[0], q[1] - p[1]
    t0, t1 = 0.0, 1.0
    for pk, qk in ((-dx, p[0] - x0), (dx, x1 - p[0]), (-dy, p[1] - y0), (dy, y1 - p[1])):
        if pk == 0:
            if qk < 0:
                return False
        else:
            t = qk / pk
            if pk < 0:
                if t > t1: return False
                t0 = max(t0, t)
            else:
                if t < t0: return False
                t1 = min(t1, t)
    return t0 < t1


def check(run: Path) -> list[str]:
    problems: list[str] = []
    mf = run / "body-01.layout.json"
    if not mf.is_file():
        return ["body-01.layout.json 없음 (도식 좌표 기록 필수)"]
    try:
        m = json.loads(mf.read_text())
        W, H = png_size(run / "body-01.png")
    except Exception as e:  # noqa: BLE001
        return [f"좌표 파일 또는 PNG를 읽을 수 없음: {e}"]
    if (m.get("canvas") or {}) != {"w": W, "h": H} or (W, H) != (1672, 941):
        problems.append(f"캔버스 크기 불일치: PNG {W}×{H}, 기록 {m.get('canvas')}")
    boxes = {b["id"]: b for b in m.get("boxes", [])}
    texts = m.get("texts", [])
    lines = m.get("lines", [])
    if not texts or not boxes:
        problems.append("상자 또는 글자 좌표가 비어 있음")

    def name(t): return f"'{t.get('text', t['id'])}'"

    for t in texts:
        r = rect(t)
        if r[0] < SAFE or r[1] < SAFE or r[2] > W - SAFE or r[3] > H - SAFE:
            problems.append(f"글자 {name(t)}가 바깥 여백({SAFE}px)을 침범")
        if t.get("box"):
            b = boxes.get(t["box"])
            if not b:
                problems.append(f"글자 {name(t)}의 상자 '{t['box']}'가 기록에 없음")
            else:
                br = rect(b)
                if r[0] < br[0] + PAD or r[1] < br[1] + PAD * .6 or r[2] > br[2] - PAD or r[3] > br[3] - PAD * .6:
                    problems.append(f"글자 {name(t)}가 상자 '{b['id']}' 안쪽 여백을 벗어남(잘림·테두리 닿음)")
        else:
            for b in boxes.values():
                if overlap(r, rect(b, 4)):
                    problems.append(f"상자 밖 글자 {name(t)}가 상자 '{b['id']}'와 겹침")
    for i, a in enumerate(texts):
        for b in texts[i + 1:]:
            if overlap(rect(a, -1), rect(b, -1)):
                problems.append(f"글자 {name(a)}와 {name(b)}가 겹침")
    for ln in lines:
        pts = ln.get("points") or []
        ends = {ln.get("from"), ln.get("to")}
        for p, q in zip(pts, pts[1:]):
            for t in texts:
                if seg_hits_rect(p, q, rect(t, LINE_GAP)):
                    problems.append(f"선 '{ln['id']}'이 글자 {name(t)}를 지나가거나 너무 가까움")
            for b in boxes.values():
                if b["id"] in ends:
                    continue
                if seg_hits_rect(p, q, rect(b, -2)):
                    problems.append(f"선 '{ln['id']}'이 연결되지 않은 상자 '{b['id']}'를 관통")
    # de-duplicate, keep order
    seen, out = set(), []
    for p in problems:
        if p not in seen:
            seen.add(p); out.append(p)
    return out


if __name__ == "__main__":
    run = Path(sys.argv[1]).expanduser() if len(sys.argv) > 1 else Path(".")
    found = check(run)
    report = "\n".join(["LAYOUT_CHECK " + ("pass" if not found else "fail")] + ["- " + p for p in found[:30]])
    (run / "layout-check.txt").write_text(report + "\n")
    print(report)
    sys.exit(0 if not found else 1)
