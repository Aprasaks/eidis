#!/bin/bash
# https://localhost:43122 -> studio (secure cookies need HTTPS). Cert lives in ~/.dechive-wiki-studio.
set -euo pipefail
exec /usr/bin/python3 -I "$HOME/.dechive-wiki-studio/https-proxy.py"
