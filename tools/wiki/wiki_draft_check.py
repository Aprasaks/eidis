#!/usr/bin/env python3
"""EIDIS wiki draft checker (2026-11-30 nightly schedule).

Checks one draft folder in the format tools/wiki/eidis_studio.py loads, before the
studio ever sees it. Codex (01:00) and Claude (02:00) cannot count or match
strings reliably, so EIDIS does it here.

    python3 -I wiki_draft_check.py <draft-folder>                # check only
    python3 -I wiki_draft_check.py <draft-folder> --fetch-image  # also fetch image-candidate.json
    python3 -I wiki_draft_check.py <draft-folder> --drop-missing-media
    python3 -I wiki_draft_check.py <draft-folder> --restore-placeholders
    python3 -I wiki_draft_check.py <draft-folder> --repair   # 기계적 오류 고치기 + 고칠 수 없는 그림은 빼기

Prints one JSON line: {"ok": bool, "errors": [...], "words": n, "media": n}.
Exit code 0 only when ok.

Image rule: a draft carries an image only if it is public domain / CC with credit.
Codex may write image-candidate.json {"url", "filePage", ...}; --fetch-image
downloads it only from upload.wikimedia.org over https, jpg/png, at most 2 MB,
into the file named by the media entry. Anything else is dropped together with
its placeholder line, so the draft goes on without an image.
"""
from __future__ import annotations

import json
import re
import sys
import urllib.parse
import urllib.request
from pathlib import Path

REQUIRED = ("title", "summary", "domain", "sources", "claims", "media", "reviewNote")
MAX_IMAGE = 2 * 1024 * 1024
IMAGE_HOSTS = {"upload.wikimedia.org"}
MIN_WORDS, MAX_WORDS = 700, 1700


def words(text: str) -> int:
    return len(text.split())


def check(folder: Path) -> tuple[list[str], dict]:
    errors: list[str] = []
    article = folder / "article.md"
    package = folder / "package.json"
    if not article.is_file() or not package.is_file():
        return ["article.md or package.json is missing"], {}
    body = article.read_text(encoding="utf-8")
    try:
        pkg = json.loads(package.read_text(encoding="utf-8"))
    except ValueError as e:
        return [f"package.json is not valid JSON: {e}"], {}
    if not isinstance(pkg, dict):
        return ["package.json must be an object"], {}
    for key in REQUIRED:
        if key not in pkg:
            errors.append(f"package.json lacks {key}")
    if errors:
        return errors, pkg
    for key in ("title", "summary", "domain", "reviewNote"):
        if not isinstance(pkg[key], str) or not pkg[key].strip():
            errors.append(f"{key} must be a non-empty string")
    if not 20 <= len(pkg.get("summary", "")) <= 240:
        errors.append("summary must be 20-240 characters")

    n = words(body)
    if not MIN_WORDS <= n <= MAX_WORDS:
        errors.append(f"article has {n} words (expected {MIN_WORDS}-{MAX_WORDS})")
    for heading in ("## At a glance", "## Sources", "## Continue exploring"):
        if heading not in body:
            errors.append(f"article lacks '{heading}'")

    source_ids = set()
    for s in pkg["sources"]:
        if not isinstance(s, dict) or not all(isinstance(s.get(k), str) and s.get(k) for k in ("id", "url", "description")):
            errors.append("each source needs id, url, description")
            continue
        if not s["url"].startswith("https://"):
            errors.append(f"source {s['id']} url must be https")
        if s["id"] in source_ids:
            errors.append(f"duplicate source id {s['id']}")
        source_ids.add(s["id"])
    if not source_ids:
        errors.append("no sources")

    claim_ids = set()
    for c in pkg["claims"]:
        if not isinstance(c, dict):
            errors.append("claim must be an object")
            continue
        cid = c.get("id", "?")
        if cid in claim_ids:
            errors.append(f"duplicate claim id {cid}")
        claim_ids.add(cid)
        statement = c.get("statement")
        if not isinstance(statement, str) or not statement.strip():
            errors.append(f"claim {cid} has no statement")
        elif statement not in body:
            errors.append(f"claim {cid} statement is not an exact substring of article.md")
        if not isinstance(c.get("anchor"), str) or not c.get("anchor"):
            errors.append(f"claim {cid} has no anchor")
        sids = c.get("sourceIds")
        if not isinstance(sids, list) or not sids:
            errors.append(f"claim {cid} has no sourceIds")
            continue
        pins = c.get("pinpoints") if isinstance(c.get("pinpoints"), dict) else {}
        for sid in sids:
            if sid not in source_ids:
                errors.append(f"claim {cid} cites unknown source {sid}")
            if not isinstance(pins.get(sid), str) or not pins.get(sid):
                errors.append(f"claim {cid} lacks a pinpoint for {sid}")
    if len(claim_ids) < 5:
        errors.append(f"only {len(claim_ids)} claims (expected at least 5)")

    for m in pkg["media"]:
        if not isinstance(m, dict) or not all(isinstance(m.get(k), str) and m.get(k) for k in
                                              ("id", "file", "placeholder", "alt", "credit", "rightsNote")):
            errors.append("each media entry needs id, file, placeholder, alt, credit, rightsNote")
            continue
        f = folder / m["file"]
        if "/" in m["file"] or not re.fullmatch(r"[a-z0-9][a-z0-9._-]*\.(jpg|jpeg|png|webp)", m["file"]):
            errors.append(f"media {m['id']} file name is not allowed")
        elif not f.is_file():
            errors.append(f"media {m['id']} file {m['file']} is missing")
        elif f.stat().st_size > MAX_IMAGE:
            errors.append(f"media {m['id']} is larger than 2 MB")
        if m["placeholder"] not in body:
            errors.append(f"media {m['id']} placeholder is not in the body")
    return errors, pkg


