#!/bin/bash
# Rebuild the DECHIVE.WIKI editorial studio from source and swap it in, keeping
# the previous build for rollback. Same recipe as the old AWS CI job
# (.github/workflows/editorial-release-package.yml): stage.py → npm ci → build:next.
#
#   bash tools/wiki/build-studio.sh [git-ref]   (default: origin/main of Aprasaks/dechive-wiki)
#
# Build-time values are the same synthetic ones the CI job used (the config checks the role and DB names);
# nothing connects to them. The running studio reads ~/.jarvis-lab/wiki/studio.env.
set -euo pipefail
REF="${1:-origin/main}"
REPO="$HOME/Desktop/dechive-wiki"
W="$HOME/.jarvis-lab/wiki"
NODE_BIN="$(ls -d "$HOME"/.nvm/versions/node/v2[24]* | sort -V | tail -1)/bin"
export PATH="$NODE_BIN:/usr/bin:/bin:/usr/sbin:/sbin"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/wiki-studio-build.XXXXXX")"
trap 'git -C "$REPO" worktree remove --force "$WORK/src" >/dev/null 2>&1 || true; rm -rf "$WORK"' EXIT

git -C "$REPO" fetch -q origin
git -C "$REPO" worktree add -q --detach "$WORK/src" "$REF"
SHA="$(git -C "$WORK/src" rev-parse --short HEAD)"
python3 -I "$WORK/src/infra/studio/stage.py" "$WORK/stage"
grep -q 'push: false' "$WORK/stage/operational-auth.config.ts"

cd "$WORK/stage"
NODE_ENV=development npm ci --no-audit --no-fund
NODE_ENV=production NEXT_TELEMETRY_DISABLED=1 G1_TRUSTED_ORIGIN=https://studio.example.invalid \
G1_COOKIE_SECURE=true STUDIO_CI_SYNTHETIC=true \
DATABASE_URL=postgres://kg_studio_build:synthetic-no-live-database@127.0.0.1:5432/dechive_studio_ci \
G1_REVIEWER_DATABASE_URL=postgres://kg_studio_reviewer:synthetic-no-live-database@127.0.0.1:5432/studio_buildonly \
G1_PUBLISHER_DATABASE_URL=postgres://kg_studio_publisher:synthetic-no-live-database@127.0.0.1:5432/studio_buildonly \
G1_CANDIDATE_DATABASE_URL=postgres://kg_studio_candidate:synthetic-no-live-database@127.0.0.1:5432/studio_buildonly \
PAYLOAD_SECRET="$(openssl rand -hex 32)" G1_REVIEW_ATTESTATION_SECRET="$(openssl rand -hex 32)" \
G1_CANDIDATE_SECRET="$(openssl rand -hex 32)" npm run build:next
test -f .next/standalone/server.js
test ! -e .next/standalone/.next/server/app/knowledge
cp -R .next/static .next/standalone/.next/static
echo "$SHA" > .next/standalone/BUILD_SOURCE

PREV="$W/studio-prev-$(cat "$W/studio/BUILD_SOURCE" 2>/dev/null || date +%Y%m%d%H%M)"
rm -rf "$PREV"; mv "$W/studio" "$PREV"
cp -R .next/standalone "$W/studio"
launchctl kickstart -k "gui/$UID/dev.dechive.wiki.studio"
for i in $(seq 1 30); do
  [ "$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:43123/studio/login)" = 200 ] && { echo "STUDIO_BUILD_OK $SHA (previous kept at $PREV)"; exit 0; }
  sleep 1
done
echo "New studio did not answer; rolling back to $PREV" >&2
rm -rf "$W/studio"; mv "$PREV" "$W/studio"
launchctl kickstart -k "gui/$UID/dev.dechive.wiki.studio"
exit 1
