"""EIDIS 라디오 데스크 — DECHIVE AI RADIO 아이디어 창고 · 매일 주제 3개 추천 · 대본 초안.

2026-12-03 DECHIVE: "매일 돌아다니면서 든 생각들을 하나씩 올려. 그래서 아무것도 안 한 날이 골때리지."
→ 생각은 언제든 "라디오 메모"로 창고에 넣고, 이디스가 매일 창고 + 댓글 + vidIQ + 레터 기사로 3개를 고른다.
   고르면 Claude가 지난 대본 말투로 초안을 쓴다 (ElevenLabs에 넣기 전 DECHIVE가 다듬는다).

- YouTube·ElevenLabs에는 아무것도 보내지 않는다. 쓰는 곳은 ~/.jarvis-lab/radio 와 ~/Desktop/dechive-radio/drafts 뿐.
- Claude는 도구 없이 한 번씩만 부른다 (youtube_proposer._ask_claude와 같은 막힘).
- 대본 규칙: 지어낸 경험·숫자 금지. DECHIVE 메모가 없는 주제는 "지난주 모임에서" 같은 개인 일화로 시작하지 않는다.
  확인이 필요한 사실은 [확인 필요]로 표시한다.
"""
from __future__ import annotations

from datetime import datetime, timedelta, timezone
import json
import os
from pathlib import Path
import re
import secrets
import statistics
import threading
import time

from . import notices
from .youtube_collector import KST, ROOT as YT_ROOT, _read_json, _write_json
from .youtube_proposer import _first_json, _now, _parse, _write_text, recent_comments

ROOT = Path.home() / ".jarvis-lab" / "radio"
STUDIO = Path.home() / "Desktop" / "dechive-radio"
LETTER_DAILY = Path.home() / ".jarvis-lab/letter/DECHIVE-LETTER/editorial/daily"
NEW_STRUCTURE_FROM = 39          # 2026-12-03부터 대본 첫 30초를 이탈 데이터대로 (8초 훅 · 15초 약속 · 한 줄 인사)
MIN_VIEWS_FOR_RETENTION = 30     # 이보다 적게 본 회차의 30초 수치는 흔들려서 말하지 않는다
RECOMMEND_AFTER_HOUR = 0          # 2026-12-04: 하루 한 번, 밤 사슬(youtube_night)이 유튜브 다음에 부른다 (예전 오전 9시)
EP = re.compile(r"EP\.?\s*0*(\d{1,4})", re.I)


def _today() -> str:
    return _now().astimezone(KST).date().isoformat()


def clean_idea(text) -> str:
    if not isinstance(text, str):
        raise ValueError("메모는 글자여야 합니다.")
    t = " ".join(text.split())
    if len(t) < 2:
        raise ValueError("메모가 너무 짧습니다.")
    return t[:1000]


def radio_episodes(snapshot: dict, now: datetime | None = None) -> list[dict]:
    """수집기 스냅샷에서 라디오 롱폼만: 번호 · 제목 · 하루 조회수 (오래된 → 최근)."""
    now = now or _now()
    out = []
    for v in snapshot.get("videos", []) if isinstance(snapshot, dict) else []:
        if not isinstance(v, dict) or v.get("short") or v.get("privacy") != "public":
            continue
        title = str(v.get("title") or "")
        m = EP.search(title)
        if not m or "radio" not in title.lower() and "라디오" not in title:
            continue
        pub = _parse(v.get("published_at"))
        if not pub:
            continue
        age = max(1.0, (now - pub).total_seconds() / 86400)
        out.append({"ep": int(m.group(1)), "title": title, "id": v.get("id"), "published_at": v.get("published_at"),
                    "views": int(v.get("views") or 0), "per_day": round(int(v.get("views") or 0) / age, 2),
                    "age_days": round(age, 1)})
    out.sort(key=lambda r: r["published_at"])
    return out


