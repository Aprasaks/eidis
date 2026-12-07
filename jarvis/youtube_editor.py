"""EIDIS YouTube 제목 실험 — 제안 → (DECHIVE 확인) 적용 → 기록 → 되돌리기.

2026-12-03 DECHIVE: 제목·썸네일을 바꿔 보고 결과를 재는 실험을 EIDIS 안에서 한다.
Google에는 "제목만 수정" 같은 좁은 권한이 없어서(youtube.force-ssl = 채널 관리 전체),
안전장치는 이 코드에 둔다:

- 이 모듈이 부르는 쓰기 API는 videos.update(snippet) 하나뿐이다. 삭제·업로드·공개 상태·댓글 쓰기 코드는 없다.
- 바꾸는 것은 제목뿐. 설명·태그·카테고리는 지금 값을 그대로 다시 보낸다.
- 내 채널 영상만. 바꾸기 직전 제목이 제안할 때 기록한 제목과 다르면 멈춘다.
- 적용은 confirm=true와 바꿀 제목 원문이 함께 와야 한다 (확인 없이 바뀌지 않는다).
- 바꾸기 전 제목 · 그때의 조회수를 남기고, 되돌리기는 지금 제목이 실험 제목일 때만 한다.
- 기록은 ~/.jarvis-lab/youtube/experiments.json (600). 토큰 · 응답 본문은 남기지 않는다.
"""
from __future__ import annotations

from datetime import datetime, timedelta, timezone
import json
import os
from pathlib import Path
import secrets
import threading
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode
from urllib.request import Request, urlopen

from .google_youtube import (GoogleYouTubeConnection, YouTubeConnectionError,
                             WRITE_SCOPE, _request_json, _int)
from .youtube_collector import ROOT, _read_json, _write_json

VIDEOS = "https://youtube.googleapis.com/youtube/v3/videos"
CHANNELS = "https://youtube.googleapis.com/youtube/v3/channels"
# snippet을 다시 보낼 때 남겨야 하는 필드 (빠뜨리면 YouTube가 지워 버린다)
KEEP_FIELDS = ("title", "description", "tags", "categoryId", "defaultLanguage", "defaultAudioLanguage")


def _now() -> str:
    return datetime.now(timezone.utc).isoformat()


def clean_title(title) -> str:
    """YouTube 제목 규칙: 1~100자, < > 금지. 앞뒤 공백·줄바꿈 정리."""
    if not isinstance(title, str):
        raise ValueError("제목은 글자여야 합니다.")
    t = " ".join(title.split())
    if not t:
        raise ValueError("제목이 비어 있습니다.")
    if len(t) > 100:
        raise ValueError("제목은 100자를 넘을 수 없습니다.")
    if "<" in t or ">" in t:
        raise ValueError("제목에 < > 는 쓸 수 없습니다.")
    return t


def _valid_video_id(vid) -> bool:
    return isinstance(vid, str) and 0 < len(vid) <= 20 and all(c.isalnum() or c in "-_" for c in vid)


def _put_json(url: str, body: dict, token: str) -> dict:
    data = json.dumps(body, ensure_ascii=False).encode("utf-8")
    request = Request(url, data=data, method="PUT", headers={
        "Content-Type": "application/json; charset=utf-8", "Accept": "application/json",
        "Authorization": "Bearer " + token})
    try:
        with urlopen(request, timeout=15) as response:
            if response.status != 200:
                raise YouTubeConnectionError("YouTube가 수정을 거절했습니다.")
            return json.loads(response.read(700_000))
    except (HTTPError, URLError, TimeoutError, json.JSONDecodeError) as exc:
        code = getattr(exc, "code", None)
        if code == 403:
            raise YouTubeConnectionError("수정 권한이 없습니다. Google 계정을 다시 연결해 쓰기 권한을 승인해 주세요.") from None
        label = str(code) if isinstance(code, int) else "network"
        raise YouTubeConnectionError("YouTube 수정 실패 (" + label + ").") from None


