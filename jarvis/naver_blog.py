"""EIDIS 네이버 블로그 방문자 기록기 (blog.naver.com/dechive-ai, 읽기 전용).

2026-12-04 DECHIVE: 네이버는 일별 방문자를 최근 5일치만 공개한다. 매일 받아 두지 않으면 사라진다.
- 3시간마다 공개 방문자 수(NVisitorgp4Ajax)와 RSS(최근 글 목록)를 받아 로컬에 쌓는다.
- 기록은 ~/.jarvis-lab/naver-blog 아래에만 둔다 (폴더 700, 파일 600). 로그인·쿠키는 쓰지 않는다.
- 이디스가 먼저 말할 때 (notices, area="naver"):
  · 오늘 방문자가 지금까지의 하루 최고 기록을 넘었을 때 (그날 한 번)
  · 어제 방문자가 직전 7일 평균의 2배 이상이거나 절반 이하였을 때 (KST 09:00 이후, 하루 한 번)
  그 밖에는 조용히 기록만 한다.
"""
from __future__ import annotations

from datetime import date, datetime, timedelta, timezone
import json
import logging
import os
from pathlib import Path
import re
import threading
import time
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET

from . import notices

BLOG_ID = "dechive-ai"
ROOT = Path.home() / ".jarvis-lab" / "naver-blog"
KST = timezone(timedelta(hours=9))
INTERVAL = 3 * 3600
RETRY_AFTER_FAILURE = 1800
# 2026-12-17: 12/17 15:34 Mac이 잠에서 깬 직후(14:39부터 밀린 차례) 망이 아직 안 붙어 5초·20초 재시도까지 URLError →
# 작업실 '오류'. 망 오류 첫 번은 조용히 5분 뒤 다시 하고, 두 번 연속일 때만 오류로 남긴다.
SOFT_RETRY_AFTER = 300
REPORT_HOUR_KST = 9
MIN_DAYS_FOR_SWING = 7
UA = "Mozilla/5.0 (Macintosh) EIDIS-blog-log"
VISITOR_URL = "https://blog.naver.com/NVisitorgp4Ajax.naver?blogId=" + BLOG_ID
RSS_URL = "https://rss.blog.naver.com/" + BLOG_ID + ".xml"
# 2026-12-07: NVisitorgp4Ajax가 12/5부터 계속 204 빈 응답 → 모바일 블로그 정보(오늘·누적 방문자)로 받는다
INFO_URL = "https://m.blog.naver.com/rego/BlogInfo.naver?blogId=" + BLOG_ID


def _now_kst() -> datetime:
    return datetime.now(KST)


def _read_json(path: Path, default):
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (FileNotFoundError, ValueError):
        return default


def _write_json(path: Path, payload) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    os.chmod(path.parent, 0o700)
    tmp = path.with_name(path.name + ".tmp")
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        json.dump(payload, fh, ensure_ascii=False, indent=1)
    os.replace(tmp, path)


FETCH_RETRY_DELAYS = (5, 20)


def _transient(exc: Exception) -> bool:
    if isinstance(exc, urllib.error.HTTPError):
        return exc.code >= 500 or exc.code == 429
    return isinstance(exc, (urllib.error.URLError, TimeoutError, ConnectionError))


def _fetch(url: str, sleep=time.sleep) -> str:
    # 2026-12-07: 12/7 15:12 일시적 연결 끊김(URLError) 한 번에 작업실이 '오류'로 떴다 — 잠깐 끊김은 5초·20초 뒤 다시 받아 본다
    for attempt in range(len(FETCH_RETRY_DELAYS) + 1):
        try:
            headers = {"User-Agent": UA}
            if url.startswith("https://m.blog.naver.com/"):
                headers["Referer"] = "https://m.blog.naver.com/" + BLOG_ID  # 없으면 csrf 오류
            req = urllib.request.Request(url, headers=headers)
            with urllib.request.urlopen(req, timeout=20) as resp:
                return resp.read().decode("utf-8", errors="replace")
        except Exception as exc:
            if attempt >= len(FETCH_RETRY_DELAYS) or not _transient(exc):
                raise
            sleep(FETCH_RETRY_DELAYS[attempt])
    raise RuntimeError("unreachable")


