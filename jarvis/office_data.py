"""DECHIVE 사무실 데이터 (2026-12-16 DECHIVE "이디스에 이식해"): 이디스 메인 화면(사무실)이 읽는 숫자.
~/.jarvis-lab 기록·~/.claude·~/.codex 기록을 읽기만 한다. 쓰는 곳은 ~/.jarvis-lab/office/limits.json(한도 캐시) 하나.

  errors()     오류함 전체 (최근 바뀐 순)
  dashboard()  이디스 현황 (수집·오류·이디스가 한 말·비용)
  events()     가장 최근 수집 한 번 (사무실 애니메이션용)
  usage()      Claude · GPT(Codex) · Gemini 이번 주 토큰과 주간·5시간 한도
               - Claude 한도: claude -p 한 번(haiku "ok")의 rate_limit_event, 1시간마다 (토큰 조금 듦)
               - GPT 한도: ~/.codex/sessions 의 rate_limits
               - Gemini 한도: agy usage --json (Antigravity, 모델 호출 없음), 10분마다
"""
import datetime as dt
import glob
import json
import os
import shutil
import subprocess
import sys
import threading
import time
from collections import Counter

LAB = os.path.expanduser("~/.jarvis-lab")
KST = dt.timezone(dt.timedelta(hours=9))
LANE_KO = {"ai_update": "AI Update", "knowledge": "Knowledge", "blog": "블로그 재료",
           "radio": "라디오 재료", "impact": "우리 쪽 영향", "drop": "버림"}
STATE_KO = {"retrying": "다시 하는 중", "fixing": "고치는 중", "escalated": "내가 볼 것", "resolved": "혼자 해결"}


def read_json(path, default):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return default


def read_jsonl(path, tail=None):
    rows = []
    try:
        with open(path, encoding="utf-8") as f:
            lines = f.readlines()
        for line in lines[-tail:] if tail else lines:
            try:
                rows.append(json.loads(line))
            except ValueError:
                pass
    except FileNotFoundError:
        pass
    return rows


def kst(s):
    try:
        t = dt.datetime.fromisoformat(s.replace("Z", "+00:00"))
        if t.tzinfo is None:
            t = t.replace(tzinfo=KST)
        return t.astimezone(KST)
    except Exception:
        return None


def short(t, n):
    t = " ".join((t or "").split())
    return t if len(t) <= n else t[: n - 1] + "…"


def errors():
    items = read_json(os.path.join(LAB, "errors.json"), [])
    for it in items:
        it["state_ko"] = STATE_KO.get(it.get("state"), it.get("state"))
        last = (it.get("history") or [{}])[-1].get("at") or it.get("opened")
        it["updated"] = it.get("updated") or last
    items.sort(key=lambda x: x.get("updated") or "", reverse=True)
    return {"items": items, "counts": dict(Counter(i.get("state") for i in items))}


def events():
    rows = []
    for f in glob.glob(os.path.join(LAB, "collector", "inbox", "*.jsonl")):
        for r in read_jsonl(f):
            if r.get("at"):
                r["_lane"] = os.path.basename(f)[:-6]
                rows.append(r)
    if not rows:
        return {"batch": "", "total": 0, "items": [], "errors": [], "counts": {}}
    batch = max(r["at"] for r in rows)[:13]
    items = []
    for r in rows:
        if not r["at"].startswith(batch):
            continue
        lane = r.get("lane") or r.get("sorted_lane") or r["_lane"]
        items.append({"id": r.get("id"), "lane": lane, "lane_ko": LANE_KO.get(lane, lane),
                      "source": r.get("name") or r.get("source"), "title": short(r.get("title"), 46),
                      "why": short(r.get("why") or r.get("note"), 60)})
    errs = [{"key": e.get("key"), "reason": short(e.get("reason"), 50)} for e in read_json(os.path.join(LAB, "errors.json"), [])[-3:]]
    return {"batch": batch, "total": len(items), "items": items, "errors": errs,
            "counts": dict(Counter(i["lane"] for i in items))}


