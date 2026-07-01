#!/bin/zsh
# Mosyle custom command example.

TOOL="/usr/local/company/bin/uninstall.sh"
REPORT="/var/tmp/macos-app-remnant-cleaner-docker.json"
LOG="/var/log/macos-app-remnant-cleaner-docker.log"

"$TOOL" --policy docker --dry-run --log "$LOG" --json-report "$REPORT"
