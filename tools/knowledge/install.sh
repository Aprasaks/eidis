#!/bin/bash
# Installs the Knowledge cover brand stamp: compiled tool + the two fixed brand layers,
# and the v1.1 cover rules for regular night runs. Re-run after changing them.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
K="$HOME/.jarvis-lab/knowledge-pilot"
mkdir -p "$K/bin" "$K/brand"
swiftc -O "$HERE/brand_stamp.swift" -o "$K/bin/brand-stamp"
install -m 644 "$HERE"/brand/brand-top.png "$HERE"/brand/brand-signature.png "$K/brand/"
install -m 644 "$ROOT/docs/knowledge/KNOWLEDGE_IMAGE_RULES_GENERAL.md" "$K/general-reference/KNOWLEDGE_IMAGE_RULES.md"
install -m 644 "$ROOT/docs/knowledge/KNOWLEDGE_BODY_IMAGE_RULES_GENERAL.md" "$K/general-reference/KNOWLEDGE_BODY_IMAGE_RULES.md"
# Body diagram layout gate (EIDIS checks body-01.layout.json after every run)
install -m 755 "$HERE/layout_check.py" "$K/bin/layout_check.py"
echo "KNOWLEDGE_BRAND_INSTALLED"