def dashboard():
    now = dt.datetime.now(KST)
    today = now.strftime("%Y-%m-%d")
    # 수집
    done = read_json(os.path.join(LAB, "collector", "schedule-done.json"), [])
    sched = read_json(os.path.join(LAB, "collector", "schedule.json"), {})
    ev = events()
    last_dist = next((e for e in reversed(read_jsonl(os.path.join(LAB, "collector", "last-events.jsonl"))) if e.get("event") == "distributed"), {})
    # 오류
    er = errors()
    open_items = [i for i in er["items"] if i.get("state") != "resolved"]
    resolved_today = [i for i in er["items"] if i.get("state") == "resolved" and (i.get("updated") or "").startswith(today)]
    # 이디스가 한 말
    said = []
    for n in read_jsonl(os.path.join(LAB, "notices.jsonl"), tail=40):
        t = kst(n.get("at", ""))
        said.append({"at": t.strftime("%m-%d %H:%M") if t else "", "area": n.get("area"), "text": n.get("text")})
    said.reverse()
    # 비용 (오늘·최근 7일)
    costs = read_jsonl(os.path.join(LAB, "costs.jsonl"))
    def day_of(c):
        t = kst(c.get("at", ""))
        return t.strftime("%Y-%m-%d") if t else ""
    by_day = Counter()
    runs_today = Counter()
    for c in costs:
        d = day_of(c)
        by_day[d] += c.get("cost_usd") or 0
        if d == today:
            runs_today[c.get("engine", "?")] += 1
    week = [{"day": (now - dt.timedelta(days=k)).strftime("%m-%d"),
             "usd": round(by_day[(now - dt.timedelta(days=k)).strftime("%Y-%m-%d")], 2)} for k in range(6, -1, -1)]
    recent_runs = []
    for c in costs[-8:][::-1]:
        t = kst(c.get("at", ""))
        recent_runs.append({"at": t.strftime("%m-%d %H:%M") if t else "", "engine": c.get("engine"), "area": c.get("area"),
                            "step": c.get("step"), "ok": c.get("ok"), "seconds": c.get("seconds")})
    return {
        "now": now.strftime("%Y-%m-%d %H:%M"),
        "collect": {"times": sched.get("times") or sched.get("slots") or ["00:00", "12:00"],
                    "last": done[-1] if done else "", "today": [d for d in done if d.startswith(today)],
                    "batch": ev["batch"].replace("T", " ") + "시" if ev["batch"] else "", "total": ev["total"],
                    "lanes": [{"lane": k, "ko": LANE_KO.get(k, k), "n": v} for k, v in sorted(ev["counts"].items(), key=lambda kv: -kv[1])],
                    "verdicts": last_dist.get("verdicts", {})},
        "errors": {"open": len(open_items), "counts": er["counts"], "resolved_today": len(resolved_today),
                   "top": [{"title": i.get("title") or i.get("key"), "area": i.get("area"), "state_ko": i["state_ko"], "reason": short(i.get("reason"), 70)} for i in open_items[:3]]},
        "said": said[:12],
        "cost": {"today_usd": round(by_day[today], 2), "runs_today": dict(runs_today), "week": week, "recent": recent_runs},
    }


# ───────── AI 사용량 (Claude · GPT(Codex) · Gemini) — 이 맥에 남은 기록만 읽는다 ─────────
_FILE_CACHE = {}   # path -> (mtime, size, {day: [total, output]}, extra)


def _scan(path, parser):
    st = os.stat(path)
    hit = _FILE_CACHE.get(path)
    if hit and hit[0] == st.st_mtime and hit[1] == st.st_size:
        return hit[2], hit[3]
    days, extra = parser(path)
    _FILE_CACHE[path] = (st.st_mtime, st.st_size, days, extra)
    return days, extra


def _day(ts):
    t = kst(ts or "")
    return t.strftime("%Y-%m-%d") if t else None