def parse_visitors(xml_text: str) -> dict[str, int]:
    """<visitorcnt id="20261201" cnt="24" /> → {"2026-12-01": 24}"""
    out = {}
    for ymd, cnt in re.findall(r'<visitorcnt\s+id="(\d{8})"\s+cnt="(\d+)"', xml_text):
        out[f"{ymd[:4]}-{ymd[4:6]}-{ymd[6:]}"] = int(cnt)
    return out


def parse_info(text: str) -> dict:
    """)]}',\n{"result":{"dayVisitorCount":12,"totalVisitorCount":1930,...}} → {"today": 12, "total": 1930}"""
    body = text[text.find("{"):] if "{" in text else ""
    try:
        r = json.loads(body).get("result") or {}
    except ValueError:
        return {}
    if not isinstance(r.get("dayVisitorCount"), int):
        return {}
    return {"today": r["dayVisitorCount"], "total": r.get("totalVisitorCount")}


def parse_rss(xml_text: str) -> list[dict]:
    channel = ET.fromstring(xml_text).find("channel")
    posts = []
    for item in channel.findall("item") if channel is not None else []:
        link = (item.findtext("link") or "").split("?")[0]
        posts.append({"id": link.rsplit("/", 1)[-1], "title": (item.findtext("title") or "").strip(),
                      "category": (item.findtext("category") or "").strip(),
                      "published": (item.findtext("pubDate") or "").strip(), "link": link})
    return posts


