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
import importlib.util, json, os, shutil, sys, time
from pathlib import Path

def arg(name, default):
    return sys.argv[sys.argv.index(name) + 1] if name in sys.argv else default

LETTER = Path(arg("--letter", os.path.expanduser("~/.jarvis-lab/letter/DECHIVE-LETTER"))) / "radar"
WORK = Path(arg("--work", os.path.expanduser("~/.jarvis-lab/collector/radar")))

OUT = sys.stdout                                          # 진행 줄은 언제나 원래 표준 출력으로

LISTING = {"announcements", "news", "blog", "changelog", "articles", "overview", "updates", "product-updates", "press",
           "newsroom", "release-notes", "engineering", "category", "categories", "docs", ""}


def junk(c, source_url):
    """소식이 아니라 페이지 이름·메뉴인 후보 (2026-12-07 DECHIVE "쓰레기라면 걸러야지").
    날짜가 없고, 링크가 수집 페이지 자체·사이트 첫 화면·목록 페이지면 쓰레기다.
    (날짜가 없어도 자기 글 주소가 따로 있는 진짜 소식 — 예: 카카오 보도자료 — 은 남는다)"""
    if (c.get("published_or_updated_at") or "").strip():
        return False
    norm = lambda u: (u or "").split("#")[0].split("?")[0].rstrip("/").replace("://www.", "://")
    url = norm(c.get("url"))
    if not url or url == norm(source_url):
        return True
    path = url.split("://", 1)[-1].partition("/")[2]
    segs = [x for x in path.lower().split("/") if x]
    return not segs or "category" in segs or segs[-1] in LISTING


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
