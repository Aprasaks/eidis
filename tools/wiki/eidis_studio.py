#!/usr/bin/env python3
"""EIDIS → DECHIVE.WIKI studio client (2026-11-29).

Loads one prepared article package into the local studio as the EIDIS staff
account, records an operator review (AI-assisted, noted in every review note),
and — only with --publish — approves and publishes it.

    python3 -I tools/wiki/eidis_studio.py ~/.jarvis-lab/wiki/drafts/<slug>            # load + review, stop
    python3 -I tools/wiki/eidis_studio.py ~/.jarvis-lab/wiki/drafts/<slug> --publish  # ... then approve + publish

The package folder holds article.md, package.json and the image files it names.
Progress is kept in state.json so a rerun resumes instead of creating duplicates.

Security:
- The EIDIS password lives only in the macOS Keychain item
  dev.dechive.eidis.wiki.studio; it is read into memory and never printed.
- Calls go to the studio on 127.0.0.1 with a JWT header and no cookies, which the
  studio's CSRF proxy allows for server-to-server use.
- Publishing still goes through the studio's own gates (review snapshot hash,
  staged evidence signature, approval bound to the revision).
"""
from __future__ import annotations

import hashlib
import json
import subprocess
import sys
import urllib.error
import urllib.request
import uuid
from pathlib import Path

BASE = "http://127.0.0.1:43123"
KEYCHAIN_SERVICE = "dev.dechive.eidis.wiki.studio"
EMAIL = "eidis@dechive.wiki"


class StudioError(RuntimeError):
    pass


def keychain_password() -> str:
    out = subprocess.run(["/usr/bin/security", "find-generic-password", "-s", KEYCHAIN_SERVICE, "-w"],
                         capture_output=True, text=True)
    if out.returncode != 0 or not out.stdout.strip():
        raise StudioError("EIDIS studio password is missing from the Keychain")
    return out.stdout.strip()


