"""Local-only Google YouTube OAuth with PKCE and macOS Keychain.

2026-12-03 DECHIVE: 제목 실험을 위해 쓰기 권한(youtube.force-ssl)을 추가로 요청한다.
읽기 두 권한은 필수, 쓰기 권한은 선택이다 (승인 화면에서 빼도 읽기는 그대로 된다).
실제로 무엇을 쓰는지는 jarvis/youtube_editor.py 하나로 제한한다 (제목 바꾸기 · 되돌리기만).

Never serialize access/refresh tokens, OAuth codes or secrets to JARVIS logs,
SQLite, the UI, or the repository. Only the account owner grants consent.
"""
from __future__ import annotations

import base64
import ctypes
from datetime import datetime, timedelta, timezone
import hashlib
import json
import os
from pathlib import Path
import secrets
import threading
import time
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode
from urllib.request import Request, urlopen

CONFIG = Path.home() / ".jarvis-lab" / "oauth" / "youtube-client.json"
KEYCHAIN_SERVICE = b"dev.dechive.jarvis.google.youtube"
KEYCHAIN_ACCOUNT = b"primary"
READ_SCOPES = (
    "https://www.googleapis.com/auth/youtube.readonly",
    "https://www.googleapis.com/auth/yt-analytics.readonly",
)
# 제목·썸네일 수정과 댓글 읽기에 필요하다. Google에는 더 좁은 쓰기 권한이 없다.
WRITE_SCOPE = "https://www.googleapis.com/auth/youtube.force-ssl"
SCOPES = READ_SCOPES + (WRITE_SCOPE,)
AUTH_ENDPOINT = "https://accounts.google.com/o/oauth2/v2/auth"
TOKEN_ENDPOINT = "https://oauth2.googleapis.com/token"
YT_DATA = "https://youtube.googleapis.com/youtube/v3/channels"
YT_ANALYTICS = "https://youtubeanalytics.googleapis.com/v2/reports"


class YouTubeConnectionError(Exception):
    pass


def _keychain():
    if os.uname().sysname != "Darwin":
        raise YouTubeConnectionError("macOS Keychain에서만 토큰을 보관합니다.")
    lib = ctypes.CDLL("/System/Library/Frameworks/Security.framework/Security")
    lib.SecKeychainFindGenericPassword.argtypes = [
        ctypes.c_void_p, ctypes.c_uint32, ctypes.c_char_p, ctypes.c_uint32,
        ctypes.c_char_p, ctypes.POINTER(ctypes.c_uint32),
        ctypes.POINTER(ctypes.c_void_p), ctypes.POINTER(ctypes.c_void_p)]
    lib.SecKeychainFindGenericPassword.restype = ctypes.c_int32
    lib.SecKeychainAddGenericPassword.argtypes = [
        ctypes.c_void_p, ctypes.c_uint32, ctypes.c_char_p, ctypes.c_uint32,
        ctypes.c_char_p, ctypes.c_uint32, ctypes.c_void_p,
        ctypes.POINTER(ctypes.c_void_p)]
    lib.SecKeychainAddGenericPassword.restype = ctypes.c_int32
    lib.SecKeychainItemModifyAttributesAndData.argtypes = [
        ctypes.c_void_p, ctypes.c_void_p, ctypes.c_uint32, ctypes.c_void_p]
    lib.SecKeychainItemModifyAttributesAndData.restype = ctypes.c_int32
    lib.SecKeychainItemFreeContent.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
    lib.SecKeychainItemFreeContent.restype = ctypes.c_int32
    return lib


def _find_token() -> str | None:
    lib = _keychain()
    length = ctypes.c_uint32()
    data = ctypes.c_void_p()
    status = lib.SecKeychainFindGenericPassword(
        None, len(KEYCHAIN_SERVICE), KEYCHAIN_SERVICE,
        len(KEYCHAIN_ACCOUNT), KEYCHAIN_ACCOUNT,
        ctypes.byref(length), ctypes.byref(data), None)
    if status == -25300:
        return None
    if status != 0:
        raise YouTubeConnectionError("Mac Keychain 토큰 읽기 권한을 확인해 주세요.")
    try:
        return ctypes.string_at(data, length.value).decode("utf-8")
    finally:
        lib.SecKeychainItemFreeContent(None, data)