def retention_notice(snapshot: dict) -> tuple[str, str] | None:
    """새 구조로 쓴 회차의 30초 생존율이 처음 잡히면 예전 회차 평균과 비교한 한마디 (key, text)."""
    rows = []
    for v in snapshot.get("videos", []) if isinstance(snapshot, dict) else []:
        if not isinstance(v, dict) or v.get("short") or v.get("privacy") != "public":
            continue
        m = EP.search(str(v.get("title") or ""))
        at30 = (v.get("retention") or {}).get("at_30s")
        if m and isinstance(at30, (int, float)):
            rows.append((int(m.group(1)), at30, int(v.get("views") or 0), v.get("id")))
    old = [r[1] for r in rows if r[0] < NEW_STRUCTURE_FROM]
    new = sorted((r for r in rows if r[0] >= NEW_STRUCTURE_FROM and r[2] >= MIN_VIEWS_FOR_RETENTION), key=lambda r: r[0])
    if len(old) < 5 or not new:
        return None
    base = statistics.median(old)
    ep, at30, _views, vid = new[-1]
    diff = round((at30 - base) * 100)
    verdict = "예전보다 확실히 덜 나가요" if diff >= 5 else ("예전보다 더 나가요" if diff <= -5 else "예전과 비슷해요")
    text = f"라디오 {ep}회차 첫 30초 결과가 나왔어요. {round(at30 * 100)}%가 남았고, 예전 회차 평균은 {round(base * 100)}%라 {verdict}."
    if len(new) >= 3:
        text += f" 새 구조 {len(new)}편 평균은 {round(statistics.mean(r[1] for r in new) * 100)}%예요."
    else:
        text += f" 새 구조는 아직 {len(new)}편이라, 3편쯤 쌓이면 판단할게요."
    return f"retention-{vid}", text


def next_episode(episodes: list[dict], studio: Path = STUDIO) -> int:
    nums = [e["ep"] for e in episodes]
    if studio.is_dir():
        # 다 만든 영상(DECHIVE_AI_RADIO_EP0NN.mp4)만 센다 — 작업 폴더(work_ep0NN)는 만들기 전에 생긴다
        nums += [int(m.group(1)) for p in studio.iterdir() if (m := re.match(r"DECHIVE_AI_RADIO_EP0*(\d+)\.mp4$", p.name))]
    return (max(nums) if nums else 0) + 1


def letter_sources(days: int = 3, root: Path = LETTER_DAILY) -> list[dict]:
    out = []
    if not root.is_dir():
        return out
    for d in sorted(p for p in root.iterdir() if p.is_dir())[-days:]:
        for f in sorted(d.glob("*.ko.md")):
            head = f.read_text(encoding="utf-8", errors="ignore")[:2000]
            title = re.search(r'^title:\s*"?(.+?)"?\s*$', head, re.M)
            desc = re.search(r'^description:\s*"?(.+?)"?\s*$', head, re.M)
            if title:
                out.append({"date": d.name, "title": title.group(1)[:120], "description": (desc.group(1) if desc else "")[:240],
                            "path": str(f)})
    return out[-12:]


def source_text(pick: dict, letters: list[dict]) -> str | None:
    """추천의 근거가 레터 기사면 그 본문 (대본이 추측 대신 기사에 적힌 사실만 쓰게). 이미지 줄은 뺀다."""
    ref = pick.get("from") or ""
    hit = next((l for l in letters if ref and (ref[:20] in l["title"] or l["title"][:20] in ref)), None)
    if not hit:
        return None
    body = Path(hit["path"]).read_text(encoding="utf-8", errors="ignore").split("---", 2)[-1]
    return "\n".join(l for l in body.splitlines() if not l.startswith(("![", "*")))[:6000]


def style_samples(studio: Path = STUDIO, n: int = 2) -> list[str]:
    files = sorted(studio.glob("work_ep0*/script.txt"), key=lambda p: int(re.sub(r"\D", "", p.parent.name) or 0))
    return [p.read_text(encoding="utf-8", errors="ignore")[:7500] for p in files[-n:]]


