"""Loopback-only standard-library HTTP server. No external service/API key."""
from __future__ import annotations

import json
import mimetypes
import os
import time
import logging
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from urllib.parse import urlsplit, parse_qs

from .engine import JarvisEngine, CAPABILITIES
from .brain import JarvisBrain, BrainError, BrainProviderError, brain_ready, MAX_REMOTE_CALLS
from .design import DesignError, RemoteDesignError, remote_ready, suggest_designs
from .vision import VisionError, VisionRemoteError, vision_ready, analyze_screen, validate_image
from .storage import MemoryStore
from .thinking import related_context
from .continuity import scan, snapshot, acknowledge, SCAN_INTERVAL
from . import study, action, research, verification, briefing, calendar, learning
from .projects import ProjectCheckError, verify_public_github
from .tools import ToolRunner, ToolDenied, ToolExecutionError
from .google_youtube import GoogleYouTubeConnection, YouTubeConnectionError
from .youtube_collector import YouTubeCollector
from .youtube_editor import YouTubeTitleExperiments
from .youtube_proposer import YouTubeTitleProposer
from .youtube_judge import YouTubeTitleJudge
from .youtube_night import YouTubeNight
from .radio import RadioDesk
from .workroom import Workroom
from .repair import Repairer
from .sns_ops import SnsOps
from .archive import DriveArchive
from .naver_blog import NaverBlogLog
from . import notices

WEB_DIR = Path(__file__).resolve().parent.parent / "web"
DB_PATH = Path(os.environ.get("JARVIS_DB", str(Path.home() / ".jarvis-lab" / "memory.sqlite3")))
MAX_BODY = 12_000
MAX_VISION_BODY = 1_450_000
MAX_VISION_CALLS = 3


