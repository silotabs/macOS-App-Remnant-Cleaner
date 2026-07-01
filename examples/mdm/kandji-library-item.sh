#!/bin/zsh
# Kandji custom script example. Keep this in audit mode first.

TOOL="/usr/local/company/bin/uninstall.sh"
REPORT="/var/tmp/macos-app-remnant-cleaner-zoom.json"
LOG="/var/log/macos-app-remnant-cleaner-zoom.log"

"$TOOL" --policy zoom --dry-run --log "$LOG" --json-report "$REPORT"