def build_recommend_prompt(ideas: list[dict], episodes: list[dict], comments: list[str], letters: list[dict],
                           vidiq: str, next_ep: int) -> str:
    med = statistics.median([e["per_day"] for e in episodes]) if episodes else 0
    brief = {
        "next_episode": next_ep,
        "dechive_memos": [{"id": i["id"], "text": i["text"], "at": i["at"][:10]} for i in ideas],
        "past_episodes": [{"ep": e["ep"], "title": e["title"], "per_day": e["per_day"],
                           "result": "잘 됨" if e["per_day"] >= med * 2 else ("덜 됨" if e["per_day"] < med / 2 else "보통")}
                          for e in episodes],
        "viewer_comments": comments,
        "letter_articles": [{k: l[k] for k in ("date", "title", "description")} for l in letters],
        "vidiq_notes": vidiq[:3000] if vidiq else "(없음)",
    }
    return (
        "너는 DECHIVE AI RADIO(매일 아침 6:30, 5~6분, '몰라도 되지만 알면 도움이 되는 지식')의 기획 담당이다.\n"
        "다음 회차 주제 3개를 추천한다. 자료만 근거로 쓴다.\n"
        "규칙:\n"
        "- dechive_memos(DECHIVE가 직접 겪고 떠올린 것)가 있으면 최소 1개, 가장 좋은 것은 1번으로. 메모는 각도를 잡아 살린다.\n"
        "- 잘 된 회차 공식: 사람들이 아는 서비스 이름(ChatGPT, 클로드, 인스타그램, 수노 등) + 나한테 걸린 질문(내 돈·내 정보·내 것)."
        " AI 원리만 묻는 추상적인 주제(토큰, 예시, 출처 같은)는 '그래서 내게 무슨 일이'로 각도를 튼다.\n"
        "- vidiq_notes에서 검색이 있는 말을 제목에 쓴다. past_episodes와 겹치는 주제는 내지 않는다.\n"
        "- hook은 영상 첫 문장(8초 안에 끝나는 질문이나 장면, 40자 이내). 메모가 아닌 주제에 DECHIVE의 경험을 지어내지 않는다.\n"
        "- 레터 기사·댓글에서 온 주제는 from에 그 제목을 적는다.\n"
        '출력은 JSON 하나만: {"picks":[{"title":"제목 (| DECHIVE AI RADIO 없이)","hook":"첫 문장","angle":"무엇을 어떻게 풀지 2문장",'
        '"source":"memo|comment|letter|vidiq","from":"근거 자료 제목이나 댓글 (짧게)","memo_id":"메모면 id, 아니면 null","why":"고른 이유 40자"}]}\n\n'
        "자료:\n" + json.dumps(brief, ensure_ascii=False)
    )