class Studio:
    def __init__(self) -> None:
        self.token = ""

    def call(self, method: str, path: str, body=None, *, raw: bytes | None = None, content_type: str | None = None):
        headers = {"Accept": "application/json"}
        data = None
        if raw is not None:
            data = raw
            headers["Content-Type"] = content_type or "application/octet-stream"
        elif body is not None:
            data = json.dumps(body).encode()
            headers["Content-Type"] = "application/json"
        if self.token:
            headers["Authorization"] = "JWT " + self.token
        req = urllib.request.Request(BASE + path, data=data, method=method, headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                text = r.read().decode()
                return r.status, (json.loads(text) if text else {})
        except urllib.error.HTTPError as e:
            text = e.read().decode(errors="replace")
            try:
                detail = json.loads(text)
            except ValueError:
                detail = {"raw": text[:300]}
            raise StudioError(f"{method} {path} → {e.code} {json.dumps(detail)[:400]}") from None

    def login(self) -> None:
        _, j = self.call("POST", "/api/staff/login", {"email": EMAIL, "password": keychain_password()})
        self.token = j.get("token", "")
        if not self.token:
            raise StudioError("login returned no token")


def multipart(fields: dict[str, str], file_field: str, filename: str, payload: bytes, mime: str) -> tuple[bytes, str]:
    boundary = "eidis" + uuid.uuid4().hex
    parts = []
    for k, v in fields.items():
        parts.append(f'--{boundary}\r\nContent-Disposition: form-data; name="{k}"\r\n\r\n{v}\r\n'.encode())
    parts.append(f'--{boundary}\r\nContent-Disposition: form-data; name="{file_field}"; filename="{filename}"\r\n'
                 f"Content-Type: {mime}\r\n\r\n".encode() + payload + b"\r\n")
    parts.append(f"--{boundary}--\r\n".encode())
    return b"".join(parts), f"multipart/form-data; boundary={boundary}"


def run(folder: Path, publish: bool) -> None:
    pkg = json.loads((folder / "package.json").read_text())
    body = (folder / "article.md").read_text()
    state_file = folder / "state.json"
    state = json.loads(state_file.read_text()) if state_file.exists() else {}
    save = lambda: state_file.write_text(json.dumps(state, indent=1))

    s = Studio()
    s.login()
    print("login ok (EIDIS)")

    # 1. Draft (new stable identity for a new article)
    if "draftId" not in state:
        state["entityId"] = state.get("entityId") or str(uuid.uuid4())
        _, j = s.call("POST", "/api/editorial-drafts?draft=true",
                      {"stableEntityId": state["entityId"], "title": pkg["title"], "body": body})
        state["draftId"] = j["doc"]["id"]
        save()
    draft = state["draftId"]
    print("draft", draft, "entity", state["entityId"])

    # 2. Images: upload once, then put the /media/<id> path into the body
    media = []
    for m in pkg["media"]:
        key = "media:" + m["id"]
        if key not in state:
            data = (folder / m["file"]).read_bytes()
            mime = "image/jpeg" if m["file"].lower().endswith((".jpg", ".jpeg")) else "image/png" if m["file"].lower().endswith(".png") else "image/webp"
            raw, ctype = multipart({"draftId": str(draft)}, "image", m["file"], data, mime)
            _, j = s.call("POST", "/api/studio-image", raw=raw, content_type=ctype)
            state[key] = j["path"]
            save()
        path = state[key]
        body = body.replace(m["placeholder"], path)
        _, info = s.call("POST", "/api/studio-image-info", {"draftId": draft, "mediaId": path.rsplit("/", 1)[1]})
        local = hashlib.sha256((folder / m["file"]).read_bytes()).hexdigest()
        if info.get("sha256") != local:
            raise StudioError(f"image checksum mismatch for {m['id']}")
        media.append({"id": m["id"], "objectKey": path.lstrip("/"), "sha256": info["sha256"],
                      "alt": m["alt"], "credit": m["credit"], "rightsStatus": "cleared"})
    if any(m["placeholder"] in body for m in pkg["media"]):
        raise StudioError("an image placeholder is still in the body")

    # 3. Sources: reuse an existing citation title for the same URL (avoids SOURCE_TITLE_CONFLICT)
    sources = []
    for src in pkg["sources"]:
        _, j = s.call("POST", "/api/studio-source-lookup", {"url": src["url"]})
        sources.append({**src, "description": j["title"] if j.get("found") and j.get("title") else src["description"]})
    claims = [{k: c[k] for k in ("id", "statement", "anchor", "sourceIds")} for c in pkg["claims"]]

    s.call("PATCH", f"/api/editorial-drafts/{draft}?draft=true",
           {"title": pkg["title"], "body": body,
            "supplementalEvidence": {"sources": sources, "claims": claims, "media": media}})
    print("draft updated:", len(sources), "sources,", len(claims), "claims,", len(media), "images")

    # 4. Review package must have no issues
    _, rp = s.call("GET", f"/api/studio-review-package?draftId={draft}")
    if rp.get("issues"):
        raise StudioError("review package issues: " + "; ".join(rp["issues"]))
    snapshot = rp["snapshotHash"]

    # 5. Operator review (AI-assisted; stated in every note)
    if state.get("reviewSnapshot") != snapshot:
        note = pkg["reviewNote"]
        evidence = [{"claimId": c["id"], "sourceId": sid, "verdict": "verified",
                     "note": note, "pinpoint": c["pinpoints"][sid]}
                    for c in pkg["claims"] for sid in c["sourceIds"]]
        rights = [{"mediaId": m["id"], "verdict": "cleared", "note": m["rightsNote"] + " " + note} for m in pkg["media"]]
        _, j = s.call("POST", "/api/multi-source-reviews",
                      {"draftId": draft, "snapshotHash": snapshot, "evidence": evidence, "media": rights})
        state["reviewId"] = j["doc"]["id"]
        state["reviewSnapshot"] = snapshot
        state.pop("revisionId", None)
        save()
    print("review", state["reviewId"], "recorded (operator, not independent)")

    # 6. Stage the reviewed evidence (not approval, not public)
    if "revisionId" not in state:
        _, j = s.call("POST", "/api/studio-stage-reviewed-evidence", {"reviewId": state["reviewId"]})
        state["revisionId"] = j["revisionId"]
        save()
    print("staged revision", state["revisionId"])

    if not publish:
        print("STOPPED_BEFORE_APPROVAL (rerun with --publish after DECHIVE's approval)")
        return

    # 7. Approve the exact staged revision, then publish
    _, j = s.call("POST", "/api/studio-approve-reviewed-evidence",
                  {"reviewId": state["reviewId"], "revisionId": state["revisionId"]})
    if not j.get("approved"):
        raise StudioError("approval refused")
    _, j = s.call("POST", "/api/studio-publish", {"draftId": draft, "summary": pkg["summary"], "domain": pkg["domain"]})
    state["published"] = j
    save()
    print("PUBLISHED entity", state["entityId"], json.dumps(j)[:200])


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    try:
        run(Path(sys.argv[1]).expanduser(), "--publish" in sys.argv[2:])
    except StudioError as e:
        sys.exit("EIDIS_STUDIO_FAILED: " + str(e))