class NaverBlogLog:
    def __init__(self, root: Path | None = None, fetch=None, post=None):
        self.root = root or ROOT
        self.fetch = fetch or _fetch
        self.post = post or notices.post
        self.lock = threading.Lock()
        self.running = False
        # 서버가 뜬 직후에는 네트워크를 쓰지 않는다. 첫 판단은 1분 뒤.
        self._next_check = time.monotonic() + 60
        self.enabled = os.environ.get("EIDIS_NAVER_BLOG", "1") != "0"

    @property
    def visitors_path(self) -> Path:
        return self.root / "visitors.json"

    @property
    def posts_path(self) -> Path:
        return self.root / "posts.json"

    @property
    def state_path(self) -> Path:
        return self.root / "state.json"

    def state(self) -> dict:
        return _read_json(self.state_path, {})

    def _save_state(self, **changes) -> None:
        state = self.state()
        state.update(changes)
        _write_json(self.state_path, state)

    def visitors(self) -> dict[str, int]:
        return _read_json(self.visitors_path, {})

    # ── 언제 돌까 ─────────────────────────────────────────────────────────
    def due(self) -> bool:
        state = self.state()
        if time.time() - state.get("last_failure_epoch", 0) < RETRY_AFTER_FAILURE:
            return False
        if state.get("soft_failure_epoch"):
            return time.time() - state["soft_failure_epoch"] >= SOFT_RETRY_AFTER
        return time.time() - state.get("last_run_epoch", 0) >= INTERVAL

    def tick(self) -> None:
        now = time.monotonic()
        if now < self._next_check:
            return
        self._next_check = now + 60
        if self.enabled and self.due():
            self.start()

    def start(self) -> bool:
        with self.lock:
            if self.running:
                return False
            self.running = True
        threading.Thread(target=self._run_safely, daemon=True, name="eidis-naver-blog").start()
        return True

    def _run_safely(self) -> None:
        try:
            self.run()
            self._save_state(last_run_epoch=time.time(), last_error=None, soft_failure_epoch=None)
        except Exception as exc:  # 네트워크·형식 오류: 원문은 남기지 않는다
            if _transient(exc) and not self.state().get("soft_failure_epoch"):
                self._save_state(soft_failure_epoch=time.time())  # 첫 망 오류: 작업실엔 안 띄우고 5분 뒤 다시
                logging.info("EIDIS naver blog fetch soft-failed: %s", type(exc).__name__)
                return
            self._save_state(last_failure_epoch=time.time(), last_error=type(exc).__name__, soft_failure_epoch=None)
            logging.warning("EIDIS naver blog log failed: %s", type(exc).__name__)
        finally:
            with self.lock:
                self.running = False

    # ── 한 번 돌기 ────────────────────────────────────────────────────────
    def run(self, now: datetime | None = None) -> dict:
        now = now or _now_kst()
        fresh = parse_visitors(self.fetch(VISITOR_URL))
        if not fresh:
            info = parse_info(self.fetch(INFO_URL))
            if info:
                fresh = {now.date().isoformat(): info["today"]}
                if isinstance(info.get("total"), int):
                    totals = _read_json(self.root / "totals.json", {})
                    totals[now.date().isoformat()] = info["total"]
                    _write_json(self.root / "totals.json", dict(sorted(totals.items())))
        if not fresh:
            # 2026-12-05: 네이버 204 No Content(일시적 빈 응답)는 오류 아님—기존 데이터 유지
            days = self.visitors()
            return {"days": len(days), "today": days.get(now.date().isoformat())}
        days = self.visitors()
        days.update(fresh)  # 지난날 값도 덮어쓴다 (네이버가 뒤늦게 보정하는 경우)
        days = dict(sorted(days.items()))
        _write_json(self.visitors_path, days)
        try:
            posts = parse_rss(self.fetch(RSS_URL))
            known = {p["id"]: p for p in _read_json(self.posts_path, [])}
            for p in posts:
                known.setdefault(p["id"], {**p, "first_seen": now.date().isoformat()})
            _write_json(self.posts_path, sorted(known.values(), key=lambda p: p["id"], reverse=True))
        except Exception as exc:
            logging.warning("EIDIS naver blog rss failed: %s", type(exc).__name__)
        self.speak(days, now)
        return {"days": len(days), "today": days.get(now.date().isoformat())}

    def speak(self, days: dict[str, int], now: datetime) -> None:
        today = now.date()
        t = today.isoformat()
        past = {d: c for d, c in days.items() if d < t}
        # 1) 오늘이 하루 최고 기록을 넘었다 (기록이 7일 이상 쌓인 뒤부터)
        if len(past) >= MIN_DAYS_FOR_SWING and days.get(t, 0) > max(past.values()) and days[t] > 0:
            self.post("naver", f"네이버 블로그 오늘 방문자가 벌써 {days[t]}명이에요. "
                      f"지금까지 하루 최고({max(past.values())}명)를 넘었어요. 어떤 글이 검색에 걸린 것 같아요.",
                      key=f"naver-record-{t}")
        # 2) 어제가 평소와 크게 달랐다
        if now.hour < REPORT_HOUR_KST:
            return
        y = (today - timedelta(days=1)).isoformat()
        week = [days[d] for d in ((today - timedelta(days=k)).isoformat() for k in range(2, 9)) if d in days]
        if y not in days or len(week) < MIN_DAYS_FOR_SWING:
            return
        avg = sum(week) / len(week)
        if avg <= 0:
            return
        ratio = days[y] / avg
        if ratio >= 2:
            self.post("naver", f"어제 네이버 블로그 방문자가 {days[y]}명이었어요. 평소 {avg:.0f}명의 {ratio:.1f}배예요.",
                      key=f"naver-swing-{y}")
        elif ratio <= 0.5:
            self.post("naver", f"어제 네이버 블로그 방문자가 {days[y]}명으로, 평소 {avg:.0f}명의 절반 아래였어요.",
                      key=f"naver-swing-{y}")

    def status(self) -> dict:
        state = self.state()
        days = self.visitors()
        return {"running": self.running, "blog": BLOG_ID, "days": len(days),
                "last": dict(list(days.items())[-7:]), "last_error": state.get("last_error"),
                "last_run_epoch": state.get("last_run_epoch")}