def _store_token(token: str):
    lib = _keychain()
    payload = token.encode("utf-8")
    buffer = ctypes.create_string_buffer(payload)
    item = ctypes.c_void_p()
    status = lib.SecKeychainFindGenericPassword(
        None, len(KEYCHAIN_SERVICE), KEYCHAIN_SERVICE,
        len(KEYCHAIN_ACCOUNT), KEYCHAIN_ACCOUNT,
        None, None, ctypes.byref(item))
    if status == -25300:
        status = lib.SecKeychainAddGenericPassword(
            None, len(KEYCHAIN_SERVICE), KEYCHAIN_SERVICE,
            len(KEYCHAIN_ACCOUNT), KEYCHAIN_ACCOUNT,
            len(payload), buffer, None)
    elif status == 0:
        status = lib.SecKeychainItemModifyAttributesAndData(
            item, None, len(payload), buffer)
    if status != 0:
        raise YouTubeConnectionError("Mac Keychain에 인증 정보를 저장하지 못했습니다.")


def _client():
    try:
        stat = CONFIG.stat()
        if stat.st_mode & 0o077:
            raise YouTubeConnectionError("Google 클라이언트 파일 권한을 600으로 제한해 주세요.")
        obj = json.loads(CONFIG.read_text(encoding="utf-8"))["installed"]
        if obj.get("project_id") != "dechive-jarvis":
            raise YouTubeConnectionError("DECHIVE-JARVIS Google 프로젝트 파일이 아닙니다.")
        if not obj.get("client_id") or not obj.get("client_secret"):
            raise YouTubeConnectionError("Google OAuth 클라이언트 설정이 불완전합니다.")
        return obj
    except (FileNotFoundError, KeyError, ValueError) as exc:
        raise YouTubeConnectionError("JARVIS Google OAuth 클라이언트 파일이 없습니다.") from exc


RETRY_DELAYS = (3, 10)   # 일시적인 망 오류 뒤 다시 해 보기 전 기다리는 초


def _request_json(url: str, *, post: dict | None = None, token: str | None = None):
    if post is None:
        request = Request(url, headers={"Accept": "application/json"})
    else:
        encoded = urlencode(post).encode("utf-8")
        request = Request(url, data=encoded, headers={
            "Content-Type": "application/x-www-form-urlencoded",
            "Accept": "application/json"})
    if token is not None:
        request.add_header("Authorization", "Bearer " + token)
    # 2026-12-10: Mac이 막 깨어나 망이 아직 안 붙었을 때 한 번의 URLError로 수집이 통째로
    # 실패하던 것 — 망 오류·429·5xx는 잠깐 쉬고 두 번 더 해 본다. 인증 코드 교환은 한 번만.
    one_shot = post is not None and post.get("grant_type") == "authorization_code"
    delays = () if one_shot else RETRY_DELAYS
    for attempt in range(len(delays) + 1):
        try:
            with urlopen(request, timeout=12) as response:
                if response.status != 200:
                    raise YouTubeConnectionError("Google API가 요청을 거절했습니다.")
                raw = response.read(700_000)
            return json.loads(raw)
        except (HTTPError, URLError, TimeoutError, json.JSONDecodeError) as exc:
            # Never include exception/response body, which may contain private data.
            code = getattr(exc, "code", None)
            transient = (not isinstance(exc, json.JSONDecodeError)
                         and (not isinstance(code, int) or code == 429 or code >= 500))
            if transient and attempt < len(delays):
                time.sleep(delays[attempt])
                continue
            label = str(code) if isinstance(code, int) else "network"
            raise YouTubeConnectionError("Google API 연결 실패 (" + label + ").") from None


