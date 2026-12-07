"""EIDIS YouTube 수집기 — 매일 스냅샷 · 영상별 누적 분석 · 이탈 그래프 · 댓글 (읽기 전용).

이미 승인된 읽기 권한(youtube.readonly · yt-analytics.readonly)만 쓴다.
기록은 ~/.jarvis-lab/youtube 아래 로컬에만 둔다 (폴더 700, 파일 600).
토큰 · 응답 본문 · 예외 원문은 어디에도 남기지 않는다.

- 하루 1회 (KST 06:00 이후): 채널 · 전체 영상 · 영상별 누적 분석 · 28일 상세 · 이탈 그래프 · 댓글
- 6시간마다: 전체 영상 조회수/좋아요/댓글 수만 가볍게 (업로드 직후 48시간 성적 추적용)
- 네트워크는 백그라운드 스레드에서만. 서버의 요청 처리를 막지 않는다.
"""
from __future__ import annotations

from datetime import date, datetime, timedelta, timezone
import json
import logging
import os
from pathlib import Path
import threading
import time
from urllib.parse import urlencode

from .google_youtube import (GoogleYouTubeConnection, YouTubeConnectionError,
                             _request_json, _int)

ROOT = Path.home() / ".jarvis-lab" / "youtube"
KST = timezone(timedelta(hours=9))
DAILY_HOUR_KST = 6   # 2026-12-04부터 하루 수집은 밤 사슬(youtube_night)이 부른다. 자동 due()는 light만.
LIGHT_INTERVAL = 6 * 3600
RETRY_AFTER_FAILURE = 1800
RETENTION_REFRESH_DAYS = 7
RETENTION_MAX_AGE_DAYS = 60
RETENTION_PER_RUN = 25
LIVE_CACHE_SECONDS = 60
COMMENT_PAGES = 3
DATA = "https://youtube.googleapis.com/youtube/v3/"


def _now_kst() -> datetime:
    return datetime.now(KST)


def _private_dir(path: Path) -> Path:
    path.mkdir(parents=True, exist_ok=True)
    os.chmod(path, 0o700)
    return path


def _write_json(path: Path, payload) -> None:
    _private_dir(path.parent)
    tmp = path.with_name(path.name + ".tmp")
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        json.dump(payload, fh, ensure_ascii=False, indent=1)
    os.replace(tmp, path)


def _read_json(path: Path, default=None):
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (FileNotFoundError, ValueError):
        return default


def _seconds(iso: str | None) -> int | None:
    """ISO-8601 기간(PT1H2M3S) → 초."""
    if not isinstance(iso, str) or not iso.startswith("P"):
        return None
    total, num = 0, ""
    units = {"D": 86400, "H": 3600, "M": 60, "S": 1}
    for ch in iso[1:]:
        if ch.isdigit():
            num += ch
        elif ch in units and num:
            total += int(num) * units[ch]
            num = ""
    return total


def is_short(video: dict) -> bool:
    """쇼츠 추정: 60초 이하이거나, 3분 이하이면서 제목에 #shorts."""
    secs = video.get("duration_seconds")
    if not isinstance(secs, int):
        return False
    return secs <= 60 or (secs <= 180 and "#short" in (video.get("title") or "").lower())