def build_draft_prompt(pick: dict, memo: str | None, samples: list[str], ep: int, source: str | None = None) -> str:
    size = round(sum(map(len, samples)) / len(samples), -2) if samples else 2900   # 지난 대본 길이 (EP.037·038 ≈ 2,900자)
    return (
        f"DECHIVE AI RADIO {ep}번째 회차 대본 초안을 쓴다. 아래 '지난 대본'의 말투(구어체·한 줄 한 문장)를 따르되, 첫 30초 구성은 아래대로 바꾼다.\n"
        # 2026-12-03 라디오 롱폼 21편 이탈 곡선: 10초 81% → 20초 62% → 30초 48% 남음. 가장 가파른 이탈은 5~8초와 17~24초.
        # 지난 대본은 인사 전 일화가 ~220자(약 30초)라, 무엇을 얻는지 듣기 전에 절반이 나갔다.
        "첫 30초 (이탈 데이터: 30초에 절반이 나간다. 가장 가파른 곳은 5~8초, 17~24초):\n"
        "- 첫 줄(8초 안, 40자 이내): 내 돈·내 정보·내 일에 걸린 가장 센 사실이나 질문. 근거 자료에 있는 사실로만.\n"
        "- 15초 안: 오늘 무엇을 알려 줄지 약속한다 ('오늘은 … 세 가지를 알려 드릴게요'처럼 구체적으로).\n"
        f"- 그다음 인사는 한 줄: '아침마다 만나는 AI 라디오, {ep}번째 시간입니다.' (숫자는 지난 대본처럼 한글로 읽는다). "
        "'몰라도 되지만…' 문장은 맺음에만 둔다. 인사 전 내용은 200자를 넘기지 않는다.\n"
        "본론:\n"
        "- 처음 약속한 것을 순서대로 푼다. 중간중간 다음을 예고해 붙잡는다 ('세 번째가 제일 중요합니다', '처음 말씀드린 장면, 기억하시죠').\n"
        "- '조금 더 천천히 생각해 보겠습니다' 같은 시간만 쓰는 문장, 같은 말 되풀이는 뺀다.\n"
        "- 맺음: 오늘 해 볼 행동 하나 → '몰라도 되지만, 알면 도움이 되는 지식을 전해드리는 데카이브였습니다.'\n"
        "규칙:\n"
        f"- 한 줄에 한 문장, 소리 내 읽기 좋은 구어체. {int(size * 0.75):,}~{int(size * 1.05):,}자 (군더더기 없이).\n"
        "- 지어낸 숫자·연구·사건 금지. 확인이 필요한 사실은 문장 끝에 [확인 필요]를 붙인다.\n"
        + ("- 아래 DECHIVE 메모는 DECHIVE가 실제로 겪은 일이다. 그 경험으로 시작해도 된다.\n" if memo else
           "- DECHIVE의 실제 경험 메모가 없다. '지난주 모임에서' 같은 개인 일화를 지어내지 않는다.\n")
        + "- 대본만 출력한다 (제목·설명·머리말 없이).\n\n"
        + f"주제: {json.dumps(pick, ensure_ascii=False)}\n"
        + (f"DECHIVE 메모: {memo}\n" if memo else "")
        + (f"\n[근거 기사 — 사실은 여기 적힌 것만 쓴다. 여기 없는 기능·숫자·설정 경로는 쓰지 않는다]\n{source}\n" if source else "")
        + "\n".join(f"\n[지난 대본 {i + 1}]\n{s}" for i, s in enumerate(samples))
    )


