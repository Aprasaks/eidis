"""EIDIS 수집실: Mac에서 LETTER 레이더 수집기를 직접 돌리고, 한 곳 끝날 때마다 한 줄씩 알린다.

LETTER 저장소(레터 전용 복사본)의 collect.py·sources.json은 고치지 않고 읽기만 한다.
수집 결과는 따로 둔 작업 폴더(기본 ~/.jarvis-lab/collector/radar)에만 쓴다 — GitHub 수집과 파일이 부딪히지 않게.

출력(한 줄에 JSON 하나):
  {"event":"begin","total":36,"sources":[{"id","name","category","kind"}...]}
  {"event":"start","id":...}
  {"event":"done","id":...,"status":"ok","count":40,"ms":812}
  {"event":"finish","ok":36,"total":36,"candidates":[{"source","title"}...],"seconds":41.2,"observed_at":...}
이어서 sort_review.py로 거르기 → 분배 → 검수까지 같은 줄로 알린다 (--no-sort면 수집만).
사용: python3 run_collect.py [--letter DIR] [--work DIR] [--no-sort] [--forget N]
  --forget N: 시험용. 지난 기록에서 수집처 N곳의 항목 하나씩을 잊어서 새 후보처럼 다시 나오게 한다.
"""
import importlib.util, json, os, re, shutil, sys, time
from pathlib import Path

def arg(name, default):
    return sys.argv[sys.argv.index(name) + 1] if name in sys.argv else default

LETTER = Path(arg("--letter", os.path.expanduser("~/.jarvis-lab/letter/DECHIVE-LETTER"))) / "radar"
WORK = Path(arg("--work", os.path.expanduser("~/.jarvis-lab/collector/radar")))

OUT = sys.stdout                                          # 진행 줄은 언제나 원래 표준 출력으로

LISTING = {"announcements", "news", "blog", "changelog", "articles", "overview", "updates", "product-updates", "press",
           "newsroom", "release-notes", "engineering", "category", "categories", "docs", ""}


DATE_ONLY = re.compile(r"^\s*(?:(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?\s+\d{1,2},?\s+\d{4}"
                       r"|\d{4}[-./]\s?\d{1,2}[-./]\s?\d{1,2}\.?|\d{1,2}\s+(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\s+\d{4})\s*$", re.I)


def sentence_like(title: str) -> bool:
    """메뉴·페이지 이름("Blog", "Release notes")이 아니라 소식 문장처럼 생겼나"""
    t = title.strip()
    return len(t.split()) >= 4 or len(t) >= 20


def junk(c, source_url):
    """소식이 아니라 페이지 이름·메뉴·날짜 머리줄인 후보 (2026-12-07 DECHIVE "쓰레기라면 걸러야지").
    2026-12-08 DECHIVE "공식 소식이 없다고 하더라도 다시 찾으면 있을 수 있는 거잖아":
    날짜가 없고 링크가 목록 페이지(릴리스 노트·블로그 첫 화면)여도, 제목이 소식 문장이면 버리지 않는다
    → 날짜·원문은 검수 뒤 '다시 찾기'가 찾는다. (12-08 11:30 수집에서 "GPT-6.2, now in the chat tab",
    "Claude Tag now supports read-only GitHub access"가 여기서 버려졌다)"""
    title = (c.get("title") or "").strip()
    if not title or DATE_ONLY.match(title):
        return True                                   # 릴리스 노트의 날짜 머리줄 ("November 23, 2026")
    if (c.get("published_or_updated_at") or "").strip():
        return False
    norm = lambda u: (u or "").split("#")[0].split("?")[0].rstrip("/").replace("://www.", "://")
    url = norm(c.get("url"))
    path = url.split("://", 1)[-1].partition("/")[2]
    segs = [x for x in path.lower().split("/") if x]
    listing = not url or url == norm(source_url) or not segs or "category" in segs or segs[-1] in LISTING \
        or "release-notes" in segs[-1]
    if not listing:
        return False
    return not sentence_like(title) or (c.get("category") or "").endswith("요금")


