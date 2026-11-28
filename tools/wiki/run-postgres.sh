#!/bin/bash
# DECHIVE.WIKI local database (Postgres.app 18 binaries, loopback only, port 54329).
set -euo pipefail
W="$HOME/.jarvis-lab/wiki"
exec /Applications/Postgres.app/Contents/Versions/18/bin/postgres -D "$W/pgdata"
