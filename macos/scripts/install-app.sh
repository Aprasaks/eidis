#!/bin/bash
# Install a signed Mac JARVIS release, retaining only the 1 most recent signed prior build
# in a hidden folder (~/.jarvis-lab/app-backups) so extra JARVIS apps never show up in Launchpad/Spotlight.
# Packaging never installs; use --check for a non-mutating audit.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SOURCE="$ROOT/dist/JARVIS.app"
APP="$HOME/Applications/JARVIS.app"
BACKUPS="$HOME/.jarvis-lab/app-backups"
PRUNER="$ROOT/macos/scripts/prune-app-backups.py"
IDENTIFIER="dev.dechive.eidis"

fail() { echo "ERROR: $*" >&2; exit 1; }
value() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Contents/Info.plist"; }
verify() {
  [[ -d "$1" && ! -L "$1" ]] || fail "Missing or linked app: $1"
  [[ "$(value "$1" CFBundleIdentifier)" == "$IDENTIFIER" ]] || fail "Unexpected app identifier: $1"
  /usr/bin/codesign --verify --deep --strict "$1" || fail "Invalid signature: $1"
}
[[ $# -eq 0 || ( $# -eq 1 && "$1" == '--check' ) ]] || fail "Usage: $0 [--check]"
[[ -f "$PRUNER" ]] || fail "Backup management script missing"
[[ -d "$SOURCE" && -d "$APP" ]] || fail "Both packaged and installed JARVIS apps must exist"
[[ ! -L "$BACKUPS" ]] || fail "Refusing symbolic backup directory"

verify "$SOURCE"
verify "$APP"
FROM="$(value "$APP" CFBundleShortVersionString)"
TO="$(value "$SOURCE" CFBundleShortVersionString)"
OLD_BUILD="$(value "$APP" CFBundleVersion)"
NEW_BUILD="$(value "$SOURCE" CFBundleVersion)"
[[ "$OLD_BUILD" =~ ^[0-9]+$ && "$NEW_BUILD" =~ ^[0-9]+$ ]] || fail "Non-numeric build version"
echo "Installed JARVIS: $FROM (build $OLD_BUILD)"
echo "Staged JARVIS:    $TO (build $NEW_BUILD)"
if [[ $# -eq 1 ]]; then
  python3 "$PRUNER" --keep 1
  echo "CHECK COMPLETE. No files changed."
  exit 0
fi
(( NEW_BUILD > OLD_BUILD )) || fail "New bundle build must be newer (use --check to audit)"
# 캐러셀 제작 중에 앱을 바꾸면 렌더링·검수를 맡던 앱이 꺼져 제작이 멈춘다 (2026-11-28 01:31).
# 시작한 지 45분 안 된 "running" 실행이 있으면 설치하지 않는다. 급하면 EIDIS_INSTALL_FORCE=1.
if [[ "${EIDIS_INSTALL_FORCE:-0}" != 1 ]] && python3 - <<'PY'
import json, pathlib, sys, time
root = pathlib.Path.home() / ".jarvis-lab/sns-carousel/runs"
for meta in root.glob("*/meta.json"):
    try:
        m = json.loads(meta.read_text())
    except Exception:
        continue
    # startedAt is a Swift Date (seconds since 2001-01-01)
    if m.get("status") == "running" and time.time() - (m.get("startedAt", 0) + 978307200) < 45 * 60:
        print("캐러셀 제작 중: " + meta.parent.name, file=sys.stderr)
        sys.exit(0)
# 위키 야간 집필(01:00 Codex · JarvisWikiNightShift)도 앱이 꺼지면 같이 끊긴다. startedAt은 unix 초.
for night in (pathlib.Path.home() / ".jarvis-lab/wiki/night").glob("*.json"):
    try:
        n = json.loads(night.read_text())
    except Exception:
        continue
    if n.get("draft") == "running" and time.time() - float(n.get("startedAt", 0)) < 60 * 60:
        print("위키 집필 중: " + night.stem, file=sys.stderr)
        sys.exit(0)
sys.exit(1)
PY
then
  fail "SNS carousel or wiki draft is being made right now; install after it finishes (or EIDIS_INSTALL_FORCE=1)"
fi

mkdir -p "$BACKUPS"
[[ ! -L "$BACKUPS" ]] || fail "Backup directory unexpectedly changed"

# Staging and installed app renames happen on the same filesystem.
STAGE_DIR="$(mktemp -d "$HOME/Applications/.JARVIS-install-XXXXXXXX")"
STAGE="$STAGE_DIR/JARVIS.app"
trap 'if [[ -d "$STAGE_DIR" ]]; then rm -rf "$STAGE_DIR"; fi' EXIT
/usr/bin/ditto "$SOURCE" "$STAGE"
verify "$STAGE"

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="$BACKUPS/JARVIS-v$FROM-$STAMP.app"
[[ ! -e "$BACKUP" ]] || fail "Backup already exists: $BACKUP"

if /usr/bin/pgrep -f "^$APP/Contents/MacOS/EidisMac" >/dev/null; then
  /usr/bin/osascript -e 'tell application id "dev.dechive.eidis" to quit' || true
  for ((i=0; i<30; i++)); do
    /usr/bin/pgrep -f "^$APP/Contents/MacOS/EidisMac" >/dev/null || break
    sleep 0.4
  done
  if /usr/bin/pgrep -f "^$APP/Contents/MacOS/EidisMac" >/dev/null; then
    fail "Running JARVIS did not quit; old app kept."
  fi
fi

# 로컬 서버(127.0.0.1:8765)도 새 앱 것으로 바꾼다 (2026-12-01).
# 앱은 이미 응답하는 서버가 있으면 그대로 쓰는데, 예전 서버는 앱이 백업 폴더로 옮겨진 뒤에도 계속 돌아서
# 설치 후에도 옛 Python 코드가 남아 있었다 (11/29 백업본 서버가 11/30까지 동작).
# JARVIS 앱 번들(설치본·백업본)의 Resources에서 app.py로 도는 서버만 끈다. 저장소에서 직접 띄운 개발 서버 등은 두고 간다.
stop_bundled_server() {
  local pids pid cwd command
  pids="$(/usr/sbin/lsof -nP -tiTCP:8765 -sTCP:LISTEN 2>/dev/null || true)"
  for pid in $pids; do
    cwd="$(/usr/sbin/lsof -a -p "$pid" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p' | tail -1 || true)"
    command="$(/bin/ps -o command= -p "$pid" 2>/dev/null || true)"
    case "$cwd" in
      "$APP/Contents/Resources"|"$BACKUPS"/JARVIS-*.app/Contents/Resources) ;;
      *) echo "Local server $pid is not a JARVIS bundle server; left running."; continue ;;
    esac
    [[ "$command" == *"app.py"* ]] || { echo "Local server $pid is not app.py; left running."; continue; }
    kill "$pid" 2>/dev/null || true
    for ((i=0; i<25; i++)); do
      kill -0 "$pid" 2>/dev/null || break
      sleep 0.2
    done
    if kill -0 "$pid" 2>/dev/null; then
      echo "WARNING: old local server $pid did not stop; the new app will reuse it." >&2
    else
      echo "Stopped old local server (pid $pid) so the new app starts its own."
    fi
  done
}
stop_bundled_server

mv "$APP" "$BACKUP"
if ! mv "$STAGE" "$APP"; then
  mv "$BACKUP" "$APP"
  fail "Install failed; prior app restored."
fi

if ! /usr/bin/codesign --verify --deep --strict "$APP"; then
  mv "$APP" "$STAGE"
  mv "$BACKUP" "$APP"
  fail "New app signature invalid; prior app restored."
fi

if ! /usr/bin/open -a "$APP"; then
  mv "$APP" "$STAGE"
  mv "$BACKUP" "$APP"
  /usr/bin/open -a "$APP" || true
  fail "New app launch failed; prior app restored."
fi

# Installation completed; old backup pruning is best-effort and audited.
echo "Installed JARVIS v$TO. Pruning old backup apps..."
if ! python3 "$PRUNER" --keep 1 --apply; then
  echo "WARNING: New app installed; backup pruning incomplete. Check logs." >&2
  exit 2
fi
echo "DONE: JARVIS v$TO installed; kept 1 signed previous build."