class RadioDesk:
    def __init__(self, proposer, collector, root: Path | None = None, studio: Path | None = None):
        self.proposer, self.collector = proposer, collector     # proposer._ask_claude 재사용 (도구 없는 Claude)
        self.root, self.studio = root or ROOT, studio or STUDIO
        self.lock = threading.Lock()
        self.recommending = False
        self.drafting = False
        self._next_check = time.monotonic() + 120

    # ── 창고 ──────────────────────────────────────────────────────────
    @property
    def ideas_path(self) -> Path:
        return self.root / "ideas.json"

    def ideas(self) -> list[dict]:
        return _read_json(self.ideas_path, []) or []

    def add_idea(self, text, source="voice") -> dict:
        item = {"id": "r" + secrets.token_hex(3), "text": clean_idea(text),
                "source": source if source in ("voice", "phone", "typed", "board") else "voice",
                "at": _now().isoformat(), "status": "new"}
        with self.lock:
            items = self.ideas()
            items.append(item)
            _write_json(self.ideas_path, items)
        return item

    def sync_board(self, lines) -> dict:
        """아이폰 유튜브 칠판 → 창고 (2026-12-03 DECHIVE: "칠판에 적으면 메모 창고에 뜨게, 줄 맞춰서").
        칠판의 한 줄 = 메모 하나. 칠판에서 지운 줄은 창고에서도 빠지고(아직 안 쓴 것만), 순서는 칠판 순서 그대로.
        이미 추천·대본에 쓰인 메모는 칠판에서 지워도 남긴다."""
        if not isinstance(lines, list) or len(lines) > 200:
            raise ValueError("lines는 200줄 이하의 목록이어야 합니다.")
        wanted = []
        for line in lines:
            if not isinstance(line, str):
                raise ValueError("lines에는 글자만 넣어 주세요.")
            t = " ".join(line.split())[:1000]
            if len(t) >= 2 and t not in wanted:
                wanted.append(t)
        with self.lock:
            items = self.ideas()
            old = {i["text"]: i for i in items if i.get("source") == "board" and i.get("status") == "new"}
            kept = [i for i in items if not (i.get("source") == "board" and i.get("status") == "new")]
            used = {i["text"] for i in kept if i.get("source") == "board"}
            # 창고 목록 순서 = 칠판 줄 순서 (적은 날짜는 처음 적은 날 그대로)
            board = [old.get(t) or {"id": "r" + secrets.token_hex(3), "text": t, "source": "board",
                                    "at": _now().isoformat(), "status": "new"}
                     for t in wanted if t not in used]
            _write_json(self.ideas_path, kept + board)
        return {"count": len(board)}

    def _mark_idea(self, idea_id, status) -> None:
        with self.lock:
            items = self.ideas()
            for i in items:
                if i.get("id") == idea_id:
                    i["status"], i["used_at"] = status, _now().isoformat()
            _write_json(self.ideas_path, items)

    # ── 추천 ──────────────────────────────────────────────────────────
    def picks_path(self, day: str | None = None) -> Path:
        return self.root / "picks" / ((day or _today()) + ".json")

    def latest_picks(self) -> dict | None:
        folder = self.root / "picks"
        files = sorted(folder.glob("*.json")) if folder.is_dir() else []
        return _read_json(files[-1], None) if files else None

    def next_ep(self) -> int:
        return next_episode(radio_episodes(self.collector.latest() or {}), self.studio)

    def status(self) -> dict:
        snap = self.collector.latest() or {}
        eps = radio_episodes(snap)
        new = [i for i in self.ideas() if i.get("status") == "new"]
        return {"next_ep": next_episode(eps, self.studio), "ideas": new[-20:], "idea_count": len(new),
                "picks": self.latest_picks(), "recommending": self.recommending, "drafting": self.drafting,
                "last": eps[-1] if eps else None, "state": _read_json(self.root / "state.json", {}) or {}}

    def due(self, now: datetime | None = None) -> bool:
        now = now or _now()
        if os.environ.get("EIDIS_RADIO_DESK", "1") == "0" or now.astimezone(KST).hour < RECOMMEND_AFTER_HOUR:
            return False
        return not self.picks_path(now.astimezone(KST).date().isoformat()).exists()

    def check_retention(self) -> None:
        """새 구조 회차의 30초 결과가 잡혔으면 한 번 말할 거리로 남긴다 (같은 회차는 한 번만)."""
        said = retention_notice(self.collector.latest() or {})
        if said:
            notices.post("radio", said[1], said[0])

    def tick(self) -> None:
        if self.recommending or self.drafting or time.monotonic() < self._next_check:
            return
        self._next_check = time.monotonic() + 600
        if self.due():
            self.start_recommend()

    def _background(self, flag: str, work) -> bool:
        with self.lock:
            if getattr(self, flag):
                return False
            setattr(self, flag, True)

        def run():
            state = _read_json(self.root / "state.json", {}) or {}
            try:
                said = work()
                state[flag + "_error"] = None
                if isinstance(said, dict) and said.get("notice"):
                    notices.post("radio", said["notice"], f"{flag}-{_now().isoformat()}")
            except Exception as exc:
                state[flag + "_error"] = str(exc)[:200] if isinstance(exc, (ValueError, RuntimeError)) else "오류"
                notices.post("radio", ("라디오 추천을" if flag == "recommending" else "라디오 대본을") + " 못 만들었어요. "
                             + state[flag + "_error"], f"{flag}-error-{_now().isoformat()}")
            finally:
                state[flag + "_at"] = _now().isoformat()
                _write_json(self.root / "state.json", state)
                setattr(self, flag, False)
        threading.Thread(target=run, daemon=True, name="eidis-radio-" + flag).start()
        return True

    def start_recommend(self) -> bool:
        return self._background("recommending", self.recommend)

    def recommend(self) -> dict:
        snap = self.collector.latest() or {}
        eps = radio_episodes(snap)
        ideas = [i for i in self.ideas() if i.get("status") == "new"][-15:]
        comments = recent_comments(_read_json(YT_ROOT / "comments.json", {}), 20)
        vidiq_path = YT_ROOT / "vidiq.md"
        vidiq = vidiq_path.read_text(encoding="utf-8") if vidiq_path.exists() else ""
        ep = next_episode(eps, self.studio)
        letters = letter_sources()
        answer = self.proposer._ask_claude(build_recommend_prompt(ideas, eps, comments, letters, vidiq, ep))
        picks = [p for p in (_first_json(answer) or {}).get("picks", []) if isinstance(p, dict) and p.get("title")][:3]
        if not picks:
            raise RuntimeError("추천을 만들지 못했습니다.")
        valid = {i["id"] for i in ideas}
        for p in picks:
            if p.get("memo_id") not in valid:
                p["memo_id"] = None
            for k in ("title", "hook", "angle", "why", "source", "from"):
                p[k] = str(p.get(k) or "")[:300]
            if p["source"] not in ("memo", "comment", "letter", "vidiq"):     # 근거 제목을 source에 적어 온 경우
                p["from"], p["source"] = p["from"] or p["source"], "letter" if any(p["source"] in l["title"] for l in letters) else ""
            if p["memo_id"]:
                p["source"] = "memo"
        day = {"date": _today(), "at": _now().isoformat(), "ep": ep, "picks": picks, "chosen": None, "draft": None}
        _write_json(self.picks_path(), day)
        lead = picks[0]["title"].split(" — ")[0]
        return dict(day, notice=f"오늘 라디오 후보 {len(picks)}개를 골라 뒀어요. 1번은 {lead}예요."
                    + (" DECHIVE 메모에서 왔어요." if picks[0].get("memo_id") else ""))

    # ── 고르기 → 대본 초안 ───────────────────────────────────────────────
    def choose(self, index) -> bool:
        day = self.latest_picks()
        if not day or not isinstance(index, int) or not 0 <= index < len(day.get("picks", [])):
            raise ValueError("그 번호의 추천이 없습니다.")
        return self._background("drafting", lambda: self.draft(index))

    def draft(self, index: int) -> dict:
        day = self.latest_picks()
        pick = day["picks"][index]
        memo = next((i["text"] for i in self.ideas() if i.get("id") == pick.get("memo_id")), None)
        text = self.proposer._ask_claude(build_draft_prompt(pick, memo, style_samples(self.studio), day["ep"],
                                                       source_text(pick, letter_sources())), timeout=900).strip()
        if len(text) < 1200:
            raise RuntimeError("대본이 너무 짧게 나왔습니다.")
        safe = re.sub(r"[^\w가-힣]+", "-", pick["title"])[:40].strip("-")
        path = self.studio / "drafts" / f"EP{day['ep']:03d}-{_today()}-{safe}.txt"
        _write_text(path, text + "\n")
        day.update(chosen=index, draft={"path": str(path), "chars": len(text), "at": _now().isoformat(),
                                        "checks": text.count("[확인 필요]")})
        _write_json(self.picks_path(day["date"]), day)
        if pick.get("memo_id"):
            self._mark_idea(pick["memo_id"], "used")
        checks = day["draft"]["checks"]
        return dict(day, notice=f"라디오 {day['ep']}회차 대본 초안이 나왔어요."
                    + (f" 확인할 곳이 {checks}군데 있어요." if checks else " 대본 열어 줘라고 하시면 열어 드릴게요."))