class JarvisHandler(BaseHTTPRequestHandler):
    store: MemoryStore
    engine: JarvisEngine
    brain: JarvisBrain
    tools: ToolRunner
    youtube: GoogleYouTubeConnection
    server_version = "JARVIS-Lab/0.1"

    def _json(self, status: int, payload: dict) -> None:
        data = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Content-Security-Policy", "default-src 'none'; frame-ancestors 'none'")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def _same_origin(self) -> bool:
        origin = self.headers.get("Origin", "")
        host = self.headers.get("Host", "")
        # Browser fetch() sends origin. Reject foreign origins, and non-loopback Host.
        allowed = (f"127.0.0.1:{self.server.server_port}", f"localhost:{self.server.server_port}")
        return host in allowed and (not origin or origin in tuple("http://" + h for h in allowed))

    def do_GET(self):  # noqa N802
        if not self._same_origin():
            return self._json(403, {"error": "로컬 앱에서만 접근할 수 있습니다."})
        path = urlsplit(self.path).path
        if path == "/api/youtube/status":
            return self._json(200, self.youtube.status())
        if path == "/api/youtube/summary":
            try:
                return self._json(200, {"connected": True, "data": self.youtube.summary()})
            except YouTubeConnectionError as exc:
                return self._json(200, {"connected": False, "error": str(exc)})
        if path == "/api/youtube/detail":
            # YouTube 작업실: 28일 일별·유입 경로·국가·기기·연령/성별·쇼츠/일반·인기 영상 (읽기 전용)
            try:
                return self._json(200, {"connected": True, "data": self.youtube.detail()})
            except YouTubeConnectionError as exc:
                return self._json(200, {"connected": False, "error": str(exc)})
        if path == "/api/naver-blog/status":
            # 네이버 블로그 방문자 기록 (로컬 파일만 읽음)
            return self._json(200, self.server.naver_blog.status())
        if path == "/api/youtube/live":
            # 상세 화면 실시간 숫자 (구독자·영상별 조회수·오늘 00시부터) — 읽기 전용, 60초 캐시
            try:
                return self._json(200, {"connected": True, "data": self.server.youtube_collector.live()})
            except YouTubeConnectionError as exc:
                return self._json(200, {"connected": False, "error": str(exc)})
        if path == "/api/youtube/collector":
            # EIDIS YouTube 수집기 상태 (로컬 파일만 읽음, 네트워크 없음)
            return self._json(200, self.server.youtube_collector.status())
        if path == "/api/youtube/history":
            days = parse_qs(urlsplit(self.path).query).get("days", ["90"])[0]
            return self._json(200, {"history": self.server.youtube_collector.history(
                int(days) if days.isdigit() else 90)})
        if path == "/api/youtube/videos":
            snap = self.server.youtube_collector.latest()
            return self._json(200, {"date": (snap or {}).get("date"),
                                    "videos": (snap or {}).get("videos", [])})
        if path == "/api/youtube/early":
            vid = parse_qs(urlsplit(self.path).query).get("video", [""])[0]
            if not (0 < len(vid) <= 20 and all(c.isalnum() or c in "-_" for c in vid)):
                return self._json(400, {"error": "영상 ID가 올바르지 않습니다."})
            return self._json(200, {"video": vid, "rows": self.server.youtube_collector.early(vid)})
        if path == "/api/youtube/experiments":
            # 제목 실험 목록 + 쓰기 권한 여부 (읽기만)
            at, views = self.server.youtube_collector.latest_views()
            snap = self.server.youtube_collector.latest() or {}
            published = {v.get("id"): v.get("published_at") for v in snap.get("videos", []) if isinstance(v, dict)}
            out = self.server.youtube_experiments.status(views, published, at,
                                                         self.server.youtube_collector.views_log())
            out["lab"] = self.server.youtube_collector.lab_summary(out["experiments"])
            out["proposer"] = self.server.youtube_proposer.status()
            out["judge"] = self.server.youtube_judge.status()
            return self._json(200, out)
        if path == "/api/youtube/proposer":
            return self._json(200, self.server.youtube_proposer.status())
        if path == "/api/youtube/judge":
            return self._json(200, self.server.youtube_judge.status())
        if path == "/api/youtube/night":
            return self._json(200, self.server.youtube_night.status())
        if path == "/api/notices":
            # 이디스가 먼저 말할 소식 (앱이 1분마다 읽는다). 읽을 때 라디오 30초 결과도 한 번 살핀다.
            try:
                after = int(parse_qs(urlsplit(self.path).query).get("after", ["0"])[0])
            except ValueError:
                return self._json(400, {"error": "after는 숫자여야 합니다."})
            try:
                self.server.radio.check_retention()
            except Exception:
                logging.warning("EIDIS radio retention check failed")
            return self._json(200, notices.since(after))
        if path == "/api/workroom":
            return self._json(200, self.server.workroom.status())
        if path == "/api/workroom/repair":
            return self._json(200, self.server.repairer.status())
        if path == "/api/sns-ops":
            return self._json(200, self.server.sns_ops.status())
        if path == "/api/archive":
            return self._json(200, self.server.archive.status())
        if path == "/api/radio":
            return self._json(200, self.server.radio.status())
        if path == "/api/youtube/oauth/callback":
            try:
                self.youtube.finish(parse_qs(urlsplit(self.path).query))
                content = "JARVIS YouTube 연결 완료. 이 창을 닫고 자비스로 돌아가세요."
                return self._json(200, {"message": content, "connected": True})
            except YouTubeConnectionError as exc:
                return self._json(400, {"connected": False, "error": str(exc)})
        if path == "/api/status":
            return self._json(200, {"name": "JARVIS Lab", "version": "0.1.0",
                                    "capabilities": CAPABILITIES, "memory_count": self.store.count_memories(),
                                    "profile_count": len(self.store.list_profile()),
                                    "design": {"local_available": True, "remote_configured": remote_ready()},
                                    "brain": {"local_context": True, "remote_configured": brain_ready(),
                                              "remaining": max(0, MAX_REMOTE_CALLS - self.brain.remote_calls),
                                              "history": "RAM only; explicit notes use SQLite"},
                                    "vision": {"remote_configured": vision_ready(),
                                               "remaining": max(0, MAX_VISION_CALLS - self.server.vision_calls)},
                                    "note": "프로토타입. LLM, 실제 화면 이해, Mac 제어는 미연결."})
        if path == "/api/diagnostics":
            # Local-only, read-only checks. No network calls, paid APIs,
            # permission prompts, project contents, or secrets.
            db_result = self.store.db.execute("PRAGMA quick_check(1)").fetchone()[0]
            return self._json(200, {
                "scope": "local_read_only",
                "server": {"status": "reachable", "host": "127.0.0.1",
                           "port": self.server.server_port},
                "database": {"status": "ok" if db_result == "ok" else "check_failed",
                             "read_checked": True, "write_checked": False},
                "projects": {"exact_count": self.store.db.execute(
                    "SELECT COUNT(*) FROM projects").fetchone()[0]},
                "tools": {"manifest": self.tools.manifest(),
                          "latest_run": self.store.recent_tool_executions(1)},
                "not_verified": [
                    "mac_microphone_audio_capture", "mac_speech_transcription",
                    "mac_screen_capture", "github_live_network",
                    "aws_deployment", "paid_ai_provider"
                ]
            })
        if path == "/api/vault/item":
            try:
                values = parse_qs(urlsplit(self.path).query)
                item_id = int(values.get("id", [""])[0])
                return self._json(200, {"item": self.store.get_vault(item_id)})
            except (ValueError, IndexError) as exc:
                return self._json(400, {"error": str(exc)})
        if path == "/api/vault":
            try:
                values = parse_qs(urlsplit(self.path).query)
                return self._json(200, self.store.search_vault(
                    values.get("query", [""])[0], values.get("category", [""])[0],
                    int(values.get("limit", [30])[0])))
            except (ValueError, IndexError) as exc:
                return self._json(400, {"error": str(exc)})
        if path == "/api/profile":
            return self._json(200, {"items": self.store.list_profile()})
        if path == "/api/memories":
            return self._json(200, {"items": self.store.recent_memories()})
        if path == "/api/learning":
            return self._json(200, learning.summary(self.store))
        if path == "/api/calendar/snapshot":
            try:
                return self._json(200, {"records": calendar.sync_snapshot(self.store.db)})
            except ValueError as exc:
                return self._json(400, {"error": str(exc)})
        if path == "/api/calendar":
            try:
                params = parse_qs(urlsplit(self.path).query)
                return self._json(200, calendar.listing(
                    self.store.db,
                    begin=params.get("from", [None])[0],
                    finish=params.get("to", [None])[0],
                    limit=int(params.get("limit", [100])[0])))
            except (ValueError, TypeError, IndexError) as exc:
                return self._json(400, {"error": str(exc)})
        if path == "/api/briefing/job":
            try:
                values=parse_qs(urlsplit(self.path).query)
                return self._json(200,briefing.get_job(self.store,int(values.get("id",[""])[0])))
            except (ValueError, IndexError) as exc:
                return self._json(400,{"error":str(exc)})
        if path == "/api/research/verification":
            try:
                data = parse_qs(urlsplit(self.path).query)
                return self._json(200, verification.get_job(
                    self.store, int(data.get("id", [""])[0])))
            except (ValueError, IndexError) as exc:
                return self._json(400, {"error": str(exc)})
        if path == "/api/research/verification/status":
            return self._json(200, verification.status(self.store))
        if path == "/api/research":
            return self._json(200, research.status(self.store))
        if path == "/api/research/job":
            try:
                values = parse_qs(urlsplit(self.path).query)
                return self._json(200, research.get_job(self.store, int(values.get("id", [""])[0])))
            except (ValueError, IndexError) as exc:
                return self._json(400, {"error": str(exc)})
        if path == "/api/action":
            return self._json(200, action.status(self.store))
        if path == "/api/action/job":
            try:
                values = parse_qs(urlsplit(self.path).query)
                return self._json(200, action.get_job(self.store, int(values.get("id", [""])[0])))
            except (ValueError, IndexError) as exc:
                return self._json(400, {"error": str(exc)})
        if path == "/api/study":
            return self._json(200, study.status(self.store))
        if path == "/api/study/draft":
            try:
                value = parse_qs(urlsplit(self.path).query).get("id", [""])[0]
                return self._json(200, study.get_draft(self.store, int(value)))
            except (ValueError, IndexError) as exc:
                return self._json(400, {"error": str(exc)})
        if path == "/api/continuity":
            return self._json(200, snapshot(self.store))
        if path == "/api/thoughts":
            return self._json(200, {"items": self.store.list_thoughts()})
        if path == "/api/projects":
            return self._json(200, {"items": self.store.list_projects()})
        if path == "/api/projects/history":
            try:
                values = parse_qs(urlsplit(self.path).query)
                pid = int(values.get("id", [""])[0])
                return self._json(200, {"items": self.store.project_changes(pid)})
            except (ValueError, IndexError) as exc:
                return self._json(400, {"error": str(exc)})
        if path == "/api/activity":
            return self._json(200, {"items": self.store.recent_activity(50)})
        if path == "/api/tools":
            return self._json(200, self.tools.manifest())
        if path == "/api/tools/history":
            return self._json(200, {"items": self.store.recent_tool_executions(20)})
        if path == "/":
            path = "/index.html"
        if path not in ("/index.html", "/style.css", "/terminal.js", "/app.js"):
            self.send_error(404)
            return
        filepath = WEB_DIR / path.lstrip("/")
        data = filepath.read_bytes()
        self.send_response(200)
        self.send_header("Content-Type", (mimetypes.guess_type(str(filepath))[0] or "text/plain") + "; charset=utf-8")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Security-Policy", "default-src 'self'; img-src 'self' blob: data:; script-src 'self'; style-src 'self'; connect-src 'self'; media-src 'self' blob:; object-src 'none'; base-uri 'none'; frame-ancestors 'none'")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):  # noqa N802
        path = urlsplit(self.path).path
        if path not in ("/api/command", "/api/chat", "/api/design/suggest", "/api/vision/analyze",
                         "/api/projects", "/api/projects/task", "/api/projects/status",
                         "/api/projects/github/check", "/api/profile", "/api/profile/forget",
                         "/api/learning/enable", "/api/learning/candidate",
                         "/api/learning/review", "/api/learning/correct", "/api/learning/forget",
                         "/api/vault", "/api/vault/archive", "/api/vault/restore",
                         "/api/youtube/connect", "/api/youtube/collect", "/api/youtube/proposer/run", "/api/youtube/judge/run",
                         "/api/youtube/night/run", "/api/thinking/context",
                         "/api/radio/idea", "/api/radio/board", "/api/radio/recommend", "/api/radio/choose",
                         "/api/workroom/radio", "/api/workroom/cancel", "/api/workroom/repair", "/api/sns-ops/run", "/api/archive/run",
                         "/api/youtube/experiments/propose", "/api/youtube/experiments/apply",
                         "/api/youtube/experiments/revert", "/api/youtube/experiments/reject",
                         "/api/calendar/create", "/api/calendar/update", "/api/calendar/delete",
                         "/api/calendar/sync",
                         "/api/thoughts", "/api/thoughts/review", "/api/continuity/acknowledge",
                         "/api/study/topic", "/api/study/stop", "/api/study/enabled",
                         "/api/study/claim", "/api/study/finish", "/api/action/submit", "/api/action/cancel",
                         "/api/research/submit", "/api/research/cancel", "/api/briefing/submit",
                         "/api/research/verification/submit",
                         "/api/research/verification/cancel",
                         "/api/research/verification/claim",
                         "/api/research/verification/finish"):
            return self._json(404, {"error": "알 수 없는 경로"})
        if not self._same_origin():
            return self._json(403, {"error": "로컬 앱에서만 요청할 수 있습니다."})
        if self.headers.get("Content-Type", "").split(";")[0] != "application/json":
            return self._json(415, {"error": "JSON만 지원합니다."})
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if not 1 <= size <= (MAX_VISION_BODY if path == '/api/vision/analyze' else MAX_BODY):
                return self._json(413, {"error": "요청이 너무 큽니다."})
            data = json.loads(self.rfile.read(size))
            if not isinstance(data, dict):
                raise ValueError("JSON 객체로 요청해야 합니다.")
            if path == "/api/calendar/sync":
                return self._json(200, calendar.sync_changes(self.store.db, data))
            if path == "/api/calendar/create":
                return self._json(200, {"event": calendar.create(self.store.db, data)})
            if path == "/api/calendar/update":
                return self._json(200, {"event": calendar.update(self.store.db, data)})
            if path == "/api/calendar/delete":
                return self._json(200, calendar.delete(self.store.db, data))
            if path == "/api/youtube/connect":
                return self._json(200, self.youtube.begin(self.server.server_port))
            if path == "/api/youtube/collect":
                if set(data) - {"kind"}:
                    raise ValueError("수집 종류(kind)만 지정해 주세요.")
                started = self.server.youtube_collector.start(data.get("kind", "daily"))
                return self._json(200, {"started": started})
            if path == "/api/workroom/radio":
                raise ValueError("라디오 대본·영상은 이제 Claude 앱에서 DECHIVE와 직접 만들어요. 이디스는 분석만 해요.")
            if path == "/api/workroom/repair":
                # 2026-12-05: 작업실에 뜬 오류를 이디스가 claude -p로 스스로 고친다 (jarvis/repair.py)
                if set(data) - {"name", "detail", "day", "time"}:
                    raise ValueError("name, detail, day, time만 보낼 수 있습니다.")
                job = self.server.repairer.start(data.get("name"), data.get("detail"), str(data.get("day", "")),
                                                 str(data.get("time", "")))
                return self._json(200, {"started": True, "id": job["id"]})
            if path == "/api/sns-ops/run":
                # 2026-12-05: @eidis.ai 스레드·인스타 운영 칸을 지금 한 번 돌린다 (jarvis/sns_ops.py)
                if set(data) - {"channel", "slot"}:
                    raise ValueError("channel, slot만 보낼 수 있습니다.")
                job = self.server.sns_ops.start(str(data.get("channel", "")), str(data.get("slot", "")))
                return self._json(200, {"started": True, "id": job["id"]})
            if path == "/api/archive/run":
                # 2026-12-06: 드라이브 보관함을 지금 한 번 돌린다 (jarvis/archive.py)
                if data:
                    raise ValueError("보낼 값이 없습니다.")
                return self._json(200, {"started": self.server.archive.start()})
            if path == "/api/workroom/cancel":
                if data:
                    raise ValueError("보낼 값이 없습니다.")
                return self._json(200, {"cancelled": self.server.workroom.cancel()})
            if path.startswith("/api/radio/"):
                # 라디오 데스크: 메모 넣기 · 추천 만들기 · 고른 주제로 대본 초안 (YouTube·ElevenLabs는 건드리지 않는다)
                radio_desk = self.server.radio
                if path.endswith("/idea"):
                    if set(data) - {"text", "source"}:
                        raise ValueError("text, source만 보낼 수 있습니다.")
                    return self._json(200, {"idea": radio_desk.add_idea(data.get("text"), data.get("source", "voice"))})
                if path.endswith("/board"):
                    # 아이폰 유튜브 칠판의 줄들 → 창고 (칠판 한 줄 = 메모 하나)
                    if set(data) != {"lines"}:
                        raise ValueError("lines만 보낼 수 있습니다.")
                    return self._json(200, radio_desk.sync_board(data["lines"]))
                if path.endswith("/recommend") or path.endswith("/choose"):
                    raise ValueError("라디오 대본·영상은 이제 Claude 앱에서 DECHIVE와 직접 만들어요. 이디스는 분석만 해요.")
                if set(data) != {"index"} or not isinstance(data["index"], int) or isinstance(data["index"], bool):
                    raise ValueError("index(0부터)만 보내 주세요.")
                return self._json(200, {"started": radio_desk.choose(data["index"])})
            if path == "/api/youtube/night/run":
                # 밤 사슬 ⑤ (맥 앱 EidisNightChain이 레터 다음에 부른다): 수집 → 판정 → 제안(3일마다) → 라디오 추천
                if data:
                    raise ValueError("보낼 값이 없습니다.")
                return self._json(200, {"started": self.server.youtube_night.start()})
            if path == "/api/youtube/judge/run":
                # 제목 판정: 제안 적용/빼기/보류 + 7일 지난 실험 유지/되돌리기 (DECHIVE가 운영을 맡김)
                if data:
                    raise ValueError("보낼 값이 없습니다.")
                return self._json(200, {"started": self.server.youtube_judge.start()})
            if path == "/api/youtube/proposer/run":
                # 제목 제안 찾기: 데이터 + Claude → "제안" 상태로만 올린다 (YouTube는 바꾸지 않는다)
                if data:
                    raise ValueError("보낼 값이 없습니다.")
                return self._json(200, {"started": self.server.youtube_proposer.start()})
            if path.startswith("/api/youtube/experiments/"):
                # 제목 실험: propose/reject는 기록만, apply/revert만 YouTube를 바꾼다 (apply는 confirm + 제목 원문 필요)
                exp = self.server.youtube_experiments
                try:
                    if path.endswith("/propose"):
                        if set(data) - {"video", "title", "reason"}:
                            raise ValueError("video, title, reason만 보낼 수 있습니다.")
                        return self._json(200, {"experiment": exp.propose(data.get("video"), data.get("title"), data.get("reason", ""))})
                    if path.endswith("/apply"):
                        if set(data) != {"id", "confirm", "title"}:
                            raise ValueError("id, confirm, title을 모두 보내야 합니다.")
                        return self._json(200, {"experiment": exp.apply(data["id"], confirm=data["confirm"], title=data["title"])})
                    if set(data) != {"id"}:
                        raise ValueError("실험 id만 보내 주세요.")
                    item = exp.revert(data["id"]) if path.endswith("/revert") else exp.reject(data["id"])
                    return self._json(200, {"experiment": item})
                except YouTubeConnectionError as exc:
                    return self._json(502, {"error": str(exc)})
            if path == "/api/research/verification/submit":
                if set(data) != {"research_id"}:
                    raise ValueError("조사 번호만 지정해 주세요.")
                return self._json(200, {"verification": verification.enqueue(
                    self.store, data.get("research_id"))})
            if path == "/api/research/verification/cancel":
                return self._json(200, {"cancelled": verification.cancel(
                    self.store, data.get("id"))})
            if path == "/api/research/verification/claim":
                if data:
                    raise ValueError("검토 작업 요청에 추가 데이터가 있으면 안 됩니다.")
                return self._json(200, {"job": verification.claim(self.store)})
            if path == "/api/research/verification/finish":
                if set(data) != {"id","lease","outcome","output"}:
                    raise ValueError("검증 실행 결과의 필드가 잘못되었습니다.")
                return self._json(200, {"accepted": verification.finish(
                    self.store, data["id"], data["lease"],data["outcome"],data["output"])})
            if path == "/api/briefing/submit":
                if data: raise ValueError("브리핑 요청에는 개인정보나 추가 입력이 필요하지 않습니다.")
                return self._json(200,briefing.submit(self.store))
            if path == "/api/research/submit":
                if set(data) != {"query"}:
                    raise ValueError("조사 질문만 전송해 주세요.")
                return self._json(200, {"job": research.submit(self.store, data.get("query"))})
            if path == "/api/research/cancel":
                return self._json(200, {"cancelled": research.cancel(self.store, data.get("id"))})
            if path == "/api/action/submit":
                if set(data) != {"workflow"}:
                    return self._json(400, {"error": "보고서 종류만 지정해 주세요."})
                return self._json(200, {"job": action.submit(self.store, data.get("workflow"))})
            if path == "/api/action/cancel":
                return self._json(200, {"cancelled": action.cancel(self.store, data.get("id"))})
            if path == "/api/study/topic":
                topic_id = study.create_topic(self.store, data.get("topic"), data.get("premise", ""))
                study.schedule(self.store)
                return self._json(200, {"id": topic_id, "enabled": study.enabled(self.store)})
            if path == "/api/study/stop":
                return self._json(200, {"stopped": study.stop_topic(self.store, data.get("id"))})
            if path == "/api/study/enabled":
                return self._json(200, {"enabled": study.set_enabled(self.store, data.get("enabled"))})
            if path == "/api/study/claim":
                return self._json(200, {"job": study.claim(self.store)})
            if path == "/api/study/finish":
                return self._json(200, {"accepted": study.finish(self.store, data.get("id"),
                    data.get("lease"), data.get("outcome"), data.get("result", ""))})
            if path == "/api/continuity/acknowledge":
                return self._json(200, {"acknowledged": acknowledge(self.store, data.get("id"))})
            if path == "/api/thinking/context":
                # Read only: contextual sources remain local; no model/API call.
                return self._json(200, {"items": related_context(
                    self.store, data.get("query"), data.get("limit", 5))})
            if path == "/api/thoughts":
                # This endpoint is only called following an explicit save.
                return self._json(200, {"thought": self.store.create_thought(
                    data.get("topic"), data.get("hypothesis"))})
            if path == "/api/thoughts/review":
                return self._json(200, {"thought": self.store.review_thought(
                    data.get("id"), data.get("status"), data.get("note"))})
            if path == "/api/vault":
                item = self.store.save_vault(
                    title=data.get("title"), content=data.get("content"),
                    category=data.get("category") or self.store.classify_vault(
                        str(data.get("title", ""))+" "+str(data.get("content", "")))
                        if data.get("source_type", "user_text") != "web_page"
                        else data.get("category", "references"),
                    project=data.get("project") or self.store.vault_project(
                        str(data.get("title", ""))+" "+str(data.get("content", ""))),
                    source_type=data.get("source_type", "user_text"),
                    source_url=data.get("source_url", ""))
                return self._json(200, {"item": item})
            if path == "/api/vault/archive":
                if type(data.get("id")) is not int:
                    raise ValueError("보관 번호를 정확히 지정해 주세요.")
                return self._json(200, {"archived": self.store.archive_vault(data["id"])})
            if path == "/api/vault/restore":
                if type(data.get("id")) is not int:
                    raise ValueError("복원 번호를 정확히 지정해 주세요.")
                return self._json(200, {"restored": self.store.restore_vault(data["id"])})
            if path == "/api/learning/enable":
                if set(data) != {"enabled"}:
                    raise ValueError("학습 설정 값이 올바르지 않습니다.")
                return self._json(200, {"enabled": learning.set_enabled(self.store, data["enabled"])})
            if path == "/api/learning/candidate":
                if set(data) != {"category", "content", "source_excerpt"}:
                    raise ValueError("기억 후보의 항목이 올바르지 않습니다.")
                return self._json(200, {"item": learning.propose(
                    self.store, data["category"], data["content"], data["source_excerpt"])})
            if path == "/api/learning/review":
                if set(data) != {"id", "action"}:
                    raise ValueError("기억 검토 항목이 올바르지 않습니다.")
                return self._json(200, {"item": learning.review(self.store, data["id"], data["action"])})
            if path == "/api/learning/correct":
                if set(data) != {"id", "content"}:
                    raise ValueError("기억 수정 항목이 올바르지 않습니다.")
                return self._json(200, {"item": learning.correct(self.store, data["id"], data["content"])})
            if path == "/api/learning/forget":
                if set(data) != {"id"}:
                    raise ValueError("기억 삭제 항목이 올바르지 않습니다.")
                return self._json(200, learning.forget(self.store, data["id"]))
            if path == "/api/profile":
                entry = self.store.upsert_profile(data.get("key"), data.get("value"),
                                                  source="user_direct", confirmed=True)
                return self._json(200, {"fact": entry})
            if path == "/api/profile/forget":
                deleted = self.store.delete_profile(data.get("key"))
                return self._json(200, {"deleted": deleted})
            if path == "/api/projects":
                project = self.store.create_project(
                    data.get("name"), data.get("goal", ""), data.get("repo", "")
                )
                self.store.record_event("project_created", "user")
                return self._json(200, {"project": project})
            if path == "/api/projects/task":
                task = self.store.add_project_task(data.get("project_id"), data.get("title"))
                self.store.record_event("project_task_added", "user")
                return self._json(200, {"task": task})
            if path == "/api/projects/status":
                project = self.store.update_project_task(
                    data.get("project_id"), data.get("task_id"), data.get("status")
                )
                self.store.record_event("project_task_status", "user")
                return self._json(200, {"project": project})
            if path == "/api/projects/github/check":
                project = self.store._project_row(data.get("project_id"))
                if not project["repo_full_name"]:
                    raise ValueError("프로젝트에 GitHub owner/repo가 설정되어 있지 않습니다.")
                # Explicit user UI action. Both chat and project button use the
                # same audited tool/permission path. Never grant write access.
                outcome = self.tools.execute(
                    "github.public_verify", project["id"],
                    explicit_request=True, inspector=verify_public_github
                )
                return self._json(200, outcome)
            if path == "/api/chat":
                reply = self.brain.handle(
                    data.get("text", ""), conversation_id=data.get("conversation_id"),
                    remote_consent=data.get("remote_consent") is True,
                )
                return self._json(200, reply)
            if path == "/api/vision/analyze":
                if data.get("consent") is not True:
                    raise VisionError("이번 화면 한 장의 외부 전송에 동의해 주세요.")
                if not vision_ready():
                    raise VisionError("외부 AI 화면 분석이 비활성화되어 있습니다.")
                if self.server.vision_calls >= MAX_VISION_CALLS:
                    raise VisionError("현재 서버의 화면 분석 허용 횟수를 모두 사용했습니다. 추가 과금 방지를 위해 중지했습니다.")
                question = data.get("question", "")
                if not isinstance(question, str) or not 3 <= len(question.strip()) <= 450:
                    raise VisionError("화면 질문은 3~450자로 입력해 주세요.")
                image = validate_image(data.get("image", ""))
                # Only validated requests count toward the cap. Count before calling
                # the provider because even a provider error may incur usage.
                self.server.vision_calls += 1
                return self._json(200, analyze_screen(question, image, consent=True))
            if path == "/api/design/suggest":
                prompt = data.get("prompt", "")
                provider = data.get("provider", "rules")
                if provider == "ai" and data.get("consent") is not True:
                    raise DesignError("이번 요청의 외부 AI 전송 동의를 확인해 주세요.")
                result = suggest_designs(prompt, provider=provider, consent=data.get("consent") is True)
                # Do not retain the text of the design request or the raw AI response.
                self.store.record_event("design_suggestions", provider if provider in ("ai", "rules") else "invalid")
                return self._json(200, result)
            result = self.engine.handle(data.get("text", ""))
            return self._json(200, result)
        except YouTubeConnectionError as exc:
            return self._json(400, {"error": str(exc)})
        except (ToolDenied, ToolExecutionError) as exc:
            return self._json(400 if isinstance(exc, ToolDenied) else 502,
                              {"error": str(exc)})
        except ProjectCheckError as exc:
            return self._json(502, {"error": str(exc)})
        except BrainProviderError as exc:
            return self._json(502, {"error": str(exc)})
        except VisionRemoteError as exc:
            return self._json(502, {"error": str(exc)})
        except RemoteDesignError as exc:
            return self._json(502, {"error": str(exc)})
        except (ValueError, json.JSONDecodeError, AttributeError) as exc:
            return self._json(400, {"error": str(exc)})

    def log_message(self, fmt, *args):
        # Avoid logging user utterances to stdout.
        if self.path.startswith("/api"):
            return
        super().log_message(fmt, *args)