def _parse_claude(path):
    days, seen = {}, set()
    with open(path, encoding="utf-8", errors="ignore") as f:
        for line in f:
            if '"usage"' not in line:
                continue
            try:
                d = json.loads(line)
            except ValueError:
                continue
            m = d.get("message") or {}
            u = m.get("usage") if isinstance(m, dict) else None
            if not u or m.get("id") in seen:
                continue
            seen.add(m.get("id"))
            day = _day(d.get("timestamp"))
            if not day:
                continue
            tot = sum(int(u.get(k) or 0) for k in ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens", "output_tokens"))
            row = days.setdefault(day, [0, 0])
            row[0] += tot
            row[1] += int(u.get("output_tokens") or 0)
    return days, None


def _parse_codex(path):
    days, limits = {}, None
    with open(path, encoding="utf-8", errors="ignore") as f:
        for line in f:
            if '"token_count"' not in line:
                continue
            try:
                d = json.loads(line)
            except ValueError:
                continue
            p = d.get("payload") or {}
            info = p.get("info") or {}
            last = info.get("last_token_usage")
            if p.get("rate_limits"):
                limits = (d.get("timestamp"), p["rate_limits"])
            if not last:
                continue
            day = _day(d.get("timestamp"))
            if not day:
                continue
            row = days.setdefault(day, [0, 0])
            row[0] += int(last.get("total_tokens") or 0)
            row[1] += int(last.get("output_tokens") or 0)
    return days, limits


def _recent_files(pattern, days=8):
    cut = dt.datetime.now().timestamp() - days * 86400
    return [f for f in glob.glob(pattern, recursive=True) if os.path.getmtime(f) >= cut]


def _week(now, per_day):
    week = []
    for k in range(6, -1, -1):
        d = (now - dt.timedelta(days=k)).strftime("%Y-%m-%d")
        week.append({"day": d[5:], "tokens": per_day.get(d, [0, 0])[0]})
    return week


# ───────── 한도(%) 읽기: Claude = claude -p 한 번(haiku "ok")의 rate_limit_event, Gemini = agy usage(모델 호출 없음) ─────────


def _bin(name):
    extra = [os.path.expanduser("~/.local/bin"), "/opt/homebrew/bin", "/usr/local/bin"]
    extra += sorted(glob.glob(os.path.expanduser("~/.nvm/versions/node/*/bin")), reverse=True)
    return shutil.which(name) or shutil.which(name, path=os.pathsep.join(extra)) or name
CACHE_DIR = os.path.join(LAB, "office")
LIMITS_PATH = os.path.join(CACHE_DIR, "limits.json")
CLAUDE_EVERY, GEMINI_EVERY = 3600, 600      # Claude는 한 번 묻는 데 토큰이 조금 들어서 1시간마다, Gemini는 공짜라 10분마다
_lim_lock = threading.Lock()
_lim_busy = set()


def _iso_from_epoch(e):
    return dt.datetime.fromtimestamp(e, KST).isoformat() if e else None


def _probe_claude():
    os.makedirs(CACHE_DIR, exist_ok=True)
    r = subprocess.run([_bin("claude"), "-p", "ok", "--model", "haiku", "--output-format", "stream-json", "--verbose"],
                       stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=120, cwd=CACHE_DIR)
    for line in r.stdout.splitlines():
        try:
            d = json.loads(line)
        except ValueError:
            continue
        if d.get("type") == "rate_limit_event":
            w = (d.get("rate_limit_info") or {}).get("unifiedWindows") or {}
            def one(k):
                x = w.get(k)
                return {"pct": round((x.get("utilization") or 0) * 100), "reset": _iso_from_epoch(x.get("resetsAt"))} if x else None
            return {"week": one("seven_day"), "five_hour": one("five_hour")}
    raise RuntimeError("rate_limit_event 없음")


def _probe_gemini():
    r = subprocess.run([_bin("agy"), "usage", "--json"], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=60)
    data = json.loads(r.stdout)
    out = {}
    for g in data["command"]["data"]["groups"]:
        if g["name"].startswith("Gemini"):
            for b in g["buckets"]:
                k = "week" if b.get("window") == "weekly" else "five_hour"
                out[k] = {"pct": round((1 - float(b.get("remaining_fraction") or 0)) * 100), "reset": b.get("reset_time")}
    return out


def _limits():
    return read_json(LIMITS_PATH, {})


def _refresh(key, fn, every):
    lim = _limits()
    cur = lim.get(key) or {}
    if key in _lim_busy or time.time() - (cur.get("checked") or 0) < every:
        return
    _lim_busy.add(key)
    def run():
        try:
            val = fn(); val["checked"] = time.time(); val["error"] = None
        except Exception as e:
            val = dict(cur); val["checked"] = time.time(); val["error"] = str(e)[:120]
        with _lim_lock:
            all_ = _limits(); all_[key] = val
            os.makedirs(CACHE_DIR, exist_ok=True)
            with open(LIMITS_PATH, "w") as f:
                json.dump(all_, f, ensure_ascii=False)
        _lim_busy.discard(key)
    threading.Thread(target=run, daemon=True).start()


def _show(win):
    """{"pct", "reset"(iso)} → 화면용. 초기화 시각이 지났으면 0%."""
    if not win:
        return None
    t = kst(win.get("reset") or "")
    now = dt.datetime.now(KST)
    gone = bool(t and t <= now)
    return {"pct": 0 if gone else win.get("pct"), "reset": t.strftime("%m-%d %H:%M") if t else ""}


def usage():
    now = dt.datetime.now(KST)
    out = {"now": now.strftime("%Y-%m-%d %H:%M"), "ai": []}
    _refresh("claude", _probe_claude, CLAUDE_EVERY)
    _refresh("gemini", _probe_gemini, GEMINI_EVERY)
    lim_all = _limits()
    c = lim_all.get("claude") or {}
    cl_lim = {"week": _show(c.get("week")), "five_hour": _show(c.get("five_hour"))} if c.get("week") else None
    cl_note = "한도 읽는 중…" if not c else ("한도 못 읽음: " + c["error"] if c.get("error") and not cl_lim else "")
    # Claude (Claude Code · 이디스 claude -p 포함)
    per = {}
    for f in _recent_files(os.path.expanduser("~/.claude/projects/**/*.jsonl")):
        try:
            days, _ = _scan(f, _parse_claude)
        except OSError:
            continue
        for d, (t, o) in days.items():
            r = per.setdefault(d, [0, 0]); r[0] += t; r[1] += o
    wk = _week(now, per)
    out["ai"].append({"key": "claude", "name": "Claude", "week_tokens": sum(w["tokens"] for w in wk),
                      "today_tokens": wk[-1]["tokens"], "days": wk, "limit": cl_lim, "note": cl_note})
    # GPT (Codex CLI) — 한도 %까지 남는다
    per, newest = {}, None
    for f in _recent_files(os.path.expanduser("~/.codex/sessions/**/*.jsonl")):
        try:
            days, lim = _scan(f, _parse_codex)
        except OSError:
            continue
        for d, (t, o) in days.items():
            r = per.setdefault(d, [0, 0]); r[0] += t; r[1] += o
        if lim and (not newest or lim[0] > newest[0]):
            newest = lim
    wk = _week(now, per)
    limit = None
    if newest:
        rl = newest[1]
        def win(w):
            return _show({"pct": round(w.get("used_percent") or 0), "reset": _iso_from_epoch(w.get("resets_at"))}) if w else None
        limit = {"week": win(rl.get("secondary")), "five_hour": win(rl.get("primary")), "at": fmt_kst(newest[0])}
    out["ai"].append({"key": "gpt", "name": "GPT (Codex)", "week_tokens": sum(w["tokens"] for w in wk),
                      "today_tokens": wk[-1]["tokens"], "days": wk, "limit": limit, "note": ""})
    # Gemini — CLI 대화 기록이 있으면 센다 (지금은 없음)
    gem = _recent_files(os.path.expanduser("~/.gemini/tmp/*/chats/*.json"))
    g = lim_all.get("gemini") or {}
    g_lim = {"week": _show(g.get("week")), "five_hour": _show(g.get("five_hour"))} if g.get("week") else None
    out["ai"].append({"key": "gemini", "name": "Gemini", "week_tokens": None, "today_tokens": None, "days": [],
                      "limit": g_lim, "note": "한도 읽는 중…" if not g else ("한도 못 읽음: " + (g.get("error") or "") if not g_lim else "Antigravity 기준 · 토큰 수는 기록 없음")})
    return out


def fmt_kst(ts):
    t = kst(ts or "")
    return t.strftime("%m-%d %H:%M") if t else ""



API = ("errors", "dashboard", "events", "usage", "hq")

# ───────── 본사 화면 (2026-12-17 DECHIVE "1인 기업처럼 24시간 돌아가는 회사") ─────────
def _strip_front(md):
    if md.startswith("---"):
        end = md.find("\n---", 3)
        if end > 0:
            return md[end + 4:].lstrip()
    return md


def hq():
    """본사 화면이 30초마다 읽는 것: 보류 스위치, 승인 대기(진짜로 폰 승인을 기다리는 것만), 최근 그림.
    승인 대기 = sanity-stage.json은 있고 sanity-publish.json(폰에서 승인됨)은 아직 없는 결과물."""
    hold_path = os.path.join(LAB, "hold")
    hold = None
    if os.path.exists(hold_path):
        try:
            hold = open(hold_path, encoding="utf-8").read().strip()[:160]
        except Exception:
            hold = "보류"
    waiting, images = [], []
    for kind, pattern, meta_name, doc in (
        ("Knowledge", os.path.join(LAB, "knowledge-desk", "packages", "*"), "meta.json", "article.md"),
        ("AI Update", os.path.join(LAB, "ai-update", "runs", "*"), "desk-meta.json", "update.md"),
    ):
        for d in sorted(glob.glob(pattern))[-40:]:
            for img in ("cover.png", "body-01.png", "cover.webp"):
                f = os.path.join(d, img)
                if os.path.exists(f):
                    images.append({"kind": kind, "file": f, "at": os.path.getmtime(f), "title": os.path.basename(d)})
            if not os.path.exists(os.path.join(d, "sanity-stage.json")) or os.path.exists(os.path.join(d, "sanity-publish.json")):
                continue
            meta = read_json(os.path.join(d, meta_name), {})
            text = ""
            try:
                text = _strip_front(open(os.path.join(d, doc), encoding="utf-8").read())[:5000]
            except Exception:
                pass
            waiting.append({"kind": kind, "title": meta.get("title") or os.path.basename(d), "slug": meta.get("slug") or os.path.basename(d),
                            "state": meta.get("state", ""), "made_at": meta.get("made_at", ""), "text": text})
    images.sort(key=lambda x: -x["at"])
    return {"now": dt.datetime.now(KST).strftime("%Y-%m-%d %H:%M"), "hold": hold, "waiting": waiting,
            "images": [{"kind": i["kind"], "title": i["title"], "name": os.path.basename(i["file"]),
                        "at": dt.datetime.fromtimestamp(i["at"], KST).strftime("%m-%d %H:%M")} for i in images[:8]]}
