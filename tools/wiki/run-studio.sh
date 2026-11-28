#!/bin/bash
# DECHIVE.WIKI editorial studio (exact AWS build 14f7959) on 127.0.0.1:43123.
# Secrets come from the mode-0600 studio.env; nothing secret lives in this script.
set -euo pipefail
W="$HOME/.jarvis-lab/wiki"
for i in $(seq 1 30); do
  /Applications/Postgres.app/Contents/Versions/18/bin/pg_isready -q -h 127.0.0.1 -p 54329 && break
  sleep 1
done
cd "$W/studio"
set -a; . "$W/studio.env"; set +a
NODE="$(ls -d "$HOME"/.nvm/versions/node/v2[24]* 2>/dev/null | sort -V | tail -1)/bin/node"
exec "$NODE" server.js