class ContinuityServer(HTTPServer):
    """Bounded local scans on the existing single-threaded server, never an LLM loop."""
    continuity_interval = SCAN_INTERVAL
    _last_scan = float("-inf")

    def service_actions(self):
        try:
            self.action_runner.tick()
        except Exception:
            logging.warning("DECHIVE action queue tick failed")
        try:
            self.research_runner.tick()
        except Exception:
            logging.warning("DECHIVE research queue tick failed")
        try:
            self.briefing_runner.tick()
        except Exception:
            logging.warning("DECHIVE briefing queue tick failed")
        try:
            self.youtube_collector.tick()
        except Exception:
            logging.warning("EIDIS YouTube collector tick failed")
        try:
            self.naver_blog.tick()
        except Exception:
            logging.warning("EIDIS naver blog tick failed")
        # 2026-12-04 DECHIVE: 라디오 제작(작업실 자동 시작·주제 추천·대본 초안)은 EIDIS에서 뺐다 — Claude 앱에서 직접 만든다.
        # 2026-12-04 밤 사슬: 제목 제안·판정·라디오 추천은 시각을 보고 따로 돌지 않는다.
        # 맥 앱 EidisNightChain이 차례를 주면 /api/youtube/night/run → youtube_night가 한 줄로 돌린다.
        now = time.monotonic()
        if now - self._last_scan < self.continuity_interval:
            return
        self._last_scan = now
        try:
            scan(self.RequestHandlerClass.store)
            study.schedule(self.RequestHandlerClass.store)
        except Exception:
            # Keep serving foreground requests if the review subsystem fails.
            logging.warning("DECHIVE continuity scan failed; will retry on next interval")


