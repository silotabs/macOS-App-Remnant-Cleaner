#!/bin/zsh
# Jamf remediation example: quarantine matches, do not permanently delete.
# Review reports centrally before using this in production.

TOOL="/usr/local/company/bin/uninstall.sh"
LOG="/var/log/macos-app-remnant-cleaner-claude.log"
REPORT="/var/tmp/macos-app-remnant-cleaner-claude.json"

"$TOOL" --policy claude --yes --trash --log "$LOG" --json-report "$REPORT"