def drop_missing_media(folder: Path) -> int:
    """Remove media entries whose file is absent, and their placeholder lines."""
    pkg = json.loads((folder / "package.json").read_text(encoding="utf-8"))
    body = (folder / "article.md").read_text(encoding="utf-8")
    keep, dropped = [], 0
    for m in pkg.get("media", []):
        f = folder / str(m.get("file", ""))
        if isinstance(m, dict) and m.get("file") and f.is_file() and f.stat().st_size <= MAX_IMAGE:
            keep.append(m)
            continue
        dropped += 1
        placeholder = str(m.get("placeholder", "")) if isinstance(m, dict) else ""
        if placeholder:
            lines = body.split("\n")
            out, skip_caption = [], False
            for ln in lines:
                if placeholder in ln:
                    skip_caption = True
                    continue
                # the italic caption line that follows the image line goes too
                if skip_caption and ln.strip():
                    skip_caption = False
                    if ln.strip().startswith("*") and not ln.strip().startswith("**"):
                        continue
                out.append(ln)
            body = "\n".join(out)
    if dropped:
        pkg["media"] = keep
        (folder / "package.json").write_text(json.dumps(pkg, indent=1, ensure_ascii=False) + "\n", encoding="utf-8")
        (folder / "article.md").write_text(re.sub(r"\n{3,}", "\n\n", body), encoding="utf-8")
    return dropped


def restore_placeholders(folder: Path) -> int:
    """Put media placeholders back where the body links the image file itself
    (e.g. ](draft/image.jpg) or ](image.jpg)); 12/01 the 02:00 run did that."""
    pkg = json.loads((folder / "package.json").read_text(encoding="utf-8"))
    body = (folder / "article.md").read_text(encoding="utf-8")
    fixed = 0
    for m in pkg.get("media", []):
        if not isinstance(m, dict) or not m.get("file") or not m.get("placeholder"):
            continue
        if m["placeholder"] in body:
            continue
        pattern = r"\]\((?:\./)?(?:draft/)?" + re.escape(m["file"]) + r"\)"
        body, n = re.subn(pattern, lambda _: "](" + m["placeholder"] + ")", body)
        fixed += n
    if fixed:
        (folder / "article.md").write_text(body, encoding="utf-8")
    return fixed


MEDIA_TEXT = ("id", "file", "placeholder", "alt", "credit", "rightsNote")


def _as_text(v) -> str:
    if isinstance(v, str):
        return v.strip()
    if isinstance(v, dict):
        return ", ".join(str(x).strip() for x in v.values() if isinstance(x, (str, int, float)) and str(x).strip())
    if isinstance(v, list):
        return ", ".join(_as_text(x) for x in v if _as_text(x))
    return ""