class YouTubeTitleExperiments:
    def __init__(self, connection: GoogleYouTubeConnection, root: Path | None = None):
        self.yt = connection
        self.root = root or ROOT
        self.lock = threading.Lock()

    @property
    def path(self) -> Path:
        return self.root / "experiments.json"

    def list(self) -> list[dict]:
        return _read_json(self.path, []) or []

    def _save(self, items: list[dict]) -> None:
        _write_json(self.path, items)

    def _find(self, items: list[dict], exp_id) -> dict:
        for item in items:
            if item.get("id") == exp_id:
                return item
        raise ValueError("그 실험을 찾지 못했습니다.")

    def _my_channel(self, access: str) -> str:
        reply = _request_json(CHANNELS + "?" + urlencode({"part": "id", "mine": "true"}), token=access)
        items = reply.get("items", [])
        if not items or not items[0].get("id"):
            raise YouTubeConnectionError("연결된 계정에서 YouTube 채널을 찾지 못했습니다.")
        return items[0]["id"]

    def _video(self, access: str, vid: str) -> dict:
        reply = _request_json(VIDEOS + "?" + urlencode({"part": "snippet,statistics", "id": vid}), token=access)
        items = reply.get("items", [])
        if not items:
            raise ValueError("그 영상을 찾지 못했습니다.")
        return items[0]

    def _owned(self, access: str, vid: str) -> dict:
        video = self._video(access, vid)
        if video.get("snippet", {}).get("channelId") != self._my_channel(access):
            raise ValueError("DECHIVE 채널의 영상만 바꿀 수 있습니다.")
        return video

    # ── 제안: 아무것도 바꾸지 않는다 ─────────────────────────────────────
    def propose(self, vid, title, reason="") -> dict:
        if not _valid_video_id(vid):
            raise ValueError("영상 ID가 올바르지 않습니다.")
        after = clean_title(title)
        access = self.yt._access()
        video = self._owned(access, vid)
        before = video.get("snippet", {}).get("title", "")
        if before == after:
            raise ValueError("지금 제목과 같습니다.")
        item = {"id": "t" + secrets.token_hex(4), "kind": "title", "video": vid,
                "before": before, "after": after, "reason": str(reason or "")[:300],
                "status": "proposed", "proposed_at": _now(),
                "views_at_propose": _int(video.get("statistics", {}).get("viewCount"))}
        with self.lock:
            items = self.list()
            if any(i.get("video") == vid and i.get("status") in ("proposed", "applied") for i in items):
                raise ValueError("이 영상에는 이미 진행 중인 제목 실험이 있습니다.")
            items.append(item)
            self._save(items)
        return item

    def reject(self, exp_id, by: str = "DECHIVE", why: str = "") -> dict:
        with self.lock:
            items = self.list()
            item = self._find(items, exp_id)
            if item["status"] != "proposed":
                raise ValueError("제안 상태인 실험만 뺄 수 있습니다.")
            item["status"], item["rejected_at"], item["rejected_by"] = "rejected", _now(), str(by)[:40]
            if why:
                item["rejected_why"] = str(why)[:200]
            self._save(items)
        return item

    # ── 적용 · 되돌리기: 확인이 있을 때만 YouTube를 바꾼다 ────────────────
    def _set_title(self, access: str, video: dict, title: str) -> None:
        snippet = video.get("snippet", {})
        body = {"id": video["id"], "snippet": {k: snippet[k] for k in KEEP_FIELDS if k in snippet}}
        body["snippet"]["title"] = title
        if "categoryId" not in body["snippet"]:
            raise YouTubeConnectionError("영상 카테고리를 읽지 못해 바꾸지 않았습니다.")
        reply = _put_json(VIDEOS + "?part=snippet", body, access)
        if reply.get("snippet", {}).get("title") != title:
            raise YouTubeConnectionError("YouTube가 바뀐 제목을 돌려주지 않았습니다. 직접 확인해 주세요.")

    def apply(self, exp_id, *, confirm=False, title=None, by: str = "DECHIVE") -> dict:
        if confirm is not True:
            raise ValueError("적용하려면 확인(confirm)이 필요합니다.")
        with self.lock:
            items = self.list()
            item = self._find(items, exp_id)
            if item["status"] != "proposed":
                raise ValueError("제안 상태인 실험만 적용할 수 있습니다.")
            if title != item["after"]:
                raise ValueError("확인한 제목이 실험 제목과 다릅니다.")
            access = self.yt._access()
            video = self._owned(access, item["video"])
            current = video.get("snippet", {}).get("title", "")
            if current != item["before"]:
                raise ValueError("제안한 뒤에 제목이 이미 바뀌었습니다. 다시 제안해 주세요.")
            self._set_title(access, video, item["after"])
            item.update(status="applied", applied_at=_now(), applied_by=str(by)[:40],
                        views_at_apply=_int(video.get("statistics", {}).get("viewCount")))
            self._save(items)
        return item

    def revert(self, exp_id, by: str = "DECHIVE") -> dict:
        with self.lock:
            items = self.list()
            item = self._find(items, exp_id)
            if item["status"] != "applied":
                raise ValueError("적용된 실험만 되돌릴 수 있습니다.")
            access = self.yt._access()
            video = self._owned(access, item["video"])
            if video.get("snippet", {}).get("title", "") != item["after"]:
                raise ValueError("지금 제목이 실험 제목이 아니라서 되돌리지 않았습니다.")
            self._set_title(access, video, item["before"])
            item.update(status="reverted", reverted_at=_now(), reverted_by=str(by)[:40],
                        views_at_revert=_int(video.get("statistics", {}).get("viewCount")))
            self._save(items)
        return item

    def note(self, exp_id, **fields) -> dict:
        """판정기 기록(verdict · judged_at · hold_why 등)만 남긴다. 제목·상태는 바꾸지 않는다."""
        allowed = {"verdict", "verdict_ratio", "judged_at", "judge_why", "hold_why", "held_at"}
        with self.lock:
            items = self.list()
            item = self._find(items, exp_id)
            item.update({k: v for k, v in fields.items() if k in allowed})
            self._save(items)
        return item

    def status(self, views_now: dict | None = None, published: dict | None = None,
               views_at: str | None = None, views_log: list | None = None) -> dict:
        """실험 목록 + 성과: 적용 전 하루 평균(공개~적용) vs 적용 후 하루 평균(적용~지금 조회수 기록).

        2026-12-07: '적용 전 하루 평균'은 업로드 직후 몰린 조회까지 들어가 늘 크게 나온다 (옛 영상은 원래 줄어든다).
        그래서 같은 기간 제목을 안 바꾼 옛 영상들이 얼마나 줄었는지(control_ratio)를 재서
        '제목을 안 바꿨다면 기대되는 하루 조회수'(per_day_expected)를 같이 낸다. 판정기는 이 값과 비교한다.
        """
        views_now, published = views_now or {}, published or {}
        now = datetime.now(timezone.utc)
        touched = {e.get("video") for e in self.list() if e.get("status") in ("applied", "reverted")}
        out = []
        for item in self.list():
            e = dict(item)
            vid, now_views = e.get("video"), views_now.get(e.get("video"))
            e["views_now"] = now_views
            applied = _parse(e.get("applied_at"))
            pub = _parse(published.get(vid))
            if applied and pub and isinstance(e.get("views_at_apply"), int):
                before_days = max(1.0, (applied - pub).total_seconds() / 86400)
                e["per_day_before"] = round(e["views_at_apply"] / before_days, 2)
                end = _parse(e.get("reverted_at")) or _parse(views_at) or now
                after_days = (end - applied).total_seconds() / 86400
                e["days_after"] = round(max(0.0, after_days), 1)
                end_views = e.get("views_at_revert") if e.get("status") == "reverted" else now_views
                if after_days >= 0.5 and isinstance(end_views, int):
                    e["per_day_after"] = round((end_views - e["views_at_apply"]) / after_days, 2)
                    ratio = control_ratio(views_log or [], published, applied, end, touched)
                    if ratio is not None:
                        e["control_ratio"] = round(ratio, 3)
                        e["per_day_expected"] = round(e["per_day_before"] * ratio, 2)
            out.append(e)
        return {"can_edit": self.yt.can_edit(), "write_scope": WRITE_SCOPE, "views_at": views_at, "experiments": out}