def group_prices(trash):
    """요금표 줄은 하나씩은 쓰레기지만, 새로 생긴 요금 줄은 '요금 변화'일 수 있다 → 출처마다 한 건으로 묶어 넘긴다"""
    by = {}
    for c in trash:
        if (c.get("category") or "").endswith("요금") and not DATE_ONLY.match(c.get("title") or ""):
            by.setdefault(c.get("source"), []).append(c)
    out = []
    for src, rows in by.items():
        name = (rows[0].get("title") or "").split(":")[0].strip()
        vals = [((r.get("title") or "").split(":", 1)[-1]).strip() for r in rows]
        out.append({**rows[0], "title": f"{name} 새 요금 줄 {len(rows)}개: " + " · ".join(vals[:8]),
                    "note": "요금표에서 새로 보인 줄을 묶음 — 실제 요금 변화인지 확인 필요"})
    return out


def say(**kw):
    print(json.dumps(kw, ensure_ascii=False), file=OUT, flush=True)

def main():
    WORK.mkdir(parents=True, exist_ok=True)
    for name in ("collect.py", "sources.json"):          # 수집 방식·수집처는 레터 쪽이 원본
        shutil.copy2(LETTER / name, WORK / name)
    seen = WORK / "state" / "seen.json"
    if not seen.exists() and (LETTER / "state" / "seen.json").exists():   # 처음 한 번만: 이미 본 항목 기준을 이어받는다
        seen.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(LETTER / "state" / "seen.json", seen)
    forget = int(arg("--forget", "0"))
    if forget and seen.exists():
        state = json.loads(seen.read_text())
        ids = [s["id"] for s in json.loads((WORK / "sources.json").read_text())]
        picked = ids[::max(1, len(ids) // forget)][:forget]
        for sid in picked:
            key = next((k for k in state if k.startswith(sid + "|")), None)
            if key:
                del state[key]
        seen.write_text(json.dumps(state, ensure_ascii=False))
    spec = importlib.util.spec_from_file_location("eidis_radar_collect", WORK / "collect.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    sources = json.loads((WORK / "sources.json").read_text())
    say(event="begin", total=len(sources), next=arg("--next", ""), sources=[{k: s.get(k) for k in ("id", "name", "category", "kind")} for s in sources])
    inner = mod.safe_collect
    def watched(s):
        say(event="start", id=s["id"])
        t0 = time.time()
        r = inner(s)
        say(event="done", id=s["id"], status=r[2], count=len(r[1]), ms=int((time.time() - t0) * 1000), message=r[3][:120])
        return r
    mod.safe_collect = watched                            # run()이 부르는 이름을 바꿔 끼운다
    t0 = time.time()
    real = sys.stdout
    sys.stdout = sys.stderr                               # run() 자체의 요약 출력은 진행 줄과 섞이지 않게
    try:
        code = mod.run()
    finally:
        sys.stdout = real
    latest = json.loads((WORK / "latest.json").read_text())
    logs = latest.get("sources", [])
    src_url = {s["id"]: s.get("url", "") for s in sources}
    keep, trash = [], []
    for c in latest.get("candidates", []):
        (trash if junk(c, src_url.get(c.get("source"), "")) else keep).append(c)
    keep += group_prices(trash)          # 2026-12-08 요금 줄은 출처마다 한 건으로 묶어 검토에 넘김
    say(event="finish", ok=sum(x["status"] in ("ok", "partial") for x in logs), total=len(logs),
        candidates=[{"source": c.get("source"), "title": c.get("title")} for c in keep],
        junk=[{"source": c.get("source"), "title": c.get("title")} for c in trash],
        seconds=round(time.time() - t0, 1), observed_at=latest.get("observed_at"))
    runs = sorted((WORK / "runs").glob("*/*.json"), key=lambda f: f.stat().st_mtime)
    observations = json.loads(runs[-1].read_text()).get("observations", []) if runs else []
    if "--no-sort" in sys.argv:
        return code
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    import sort_review
    sort_review.OUT = OUT
    sys.stdout = sys.stderr
    try:
        return sort_review.run(WORK, keep, sources, observations=observations, junk=trash) or code
    finally:
        sys.stdout = real

if __name__ == "__main__":
    sys.exit(main())