def repair(folder: Path) -> list[str]:
    """Fix mechanical mistakes Codex/Claude make so a good article is not thrown away (12/02:
    media credit came as an object). Never touches the article's facts. Returns what it changed."""
    changes: list[str] = []
    pkg_file = folder / "package.json"
    pkg = json.loads(pkg_file.read_text(encoding="utf-8"))
    for m in pkg.get("media", []) if isinstance(pkg.get("media"), list) else []:
        if not isinstance(m, dict):
            continue
        for k in MEDIA_TEXT:
            if k in m and not isinstance(m[k], str):
                text = _as_text(m[k])
                if text:
                    m[k] = text
                    changes.append(f"media {m.get('id', '?')} {k} → text")
    for c in pkg.get("claims", []) if isinstance(pkg.get("claims"), list) else []:
        if isinstance(c, dict) and isinstance(c.get("sourceIds"), str):
            c["sourceIds"] = [c["sourceIds"]]
            changes.append(f"claim {c.get('id', '?')} sourceIds → list")
    if changes:
        pkg_file.write_text(json.dumps(pkg, indent=1, ensure_ascii=False) + "\n", encoding="utf-8")
    n = restore_placeholders(folder)
    if n:
        changes.append(f"restored {n} image placeholder(s)")
    # 그림은 선택이다: 여전히 규칙에 안 맞는 그림 항목은 글을 버리지 않고 그림만 뺀다.
    pkg = json.loads(pkg_file.read_text(encoding="utf-8"))
    bad = []
    for m in pkg.get("media", []):
        ok = isinstance(m, dict) and all(isinstance(m.get(k), str) and m.get(k) for k in MEDIA_TEXT)
        if ok:
            f = folder / m["file"]
            ok = ("/" not in m["file"] and re.fullmatch(r"[a-z0-9][a-z0-9._-]*\.(jpg|jpeg|png|webp)", m["file"]) is not None
                  and f.is_file() and f.stat().st_size <= MAX_IMAGE)
        if not ok:
            bad.append(m)
    if bad:
        for m in bad:
            if isinstance(m, dict):
                m["file"] = "__dropped__"  # drop_missing_media removes it with its lines
        pkg_file.write_text(json.dumps(pkg, indent=1, ensure_ascii=False) + "\n", encoding="utf-8")
        changes.append(f"dropped {drop_missing_media(folder)} unusable image(s)")
    return changes


def image_url_allowed(url: str) -> bool:
    p = urllib.parse.urlparse(url)
    return p.scheme == "https" and p.hostname in IMAGE_HOSTS and p.path.lower().endswith((".jpg", ".jpeg", ".png"))


def fetch_image(folder: Path) -> str:
    cand_file = folder / "image-candidate.json"
    if not cand_file.is_file():
        return "no candidate"
    try:
        cand = json.loads(cand_file.read_text(encoding="utf-8"))
        pkg = json.loads((folder / "package.json").read_text(encoding="utf-8"))
    except ValueError:
        return "candidate unreadable"
    url = str(cand.get("url", ""))
    media = [m for m in pkg.get("media", []) if isinstance(m, dict)]
    if not media or not image_url_allowed(url):
        return "candidate refused"
    target = folder / str(media[0].get("file", ""))
    if not re.fullmatch(r"[a-z0-9][a-z0-9._-]*\.(jpg|jpeg|png)", target.name) or target.parent != folder:
        return "candidate refused"
    req = urllib.request.Request(url, headers={"User-Agent": "EIDIS-wiki/1.0 (dechive.wiki image credit check)"})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            data = r.read(MAX_IMAGE + 1)
    except Exception:
        return "download failed"
    if len(data) > MAX_IMAGE:
        return "image larger than 2 MB"
    if not (data[:3] == b"\xff\xd8\xff" or data[:8] == b"\x89PNG\r\n\x1a\n"):
        return "not a jpg/png"
    target.write_bytes(data)
    return "downloaded"


def main(argv: list[str]) -> int:
    if len(argv) < 2:
        print(__doc__)
        return 2
    folder = Path(argv[1]).expanduser()
    notes = {}
    if "--fetch-image" in argv[2:]:
        notes["image"] = fetch_image(folder)
    if "--repair" in argv[2:]:
        try:
            notes["repaired"] = repair(folder)
        except (OSError, ValueError):
            pass
    if "--restore-placeholders" in argv[2:]:
        try:
            notes["restored"] = restore_placeholders(folder)
        except (OSError, ValueError):
            pass
    if "--drop-missing-media" in argv[2:] or "--fetch-image" in argv[2:]:
        try:
            notes["dropped"] = drop_missing_media(folder)
        except (OSError, ValueError):
            pass
    errors, pkg = check(folder)
    body = (folder / "article.md").read_text(encoding="utf-8") if (folder / "article.md").is_file() else ""
    print(json.dumps({"ok": not errors, "errors": errors[:30], "words": words(body),
                      "media": len(pkg.get("media", [])) if isinstance(pkg, dict) else 0, **notes},
                     ensure_ascii=False))
    return 0 if not errors else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
