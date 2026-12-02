#!/bin/bash
# 블렌더 "Hey EIDIS" 프레임(eidis_home_wake.py) → 앱용 방 영상·그림 (macos/Resources/Art/EIDIS_Room_*)
# 사용: make_room_assets.sh FRAMES_DIR Sunset|Day|Night
set -euo pipefail
FR="$1"; SLOT="$2"
ART="$(cd "$(dirname "$0")/../../macos/Resources/Art" && pwd)"
ffmpeg -loglevel error -y -framerate 24 -start_number 1 -i "$FR/f_%04d.png" -frames:v 115 \
  -c:v libx264 -preset slow -crf 18 -pix_fmt yuv420p -movflags +faststart "$ART/EIDIS_Room_${SLOT}_Wake.mp4"
ffmpeg -loglevel error -y -i "$FR/f_0001.png" -q:v 2 "$ART/EIDIS_Room_${SLOT}_Idle.jpg"
ls -la "$ART"/EIDIS_Room_${SLOT}_*