class GoogleYouTubeConnection:
    def __init__(self):
        self.lock = threading.Lock()
        self.pending: dict | None = None
        self.cache: dict | None = None
        self.cache_at = 0.0
        self.detail_cache: dict | None = None
        self.detail_cache_at = 0.0
        self.access_token: str | None = None
        self.access_expires_at = 0.0
        self.granted: set[str] | None = None   # 마지막 토큰 응답이 알려 준 승인된 권한

    def status(self):
        try:
            _client()
            connected = _find_token() is not None
            return {"configured": True, "connected": connected,
                    "status": "connected" if connected else "awaiting_google_consent",
                    "scopes": list(SCOPES)}
        except YouTubeConnectionError as exc:
            return {"configured": CONFIG.exists(), "connected": False,
                    "status": "needs_setup", "message": str(exc)}

    def begin(self, port: int):
        client = _client()
        verifier = secrets.token_urlsafe(64)
        challenge = base64.urlsafe_b64encode(
            hashlib.sha256(verifier.encode("ascii")).digest()
        ).rstrip(b"=").decode("ascii")
        state = secrets.token_urlsafe(32)
        redirect = "http://127.0.0.1:" + str(port) + "/api/youtube/oauth/callback"
        with self.lock:
            self.pending = {"state": state, "verifier": verifier,
                            "redirect": redirect, "expires": time.monotonic() + 300}
        params = {
            "client_id": client["client_id"],
            "redirect_uri": redirect, "response_type": "code",
            "scope": " ".join(SCOPES), "state": state,
            "access_type": "offline", "prompt": "consent",
            "code_challenge": challenge, "code_challenge_method": "S256",
        }
        return {"authorization_url": AUTH_ENDPOINT + "?" + urlencode(params)}

    def finish(self, query: dict):
        code = (query.get("code") or [""])[0]
        state = (query.get("state") or [""])[0]
        with self.lock:
            pending = self.pending
            self.pending = None
        if not pending or time.monotonic() > pending["expires"] or not secrets.compare_digest(
            state, pending["state"]
        ):
            raise YouTubeConnectionError("OAuth 인증 세션이 유효하지 않습니다. 다시 연결해 주세요.")
        if not code:
            raise YouTubeConnectionError("Google 계정에서 인증을 승인하지 않았습니다.")
        client = _client()
        reply = _request_json(TOKEN_ENDPOINT, post={
            "client_id": client["client_id"],
            "client_secret": client["client_secret"],
            "code": code, "redirect_uri": pending["redirect"],
            "grant_type": "authorization_code",
            "code_verifier": pending["verifier"],
        })
        token = reply.get("refresh_token")
        granted = set(reply.get("scope", "").split())
        if not token or not set(READ_SCOPES).issubset(granted):
            raise YouTubeConnectionError("Google의 필요한 읽기 권한이나 재인증 토큰을 받지 못했습니다.")
        _store_token(token)
        with self.lock:
            self.access_token = reply.get("access_token")
            self.access_expires_at = time.time() + min(3500, int(reply.get("expires_in", 3600)) - 60)
            self.granted = granted
            self.cache = None
        return {"connected": True}

    def _access(self):
        with self.lock:
            if self.access_token and time.time() < self.access_expires_at:
                return self.access_token
        refresh_token = _find_token()
        if refresh_token is None:
            raise YouTubeConnectionError("먼저 Google 계정을 연결해 주세요.")
        client = _client()
        try:
            reply = _request_json(TOKEN_ENDPOINT, post={
                "client_id": client["client_id"],
                "client_secret": client["client_secret"],
                "refresh_token": refresh_token,
                "grant_type": "refresh_token",
            })
        except YouTubeConnectionError as exc:
            # 2026-12-11: 토큰 창구의 400/401은 refresh token이 거절된 것(invalid_grant — Testing 상태 앱은
            # 승인 7일 뒤 만료)인데 'Google API 연결 실패 (400)'으로만 떠 망 문제처럼 보였다 → 재연결이 필요하다고 바로 말한다.
            if "(400)" in str(exc) or "(401)" in str(exc):
                raise YouTubeConnectionError(
                    "Google 인증이 만료되었습니다 (토큰 갱신 거절). Google 계정을 다시 연결해 주세요.") from None
            raise
        access_token = reply.get("access_token")
        if not access_token:
            raise YouTubeConnectionError("Google 인증이 만료되었습니다. 재연결해 주세요.")
        with self.lock:
            self.access_token = access_token
            self.access_expires_at = time.time() + max(30, int(reply.get("expires_in", 3600)) - 60)
            if reply.get("scope"):
                self.granted = set(reply["scope"].split())
        return access_token

    def forget_access(self) -> None:
        """401을 받으면 캐시한 access token을 버려 다음 호출에서 새로 받게 한다."""
        with self.lock:
            self.access_token = None
            self.access_expires_at = 0.0

    def can_edit(self) -> bool:
        """쓰기 권한(force-ssl)을 승인받았는지. 모르면 토큰을 한 번 새로 받아 확인한다."""
        if self.granted is None:
            try:
                with self.lock:
                    self.access_token = None
                self._access()
            except YouTubeConnectionError:
                return False
        return WRITE_SCOPE in (self.granted or set())

    def summary(self):
        with self.lock:
            if self.cache is not None and time.monotonic() - self.cache_at < 300:
                return self.cache
        access = self._access()
        info = _request_json(YT_DATA + "?" + urlencode({
            "part": "snippet,statistics,contentDetails", "mine": "true"}), token=access)
        channels = info.get("items", [])
        if not channels:
            raise YouTubeConnectionError("연결된 Google 계정에서 YouTube 채널을 찾지 못했습니다.")
        channel = channels[0]
        now = datetime.now(timezone.utc).date()
        start = now - timedelta(days=29)
        end = now - timedelta(days=2)
        basic = {
            "channel_id": channel.get("id", ""),
            "channel_title": channel.get("snippet", {}).get("title", ""),
            "thumbnail_url": next((item.get("url") for quality in ("high", "medium", "default")
                                   if isinstance((item := channel.get("snippet", {}).get("thumbnails", {}).get(quality)), dict)
                                   and isinstance(item.get("url"), str) and item.get("url", "").startswith("https://")), None),
            "subscriber_count": channel.get("statistics", {}).get("subscriberCount"),
            "video_count": channel.get("statistics", {}).get("videoCount"),
            "channel_views": channel.get("statistics", {}).get("viewCount"),
            "period_start": start.isoformat(), "period_end": end.isoformat(),
            "analytics": None, "analytics_error": None,
            "recent_videos": None, "recent_videos_error": None,
            "checked_at": datetime.now(timezone.utc).isoformat(),
        }
        try:
            report = _request_json(YT_ANALYTICS + "?" + urlencode({
                "ids": "channel==MINE", "startDate": start.isoformat(),
                "endDate": end.isoformat(),
                "metrics": "views,estimatedMinutesWatched,subscribersGained",
            }), token=access)
            rows = report.get("rows", [])
            if rows and len(rows[0]) >= 3:
                basic["analytics"] = {
                    "views": int(rows[0][0]),
                    "estimated_minutes_watched": float(rows[0][1]),
                    "subscribers_gained": int(rows[0][2]),
                }
            else:
                basic["analytics_error"] = "이 기간에 분석 데이터가 없습니다."
        except YouTubeConnectionError:
            basic["analytics_error"] = "YouTube Analytics 데이터를 가져오지 못했습니다."
        uploads = channel.get("contentDetails", {}).get("relatedPlaylists", {}).get("uploads")
        if uploads:
            try:
                listing = _request_json("https://youtube.googleapis.com/youtube/v3/playlistItems?" + urlencode({
                    "part": "snippet,contentDetails", "playlistId": uploads, "maxResults": 8,
                }), token=access)
                videos = []
                for entry in listing.get("items", [])[:8]:
                    snippet = entry.get("snippet", {})
                    content = entry.get("contentDetails", {})
                    video_id = content.get("videoId")
                    if not isinstance(video_id, str) or not video_id:
                        continue
                    thumbs = snippet.get("thumbnails", {})
                    image = next((t.get("url") for size in ("medium", "high", "default")
                                  if isinstance((t := thumbs.get(size)), dict)
                                  and isinstance(t.get("url"), str) and t["url"].startswith("https://")), None)
                    videos.append({"id": video_id, "title": snippet.get("title", ""),
                                   "thumbnail_url": image, "published_at": content.get("videoPublishedAt")})
                basic["recent_videos"] = videos
            except (YouTubeConnectionError, TypeError, ValueError, AttributeError):
                basic["recent_videos_error"] = "최근 영상 목록 API 조회 실패"
        else:
            basic["recent_videos_error"] = "업로드 재생목록 ID 미제공"
        with self.lock:
            self.cache = basic
            self.cache_at = time.monotonic()
        return basic

    # ── 상세 분석 (YouTube 작업실 · 2026-11-30) ─────────────────────────────
    # 이미 받은 읽기 권한(youtube.readonly · yt-analytics.readonly)만 쓴다. 항목마다 따로 조회해서
    # 하나가 실패해도 나머지는 보이고, 실패한 칸은 이유만 남긴다 (응답 본문은 남기지 않음).

    def _report(self, access: str, start, end, metrics: str, **extra):
        params = {"ids": "channel==MINE", "startDate": start.isoformat(),
                  "endDate": end.isoformat(), "metrics": metrics}
        params.update({k: str(v) for k, v in extra.items()})
        reply = _request_json(YT_ANALYTICS + "?" + urlencode(params), token=access)
        names = [h.get("name") for h in reply.get("columnHeaders", []) if isinstance(h, dict)]
        rows = reply.get("rows", []) or []
        return [dict(zip(names, row)) for row in rows if isinstance(row, list)]

    def _videos(self, access: str, ids: list[str]) -> dict:
        if not ids:
            return {}
        reply = _request_json("https://youtube.googleapis.com/youtube/v3/videos?" + urlencode({
            "part": "snippet,statistics,contentDetails", "id": ",".join(ids[:50])}), token=access)
        found = {}
        for item in reply.get("items", []):
            snippet = item.get("snippet", {})
            stats = item.get("statistics", {})
            thumbs = snippet.get("thumbnails", {})
            image = next((t.get("url") for size in ("medium", "high", "default")
                          if isinstance((t := thumbs.get(size)), dict)
                          and isinstance(t.get("url"), str) and t["url"].startswith("https://")), None)
            found[item.get("id")] = {
                "id": item.get("id"), "title": snippet.get("title", ""),
                "thumbnail_url": image, "published_at": snippet.get("publishedAt"),
                "duration": item.get("contentDetails", {}).get("duration"),
                "views": _int(stats.get("viewCount")), "likes": _int(stats.get("likeCount")),
                "comments": _int(stats.get("commentCount")),
            }
        return found

    def detail(self):
        with self.lock:
            if self.detail_cache is not None and time.monotonic() - self.detail_cache_at < 600:
                return self.detail_cache
        access = self._access()
        base = self.summary()
        today = datetime.now(timezone.utc).date()
        start = today - timedelta(days=29)
        end = today - timedelta(days=1)
        out: dict = {"period_start": start.isoformat(), "period_end": end.isoformat(),
                     "checked_at": datetime.now(timezone.utc).isoformat(), "errors": {}}
        daily_metrics = ("views,estimatedMinutesWatched,averageViewDuration,"
                         "subscribersGained,subscribersLost,likes,comments,shares")

        def section(name, fn):
            try:
                out[name] = fn()
            except YouTubeConnectionError as exc:
                out[name] = None
                out["errors"][name] = str(exc)
            except (TypeError, ValueError, KeyError, AttributeError):
                out[name] = None
                out["errors"][name] = "응답 형식을 읽지 못했습니다."

        section("totals", lambda: (self._report(access, start, end,
                                                daily_metrics + ",averageViewPercentage") or [None])[0])
        section("daily", lambda: self._report(access, start, end, daily_metrics,
                                              dimensions="day", sort="day"))
        section("traffic", lambda: self._report(access, start, end, "views,estimatedMinutesWatched",
                                                dimensions="insightTrafficSourceType", sort="-views",
                                                maxResults=8))
        section("countries", lambda: self._report(access, start, end, "views,estimatedMinutesWatched",
                                                  dimensions="country", sort="-views", maxResults=8))
        section("devices", lambda: self._report(access, start, end, "views",
                                                dimensions="deviceType", sort="-views"))
        section("demographics", lambda: self._report(access, start, end, "viewerPercentage",
                                                     dimensions="ageGroup,gender", sort="ageGroup,gender"))
        section("content_types", lambda: self._report(access, start, end,
                                                      "views,estimatedMinutesWatched,averageViewDuration",
                                                      dimensions="creatorContentType", sort="-views"))

        def top_videos():
            rows = self._report(access, start, end,
                                "views,estimatedMinutesWatched,averageViewDuration,"
                                "averageViewPercentage,subscribersGained,likes",
                                dimensions="video", sort="-views", maxResults=10)
            info = self._videos(access, [r.get("video") for r in rows if isinstance(r.get("video"), str)])
            return [{**r, **info.get(r.get("video"), {"id": r.get("video")})} for r in rows]
        section("top_videos", top_videos)

        def recent():
            ids = [v.get("id") for v in (base.get("recent_videos") or []) if isinstance(v.get("id"), str)]
            info = self._videos(access, ids)
            return [info[i] for i in ids if i in info]
        section("recent_videos", recent)

        with self.lock:
            self.detail_cache = out
            self.detail_cache_at = time.monotonic()
        return out


def _int(value):
    try:
        return int(value)
    except (TypeError, ValueError):
        return None