class YouTubeCollector:
    def __init__(self, connection: GoogleYouTubeConnection, root: Path | None = None):
        self.yt = connection
        self.root = root or ROOT
        self.lock = threading.Lock()
        self.running = False
        # 서버가 뜬 직후(테스트 포함)에는 바로 네트워크를 쓰지 않는다. 첫 판단은 1분 뒤.
        self._next_check = time.monotonic() + 60
        self.enabled = os.environ.get("EIDIS_YOUTUBE_COLLECTOR", "1") != "0"

    # ── 경로 ──────────────────────────────────────────────────────────────
    @property
    def state_path(self) -> Path:
        return self.root / "state.json"

    def snapshot_path(self, day: date) -> Path:
        return self.root / "snapshots" / (day.isoformat() + ".json")

    @property
    def stats_log(self) -> Path:
        return self.root / "stats.jsonl"

    def retention_path(self, video_id: str) -> Path:
        return self.root / "retention" / (video_id + ".json")

    @property
    def comments_path(self) -> Path:
        return self.root / "comments.json"

    def state(self) -> dict:
        return _read_json(self.state_path, {}) or {}

    def _save_state(self, **changes) -> dict:
        state = self.state()
        state.update(changes)
        _write_json(self.state_path, state)
        return state

    # ── 일정 ──────────────────────────────────────────────────────────────
    def due(self, now: datetime | None = None) -> str | None:
        """지금 돌릴 작업: 'daily', 'light' 또는 None."""
        now = now or _now_kst()
        state = self.state()
        failed_at = state.get("last_failure_epoch", 0)
        if time.time() - failed_at < RETRY_AFTER_FAILURE:
            return None
        if time.time() - state.get("last_light_epoch", 0) >= LIGHT_INTERVAL:
            return "light"
        # 2026-12-07: '오늘 조회수' 기준점 — KST 자정 뒤 첫 기록이 없으면 바로 하나 남긴다
        midnight = now.replace(hour=0, minute=0, second=0, microsecond=0)
        if state.get("last_light_epoch", 0) < midnight.timestamp():
            return "light"
        return None

    def tick(self) -> None:
        """서버 루프에서 자주 불린다. 1분에 한 번만 판단하고, 일은 스레드로 넘긴다."""
        now = time.monotonic()
        if now < self._next_check:
            return
        self._next_check = now + 60
        if not self.enabled or not self.yt.status().get("connected"):
            return
        kind = self.due()
        if kind:
            self.start(kind)

    def start(self, kind: str = "daily") -> bool:
        if kind not in ("daily", "light"):
            raise ValueError("수집 종류는 daily 또는 light만 가능합니다.")
        with self.lock:
            if self.running:
                return False
            self.running = True
        threading.Thread(target=self._run_safely, args=(kind,), daemon=True,
                         name="eidis-youtube-" + kind).start()
        return True

    def _run_safely(self, kind: str) -> None:
        started = time.time()
        try:
            result = self.run_daily() if kind == "daily" else self.run_light()
            self._save_state(last_result=result, last_error=None,
                             last_run_kind=kind, last_run_seconds=round(time.time() - started, 1))
        except YouTubeConnectionError as exc:
            if "(401)" in str(exc):
                # Mac이 잠든 동안 만료된 토큰을 계속 쓰지 않도록 버린다.
                self.yt.forget_access()
            self._save_state(last_error=str(exc), last_failure_epoch=time.time(),
                             last_run_kind=kind)
        except Exception:
            logging.warning("EIDIS YouTube collector failed (%s)", kind)
            self._save_state(last_error="수집 중 알 수 없는 오류", last_failure_epoch=time.time(),
                             last_run_kind=kind)
        finally:
            with self.lock:
                self.running = False

    # ── API 조각 ──────────────────────────────────────────────────────────
    def _channel(self, access: str) -> dict:
        reply = _request_json(DATA + "channels?" + urlencode({
            "part": "snippet,statistics,contentDetails", "mine": "true"}), token=access)
        items = reply.get("items", [])
        if not items:
            raise YouTubeConnectionError("연결된 계정에서 YouTube 채널을 찾지 못했습니다.")
        ch = items[0]
        stats = ch.get("statistics", {})
        return {
            "id": ch.get("id"), "title": ch.get("snippet", {}).get("title", ""),
            "published_at": ch.get("snippet", {}).get("publishedAt"),
            "subscribers": _int(stats.get("subscriberCount")),
            "views": _int(stats.get("viewCount")),
            "videos": _int(stats.get("videoCount")),
            "uploads": ch.get("contentDetails", {}).get("relatedPlaylists", {}).get("uploads"),
        }

    def _upload_ids(self, access: str, playlist: str, limit: int = 500) -> list[str]:
        ids: list[str] = []
        token = None
        while len(ids) < limit:
            params = {"part": "contentDetails", "playlistId": playlist, "maxResults": 50}
            if token:
                params["pageToken"] = token
            reply = _request_json(DATA + "playlistItems?" + urlencode(params), token=access)
            for item in reply.get("items", []):
                vid = item.get("contentDetails", {}).get("videoId")
                if isinstance(vid, str) and vid:
                    ids.append(vid)
            token = reply.get("nextPageToken")
            if not token:
                break
        return ids

    def _video_stats(self, access: str, ids: list[str]) -> list[dict]:
        out = []
        for i in range(0, len(ids), 50):
            reply = _request_json(DATA + "videos?" + urlencode({
                "part": "snippet,statistics,contentDetails,status",
                "id": ",".join(ids[i:i + 50])}), token=access)
            for item in reply.get("items", []):
                sn, st = item.get("snippet", {}), item.get("statistics", {})
                duration = item.get("contentDetails", {}).get("duration")
                video = {
                    "id": item.get("id"), "title": sn.get("title", ""),
                    "published_at": sn.get("publishedAt"),
                    "duration_seconds": _seconds(duration),
                    "privacy": item.get("status", {}).get("privacyStatus"),
                    "views": _int(st.get("viewCount")), "likes": _int(st.get("likeCount")),
                    "comments": _int(st.get("commentCount")),
                }
                video["short"] = is_short(video)
                out.append(video)
        return out

    def _lifetime_by_video(self, access: str, since: str | None, end: date) -> dict:
        start = (since or "2020-01-01")[:10]
        rows = self.yt._report(
            access, date.fromisoformat(start), end,
            "views,estimatedMinutesWatched,averageViewDuration,averageViewPercentage,"
            "subscribersGained,subscribersLost,likes,comments,shares",
            dimensions="video", sort="-views", maxResults=200)
        return {r["video"]: {k: v for k, v in r.items() if k != "video"}
                for r in rows if isinstance(r.get("video"), str)}

    def _retention(self, access: str, video: dict, end: date) -> dict:
        start = (video.get("published_at") or "2020-01-01")[:10]
        rows = self.yt._report(
            access, date.fromisoformat(start), end,
            "audienceWatchRatio,relativeRetentionPerformance",
            dimensions="elapsedVideoTimeRatio", filters="video==" + video["id"])
        curve = [[round(float(r["elapsedVideoTimeRatio"]), 3),
                  round(float(r["audienceWatchRatio"]), 4),
                  round(float(r.get("relativeRetentionPerformance") or 0), 4)]
                 for r in rows if "elapsedVideoTimeRatio" in r and "audienceWatchRatio" in r]
        return {"video": video["id"], "title": video.get("title"),
                "duration_seconds": video.get("duration_seconds"),
                "fetched_at": datetime.now(timezone.utc).isoformat(),
                "columns": ["elapsed_ratio", "watch_ratio", "relative_performance"],
                "curve": curve, "summary": retention_summary(curve, video.get("duration_seconds"))}

    def _comments(self, access: str, channel_id: str) -> list[dict]:
        found: list[dict] = []
        token = None
        for _ in range(COMMENT_PAGES):
            params = {"part": "snippet", "allThreadsRelatedToChannelId": channel_id,
                      "maxResults": 100, "order": "time", "textFormat": "plainText"}
            if token:
                params["pageToken"] = token
            reply = _request_json(DATA + "commentThreads?" + urlencode(params), token=access)
            for item in reply.get("items", []):
                sn = item.get("snippet", {})
                top = sn.get("topLevelComment", {}).get("snippet", {})
                found.append({
                    "id": item.get("id"), "video": sn.get("videoId"),
                    "author": top.get("authorDisplayName", ""),
                    "own": top.get("authorChannelId", {}).get("value") == channel_id,
                    "text": (top.get("textDisplay") or "")[:2000],
                    "likes": _int(top.get("likeCount")), "replies": _int(sn.get("totalReplyCount")),
                    "published_at": top.get("publishedAt"),
                })
            token = reply.get("nextPageToken")
            if not token:
                break
        return found

    # ── 실행 ──────────────────────────────────────────────────────────────
    def run_light(self) -> dict:
        access = self.yt._access()
        channel = self._channel(access)
        ids = self._upload_ids(access, channel["uploads"]) if channel.get("uploads") else []
        videos = self._video_stats(access, ids)
        at = datetime.now(timezone.utc).isoformat()
        _private_dir(self.root)
        fd = os.open(self.stats_log, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
        with os.fdopen(fd, "a", encoding="utf-8") as fh:
            fh.write(json.dumps({"at": at, "subscribers": channel["subscribers"],
                                 "channel_views": channel["views"],
                                 "videos": {v["id"]: [v["views"], v["likes"], v["comments"]]
                                            for v in videos}}, ensure_ascii=False) + "\n")
        self._save_state(last_light_epoch=time.time(), last_light_at=at)
        return {"kind": "light", "videos": len(videos), "at": at}

    def run_daily(self) -> dict:
        access = self.yt._access()
        today = _now_kst().date()
        end = today - timedelta(days=1)
        errors: dict[str, str] = {}
        channel = self._channel(access)
        ids = self._upload_ids(access, channel["uploads"]) if channel.get("uploads") else []
        videos = self._video_stats(access, ids)

        try:
            lifetime = self._lifetime_by_video(access, channel.get("published_at"), end)
        except YouTubeConnectionError as exc:
            lifetime, errors["lifetime"] = {}, str(exc)
        for v in videos:
            v["analytics"] = lifetime.get(v["id"])

        try:
            self.yt.detail_cache = None
            detail = self.yt.detail()
        except YouTubeConnectionError as exc:
            detail, errors["detail"] = None, str(exc)

        # 이탈 그래프: 없거나 오래된 것, 최근 60일 영상 위주, 한 번에 25개까지
        refreshed = 0
        cutoff = datetime.now(timezone.utc) - timedelta(days=RETENTION_MAX_AGE_DAYS)
        for v in sorted(videos, key=lambda x: x.get("published_at") or "", reverse=True):
            if refreshed >= RETENTION_PER_RUN or not v.get("views"):
                continue
            published = _parse_utc(v.get("published_at"))
            if published and datetime.now(timezone.utc) - published < timedelta(days=2):
                continue  # 분석 데이터가 아직 안 쌓였다
            old = _read_json(self.retention_path(v["id"]))
            fetched = _parse_utc((old or {}).get("fetched_at"))
            stale = fetched is None or datetime.now(timezone.utc) - fetched > timedelta(
                days=RETENTION_REFRESH_DAYS)
            if not stale or (old and published and published < cutoff):
                continue
            try:
                _write_json(self.retention_path(v["id"]), self._retention(access, v, end))
                refreshed += 1
            except YouTubeConnectionError as exc:
                errors["retention"] = str(exc)
                break
        for v in videos:
            saved = _read_json(self.retention_path(v["id"]))
            v["retention"] = (saved or {}).get("summary")

        new_comments = 0
        try:
            stored = _read_json(self.comments_path, {}) or {}
            for c in self._comments(access, channel["id"]):
                if c["id"] and c["id"] not in stored:
                    c["first_seen"] = today.isoformat()
                    new_comments += 1
                stored[c["id"]] = {**stored.get(c["id"], {}), **c}
            _write_json(self.comments_path, stored)
        except YouTubeConnectionError as exc:
            errors["comments"] = str(exc)

        snapshot = {
            "date": today.isoformat(), "analytics_end": end.isoformat(),
            "collected_at": datetime.now(timezone.utc).isoformat(),
            "channel": {k: v for k, v in channel.items() if k != "uploads"},
            "videos": videos, "detail": detail, "errors": errors,
        }
        _write_json(self.snapshot_path(today), snapshot)
        self._save_state(last_daily=today.isoformat(), last_daily_at=snapshot["collected_at"],
                         last_light_epoch=time.time())
        return {"kind": "daily", "date": today.isoformat(), "videos": len(videos),
                "retention_refreshed": refreshed, "new_comments": new_comments,
                "errors": errors}

    # ── 읽기 (서버 응답용) ────────────────────────────────────────────────
    def status(self) -> dict:
        state = self.state()
        snaps = sorted((self.root / "snapshots").glob("*.json")) if (self.root / "snapshots").exists() else []
        return {"running": self.running, "last_daily": state.get("last_daily"),
                "last_daily_at": state.get("last_daily_at"),
                "last_light_at": state.get("last_light_at"),
                "last_result": state.get("last_result"), "last_error": state.get("last_error"),
                "snapshots": len(snaps), "first_snapshot": snaps[0].stem if snaps else None}

    def history(self, days: int = 90) -> list[dict]:
        folder = self.root / "snapshots"
        if not folder.exists():
            return []
        out = []
        for path in sorted(folder.glob("*.json"))[-max(1, min(days, 400)):]:
            snap = _read_json(path) or {}
            ch = snap.get("channel", {})
            out.append({"date": snap.get("date"), "subscribers": ch.get("subscribers"),
                        "views": ch.get("views"), "videos": ch.get("videos")})
        return out

    def latest(self) -> dict | None:
        folder = self.root / "snapshots"
        snaps = sorted(folder.glob("*.json")) if folder.exists() else []
        return _read_json(snaps[-1]) if snaps else None

    def latest_views(self) -> tuple[str | None, dict]:
        """6시간마다 남긴 조회수 기록의 마지막 줄: (시각, {영상: 조회수})."""
        last = None
        try:
            with open(self.stats_log, encoding="utf-8") as fh:
                for line in fh:
                    if line.strip():
                        last = line
        except FileNotFoundError:
            return None, {}
        try:
            entry = json.loads(last) if last else {}
        except ValueError:
            return None, {}
        return entry.get("at"), {k: v[0] for k, v in entry.get("videos", {}).items() if isinstance(v, list) and v}

    def baseline(self, now: datetime | None = None) -> dict | None:
        """오늘(KST 자정) 기준 기록: 자정 뒤 첫 기록, 없으면 자정 전 마지막 기록."""
        now = now or _now_kst()
        midnight = now.replace(hour=0, minute=0, second=0, microsecond=0).astimezone(timezone.utc)
        before = after = None
        try:
            with open(self.stats_log, encoding="utf-8") as fh:
                for line in fh:
                    try:
                        entry = json.loads(line)
                        at = datetime.fromisoformat(entry["at"])
                    except (ValueError, KeyError, TypeError):
                        continue
                    if at < midnight:
                        before = entry
                    elif after is None:
                        after = entry
        except FileNotFoundError:
            return None
        return after or before

    def live(self, now: datetime | None = None) -> dict:
        """2026-12-07 DECHIVE "실시간을 보여줘야": Data API로 지금 구독자·영상별 조회수 + 오늘(00시부터) 늘어난 수.
        화면이 떠 있는 동안 1분마다 불린다 — 60초 캐시 (한 번에 약 4 units, 하루 한도 10,000)."""
        with self.lock:
            cached = getattr(self, "_live", None)
            if cached and time.monotonic() - getattr(self, "_live_at", 0) < LIVE_CACHE_SECONDS:
                return cached
        access = self.yt._access()
        channel = self._channel(access)
        ids = self._upload_ids(access, channel["uploads"]) if channel.get("uploads") else []
        views = {v["id"]: v["views"] for v in self._video_stats(access, ids) if v.get("views") is not None}
        out = {"at": datetime.now(timezone.utc).isoformat(), "subscribers": channel.get("subscribers"),
               "channel_views": channel.get("views"), "videos": views,
               "today_views": None, "today_subscribers": None, "baseline_at": None}
        base = self.baseline(now)
        if base:
            old = {k: v[0] for k, v in (base.get("videos") or {}).items() if isinstance(v, list) and v}
            out["today_views"] = sum(max(0, n - old.get(k, 0)) for k, n in views.items())
            if isinstance(base.get("subscribers"), int) and isinstance(channel.get("subscribers"), int):
                out["today_subscribers"] = channel["subscribers"] - base["subscribers"]
            out["baseline_at"] = base.get("at")
        _write_json(self.root / "live.json", out)
        with self.lock:
            self._live, self._live_at = out, time.monotonic()
        return out

    def views_log(self) -> list[tuple[str, dict]]:
        """6시간 조회수 기록 전부: [(시각, {영상: 조회수})] — 제목 실험의 '안 바꾼 영상' 비교에 쓴다."""
        rows = []
        try:
            with open(self.stats_log, encoding="utf-8") as fh:
                for line in fh:
                    try:
                        entry = json.loads(line)
                    except ValueError:
                        continue
                    if entry.get("at"):
                        rows.append((entry["at"], {k: v[0] for k, v in entry.get("videos", {}).items()
                                                   if isinstance(v, list) and v}))
        except FileNotFoundError:
            pass
        return rows

    def lab_summary(self, experiments: list[dict]) -> dict:
        """제목 실험실 한눈에 (2026-12-07 DECHIVE "실험실을 확실하게 알게"):
        첫 적용 뒤로 채널 전체가 얼마나 늘었고 그중 제목 바꾼 영상 몫은 얼마인지, 조회가 실제로 간 영상,
        제목 바꾼 영상 vs 안 바꾼 옛 영상의 영상당 하루 조회, 다음 판정일."""
        applied = [e for e in experiments if e.get("status") == "applied" and e.get("applied_at")]
        if not applied:
            return {}
        def when(x):
            try:
                return datetime.fromisoformat(str(x).replace("Z", "+00:00"))
            except ValueError:
                return None
        since = min(when(e["applied_at"]) for e in applied if when(e["applied_at"]))
        rows = [(when(a), v) for a, v in self.views_log() if when(a)]
        start = next(((d, v) for d, v in rows if d >= since), None)
        if not start or not rows:
            return {}
        end = rows[-1]
        days = max(0.5, (end[0] - start[0]).total_seconds() / 86400)
        snap = self.latest() or {}
        info = {v.get("id"): v for v in snap.get("videos", []) if isinstance(v, dict)}
        exp_ids = {e.get("video") for e in experiments if e.get("status") in ("applied", "reverted")}
        gains = {vid: max(0, end[1].get(vid, v0) - v0) for vid, v0 in start[1].items() if isinstance(v0, int)}
        # 첫 적용 뒤에 올린 영상은 전부 그 기간에 생긴 조회
        gains.update({vid: v for vid, v in end[1].items() if vid not in start[1] and isinstance(v, int)})
        total = sum(gains.values())
        exp_gain = sum(max(0, (e.get("views_now") or 0) - (e.get("views_at_apply") or 0)) for e in applied)
        old = [vid for vid in gains if vid not in exp_ids and (when(info.get(vid, {}).get("published_at"))
               or since) <= since - timedelta(days=14)]
        top = sorted(gains.items(), key=lambda kv: kv[1], reverse=True)[:3]
        verdicts = [when(e["applied_at"]) + timedelta(days=7) for e in applied if not e.get("verdict")]
        return {
            "since": since.isoformat(), "days": round(days, 1),
            "channel_gain": total, "exp_gain": exp_gain, "exp_count": len(applied),
            "exp_per_video_day": round(exp_gain / len(applied) / days, 2),
            "old_per_video_day": round(sum(gains[v] for v in old) / len(old) / days, 2) if old else None,
            "old_count": len(old),
            "top": [{"title": info.get(vid, {}).get("title") or vid, "gain": g, "experiment": vid in exp_ids} for vid, g in top],
            "next_verdict": min(verdicts).isoformat() if verdicts else None,
        }

    def early(self, video_id: str) -> list[list]:
        """한 영상의 6시간 간격 [시각, 조회수, 좋아요, 댓글] 기록 (업로드 초반 추적)."""
        rows = []
        try:
            with open(self.stats_log, encoding="utf-8") as fh:
                for line in fh:
                    try:
                        entry = json.loads(line)
                    except ValueError:
                        continue
                    vals = entry.get("videos", {}).get(video_id)
                    if vals:
                        rows.append([entry.get("at")] + list(vals))
        except FileNotFoundError:
            pass
        return rows


def _parse_utc(value: str | None) -> datetime | None:
    if not isinstance(value, str) or not value:
        return None
    try:
        return datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None


def retention_summary(curve: list[list], duration: int | None) -> dict | None:
    """이탈 그래프 요약: 30초 지점 · 절반 지점 유지율, 가장 크게 빠지는 구간."""
    if not curve:
        return None

    def at(ratio: float) -> float | None:
        best = min(curve, key=lambda p: abs(p[0] - ratio))
        return best[1] if abs(best[0] - ratio) <= 0.03 else None

    drop_at, drop = None, 0.0
    for a, b in zip(curve, curve[1:]):
        if a[1] - b[1] > drop and a[0] > 0.0:
            drop, drop_at = a[1] - b[1], b[0]
    out = {"start": curve[0][1], "middle": at(0.5), "end": curve[-1][1],
           "steepest_drop_ratio": drop_at, "steepest_drop": round(drop, 4)}
    if duration:
        out["at_30s"] = at(min(1.0, 30 / duration)) if duration > 30 else None
        out["steepest_drop_second"] = round(drop_at * duration) if drop_at is not None else None
    return out
