#!/bin/bash
# "Hey EIDIS" 내 목소리 녹음 (약 5분). 더블클릭해서 실행.
set -e
cd "$(dirname "$0")"
exec "$HOME/.jarvis-lab/wakeword/venv/bin/python" -I -u tools/wakeword/record_hey_eidis.py