def make_server(host: str = "127.0.0.1", port: int = 8765, db_path: Path | None = None):
    if host not in ("127.0.0.1", "localhost"):
        raise ValueError("원격 노출을 막기 위해 localhost만 허용합니다.")
    store = MemoryStore(db_path or DB_PATH)
    engine = JarvisEngine(store)
    tools = ToolRunner(store)
    brain = JarvisBrain(store, engine, tools=tools)
    youtube = GoogleYouTubeConnection()
    handler = type("LocalHandler", (JarvisHandler,),
                   {"store": store, "engine": engine, "brain": brain, "tools": tools,
                    "youtube": youtube})
    server = ContinuityServer(("127.0.0.1", port), handler)
    server.vision_calls = 0
    server.action_runner = action.ActionRunner(store, youtube)
    server.research_runner = research.ResearchRunner(store)
    server.briefing_runner = briefing.BriefingRunner(store)
    server.youtube_collector = YouTubeCollector(youtube)
    server.youtube_experiments = YouTubeTitleExperiments(youtube)
    server.youtube_proposer = YouTubeTitleProposer(youtube, server.youtube_collector, server.youtube_experiments)
    server.youtube_judge = YouTubeTitleJudge(server.youtube_experiments, server.youtube_proposer, server.youtube_collector)
    server.youtube_proposer.after_run = server.youtube_judge.start
    server.workroom = Workroom()
    server.repairer = Repairer()
    server.sns_ops = SnsOps()
    server.archive = DriveArchive()
    server.naver_blog = NaverBlogLog()
    server.radio = RadioDesk(server.youtube_proposer, server.youtube_collector)
    server.youtube_night = YouTubeNight(server.youtube_collector, server.youtube_judge,
                                        server.youtube_proposer, server.radio)
    # Complete the initial check before accepting requests. Diagnostics and
    # other read-only requests do not themselves cause database writes.
    server.service_actions()
    return server