CONTROL_MIN_AGE = timedelta(days=14)


def control_ratio(views_log: list, published: dict, start: datetime, end: datetime, exclude: set) -> float | None:
    """같은 기간(start~end) 제목을 안 바꾼 옛 영상(공개 14일 넘음)들의 '지금 하루 조회 ÷ 평생 하루 평균'.

    옛 영상은 시간이 갈수록 덜 보이니 이 값은 보통 1보다 한참 작다. 제목 실험 영상의 평생 평균에 곱하면
    '제목을 안 바꿨어도 이 정도였겠다'가 된다. 기록이 모자라면 None.
    """
    rows = [(d, v) for d, v in ((_parse(a), v) for a, v in views_log) if d]
    first = next(((d, v) for d, v in rows if d >= start), None)
    last = next(((d, v) for d, v in reversed(rows) if d <= end), None)
    if not first or not last or (last[0] - first[0]).total_seconds() < 43200:
        return None
    days = (last[0] - first[0]).total_seconds() / 86400
    life, now_rate = 0.0, 0.0
    for vid, v0 in first[1].items():
        pub = _parse(published.get(vid))
        v1 = last[1].get(vid)
        if vid in exclude or not pub or not isinstance(v0, int) or not isinstance(v1, int) or start - pub < CONTROL_MIN_AGE:
            continue
        life += v0 / max(1.0, (first[0] - pub).total_seconds() / 86400)
        now_rate += max(0, v1 - v0) / days
    return now_rate / life if life > 0 else None


def _parse(value) -> datetime | None:
    if not isinstance(value, str) or not value:
        return None
    try:
        return datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None
