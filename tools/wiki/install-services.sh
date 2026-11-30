#!/bin/bash
# Installs the three DECHIVE.WIKI LaunchAgents (DB, studio, HTTPS proxy) so the
# wiki runs whenever this Mac is logged in. Re-run after editing the scripts.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
W="$HOME/.jarvis-lab/wiki"; LA="$HOME/Library/LaunchAgents"
mkdir -p "$W/logs" "$W/bin"
install -m 700 "$HERE"/run-postgres.sh "$HERE"/run-studio.sh "$HERE"/run-https-proxy.sh "$W/bin/"
# EIDIS studio client (phone Wiki approvals run it with --publish)
install -m 700 "$HERE"/eidis_studio.py "$HERE"/wiki_draft_check.py "$W/bin/"
for name in postgres studio https-proxy; do
  label="dev.dechive.wiki.$name"
  cat > "$LA/$label.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key><string>$label</string>
	<key>ProgramArguments</key><array><string>$W/bin/run-$name.sh</string></array>
	<key>RunAtLoad</key><true/>
	<key>KeepAlive</key><true/>
	<key>ThrottleInterval</key><integer>10</integer>
	<key>StandardOutPath</key><string>$W/logs/$name.log</string>
	<key>StandardErrorPath</key><string>$W/logs/$name.log</string>
</dict>
</plist>
PLIST
  launchctl bootout "gui/$UID/$label" 2>/dev/null || true
  launchctl bootstrap "gui/$UID" "$LA/$label.plist"
done
echo "WIKI_SERVICES_INSTALLED"
